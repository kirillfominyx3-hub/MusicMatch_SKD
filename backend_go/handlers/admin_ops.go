package handlers

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"fmt"
	"html"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/models"

	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
)

// ============================================================
// 1. Кольцевой буфер живых логов сервера
// ============================================================

const maxAdminLogLines = 2000

var (
	adminLogMu       sync.RWMutex
	adminLogLines    = make([]string, 0, maxAdminLogLines)
	sensitiveKeyRe   = regexp.MustCompile(`([?&]key=)[^&\s"]+`)
	sensitiveProxyRe = regexp.MustCompile(`(https?|socks5h?)://([^:\s]+):([^@\s]+)@`)
)

type ringLogWriter struct {
	out io.Writer
}

func (w *ringLogWriter) Write(p []byte) (int, error) {
	n, err := w.out.Write(p)
	text := sensitiveKeyRe.ReplaceAllString(string(p), "${1}***")
	text = sensitiveProxyRe.ReplaceAllString(text, "${1}://${2}:***@")
	lines := strings.Split(strings.TrimRight(text, "\r\n"), "\n")

	adminLogMu.Lock()
	for _, line := range lines {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		if len(adminLogLines) >= maxAdminLogLines {
			copy(adminLogLines, adminLogLines[1:])
			adminLogLines[len(adminLogLines)-1] = line
		} else {
			adminLogLines = append(adminLogLines, line)
		}
	}
	adminLogMu.Unlock()
	return n, err
}

func InitAdminLogBuffer() io.Writer {
	return &ringLogWriter{out: os.Stderr}
}

// GET /admin/logs?limit=200&q=...
func AdminLogsHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if _, ok := requireAdmin(w, r); !ok {
		return
	}

	if r.Method == http.MethodDelete {
		adminLogMu.Lock()
		adminLogLines = nil
		adminLogMu.Unlock()
		_ = json.NewEncoder(w).Encode(map[string]any{"status": "cleared"})
		return
	}

	limit := 300
	if l, err := strconv.Atoi(r.URL.Query().Get("limit")); err == nil && l > 0 && l <= maxAdminLogLines {
		limit = l
	}
	q := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("q")))

	adminLogMu.RLock()
	snapshot := make([]string, len(adminLogLines))
	copy(snapshot, adminLogLines)
	adminLogMu.RUnlock()

	stats := map[string]int{
"total_lines": len(snapshot),
"panic":       0,
"http_5xx":    0,
"s3_err":      0,
"stream_err":  0,
"ytdlp_err":   0,
"proxy_err":   0,
"timeout":     0,
}
for _, line := range snapshot {
low := strings.ToLower(line)
if strings.Contains(low, "panic") {
stats["panic"]++
}
if strings.Contains(line, " -> 5") {
stats["http_5xx"]++
}
if strings.Contains(low, "s3") && (strings.Contains(low, "error") || strings.Contains(low, "ошибка") || strings.Contains(low, "status=")) {
stats["s3_err"]++
}
if strings.Contains(low, "[stream]") && (strings.Contains(low, "error") || strings.Contains(low, "ошибка") || strings.Contains(low, "fail")) {
stats["stream_err"]++
}
if strings.Contains(low, "yt-dlp") && (strings.Contains(low, "error") || strings.Contains(low, "ошибка") || strings.Contains(low, "fail")) {
stats["ytdlp_err"]++
}
if strings.Contains(low, "proxy") && (strings.Contains(low, "error") || strings.Contains(low, "ошибка") || strings.Contains(low, "fail") || strings.Contains(low, "dead")) {
stats["proxy_err"]++
}
if strings.Contains(low, "timeout") || strings.Contains(low, "deadline exceeded") {
stats["timeout"]++
}
}
_ = stats // adminLogStats
	var filtered []string
	for _, line := range snapshot {
		if q != "" && !strings.Contains(strings.ToLower(line), q) {
			continue
		}
		filtered = append(filtered, line)
	}
	if len(filtered) > limit {
		filtered = filtered[len(filtered)-limit:]
	}
	if filtered == nil {
		filtered = []string{}
	}

	json.NewEncoder(w).Encode(map[string]interface{}{
		"lines": filtered, "stats": stats,
		"total": len(filtered),
	})
}

// ============================================================
// 2. Runtime-настройки (Прокси и AI-ключи без рестарта)
// ============================================================

