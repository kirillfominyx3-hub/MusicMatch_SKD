package handlers

import (
	"crypto/subtle"
	"database/sql"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"

	"musicmatch-backend/db"
)

var adminServerStartTime = time.Now()

func splitCSVEnv(key string) []string {
	raw := strings.TrimSpace(os.Getenv(key))
	if raw == "" {
		return nil
	}
	var out []string
	for _, p := range strings.Split(raw, ",") {
		v := strings.TrimSpace(p)
		if v != "" {
			out = append(out, v)
		}
	}
	return out
}

func isCallerAdminByIdentity(userID string) (bool, string) {
	if userID == "" || db.DB == nil {
		return false, ""
	}
	var email string
	_ = db.DB.QueryRow("SELECT COALESCE(email, '') FROM users WHERE id = ?", userID).Scan(&email)

	for _, allowedID := range splitCSVEnv("ADMIN_USER_IDS") {
		if subtle.ConstantTimeCompare([]byte(userID), []byte(allowedID)) == 1 {
			return true, email
		}
	}
	lowerEmail := strings.ToLower(strings.TrimSpace(email))
	if lowerEmail != "" {
		for _, allowedEmail := range splitCSVEnv("ADMIN_EMAILS") {
			if subtle.ConstantTimeCompare([]byte(lowerEmail), []byte(strings.ToLower(allowedEmail))) == 1 {
				return true, email
			}
		}
	}
	return false, email
}

func isValidAdminAccessKey(provided string) bool {
	expected := strings.TrimSpace(os.Getenv("ADMIN_ACCESS_KEY"))
	provided = strings.TrimSpace(provided)
	if expected == "" || provided == "" {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(provided), []byte(expected)) == 1
}

// requireAdmin проверяет валидный JWT + либо identity в ADMIN_USER_IDS/ADMIN_EMAILS, либо X-Admin-Key == ADMIN_ACCESS_KEY
func requireAdmin(w http.ResponseWriter, r *http.Request) (string, bool) {
	callerID := extractBearerUserID(r)
	if callerID == "" {
		sendJSONError(w, "Требуется авторизация", http.StatusUnauthorized)
		return "", false
	}

	if ok, _ := isCallerAdminByIdentity(callerID); ok {
		return callerID, true
	}

	if isValidAdminAccessKey(r.Header.Get("X-Admin-Key")) {
		return callerID, true
	}

	sendJSONError(w, "Доступ запрещён: требуются права владельца", http.StatusForbidden)
	return "", false
}

// GET /admin/me — проверка, является ли текущий пользователь владельцем
func AdminMeHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	callerID := extractBearerUserID(r)
	if callerID == "" {
		sendJSONError(w, "Требуется авторизация", http.StatusUnauthorized)
		return
	}

	byIdentity, email := isCallerAdminByIdentity(callerID)
	byKey := isValidAdminAccessKey(r.Header.Get("X-Admin-Key"))
	hasKeyConfigured := strings.TrimSpace(os.Getenv("ADMIN_ACCESS_KEY")) != ""

	json.NewEncoder(w).Encode(map[string]interface{}{
		"is_admin":           byIdentity || byKey,
		"by_identity":        byIdentity,
		"has_key_configured": hasKeyConfigured,
		"user_id":            callerID,
		"email":              email,
	})
}

// POST /admin/verify — проверка мастер-ключа владельца из Railway Variables
func AdminVerifyHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	callerID := extractBearerUserID(r)
	if callerID == "" {
		sendJSONError(w, "Требуется авторизация", http.StatusUnauthorized)
		return
	}
	var req struct {
		AdminKey string `json:"admin_key"`
	}
	if err := decodeJSONLimited(w, r, &req, 4096); err != nil {
		sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
		return
	}
	if !isValidAdminAccessKey(req.AdminKey) {
		sendJSONError(w, "Неверный ключ владельца", http.StatusForbidden)
		return
	}
	json.NewEncoder(w).Encode(map[string]interface{}{
		"ok":       true,
		"is_admin": true,
	})
}

