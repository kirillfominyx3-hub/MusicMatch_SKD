package handlers

import (
"bytes"
"encoding/json"
"fmt"
"log"
"net/http"
"os"
"path/filepath"
"runtime"
"strings"
"sync"
"time"

"musicmatch-backend/db"
)

type MetricPoint struct {
TS         string  `json:"ts"`
AllocMB    float64 `json:"alloc_mb"`
Goroutines int     `json:"goroutines"`
Panics     int     `json:"panics"`
HTTP5xx    int     `json:"http_5xx"`
S3Err      int     `json:"s3_err"`
YtDLPErr   int     `json:"ytdlp_err"`
Timeouts   int     `json:"timeouts"`
}

var (
suiteMu        sync.RWMutex
suiteHistory   []MetricPoint
suiteStarted   bool
lastAlertTime  = map[string]time.Time{}
lastPanicCount int
last5xxCount   int
)

const maxMetricPoints = 120

func persistedLogPath() string {
dbPath := strings.TrimSpace(os.Getenv("DB_PATH"))
if dbPath == "" {
dbPath = "musicmatch.db"
}
dir := filepath.Dir(dbPath)
if dir == "" || dir == "." {
return "last_logs.txt"
}
return filepath.Join(dir, "last_logs.txt")
}

func collectLogCounters() (snap []string, panics, h5xx, s3err, yterr, timeouts int) {
adminLogMu.RLock()
snap = make([]string, len(adminLogLines))
copy(snap, adminLogLines)
adminLogMu.RUnlock()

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
if strings.Contains(low, "yt-dlp") && (strings.Contains(low, "error") || strings.Contains(low, "ошибка") || strings.Contains(low, "fail")) {
yterr++
}
if strings.Contains(low, "timeout") || strings.Contains(low, "deadline exceeded") {
timeouts++
}
}
return
}

func sendOwnerTelegramAlert(key, text string) {
token := strings.TrimSpace(os.Getenv("TELEGRAM_BOT_TOKEN"))
chatID := strings.TrimSpace(os.Getenv("ADMIN_TELEGRAM_CHAT_ID"))
if token == "" || chatID == "" {
return
}
suiteMu.Lock()
if t, ok := lastAlertTime[key]; ok && time.Since(t) < 15*time.Minute {
suiteMu.Unlock()
return
}
lastAlertTime[key] = time.Now()
suiteMu.Unlock()

body, _ := json.Marshal(map[string]any{
"chat_id": chatID,
"text":    "🚨 MusicMatch Alert\n" + text,
})
client := &http.Client{Timeout: 8 * time.Second}
url := "https://api.telegram.org/bot" + token + "/sendMessage"
resp, err := client.Post(url, "application/json", bytes.NewReader(body))
if err != nil {
log.Printf("[Alert] ERROR send telegram alert: %v", err)
return
}
_ = resp.Body.Close()
}

func flushPersistedLogs(snap []string) {
if len(snap) == 0 {
return
}
if len(snap) > 200 {
snap = snap[len(snap)-200:]
}
p := persistedLogPath()
_ = os.WriteFile(p, []byte(strings.Join(snap, "\n")+"\n"), 0644)
}

func InitAdminSuite() {
suiteMu.Lock()
if suiteStarted {
suiteMu.Unlock()
return
}
suiteStarted = true
suiteMu.Unlock()

go func() {
ticker := time.NewTicker(60 * time.Second)
defer ticker.Stop()
for {
snap, panics, h5xx, s3err, yterr, timeouts := collectLogCounters()
var ms runtime.MemStats
runtime.ReadMemStats(&ms)
pt := MetricPoint{
TS:         time.Now().UTC().Format("15:04"),
AllocMB:    float64(ms.Alloc) / (1024 * 1024),
Goroutines: runtime.NumGoroutine(),
Panics:     panics,
HTTP5xx:    h5xx,
S3Err:      s3err,
YtDLPErr:   yterr,
Timeouts:   timeouts,
}
suiteMu.Lock()
suiteHistory = append(suiteHistory, pt)
if len(suiteHistory) > maxMetricPoints {
suiteHistory = suiteHistory[len(suiteHistory)-maxMetricPoints:]
}
newPanics := panics - lastPanicCount
new5xx := h5xx - last5xxCount
lastPanicCount = panics
last5xxCount = h5xx
suiteMu.Unlock()

flushPersistedLogs(snap)

if newPanics > 0 {
sendOwnerTelegramAlert("panic", fmt.Sprintf("Обнаружен PANIC (+%d). Проверь вкладку Логи -> [PANIC].", newPanics))
}
if new5xx >= 5 {
sendOwnerTelegramAlert("5xx", fmt.Sprintf("Всплеск HTTP 5xx: +%d за последнюю минуту.", new5xx))
}

<-ticker.C
}
}()
}

