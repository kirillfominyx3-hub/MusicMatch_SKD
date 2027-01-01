package handlers

import (
"encoding/json"
"net/http"
"os"
"path/filepath"
"strings"
"time"

"musicmatch-backend/db"
)

func countTableRows(table string) int {
if db.DB == nil {
return 0
}
var n int
_ = db.DB.QueryRow("SELECT COUNT(*) FROM " + table).Scan(&n)
return n
}

func scanLogTag(snap []string, tag string) (events int, errs int, last string) {
lowTag := strings.ToLower(tag)
for _, line := range snap {
low := strings.ToLower(line)
if !strings.Contains(low, lowTag) {
continue
}
events++
last = line
if strings.Contains(low, "error") || strings.Contains(low, "ошибка") || strings.Contains(low, "fail") || strings.Contains(low, "warn") || strings.Contains(low, "panic") {
errs++
}
}
return events, errs, last
}

// GET /admin/sensors
func AdminSensorsHandler(w http.ResponseWriter, r *http.Request) {
w.Header().Set("Content-Type", "application/json")
w.Header().Set("Cache-Control", "no-store")
if r.Method != http.MethodGet {
sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
return
}
if _, ok := requireAdmin(w, r); !ok {
return
}

adminLogMu.RLock()
snap := make([]string, len(adminLogLines))
copy(snap, adminLogLines)
adminLogMu.RUnlock()

tgEvents, tgErrs, tgLast := scanLogTag(snap, "[Telegram]")
dcEvents, dcErrs, dcLast := scanLogTag(snap, "[Discord]")
s3Events, s3Errs, s3Last := scanLogTag(snap, "[S3 Cache]")
_, ytErrs, _ := scanLogTag(snap, "yt-dlp")
_, prErrs, _ := scanLogTag(snap, "proxy")

var panics, h5xx, timeouts int
for _, line := range snap {
low := strings.ToLower(line)
if strings.Contains(low, "panic") {
panics++
}
if strings.Contains(line, " -> 5") {
h5xx++
}
if strings.Contains(low, "timeout") || strings.Contains(low, "deadline exceeded") {
timeouts++
}
}

// Аудио-кэш на диске
cacheDir := adminAudioCacheDir()
var cacheFiles int
var cacheBytes int64
var oldestMod, newestMod time.Time
if entries, err := os.ReadDir(cacheDir); err == nil {
for _, e := range entries {
if e.IsDir() {
continue
}
if fi, err := e.Info(); err == nil {
cacheFiles++
cacheBytes += fi.Size()
mt := fi.ModTime()
if oldestMod.IsZero() || mt.Before(oldestMod) {
oldestMod = mt
}
if newestMod.IsZero() || mt.After(newestMod) {
newestMod = mt
}
}
}
}

// SQLite размер файла
dbPath := strings.TrimSpace(os.Getenv("DB_PATH"))
if dbPath == "" {
dbPath = "musicmatch.db"
}
var dbSizeBytes int64
if fi, err := os.Stat(dbPath); err == nil {
dbSizeBytes = fi.Size()
}

tgTokenSet := strings.TrimSpace(os.Getenv("TELEGRAM_BOT_TOKEN")) != ""
dcTokenSet := strings.TrimSpace(os.Getenv("DISCORD_BOT_TOKEN")) != ""
b2Set := strings.TrimSpace(os.Getenv("B2_ENDPOINT")) != "" && strings.TrimSpace(os.Getenv("B2_BUCKET")) != ""

resp := map[string]any{
"telegram": map[string]any{
"configured":   tgTokenSet,
"links":        countTableRows("telegram_links"),
"audio_cached": countTableRows("telegram_audio_cache"),
"log_events":   tgEvents,
"log_errors":   tgErrs,
"last_log":     tgLast,
},
"discord": map[string]any{
"configured": dcTokenSet,
"links":      countTableRows("discord_links"),
"log_events": dcEvents,
"log_errors": dcErrs,
"last_log":   dcLast,
},
"s3": map[string]any{
"configured": b2Set,
"bucket":     strings.TrimSpace(os.Getenv("B2_BUCKET")),
"log_events": s3Events,
"log_errors": s3Errs,
"last_log":   s3Last,
},
"audio_cache": map[string]any{
"dir":     cacheDir,
"files":   cacheFiles,
"size_mb": float64(cacheBytes) / (1024 * 1024),
"oldest":  func() string { if oldestMod.IsZero() { return "" }; return oldestMod.UTC().Format(time.RFC3339) }(),
"newest":  func() string { if newestMod.IsZero() { return "" }; return newestMod.UTC().Format(time.RFC3339) }(),
},
"sqlite": map[string]any{
"path":               filepath.Base(dbPath),
"size_mb":            float64(dbSizeBytes) / (1024 * 1024),
"users":              countTableRows("users"),
"track_catalog":      countTableRows("track_catalog"),
"playlists":          countTableRows("playlists"),
"stream_cache":       countTableRows("stream_cache"),
"lyrics_submissions": countTableRows("lyrics_submissions"),
},
"errors": map[string]any{
"panic":      panics,
"http_5xx":   h5xx,
"timeout":    timeouts,
"ytdlp_err":  ytErrs,
"proxy_err":  prErrs,
"log_buffer": len(snap),
"log_max":    maxAdminLogLines,
},
}

_ = json.NewEncoder(w).Encode(resp)
}