func maskSecretPreview(v string) string {
	v = strings.TrimSpace(v)
	if v == "" {
		return ""
	}
	if len(v) <= 8 {
		return "****"
	}
	return v[:4] + "..." + v[len(v)-4:]
}

// GET /admin/config, POST /admin/config
func AdminConfigHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	callerID, ok := requireAdmin(w, r)
	if !ok {
		return
	}

	switch r.Method {
	case http.MethodGet:
		proxyList := getStreamProxyList()
		proxyVal := ""
		if len(proxyList) > 0 {
			proxyVal = proxyList[0]
		}
		gemVal := db.GetAdminSetting("GEMINI_API_KEY")
		if gemVal == "" {
			gemVal = strings.TrimSpace(os.Getenv("GEMINI_API_KEY"))
		}
		groqVal := db.GetAdminSetting("GROQ_API_KEY")
		if groqVal == "" {
			groqVal = strings.TrimSpace(os.Getenv("GROQ_API_KEY"))
		}
		orVal := db.GetAdminSetting("OPENROUTER_API_KEY")
		if orVal == "" {
			orVal = strings.TrimSpace(os.Getenv("OPENROUTER_API_KEY"))
		}
		cookiesVal := db.GetAdminSetting("YOUTUBE_COOKIES")
		if cookiesVal == "" {
			cookiesVal = strings.TrimSpace(os.Getenv("YOUTUBE_COOKIES"))
		}
		cookiesLines := 0
		if cookiesVal != "" {
			for _, ln := range strings.Split(cookiesVal, "\n") {
				ln = strings.TrimSpace(ln)
				if ln != "" && !strings.HasPrefix(ln, "#") {
					cookiesLines++
				}
			}
		}

		activeCnt, cooldownCnt, deadCnt := getProxyHealthCounts()
		json.NewEncoder(w).Encode(map[string]interface{}{
			"stream_proxy_configured":    len(proxyList) > 0,
			"stream_proxy_count":         len(proxyList),
			"stream_proxy_active":        activeCnt,
			"stream_proxy_cooldown":      cooldownCnt,
			"stream_proxy_dead":          deadCnt,
			"stream_proxy_race_max":      proxyRaceMax,
			"stream_proxy_hedge_ms":      int(proxyHedgeDelay / time.Millisecond),
			"stream_proxy_preview":       maskSecretPreview(proxyVal),
			"youtube_cookies_configured": cookiesVal != "",
			"youtube_cookies_lines":      cookiesLines,
			"gemini_configured":          gemVal != "",
			"gemini_preview":             maskSecretPreview(gemVal),
			"groq_configured":            groqVal != "",
			"groq_preview":               maskSecretPreview(groqVal),
			"openrouter_configured":      orVal != "",
			"openrouter_preview":         maskSecretPreview(orVal),
		})

	case http.MethodPost:
		var req struct {
			StreamProxyURL   *string `json:"stream_proxy_url"`
			YouTubeCookies   *string `json:"youtube_cookies"`
			GeminiAPIKey     *string `json:"gemini_api_key"`
			GroqAPIKey       *string `json:"groq_api_key"`
			OpenRouterAPIKey *string `json:"openrouter_api_key"`
		}
		if err := decodeJSONLimited(w, r, &req, 256*1024); err != nil {
			sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
			return
		}
		if req.StreamProxyURL != nil {
			val := strings.TrimSpace(*req.StreamProxyURL)
			if err := db.SetAdminSetting("STREAM_PROXY_URL", val); err != nil {
				sendJSONError(w, "Ошибка сохранения прокси", http.StatusInternalServerError)
				return
			}
			applyStreamProxyTransport(val)
			log.Printf("[Admin] %s обновил STREAM_PROXY_URL (configured=%v)", callerID, val != "")
		}
		if req.YouTubeCookies != nil {
			val := strings.TrimSpace(*req.YouTubeCookies)
			if err := db.SetAdminSetting("YOUTUBE_COOKIES", val); err != nil {
				sendJSONError(w, "Ошибка сохранения YouTube cookies", http.StatusInternalServerError)
				return
			}
			syncYouTubeCookiesFile(val)
			log.Printf("[Admin] %s обновил YOUTUBE_COOKIES (configured=%v)", callerID, val != "")
		}
		if req.GeminiAPIKey != nil {
			_ = db.SetAdminSetting("GEMINI_API_KEY", strings.TrimSpace(*req.GeminiAPIKey))
			log.Printf("[Admin] %s обновил GEMINI_API_KEY", callerID)
		}
		if req.GroqAPIKey != nil {
			_ = db.SetAdminSetting("GROQ_API_KEY", strings.TrimSpace(*req.GroqAPIKey))
			log.Printf("[Admin] %s обновил GROQ_API_KEY", callerID)
		}
		if req.OpenRouterAPIKey != nil {
			_ = db.SetAdminSetting("OPENROUTER_API_KEY", strings.TrimSpace(*req.OpenRouterAPIKey))
			log.Printf("[Admin] %s обновил OPENROUTER_API_KEY", callerID)
		}

		json.NewEncoder(w).Encode(map[string]interface{}{
			"ok":      true,
			"message": "Настройки применены без перезапуска сервера",
		})

	default:
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
	}
}