func readLinuxProcMetrics() (load1, load5, load15 float64, totalRAMMB, availRAMMB float64) {
	if raw, err := os.ReadFile("/proc/loadavg"); err == nil {
		fields := strings.Fields(string(raw))
		if len(fields) >= 3 {
			load1, _ = strconv.ParseFloat(fields[0], 64)
			load5, _ = strconv.ParseFloat(fields[1], 64)
			load15, _ = strconv.ParseFloat(fields[2], 64)
		}
	}
	if raw, err := os.ReadFile("/proc/meminfo"); err == nil {
		var memTotalKB, memAvailKB float64
		for _, line := range strings.Split(string(raw), "\n") {
			fields := strings.Fields(line)
			if len(fields) < 2 {
				continue
			}
			val, _ := strconv.ParseFloat(fields[1], 64)
			switch fields[0] {
			case "MemTotal:":
				memTotalKB = val
			case "MemAvailable:":
				memAvailKB = val
			}
		}
		totalRAMMB = memTotalKB / 1024.0
		availRAMMB = memAvailKB / 1024.0
	}
	return load1, load5, load15, totalRAMMB, availRAMMB
}

// GET /admin/metrics — нагрузка на сервер, диск, память и статистика всей БД
func AdminMetricsHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if _, ok := requireAdmin(w, r); !ok {
		return
	}

	var ms runtime.MemStats
	runtime.ReadMemStats(&ms)

	load1, load5, load15, sysTotalRAM, sysAvailRAM := readLinuxProcMetrics()
	onlineUsers, wsConns := ChatHub.OnlineStats()

	dataDir := filepath.Dir(strings.TrimSpace(os.Getenv("DB_PATH")))
	if dataDir == "" || dataDir == "." {
		dataDir = "."
	}
	diskTotalMB, diskFreeMB, diskUsedMB := getDiskSpaceMB(dataDir)

	dbPath := strings.TrimSpace(os.Getenv("DB_PATH"))
	if dbPath == "" {
		dbPath = "musicmatch.db"
	}
	var dbSizeBytes int64
	for _, p := range []string{dbPath, dbPath + "-wal", dbPath + "-shm"} {
		if fi, err := os.Stat(p); err == nil {
			dbSizeBytes += fi.Size()
		}
	}

	cacheDir := getAudioCacheDir()
	var audioFiles int
	var audioBytes int64
	if entries, err := os.ReadDir(cacheDir); err == nil {
		for _, e := range entries {
			if !e.IsDir() && strings.HasSuffix(e.Name(), ".m4a") {
				if info, err := e.Info(); err == nil {
					audioFiles++
					audioBytes += info.Size()
				}
			}
		}
	}

	counts := map[string]int{}
	if db.DB != nil {
		for _, tbl := range []string{
			"users", "user_profiles", "messages", "playlists",
			"playlist_tracks", "liked_tracks", "track_catalog",
			"swipes", "matches", "telegram_links", "discord_links",
		} {
			var c int
			if db.DB.QueryRow("SELECT COUNT(*) FROM " + tbl).Scan(&c) == nil {
				counts[tbl] = c
			}
		}
		var bannedCount int
		_ = db.DB.QueryRow("SELECT COUNT(*) FROM users WHERE COALESCE(is_banned, 0) > 0").Scan(&bannedCount)
		counts["banned_users"] = bannedCount
	}

	catalogTotal, catalogCached := db.GetCatalogStats()

	proxyActive, proxyCooldown, proxyDead := getProxyHealthCounts()
	proxyConfigured := len(parseProxyList(getRawStreamProxySetting())) > 0
	harvestedProxyCount := len(getHarvestedYouTubeProxies())

	json.NewEncoder(w).Encode(map[string]interface{}{
		"uptime_seconds": int64(time.Since(adminServerStartTime).Seconds()),
		"go": map[string]interface{}{
			"version":       runtime.Version(),
			"os":            runtime.GOOS,
			"arch":          runtime.GOARCH,
			"num_cpu":       runtime.NumCPU(),
			"goroutines":    runtime.NumGoroutine(),
			"alloc_mb":      float64(ms.Alloc) / (1024 * 1024),
			"heap_inuse_mb": float64(ms.HeapInuse) / (1024 * 1024),
			"sys_mb":        float64(ms.Sys) / (1024 * 1024),
			"num_gc":        ms.NumGC,
		},
		"system": map[string]interface{}{
			"load_1m":      load1,
			"load_5m":      load5,
			"load_15m":     load15,
			"ram_total_mb": sysTotalRAM,
			"ram_avail_mb": sysAvailRAM,
			"ram_used_mb":  sysTotalRAM - sysAvailRAM,
		},
		"storage": map[string]interface{}{
			"data_dir":          dataDir,
			"disk_total_mb":     diskTotalMB,
			"disk_free_mb":      diskFreeMB,
			"disk_used_mb":      diskUsedMB,
			"db_size_mb":        float64(dbSizeBytes) / (1024 * 1024),
			"audio_cache_files": audioFiles,
			"audio_cache_mb":    float64(audioBytes) / (1024 * 1024),
			"audio_limit_mb":    float64(maxAudioCacheBytes) / (1024 * 1024),
		},
		"realtime": map[string]interface{}{
			"online_users":   onlineUsers,
			"ws_connections": wsConns,
			"catalog_total":  catalogTotal,
			"catalog_cached": catalogCached,
		},
		"proxy": map[string]interface{}{
			"configured":          proxyConfigured,
			"active":              proxyActive,
			"cooldown":            proxyCooldown,
			"dead":                proxyDead,
			"harvested_count":     harvestedProxyCount,
			"youtube_bot_blocked": youtubeBotBlockedActive(),
		},
		"counts": counts,
	})
}