// GET /admin/metrics/history
func AdminMetricsHistoryHandler(w http.ResponseWriter, r *http.Request) {
w.Header().Set("Content-Type", "application/json")
if _, ok := requireAdmin(w, r); !ok {
return
}
suiteMu.RLock()
out := make([]MetricPoint, len(suiteHistory))
copy(out, suiteHistory)
suiteMu.RUnlock()
_ = json.NewEncoder(w).Encode(map[string]any{
"points":         out,
"alerts_enabled": strings.TrimSpace(os.Getenv("ADMIN_TELEGRAM_CHAT_ID")) != "" && strings.TrimSpace(os.Getenv("TELEGRAM_BOT_TOKEN")) != "",
"persisted_file": persistedLogPath(),
})
}

// GET /admin/logs/persisted
func AdminPersistedLogsHandler(w http.ResponseWriter, r *http.Request) {
w.Header().Set("Content-Type", "application/json")
if _, ok := requireAdmin(w, r); !ok {
return
}
p := persistedLogPath()
b, err := os.ReadFile(p)
if err != nil {
_ = json.NewEncoder(w).Encode(map[string]any{
"path":  p,
"lines": []string{},
"note":  "Файл ещё не создан (создаётся раз в минуту).",
})
return
}
rawLines := strings.Split(strings.TrimSpace(string(b)), "\n")
_ = json.NewEncoder(w).Encode(map[string]any{
"path":  p,
"lines": rawLines,
})
}

// GET /admin/db/integrity
func AdminDBIntegrityHandler(w http.ResponseWriter, r *http.Request) {
w.Header().Set("Content-Type", "application/json")
if _, ok := requireAdmin(w, r); !ok {
return
}
integrity := "unavailable"
if db.DB != nil {
_ = db.DB.QueryRow(`PRAGMA integrity_check`).Scan(&integrity)
}

cacheDir := adminAudioCacheDir()
diskIDs := map[string]bool{}
if entries, err := os.ReadDir(cacheDir); err == nil {
for _, e := range entries {
if e.IsDir() {
continue
}
name := e.Name()
if strings.HasSuffix(strings.ToLower(name), ".m4a") {
diskIDs[strings.TrimSuffix(name, filepath.Ext(name))] = true
}
}
}

dbIDs := map[string]bool{}
if db.DB != nil {
if rows, err := db.DB.Query(`SELECT video_id FROM stream_cache`); err == nil {
defer rows.Close()
for rows.Next() {
var vid string
if err := rows.Scan(&vid); err == nil && vid != "" {
dbIDs[vid] = true
}
}
}
}

var orphanFiles, orphanRows int
for id := range diskIDs {
if !dbIDs[id] {
orphanFiles++
}
}
for id := range dbIDs {
if !diskIDs[id] {
orphanRows++
}
}

_ = json.NewEncoder(w).Encode(map[string]any{
"integrity":         integrity,
"disk_files":        len(diskIDs),
"stream_cache_rows": len(dbIDs),
"orphan_files":      orphanFiles,
"orphan_rows":       orphanRows,
})
}

// GET /admin/track?id=<videoID>
func AdminTrackInspectHandler(w http.ResponseWriter, r *http.Request) {
w.Header().Set("Content-Type", "application/json")
if _, ok := requireAdmin(w, r); !ok {
return
}
vid := strings.TrimSpace(r.URL.Query().Get("id"))
if vid == "" || strings.ContainsAny(vid, "/\\..") {
http.Error(w, `{"error":"invalid video id"}`, http.StatusBadRequest)
return
}

cachePath := filepath.Join(adminAudioCacheDir(), vid+".m4a")
localInfo := map[string]any{"exists": false, "path": cachePath}
if fi, err := os.Stat(cachePath); err == nil {
localInfo = map[string]any{
"exists":  true,
"path":    cachePath,
"size":    fi.Size(),
"mod_utc": fi.ModTime().UTC().Format(time.RFC3339),
}
}

scInfo := map[string]any{"exists": false}
var playlists []string
if db.DB != nil {
var u string
var exp int64
if err := db.DB.QueryRow(`SELECT stream_url, expires_at FROM stream_cache WHERE video_id = ?`, vid).Scan(&u, &exp); err == nil {
scInfo = map[string]any{
"exists":     true,
"stream_url": u,
"expires_at": exp,
}
}
if rows, err := db.DB.Query(`SELECT DISTINCT playlist_id FROM playlist_tracks WHERE track_id = ? LIMIT 20`, vid); err == nil {
defer rows.Close()
for rows.Next() {
var pid string
if err := rows.Scan(&pid); err == nil {
playlists = append(playlists, pid)
}
}
}
}

adminLogMu.RLock()
var matched []string
for _, line := range adminLogLines {
if strings.Contains(line, vid) {
matched = append(matched, line)
}
}
adminLogMu.RUnlock()
if len(matched) > 25 {
matched = matched[len(matched)-25:]
}

_ = json.NewEncoder(w).Encode(map[string]any{
"video_id":     vid,
"local_file":   localInfo,
"stream_cache": scInfo,
"playlists":    playlists,
"recent_logs":  matched,
})
}