// ============================================================
// 3. Управление лентами и отдельными файлами аудио-кэша
// ============================================================

// POST /admin/feeds/refresh — принудительно обновить все ленты (300+ треков)
func AdminFeedsRefreshHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	callerID, ok := requireAdmin(w, r)
	if !ok {
		return
	}
	log.Printf("[Admin] %s запустил принудительное обновление всех лент", callerID)
	go refreshAllFeedsNow()
	json.NewEncoder(w).Encode(map[string]interface{}{
		"ok":      true,
		"message": "Фоновое обновление всех лент (300+ треков) запущено",
	})
}

// POST /admin/proxy/harvest — внеочередной запуск харверстера прокси
// (обновить пул рабочих прокси сейчас, не дожидаясь тикера).
func AdminProxyHarvestHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	callerID, ok := requireAdmin(w, r)
	if !ok {
		return
	}
	log.Printf("[Admin] %s запустил внеочередной сбор и проверку прокси", callerID)
	TriggerProxyHarvest()
	active, cooldown, dead := getProxyHealthCounts()
	json.NewEncoder(w).Encode(map[string]interface{}{
		"ok":       true,
		"message":  "Фоновая проверка пула прокси запущена (все источники, ~10-30 секунд)",
		"active":   active,
		"cooldown": cooldown,
		"dead":     dead,
	})
}

func AdminCacheFilesHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if _, ok := requireAdmin(w, r); !ok {
		return
	}

	cacheDir := getAudioCacheDir()
	entries, err := os.ReadDir(cacheDir)
	if err != nil {
		json.NewEncoder(w).Encode(map[string]interface{}{"files": []interface{}{}})
		return
	}

	type fileRow struct {
		Name    string  `json:"name"`
		VideoID string  `json:"video_id"`
		Title   string  `json:"title"`
		Artist  string  `json:"artist"`
		SizeMB  float64 `json:"size_mb"`
		ModTime string  `json:"mod_time"`
		modUnix int64
	}

	var list []fileRow
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".m4a") {
			continue
		}
		info, err := e.Info()
		if err != nil {
			continue
		}
		vid := strings.TrimSuffix(e.Name(), ".m4a")
		title, artist := "", ""
		if row, ok := db.GetCatalogTrackByID(vid); ok {
			title = row.Title
			artist = row.Artist
		}
		list = append(list, fileRow{
			Name:    e.Name(),
			VideoID: vid,
			Title:   title,
			Artist:  artist,
			SizeMB:  float64(info.Size()) / (1024 * 1024),
			ModTime: info.ModTime().UTC().Format(time.RFC3339),
			modUnix: info.ModTime().Unix(),
		})
	}
	sort.Slice(list, func(i, j int) bool {
		return list[i].modUnix > list[j].modUnix
	})
	if len(list) > 200 {
		list = list[:200]
	}

	json.NewEncoder(w).Encode(map[string]interface{}{
		"files": list,
		"total": len(list),
	})
}

// POST /admin/cache/delete-file — удалить конкретный .m4a файл из кэша
func AdminCacheDeleteFileHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	if _, ok := requireAdmin(w, r); !ok {
		return
	}
	var req struct {
		Filename string `json:"filename"`
	}
	if err := decodeJSONLimited(w, r, &req, 4096); err != nil {
		sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
		return
	}
	safeName := filepath.Base(strings.TrimSpace(req.Filename))
	if safeName == "" || safeName == "." || !strings.HasSuffix(safeName, ".m4a") {
		sendJSONError(w, "Некорректное имя файла", http.StatusBadRequest)
		return
	}
	targetPath := filepath.Join(getAudioCacheDir(), safeName)
	if err := os.Remove(targetPath); err != nil {
		sendJSONError(w, "Не удалось удалить файл", http.StatusNotFound)
		return
	}
	vid := strings.TrimSuffix(safeName, ".m4a")
	streamCacheMu.Lock()
	delete(streamCache, vid)
	streamCacheMu.Unlock()
	db.DeleteCachedStreamURL(vid)
	db.MarkTrackLocalCached(vid, false)

	json.NewEncoder(w).Encode(map[string]interface{}{"ok": true})
}