// GET /admin/users?q=... — список всех пользователей с активностью и статусом бана
func AdminUsersHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	callerID, ok := requireAdmin(w, r)
	if !ok {
		return
	}
	if db.DB == nil {
		sendJSONError(w, "БД недоступна", http.StatusInternalServerError)
		return
	}

	q := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("q")))
	rows, err := db.DB.Query(`
		SELECT
			u.id, u.email, u.username, COALESCE(u.display_name, ''), COALESCE(u.avatar_url, ''),
			COALESCE(u.created_at, ''), COALESCE(u.is_banned, 0), COALESCE(u.ban_reason, ''), COALESCE(u.banned_at, ''),
			(SELECT COUNT(*) FROM playlists p WHERE p.user_id = u.id) AS pl_cnt,
			(SELECT COUNT(*) FROM liked_tracks l WHERE l.user_id = u.id) AS likes_cnt,
			(SELECT COUNT(*) FROM telegram_links tl WHERE tl.user_id = u.id) AS tg_cnt,
			(SELECT COUNT(*) FROM discord_links dl WHERE dl.user_id = u.id) AS dc_cnt
		FROM users u
		ORDER BY u.created_at DESC
		LIMIT 300
	`)
	if err != nil {
		sendJSONError(w, "Ошибка чтения пользователей", http.StatusInternalServerError)
		return
	}
	defer rows.Close()

	users := make([]map[string]interface{}, 0)
	for rows.Next() {
		var (
			id, email, username, displayName, avatarURL, createdAt string
			isBanned, plCnt, likesCnt, tgCnt, dcCnt                int
			banReason, bannedAt                                    string
		)
		if err := rows.Scan(
			&id, &email, &username, &displayName, &avatarURL, &createdAt,
			&isBanned, &banReason, &bannedAt,
			&plCnt, &likesCnt, &tgCnt, &dcCnt,
		); err != nil {
			continue
		}
		if q != "" {
			hay := strings.ToLower(id + " " + email + " " + username + " " + displayName)
			if !strings.Contains(hay, q) {
				continue
			}
		}
		users = append(users, map[string]interface{}{
			"id":              id,
			"email":           email,
			"username":        username,
			"display_name":    displayName,
			"avatar_url":      avatarURL,
			"created_at":      createdAt,
			"is_banned":       isBanned > 0,
			"ban_reason":      banReason,
			"banned_at":       bannedAt,
			"is_online":       ChatHub.IsOnline(id),
			"is_self":         id == callerID,
			"playlists_count": plCnt,
			"likes_count":     likesCnt,
			"tg_linked":       tgCnt > 0,
			"dc_linked":       dcCnt > 0,
		})
	}

	json.NewEncoder(w).Encode(map[string]interface{}{
		"users": users,
		"total": len(users),
	})
}

