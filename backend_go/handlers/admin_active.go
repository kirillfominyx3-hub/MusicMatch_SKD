package handlers

import (
"encoding/json"
	"fmt"
"net/http"
"sort"
"strings"
"sync"
"time"

"musicmatch-backend/db"
)

type ActiveSession struct {
Key        string `json:"key"`
UserID     string `json:"user_id"`
Source     string `json:"source"` // "app", "telegram", "discord"
ExternalID string `json:"external_id,omitempty"`
Label      string `json:"label,omitempty"`
Action     string `json:"action"`
IP         string `json:"ip,omitempty"`
UserAgent  string `json:"user_agent,omitempty"`
FirstSeen  int64  `json:"first_seen"`
LastSeen   int64  `json:"last_seen"`
Hits       int    `json:"hits"`
}

var (
activeMu       sync.RWMutex
activeSessions = map[string]*ActiveSession{}
)

// RecordActiveEvent записывает активность пользователя из App/Web, Telegram или Discord бота.
func RecordActiveEvent(source, userID, externalID, label, action, ip, ua string) {
src := strings.ToLower(strings.TrimSpace(source))
if src != "telegram" && src != "discord" {
src = "app"
}
uid := strings.TrimSpace(userID)
ext := strings.TrimSpace(externalID)
if uid == "" && ext == "" {
return
}
key := src + ":" + uid
if uid == "" {
key = src + ":ext:" + ext
}
now := time.Now().Unix()

activeMu.Lock()
defer activeMu.Unlock()

if s, ok := activeSessions[key]; ok {
s.LastSeen = now
s.Hits++
if action != "" {
s.Action = action
}
if label != "" {
s.Label = label
}
if ip != "" {
s.IP = ip
}
if ua != "" {
s.UserAgent = ua
}
return
}

activeSessions[key] = &ActiveSession{
Key:        key,
UserID:     uid,
Source:     src,
ExternalID: ext,
Label:      label,
Action:     action,
IP:         ip,
UserAgent:  ua,
FirstSeen:  now,
LastSeen:   now,
Hits:       1,
}
}

// TrackActiveMiddleware мягко фиксирует запросы от авторизованных клиентов и ботов.
func TrackActiveMiddleware(next http.Handler) http.Handler {
return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
p := r.URL.Path
if !strings.HasPrefix(p, "/admin/") && p != "/health" && p != "/favicon.ico" {
ip := strings.TrimSpace(r.Header.Get("X-Forwarded-For"))
if ip == "" {
ip = r.RemoteAddr
} else if idx := strings.Index(ip, ","); idx > 0 {
ip = strings.TrimSpace(ip[:idx])
}
ua := r.UserAgent()
src := "app"
if strings.Contains(strings.ToLower(ua), "telegram") || (strings.HasPrefix(p, "/telegram") && !strings.HasSuffix(p, "/status")) {
src = "telegram"
} else if strings.Contains(strings.ToLower(ua), "discord") || (strings.HasPrefix(p, "/discord/internal")) {
src = "discord"
}
uid := strings.TrimSpace(extractBearerUserID(r))
if uid == "" {
uid = strings.TrimSpace(r.Header.Get("X-User-Id"))
}
if uid != "" {
RecordActiveEvent(src, uid, "", "", r.Method+" "+p, ip, ua)
}
}
next.ServeHTTP(w, r)
})
}

func pruneActiveSessions(windowSec int64) []ActiveSession {
cutoff := time.Now().Unix() - windowSec
activeMu.Lock()
defer activeMu.Unlock()

var out []ActiveSession
for k, s := range activeSessions {
if s.LastSeen < cutoff {
// Чистим совсем старые (> 24 часов)
if s.LastSeen < time.Now().Unix()-86400 {
delete(activeSessions, k)
}
continue
}
out = append(out, *s)
}
sort.Slice(out, func(i, j int) bool {
return out[i].LastSeen > out[j].LastSeen
})
return out
}

// GET /admin/active?window=900
func AdminActiveUsersHandler(w http.ResponseWriter, r *http.Request) {
w.Header().Set("Content-Type", "application/json")
if _, ok := requireAdmin(w, r); !ok {
return
}

windowSec := int64(900) // последние 15 минут
sessions := pruneActiveSessions(windowSec)
now := time.Now().Unix()

counts := map[string]int{"all": 0, "app": 0, "telegram": 0, "discord": 0}
items := make([]map[string]any, 0, len(sessions))

for _, s := range sessions {
counts["all"]++
counts[s.Source]++

row := map[string]any{
"key":          s.Key,
"user_id":      s.UserID,
"source":       s.Source,
"external_id":  s.ExternalID,
"label":        s.Label,
"action":       s.Action,
"ip":           s.IP,
"user_agent":   s.UserAgent,
"first_seen":   s.FirstSeen,
"last_seen":    s.LastSeen,
"idle_seconds": now - s.LastSeen,
"hits":         s.Hits,
}

if db.DB != nil && s.UserID != "" {
if uMap := queryOneRowMap(`SELECT * FROM users WHERE id = ? LIMIT 1`, s.UserID); uMap != nil {
if v := firstNonEmpty(uMap, "email"); v != "" { row["email"] = v }
if v := firstNonEmpty(uMap, "username"); v != "" { row["username"] = v }
if v := firstNonEmpty(uMap, "display_name"); v != "" { row["display_name"] = v }
if v := firstNonEmpty(uMap, "is_banned"); v != "" { row["is_banned"] = (v == "1" || v == "true") }
if v := firstNonEmpty(uMap, "email_verified"); v != "" { row["email_verified"] = (v == "1" || v == "true") }
if v := firstNonEmpty(uMap, "created_at"); v != "" { row["created_at"] = v }
if v := firstNonEmpty(uMap, "listening_seconds"); v != "" { row["listening_seconds"] = v }
}
if tgMap := queryOneRowMap(`SELECT * FROM telegram_links WHERE user_id = ? LIMIT 1`, s.UserID); tgMap != nil {
if v := firstNonEmpty(tgMap, "telegram_id", "tg_id", "chat_id", "telegram_user_id", "tg_username", "username"); v != "" {
row["telegram_id"] = v
}
}
if dcMap := queryOneRowMap(`SELECT * FROM discord_links WHERE user_id = ? LIMIT 1`, s.UserID); dcMap != nil {
if v := firstNonEmpty(dcMap, "discord_id", "discord_user_id", "ds_id", "discord_username", "username"); v != "" {
row["discord_id"] = v
}
}
}

items = append(items, row)
}

_ = json.NewEncoder(w).Encode(map[string]any{
"window_seconds": windowSec,
"counts":         counts,
"users":          items,
"server_time":    now,
})
}
func queryOneRowMap(query string, args ...any) map[string]string {
rows, err := db.DB.Query(query, args...)
if err != nil {
return nil
}
defer rows.Close()
cols, err := rows.Columns()
if err != nil || !rows.Next() {
return nil
}
vals := make([]any, len(cols))
ptrs := make([]any, len(cols))
for i := range vals {
ptrs[i] = &vals[i]
}
if err := rows.Scan(ptrs...); err != nil {
return nil
}
res := make(map[string]string, len(cols))
for i, c := range cols {
if vals[i] == nil {
continue
}
switch v := vals[i].(type) {
case []byte:
res[c] = string(v)
default:
res[c] = fmt.Sprint(v)
}
}
return res
}

func firstNonEmpty(m map[string]string, keys ...string) string {
for _, k := range keys {
if v := strings.TrimSpace(m[k]); v != "" {
return v
}
}
return ""
}