// ============================================================
// 4. Массовая системная рассылка (Чат приложения + Telegram)
// ============================================================

// POST /admin/broadcast
func AdminBroadcastHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	callerID, ok := requireAdmin(w, r)
	if !ok {
		return
	}
	var req struct {
		Text     string `json:"text"`
		InApp    bool   `json:"in_app"`
		Telegram bool   `json:"telegram"`
	}
	if err := decodeJSONLimited(w, r, &req, 16*1024); err != nil {
		sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
		return
	}
	text := sanitizeServerPayload(req.Text)
	if text == "" {
		sendJSONError(w, "Текст рассылки не может быть пустым", http.StatusBadRequest)
		return
	}
	if !req.InApp && !req.Telegram {
		sendJSONError(w, "Выберите хотя бы один канал рассылки", http.StatusBadRequest)
		return
	}

	inAppSent := 0
	if req.InApp && db.DB != nil {
		rows, err := db.DB.Query("SELECT id FROM users WHERE COALESCE(is_banned, 0) = 0")
		if err == nil {
			var uids []string
			for rows.Next() {
				var uid string
				if rows.Scan(&uid) == nil && uid != "" {
					uids = append(uids, uid)
				}
			}
			rows.Close()

			ts := time.Now().UTC().Format(time.RFC3339)
			for _, uid := range uids {
				ChatHub.SendToUser(models.WSMessage{
					Type:      "message",
					ID:        "bc_" + uuid.New().String(),
					From:      "bot",
					To:        uid,
					Payload:   "📢 Объявление от владельца MusicMatch:\n" + text,
					Timestamp: ts,
				})
				inAppSent++
			}
		}
	}

	tgSent := 0
	if req.Telegram && db.DB != nil {
		botToken, _ := getTelegramConfig()
		if botToken != "" {
			rows, err := db.DB.Query("SELECT DISTINCT chat_id FROM telegram_links WHERE chat_id != 0")
			if err == nil {
				var chatIDs []int64
				for rows.Next() {
					var cid int64
					if rows.Scan(&cid) == nil && cid != 0 {
						chatIDs = append(chatIDs, cid)
					}
				}
				rows.Close()

				htmlMsg := fmt.Sprintf("🛡 <b>MusicMatch • Объявление</b>\n\n%s", html.EscapeString(text))
				for _, cid := range chatIDs {
					sendTelegramHTMLMessage(botToken, cid, htmlMsg, nil)
					tgSent++
				}
			}
		}
	}

	log.Printf("[Admin] %s отправил рассылку (in_app=%d, telegram=%d)", callerID, inAppSent, tgSent)
	json.NewEncoder(w).Encode(map[string]interface{}{
		"ok":       true,
		"in_app":   inAppSent,
		"telegram": tgSent,
	})
}

// ============================================================
// 5. Кик из чата, смена пароля, удаление строки БД, бэкап БД
// ============================================================

// POST /admin/users/kick
func AdminUserKickHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	callerID, ok := requireAdmin(w, r)
	if !ok {
		return
	}
	var req struct {
		UserID string `json:"user_id"`
	}
	if err := decodeJSONLimited(w, r, &req, 4096); err != nil {
		sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
		return
	}
	uid := strings.TrimSpace(req.UserID)
	if uid == "" || uid == callerID {
		sendJSONError(w, "Некорректный user_id", http.StatusBadRequest)
		return
	}
	_ = db.InvalidateUserSessions(uid)
	ChatHub.ForceLogoutUser(uid, "Ваша сессия завершена администратором. Войдите снова.")
	log.Printf("[Admin] %s отключил (kick) сессии user=%s", callerID, uid)
	json.NewEncoder(w).Encode(map[string]interface{}{"ok": true})
}