// POST /admin/users/ban — заблокировать или разблокировать пользователя
func AdminUserBanHandler(w http.ResponseWriter, r *http.Request) {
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
		Banned bool   `json:"banned"`
		Reason string `json:"reason"`
	}
	if err := decodeJSONLimited(w, r, &req, 8192); err != nil {
		sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
		return
	}
	req.UserID = strings.TrimSpace(req.UserID)
	if req.UserID == "" {
		sendJSONError(w, "user_id обязателен", http.StatusBadRequest)
		return
	}
	if req.UserID == callerID && req.Banned {
		sendJSONError(w, "Нельзя заблокировать самого себя", http.StatusBadRequest)
		return
	}
	if err := db.SetUserBanned(req.UserID, req.Banned, req.Reason); err != nil {
		sendJSONError(w, err.Error(), http.StatusBadRequest)
		return
	}
	if req.Banned {
		_ = db.InvalidateUserSessions(req.UserID)
		reasonMsg := "Ваш аккаунт заблокирован администратором"
		if strings.TrimSpace(req.Reason) != "" {
			reasonMsg += ": " + strings.TrimSpace(req.Reason)
		}
		ChatHub.ForceLogoutUser(req.UserID, reasonMsg)
	}
	log.Printf("[Admin] %s установил бан=%v для user=%s (причина: %q)", callerID, req.Banned, req.UserID, req.Reason)
	json.NewEncoder(w).Encode(map[string]interface{}{
		"ok":      true,
		"user_id": req.UserID,
		"banned":  req.Banned,
	})
}

// POST /admin/users/delete — полное удаление аккаунта и всех его данных
func AdminUserDeleteHandler(w http.ResponseWriter, r *http.Request) {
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
	req.UserID = strings.TrimSpace(req.UserID)
	if req.UserID == "" {
		sendJSONError(w, "user_id обязателен", http.StatusBadRequest)
		return
	}
	if req.UserID == callerID {
		sendJSONError(w, "Нельзя удалить собственный аккаунт владельца", http.StatusBadRequest)
		return
	}
	db.MarkUserDeleted(req.UserID)
	ChatHub.ForceLogoutUser(req.UserID, "Ваш аккаунт был удалён администратором")
	if err := db.DeleteUserCompletely(req.UserID); err != nil {
		sendJSONError(w, err.Error(), http.StatusBadRequest)
		return
	}
	log.Printf("[Admin] %s полностью удалил аккаунт user=%s", callerID, req.UserID)
	json.NewEncoder(w).Encode(map[string]interface{}{
		"ok":      true,
		"user_id": req.UserID,
	})
}

func listAllSQLiteTables() ([]string, error) {
	if db.DB == nil {
		return nil, fmt.Errorf("db unavailable")
	}
	rows, err := db.DB.Query("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name ASC")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var tables []string
	for rows.Next() {
		var name string
		if rows.Scan(&name) == nil && name != "" {
			tables = append(tables, name)
		}
	}
	return tables, nil
}

// GET /admin/db/tables — список всех таблиц SQLite и число записей в каждой
func AdminDBTablesHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if _, ok := requireAdmin(w, r); !ok {
		return
	}
	tables, err := listAllSQLiteTables()
	if err != nil {
		sendJSONError(w, "Ошибка чтения схемы БД", http.StatusInternalServerError)
		return
	}

	type tableInfo struct {
		Name     string `json:"name"`
		RowCount int    `json:"row_count"`
	}
	out := make([]tableInfo, 0, len(tables))
	for _, tbl := range tables {
		var cnt int
		_ = db.DB.QueryRow(`SELECT COUNT(*) FROM "` + strings.ReplaceAll(tbl, `"`, `""`) + `"`).Scan(&cnt)
		out = append(out, tableInfo{Name: tbl, RowCount: cnt})
	}
	json.NewEncoder(w).Encode(map[string]interface{}{
		"tables": out,
	})
}

