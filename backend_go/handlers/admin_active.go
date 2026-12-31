package handlers

import (
"encoding/json"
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
if strings.HasPrefix(p, "/telegram") || strings.Contains(strings.ToLower(ua), "telegram") {
src = "telegram"
} else if strings.HasPrefix(p, "/discord") || strings.Contains(strings.ToLower(ua), "discord") {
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
var email, username, displayName string
var isBanned, emailVerified int
var createdAt, listeningSec int64
err := db.DB.QueryRow(`
SELECT COALESCE(email,''), COALESCE(username,''), COALESCE(display_name,''),
       COALESCE(is_banned,0), COALESCE(email_verified,0),
       COALESCE(created_at,0), COALESCE(listening_seconds,0)
FROM users WHERE id = ?`, s.UserID).Scan(
&email, &username, &displayName, &isBanned, &emailVerified, &createdAt, &listeningSec,
)
if err == nil {
row["email"] = email
row["username"] = username
row["display_name"] = displayName
row["is_banned"] = isBanned != 0
row["email_verified"] = emailVerified != 0
row["created_at"] = createdAt
row["listening_seconds"] = listeningSec
}
var tgID, dcID string
_ = db.DB.QueryRow(`SELECT COALESCE(CAST(telegram_id AS TEXT),'') FROM telegram_links WHERE user_id = ? LIMIT 1`, s.UserID).Scan(&tgID)
_ = db.DB.QueryRow(`SELECT COALESCE(CAST(discord_id AS TEXT),'') FROM discord_links WHERE user_id = ? LIMIT 1`, s.UserID).Scan(&dcID)
if tgID != "" {
row["telegram_id"] = tgID
}
if dcID != "" {
row["discord_id"] = dcID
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