// POST /admin/users/password
func AdminUserPasswordHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	callerID, ok := requireAdmin(w, r)
	if !ok {
		return
	}
	var req struct {
		UserID      string `json:"user_id"`
		NewPassword string `json:"new_password"`
	}
	if err := decodeJSONLimited(w, r, &req, 4096); err != nil {
		sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
		return
	}
	uid := strings.TrimSpace(req.UserID)
	if uid == "" || len(req.NewPassword) < 6 {
		sendJSONError(w, "Укажите user_id и пароль от 6 символов", http.StatusBadRequest)
		return
	}
	hashed, err := bcrypt.GenerateFromPassword([]byte(req.NewPassword), bcrypt.DefaultCost)
	if err != nil {
		sendJSONError(w, "Ошибка хэширования", http.StatusInternalServerError)
		return
	}
	res, err := db.DB.Exec("UPDATE users SET hashed_password = ? WHERE id = ?", string(hashed), uid)
	if err != nil {
		sendJSONError(w, "Ошибка обновления пароля", http.StatusInternalServerError)
		return
	}
	if aff, _ := res.RowsAffected(); aff == 0 {
		sendJSONError(w, "Пользователь не найден", http.StatusNotFound)
		return
	}
	_ = db.InvalidateUserSessions(uid)
	ChatHub.ForceLogoutUser(uid, "Пароль вашего аккаунта изменён администратором. Войдите с новым паролем.")
	log.Printf("[Admin] %s сменил пароль для user=%s", callerID, uid)
	json.NewEncoder(w).Encode(map[string]interface{}{"ok": true})
}

// POST /admin/db/delete-row — удаление конкретной строки из любой таблицы по pk_col + pk_val
func AdminDBDeleteRowHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	callerID, ok := requireAdmin(w, r)
	if !ok {
		return
	}
	var req struct {
		Table string `json:"table"`
		Col   string `json:"col"`
		Val   string `json:"val"`
	}
	if err := decodeJSONLimited(w, r, &req, 8192); err != nil {
		sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
		return
	}

	tables, err := listAllSQLiteTables()
	if err != nil {
		sendJSONError(w, "Ошибка БД", http.StatusInternalServerError)
		return
	}
	allowed := false
	for _, t := range tables {
		if t == req.Table {
			allowed = true
			break
		}
	}
	if !allowed {
		sendJSONError(w, "Таблица не найдена", http.StatusNotFound)
		return
	}
	if !regexp.MustCompile(`^[a-zA-Z_][a-zA-Z0-9_]*$`).MatchString(req.Col) || strings.TrimSpace(req.Val) == "" {
		sendJSONError(w, "Некорректный ключ удаления", http.StatusBadRequest)
		return
	}
	if req.Table == "users" && req.Val == callerID {
		sendJSONError(w, "Нельзя удалить собственный аккаунт владельца", http.StatusBadRequest)
		return
	}

	quotedTbl := `"` + strings.ReplaceAll(req.Table, `"`, `""`) + `"`
	quotedCol := `"` + strings.ReplaceAll(req.Col, `"`, `""`) + `"`
	res, err := db.DB.Exec(fmt.Sprintf("DELETE FROM %s WHERE %s = ?", quotedTbl, quotedCol), req.Val)
	if err != nil {
		sendJSONError(w, "Ошибка удаления строки: "+err.Error(), http.StatusBadRequest)
		return
	}
	aff, _ := res.RowsAffected()
	log.Printf("[Admin] %s удалил %d строк из %s (%s=%s)", callerID, aff, req.Table, req.Col, req.Val)
	json.NewEncoder(w).Encode(map[string]interface{}{
		"ok":      true,
		"deleted": aff,
	})
}

// GET /admin/db/backup — скачать консистентный снимок базы SQLite
func AdminDBBackupHandler(w http.ResponseWriter, r *http.Request) {
	if _, ok := requireAdmin(w, r); !ok {
		return
	}
	if db.DB == nil {
		sendJSONError(w, "БД недоступна", http.StatusInternalServerError)
		return
	}

	tmpFile, err := os.CreateTemp("", "mm_backup_*.db")
	if err != nil {
		sendJSONError(w, "Ошибка создания бэкапа", http.StatusInternalServerError)
		return
	}
	tmpPath := tmpFile.Name()
	tmpFile.Close()
	_ = os.Remove(tmpPath)
	defer os.Remove(tmpPath)

	escaped := strings.ReplaceAll(tmpPath, `'`, `''`)
	if _, err := db.DB.Exec(fmt.Sprintf("VACUUM INTO '%s'", escaped)); err != nil {
		sendJSONError(w, "Ошибка VACUUM INTO: "+err.Error(), http.StatusInternalServerError)
		return
	}

	fname := fmt.Sprintf("musicmatch_backup_%s.db", time.Now().UTC().Format("20060102_150405"))
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, fname))
	http.ServeFile(w, r, tmpPath)
}