// GET /admin/db/rows?table=...&q=...&limit=50&offset=0 — просмотр строк любой таблицы БД
func AdminDBRowsHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if _, ok := requireAdmin(w, r); !ok {
		return
	}
	tableName := strings.TrimSpace(r.URL.Query().Get("table"))
	if tableName == "" {
		sendJSONError(w, "Параметр table обязателен", http.StatusBadRequest)
		return
	}

	tables, err := listAllSQLiteTables()
	if err != nil {
		sendJSONError(w, "Ошибка БД", http.StatusInternalServerError)
		return
	}
	allowed := false
	for _, t := range tables {
		if t == tableName {
			allowed = true
			break
		}
	}
	if !allowed {
		sendJSONError(w, "Таблица не найдена", http.StatusNotFound)
		return
	}

	limit := 50
	if l, err := strconv.Atoi(r.URL.Query().Get("limit")); err == nil && l > 0 && l <= 200 {
		limit = l
	}
	offset := 0
	if o, err := strconv.Atoi(r.URL.Query().Get("offset")); err == nil && o >= 0 {
		offset = o
	}
	qFilter := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("q")))

	quotedTbl := `"` + strings.ReplaceAll(tableName, `"`, `""`) + `"`
	var totalRows int
	_ = db.DB.QueryRow("SELECT COUNT(*) FROM " + quotedTbl).Scan(&totalRows)

	fetchLimit := limit
	fetchOffset := offset
	if qFilter != "" {
		fetchLimit = 500
		fetchOffset = 0
	}

	rows, err := db.DB.Query(fmt.Sprintf("SELECT * FROM %s LIMIT ? OFFSET ?", quotedTbl), fetchLimit, fetchOffset)
	if err != nil {
		sendJSONError(w, "Ошибка чтения таблицы", http.StatusInternalServerError)
		return
	}
	defer rows.Close()

	cols, err := rows.Columns()
	if err != nil {
		sendJSONError(w, "Ошибка чтения колонок", http.StatusInternalServerError)
		return
	}

	resultRows := make([]map[string]string, 0)
	for rows.Next() {
		rawVals := make([]sql.RawBytes, len(cols))
		scanArgs := make([]interface{}, len(cols))
		for i := range rawVals {
			scanArgs[i] = &rawVals[i]
		}
		if err := rows.Scan(scanArgs...); err != nil {
			continue
		}
		rowMap := make(map[string]string, len(cols))
		var rowConcat strings.Builder
		for i, col := range cols {
			if col == "hashed_password" {
				rowMap[col] = "***hidden***"
				continue
			}
			val := string(rawVals[i])
			if len([]rune(val)) > 360 {
				runes := []rune(val)
				val = string(runes[:357]) + "..."
			}
			rowMap[col] = val
			rowConcat.WriteString(strings.ToLower(val))
			rowConcat.WriteByte(' ')
		}
		if qFilter != "" && !strings.Contains(rowConcat.String(), qFilter) {
			continue
		}
		resultRows = append(resultRows, rowMap)
		if len(resultRows) >= limit {
			break
		}
	}

	json.NewEncoder(w).Encode(map[string]interface{}{
		"table":      tableName,
		"columns":    cols,
		"rows":       resultRows,
		"total_rows": totalRows,
		"limit":      limit,
		"offset":     offset,
	})
}

// POST /admin/cache/cleanup — очистка временных файлов и проверка LRU-лимита
func AdminCacheCleanupHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	if _, ok := requireAdmin(w, r); !ok {
		return
	}
	purgeAllTempAudioFiles()
	cleanupOldAudioCache()
	total, cached := db.GetCatalogStats()
	json.NewEncoder(w).Encode(map[string]interface{}{
		"ok":             true,
		"catalog_total":  total,
		"catalog_cached": cached,
	})
}
