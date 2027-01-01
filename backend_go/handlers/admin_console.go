package handlers

import (
"database/sql"
"encoding/json"
"fmt"
"net/http"
"os"
"path/filepath"
"strconv"
"strings"
"time"

"musicmatch-backend/db"
)

type adminConsoleReq struct {
Command string `json:"command"`
}

// POST /admin/console
func AdminConsoleHandler(w http.ResponseWriter, r *http.Request) {
w.Header().Set("Content-Type", "application/json")
if r.Method != http.MethodPost {
sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
return
}
if _, ok := requireAdmin(w, r); !ok {
return
}

var req adminConsoleReq
if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
return
}

raw := strings.TrimSpace(req.Command)
if raw == "" {
_ = json.NewEncoder(w).Encode(map[string]any{"output": "", "ok": true})
return
}

parts := strings.Fields(raw)
cmd := strings.ToLower(parts[0])
out, ok := runAdminConsoleCmd(cmd, parts[1:], raw)
if !ok {
w.WriteHeader(http.StatusBadRequest)
_ = json.NewEncoder(w).Encode(map[string]any{
"output": out,
"ok":     false,
"detail": out,
})
return
}
_ = json.NewEncoder(w).Encode(map[string]any{
"output": out,
"ok":     true,
})
}

func runAdminConsoleCmd(cmd string, args []string, raw string) (string, bool) {
switch cmd {
case "help", "?":
return strings.Join([]string{
"Доступные команды:",
"  help                      — этот список",
"  stats                     — сводка ошибок из буфера логов",
"  logs tail [N]             — последние N строк логов (по умолчанию 40)",
"  logs clear                — очистить буфер логов",
"  cache info <videoID>      — размер, дата и запись stream_cache",
"  cache drop <videoID>      — удалить локальный файл и запись stream_cache",
"  db tables                 — список таблиц SQLite",
"  db sql <SELECT ...>       — read-only SQL запрос (макс. 50 строк)",
"  env                       — статус ключевых переменных окружения",
}, "\n"), true

case "stats":
adminLogMu.RLock()
snap := make([]string, len(adminLogLines))
copy(snap, adminLogLines)
adminLogMu.RUnlock()

var panics, h5xx, s3err, sterr, yterr, prerr, timeouts int
for _, line := range snap {
low := strings.ToLower(line)
if strings.Contains(low, "panic") {
panics++
}
if strings.Contains(line, " -> 5") {
h5xx++
}
if strings.Contains(low, "s3") && (strings.Contains(low, "error") || strings.Contains(low, "ошибка") || strings.Contains(low, "status=")) {
s3err++
}
if strings.Contains(low, "[stream]") && (strings.Contains(low, "error") || strings.Contains(low, "ошибка") || strings.Contains(low, "fail")) {
sterr++
}
if strings.Contains(low, "yt-dlp") && (strings.Contains(low, "error") || strings.Contains(low, "ошибка") || strings.Contains(low, "fail")) {
yterr++
}
if strings.Contains(low, "proxy") && (strings.Contains(low, "error") || strings.Contains(low, "ошибка") || strings.Contains(low, "fail") || strings.Contains(low, "dead")) {
prerr++
}
if strings.Contains(low, "timeout") || strings.Contains(low, "deadline exceeded") {
timeouts++
}
}
return fmt.Sprintf(
"Буфер: %d / %d строк\nPANIC: %d | HTTP 5xx: %d | S3 err: %d | Stream err: %d | yt-dlp err: %d | Proxy err: %d | Timeout: %d",
len(snap), maxAdminLogLines, panics, h5xx, s3err, sterr, yterr, prerr, timeouts,
), true

case "logs":
if len(args) == 0 {
return "Использование: logs tail [N] | logs clear", false
}
sub := strings.ToLower(args[0])
if sub == "clear" {
adminLogMu.Lock()
adminLogLines = nil
adminLogMu.Unlock()
return "OK: буфер логов очищен.", true
}
if sub == "tail" {
n := 40
if len(args) > 1 {
if parsed, err := strconv.Atoi(args[1]); err == nil && parsed > 0 && parsed <= 300 {
n = parsed
}
}
adminLogMu.RLock()
snap := make([]string, len(adminLogLines))
copy(snap, adminLogLines)
adminLogMu.RUnlock()
if len(snap) == 0 {
return "(буфер логов пуст)", true
}
if len(snap) > n {
snap = snap[len(snap)-n:]
}
return strings.Join(snap, "\n"), true
}
return "Неизвестная подкоманда logs: " + sub, false

case "cache":
if len(args) < 2 {
return "Использование: cache info <videoID> | cache drop <videoID>", false
}
sub := strings.ToLower(args[0])
vid := strings.TrimSpace(args[1])
if strings.ContainsAny(vid, "/\\..") {
return "Ошибка: некорректный videoID", false
}
cacheDir := adminAudioCacheDir()
p := filepath.Join(cacheDir, vid+".m4a")
switch sub {
case "info":
var b strings.Builder
if fi, err := os.Stat(p); err == nil {
fmt.Fprintf(&b, "LOCAL: %s (%d bytes, %s)\n", p, fi.Size(), fi.ModTime().UTC().Format(time.RFC3339))
} else {
fmt.Fprintf(&b, "LOCAL: отсутствует (%s)\n", p)
}
if db.DB != nil {
var rowURL string
var exp int64
err := db.DB.QueryRow(`SELECT stream_url, expires_at FROM stream_cache WHERE video_id = ?`, vid).Scan(&rowURL, &exp)
if err == nil {
fmt.Fprintf(&b, "SQLITE stream_cache: %s (expires=%d)\n", rowURL, exp)
} else if err == sql.ErrNoRows {
b.WriteString("SQLITE stream_cache: нет записи\n")
} else {
fmt.Fprintf(&b, "SQLITE ошибка: %v\n", err)
}
}
return strings.TrimSpace(b.String()), true

case "drop":
var removedFile string
if err := os.Remove(p); err == nil {
removedFile = "файл удалён"
} else if os.IsNotExist(err) {
removedFile = "файла не было"
} else {
removedFile = "ошибка файла: " + err.Error()
}
var dbMsg string
if db.DB != nil {
res, err := db.DB.Exec(`DELETE FROM stream_cache WHERE video_id = ?`, vid)
if err != nil {
dbMsg = "ошибка SQLite: " + err.Error()
} else {
n, _ := res.RowsAffected()
dbMsg = fmt.Sprintf("удалено из stream_cache: %d", n)
}
}
return fmt.Sprintf("cache drop %s -> %s; %s", vid, removedFile, dbMsg), true
}
return "Неизвестная подкоманда cache: " + sub, false

case "db":
if db.DB == nil {
return "Ошибка: БД не инициализирована", false
}
if len(args) == 0 {
return "Использование: db tables | db sql SELECT ...", false
}
sub := strings.ToLower(args[0])
if sub == "tables" {
rows, err := db.DB.Query(`SELECT name FROM sqlite_master WHERE type='table' ORDER BY name`)
if err != nil {
return "Ошибка: " + err.Error(), false
}
defer rows.Close()
var names []string
for rows.Next() {
var name string
if err := rows.Scan(&name); err == nil {
names = append(names, name)
}
}
return strings.Join(names, ", "), true
}
if sub == "sql" {
idx := strings.Index(strings.ToLower(raw), "sql")
if idx < 0 {
return "Использование: db sql SELECT ...", false
}
query := strings.TrimSpace(raw[idx+3:])
if err := validateAdminSQL(query); err != nil {
return "Отклонено: " + err.Error(), false
}
rows, err := db.DB.Query(query)
if err != nil {
return "SQL ошибка: " + err.Error(), false
}
defer rows.Close()
cols, err := rows.Columns()
if err != nil {
return "Ошибка колонок: " + err.Error(), false
}
var b strings.Builder
b.WriteString(strings.Join(cols, " | "))
b.WriteString("\n" + strings.Repeat("-", 40) + "\n")
count := 0
for rows.Next() && count < 50 {
vals := make([]any, len(cols))
ptrs := make([]any, len(cols))
for i := range vals {
ptrs[i] = &vals[i]
}
if err := rows.Scan(ptrs...); err != nil {
return "Ошибка чтения строки: " + err.Error(), false
}
line := make([]string, len(cols))
for i, v := range vals {
if v == nil {
line[i] = "NULL"
} else if bs, ok := v.([]byte); ok {
line[i] = string(bs)
} else {
line[i] = fmt.Sprint(v)
}
}
b.WriteString(strings.Join(line, " | ") + "\n")
count++
}
if count == 0 {
b.WriteString("(0 строк)")
} else if count == 50 {
b.WriteString("... (показаны первые 50 строк)")
}
return strings.TrimSpace(b.String()), true
}
return "Неизвестная подкоманда db: " + sub, false

case "env":
keys := []string{
"ADMIN_ACCESS_KEY",
"JWT_SECRET",
"STREAM_PROXY_URL",
"GEMINI_API_KEY",
"B2_ENDPOINT",
"B2_BUCKET",
"TELEGRAM_BOT_TOKEN",
}
var b strings.Builder
for _, k := range keys {
v := strings.TrimSpace(os.Getenv(k))
if v == "" {
fmt.Fprintf(&b, "%s: NOT SET\n", k)
} else {
fmt.Fprintf(&b, "%s: SET (len=%d)\n", k, len(v))
}
}
return strings.TrimSpace(b.String()), true

default:
return fmt.Sprintf("Неизвестная команда %q. Введи help для списка.", cmd), false
}
}
func validateAdminSQL(query string) error {
q := strings.TrimSpace(query)
if q == "" {
return fmt.Errorf("пустой SQL-запрос")
}
if strings.Contains(q, ";") {
return fmt.Errorf("несколько SQL-стейтментов за раз запрещены")
}
if strings.Contains(q, "--") || strings.Contains(q, "/*") || strings.Contains(q, "*/") {
return fmt.Errorf("SQL-комментарии запрещены")
}
fields := strings.Fields(q)
if len(fields) == 0 {
return fmt.Errorf("пустой SQL-запрос")
}
switch strings.ToUpper(fields[0]) {
case "SELECT", "PRAGMA", "EXPLAIN":
return nil
default:
return fmt.Errorf("разрешены только SELECT / PRAGMA / EXPLAIN")
}
}

func adminAudioCacheDir() string {
if v := strings.TrimSpace(os.Getenv("AUDIO_CACHE_DIR")); v != "" {
return v
}
dbPath := strings.TrimSpace(os.Getenv("DB_PATH"))
if dbPath != "" {
dir := filepath.Dir(dbPath)
if dir != "" && dir != "." {
return filepath.Join(dir, "audio_cache")
}
}
return "/app/data/audio_cache"
}