// POST /admin/db/restore — безопасное восстановление снимка базы SQLite
func AdminDBRestoreHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}

	var userCount int
	if db.DB != nil {
		_ = db.DB.QueryRow("SELECT COUNT(*) FROM users").Scan(&userCount)
	}
	// На свежем пустом инстансе (0 пользователей) допускается инициализация по строгому X-Admin-Key,
	// на рабочей базе с пользователями обязателен ещё и админский JWT.
	if userCount == 0 {
		if !isValidAdminAccessKey(r.Header.Get("X-Admin-Key")) {
			sendJSONError(w, "Требуется корректный X-Admin-Key", http.StatusUnauthorized)
			return
		}
	} else {
		if _, ok := requireAdmin(w, r); !ok {
			return
		}
		if !isValidAdminAccessKey(r.Header.Get("X-Admin-Key")) {
			sendJSONError(w, "Требуется X-Admin-Key", http.StatusForbidden)
			return
		}
	}

	const maxRestoreBytes = 100 << 20
	rawBytes, err := io.ReadAll(io.LimitReader(r.Body, maxRestoreBytes+1))
	if err != nil {
		sendJSONError(w, "Ошибка чтения файла: "+err.Error(), http.StatusBadRequest)
		return
	}
	if len(rawBytes) > maxRestoreBytes {
		sendJSONError(w, "Файл слишком большой (максимум 100 МБ)", http.StatusRequestEntityTooLarge)
		return
	}
	if len(rawBytes) < 100 || !bytes.HasPrefix(rawBytes, []byte("SQLite format 3\x00")) {
		sendJSONError(w, "Неверный формат файла: ожидается SQLite база", http.StatusBadRequest)
		return
	}

	dbPath := strings.TrimSpace(os.Getenv("DB_PATH"))
	if dbPath == "" {
		dbPath = "musicmatch.db"
	}
	if dir := filepath.Dir(dbPath); dir != "" && dir != "." {
		_ = os.MkdirAll(dir, 0755)
	}

	// Сначала пишем во временный файл и проверяем, что SQLite-база открывается корректно,
	// чтобы при повреждённом файле не уничтожить текущую рабочую БД.
	tmpPath := dbPath + ".restore.tmp"
	if err := os.WriteFile(tmpPath, rawBytes, 0600); err != nil {
		sendJSONError(w, "Ошибка записи временной БД: "+err.Error(), http.StatusInternalServerError)
		return
	}
	testDB, err := sql.Open("sqlite", tmpPath)
	if err != nil {
		_ = os.Remove(tmpPath)
		sendJSONError(w, "Ошибка проверки восстановленной БД: "+err.Error(), http.StatusBadRequest)
		return
	}
	var restoredUsers int
	if err := testDB.QueryRow("SELECT COUNT(*) FROM users").Scan(&restoredUsers); err != nil {
		_ = testDB.Close()
		_ = os.Remove(tmpPath)
		sendJSONError(w, "Повреждённая БД или отсутствует таблица users: "+err.Error(), http.StatusBadRequest)
		return
	}
	_ = testDB.Close()

	if db.DB != nil {
		_ = db.DB.Close()
		db.DB = nil
	}
	_ = os.Remove(dbPath + "-wal")
	_ = os.Remove(dbPath + "-shm")

	if err := os.Rename(tmpPath, dbPath); err != nil {
		_ = os.Remove(tmpPath)
		_ = db.InitDB(dbPath)
		sendJSONError(w, "Ошибка замены файла БД: "+err.Error(), http.StatusInternalServerError)
		return
	}
	if err := db.InitDB(dbPath); err != nil {
		sendJSONError(w, "Ошибка открытия восстановленной БД: "+err.Error(), http.StatusInternalServerError)
		return
	}
	InitStreamCache()

	_ = db.DB.QueryRow("SELECT COUNT(*) FROM users").Scan(&restoredUsers)
	log.Printf("[Admin] База данных восстановлена (%d байт, пользователей: %d)", len(rawBytes), restoredUsers)

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]interface{}{
		"ok":    true,
		"bytes": len(rawBytes),
		"users": restoredUsers,
	})
}
