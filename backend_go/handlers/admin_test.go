package handlers

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"musicmatch-backend/db"
)

func TestAdminSecurityMetricsUsersBanDeleteAndDB(t *testing.T) {
	cleanup := setupTelegramTestDB(t)
	defer cleanup()

	_, _ = db.DB.Exec(
		"INSERT INTO users (id, email, username, hashed_password) VALUES (?, ?, ?, ?)",
		"owner-1", "owner@musicmatch.app", "owner", "secret_hash_1",
	)
	_, _ = db.DB.Exec(
		"INSERT INTO users (id, email, username, hashed_password) VALUES (?, ?, ?, ?)",
		"user-2", "victim@musicmatch.app", "victim", "secret_hash_2",
	)

	origEmails := os.Getenv("ADMIN_EMAILS")
	origIDs := os.Getenv("ADMIN_USER_IDS")
	origKey := os.Getenv("ADMIN_ACCESS_KEY")
	_ = os.Setenv("ADMIN_EMAILS", "owner@musicmatch.app")
	_ = os.Setenv("ADMIN_USER_IDS", "")
	_ = os.Setenv("ADMIN_ACCESS_KEY", "super_secret_owner_key_999")
	defer func() {
		_ = os.Setenv("ADMIN_EMAILS", origEmails)
		_ = os.Setenv("ADMIN_USER_IDS", origIDs)
		_ = os.Setenv("ADMIN_ACCESS_KEY", origKey)
	}()

	ownerJWT, _ := createToken("owner-1", "owner@musicmatch.app")
	victimJWT, _ := createToken("user-2", "victim@musicmatch.app")

	// 1. Посторонний пользователь без ключа должен получать 403 Forbidden
	reqForbidden := httptest.NewRequest(http.MethodGet, "/admin/metrics", nil)
	reqForbidden.Header.Set("Authorization", "Bearer "+victimJWT)
	recForbidden := httptest.NewRecorder()
	AdminMetricsHandler(recForbidden, reqForbidden)
	if recForbidden.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for non-admin user, got %d", recForbidden.Code)
	}

	// 2. Посторонний пользователь с неверным ключом должен получать 403
	reqBadKey := httptest.NewRequest(http.MethodPost, "/admin/verify", bytes.NewBufferString(`{"admin_key":"wrong"}`))
	reqBadKey.Header.Set("Authorization", "Bearer "+victimJWT)
	recBadKey := httptest.NewRecorder()
	AdminVerifyHandler(recBadKey, reqBadKey)
	if recBadKey.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for wrong admin key, got %d", recBadKey.Code)
	}

	// 3. Владелец получает метрики сервера (200)
	reqMetrics := httptest.NewRequest(http.MethodGet, "/admin/metrics", nil)
	reqMetrics.Header.Set("Authorization", "Bearer "+ownerJWT)
	recMetrics := httptest.NewRecorder()
	AdminMetricsHandler(recMetrics, reqMetrics)
	if recMetrics.Code != http.StatusOK || !strings.Contains(recMetrics.Body.String(), `"goroutines"`) {
		t.Fatalf("expected 200 with metrics for owner, got %d: %s", recMetrics.Code, recMetrics.Body.String())
	}

	// 4. Просмотр всех таблиц БД и строк таблицы users (без утечки hashed_password)
	reqTables := httptest.NewRequest(http.MethodGet, "/admin/db/tables", nil)
	reqTables.Header.Set("Authorization", "Bearer "+ownerJWT)
	recTables := httptest.NewRecorder()
	AdminDBTablesHandler(recTables, reqTables)
	if recTables.Code != http.StatusOK || !strings.Contains(recTables.Body.String(), `"users"`) {
		t.Fatalf("expected users table in /admin/db/tables, got %d: %s", recTables.Code, recTables.Body.String())
	}

	reqRows := httptest.NewRequest(http.MethodGet, "/admin/db/rows?table=users", nil)
	reqRows.Header.Set("Authorization", "Bearer "+ownerJWT)
	recRows := httptest.NewRecorder()
	AdminDBRowsHandler(recRows, reqRows)
	if recRows.Code != http.StatusOK || strings.Contains(recRows.Body.String(), "secret_hash_1") {
		t.Fatalf("hashed_password leaked or bad status %d: %s", recRows.Code, recRows.Body.String())
	}

	// 5. Бан пользователя user-2 -> его JWT мгновенно перестаёт работать
	reqBan := httptest.NewRequest(http.MethodPost, "/admin/users/ban", bytes.NewBufferString(`{"user_id":"user-2","banned":true,"reason":"Spam"}`))
	reqBan.Header.Set("Authorization", "Bearer "+ownerJWT)
	recBan := httptest.NewRecorder()
	AdminUserBanHandler(recBan, reqBan)
	if recBan.Code != http.StatusOK {
		t.Fatalf("expected 200 on ban, got %d: %s", recBan.Code, recBan.Body.String())
	}
	if banned, reason := db.IsUserBanned("user-2"); !banned || reason != "Spam" {
		t.Fatalf("expected user-2 banned with reason Spam, got (%v, %q)", banned, reason)
	}
	reqBannedAPI := httptest.NewRequest(http.MethodGet, "/admin/me", nil)
	reqBannedAPI.Header.Set("Authorization", "Bearer "+victimJWT)
	if got := extractBearerUserID(reqBannedAPI); got != "" {
		t.Fatalf("expected banned user's JWT to be rejected, got %q", got)
	}

	// 6. Удаление аккаунта user-2
	reqDel := httptest.NewRequest(http.MethodPost, "/admin/users/delete", bytes.NewBufferString(`{"user_id":"user-2"}`))
	reqDel.Header.Set("Authorization", "Bearer "+ownerJWT)
	recDel := httptest.NewRecorder()
	AdminUserDeleteHandler(recDel, reqDel)
	if recDel.Code != http.StatusOK {
		t.Fatalf("expected 200 on delete, got %d: %s", recDel.Code, recDel.Body.String())
	}
	var cnt int
	_ = db.DB.QueryRow("SELECT COUNT(*) FROM users WHERE id = 'user-2'").Scan(&cnt)
	if cnt != 0 {
		t.Fatalf("expected user-2 deleted, count=%d", cnt)
	}

	// 7. Проверка входа по X-Admin-Key без ADMIN_EMAILS
	_ = os.Setenv("ADMIN_EMAILS", "")
	var meResp map[string]interface{}
	reqMeKey := httptest.NewRequest(http.MethodGet, "/admin/me", nil)
	reqMeKey.Header.Set("Authorization", "Bearer "+ownerJWT)
	reqMeKey.Header.Set("X-Admin-Key", "super_secret_owner_key_999")
	recMeKey := httptest.NewRecorder()
	AdminMeHandler(recMeKey, reqMeKey)
	_ = json.Unmarshal(recMeKey.Body.Bytes(), &meResp)
	if meResp["is_admin"] != true {
		t.Fatalf("expected is_admin=true with valid X-Admin-Key, got %+v", meResp)
	}
}

func TestAdminOpsLogsConfigBroadcastCacheAndBackup(t *testing.T) {
	cleanup := setupTelegramTestDB(t)
	defer cleanup()

	_, _ = db.DB.Exec(
		"INSERT INTO users (id, email, username, hashed_password) VALUES (?, ?, ?, ?)",
		"owner-1", "owner@musicmatch.app", "owner", "secret_hash_1",
	)
	_, _ = db.DB.Exec(
		"INSERT INTO users (id, email, username, hashed_password) VALUES (?, ?, ?, ?)",
		"user-2", "victim@musicmatch.app", "victim", "secret_hash_2",
	)

	origEmails := os.Getenv("ADMIN_EMAILS")
	origKey := os.Getenv("ADMIN_ACCESS_KEY")
	_ = os.Setenv("ADMIN_EMAILS", "owner@musicmatch.app")
	_ = os.Setenv("ADMIN_ACCESS_KEY", "owner_ops_key_123")
	defer func() {
		_ = os.Setenv("ADMIN_EMAILS", origEmails)
		_ = os.Setenv("ADMIN_ACCESS_KEY", origKey)
	}()

	ownerJWT, _ := createToken("owner-1", "owner@musicmatch.app")

	// 1. Логи сервера
	wBuf := InitAdminLogBuffer()
	_, _ = wBuf.Write([]byte("2026/11/21 [TEST-LOG] Server started OK\n"))
	reqLogs := httptest.NewRequest(http.MethodGet, "/admin/logs?limit=50&q=TEST-LOG", nil)
	reqLogs.Header.Set("Authorization", "Bearer "+ownerJWT)
	recLogs := httptest.NewRecorder()
	AdminLogsHandler(recLogs, reqLogs)
	if recLogs.Code != http.StatusOK || !strings.Contains(recLogs.Body.String(), "TEST-LOG") {
		t.Fatalf("expected 200 with TEST-LOG, got %d: %s", recLogs.Code, recLogs.Body.String())
	}

	// 2. Runtime config (POST + GET)
	reqCfgPost := httptest.NewRequest(http.MethodPost, "/admin/config", bytes.NewBufferString(`{"GEMINI_API_KEY":"gem_test_123456","STREAM_PROXY_URL":""}`))
	reqCfgPost.Header.Set("Authorization", "Bearer "+ownerJWT)
	recCfgPost := httptest.NewRecorder()
	AdminConfigHandler(recCfgPost, reqCfgPost)
	if recCfgPost.Code != http.StatusOK {
		t.Fatalf("expected 200 on config POST, got %d: %s", recCfgPost.Code, recCfgPost.Body.String())
	}
	if got := db.GetAdminSetting("GEMINI_API_KEY"); got != "gem_test_123456" {
		t.Fatalf("expected GEMINI_API_KEY saved in db, got %q", got)
	}
	reqCfgGet := httptest.NewRequest(http.MethodGet, "/admin/config", nil)
	reqCfgGet.Header.Set("Authorization", "Bearer "+ownerJWT)
	recCfgGet := httptest.NewRecorder()
	AdminConfigHandler(recCfgGet, reqCfgGet)
	if recCfgGet.Code != http.StatusOK || !strings.Contains(recCfgGet.Body.String(), `"gemini_configured":true`) {
		t.Fatalf("expected 200 on config GET, got %d: %s", recCfgGet.Code, recCfgGet.Body.String())
	}

	// 3. Системная рассылка (in-app)
	reqCast := httptest.NewRequest(http.MethodPost, "/admin/broadcast", bytes.NewBufferString(`{"text":"Техработы в 03:00","in_app":true,"telegram":false}`))
	reqCast.Header.Set("Authorization", "Bearer "+ownerJWT)
	recCast := httptest.NewRecorder()
	AdminBroadcastHandler(recCast, reqCast)
	if recCast.Code != http.StatusOK || !strings.Contains(recCast.Body.String(), `"in_app":2`) {
		t.Fatalf("expected in_app:2, got %d: %s", recCast.Code, recCast.Body.String())
	}

	// 4. Смена пароля и кик из чата
	reqPass := httptest.NewRequest(http.MethodPost, "/admin/users/password", bytes.NewBufferString(`{"user_id":"user-2","new_password":"newpass123"}`))
	reqPass.Header.Set("Authorization", "Bearer "+ownerJWT)
	recPass := httptest.NewRecorder()
	AdminUserPasswordHandler(recPass, reqPass)
	if recPass.Code != http.StatusOK {
		t.Fatalf("expected 200 on password change, got %d: %s", recPass.Code, recPass.Body.String())
	}
	var newHash string
	_ = db.DB.QueryRow("SELECT hashed_password FROM users WHERE id = 'user-2'").Scan(&newHash)
	if newHash == "secret_hash_2" || newHash == "" {
		t.Fatalf("expected password hash updated, got %q", newHash)
	}

	victimOldJWT, _ := createToken("user-2", "victim@musicmatch.app")
	reqKick := httptest.NewRequest(http.MethodPost, "/admin/users/kick", bytes.NewBufferString(`{"user_id":"user-2"}`))
	reqKick.Header.Set("Authorization", "Bearer "+ownerJWT)
	recKick := httptest.NewRecorder()
	AdminUserKickHandler(recKick, reqKick)
	if recKick.Code != http.StatusOK {
		t.Fatalf("expected 200 on kick, got %d: %s", recKick.Code, recKick.Body.String())
	}
	reqOld := httptest.NewRequest(http.MethodGet, "/admin/me", nil)
	reqOld.Header.Set("Authorization", "Bearer "+victimOldJWT)
	if got := extractBearerUserID(reqOld); got != "" {
		t.Fatalf("expected kicked user's old JWT to be rejected immediately, got %q", got)
	}

	// 5. Удаление строки БД
	reqDelRow := httptest.NewRequest(http.MethodPost, "/admin/db/delete-row", bytes.NewBufferString(`{"table":"admin_settings","col":"setting_key","val":"GEMINI_API_KEY"}`))
	reqDelRow.Header.Set("Authorization", "Bearer "+ownerJWT)
	recDelRow := httptest.NewRecorder()
	AdminDBDeleteRowHandler(recDelRow, reqDelRow)
	if recDelRow.Code != http.StatusOK {
		t.Fatalf("expected 200 on delete-row, got %d: %s", recDelRow.Code, recDelRow.Body.String())
	}
	if got := db.GetAdminSetting("GEMINI_API_KEY"); got != "" {
		t.Fatalf("expected GEMINI_API_KEY deleted, got %q", got)
	}

	// 6. Бэкап БД
	reqBak := httptest.NewRequest(http.MethodGet, "/admin/db/backup", nil)
	reqBak.Header.Set("Authorization", "Bearer "+ownerJWT)
	recBak := httptest.NewRecorder()
	AdminDBBackupHandler(recBak, reqBak)
	if recBak.Code != http.StatusOK || !bytes.HasPrefix(recBak.Body.Bytes(), []byte("SQLite format 3")) {
		t.Fatalf("expected SQLite backup file, got %d (len=%d)", recBak.Code, recBak.Body.Len())
	}

	// 6b. Восстановление БД (без X-Admin-Key -> 403, с X-Admin-Key -> 200)
	t.Setenv("ADMIN_ACCESS_KEY", "test-restore-key")
	t.Setenv("DB_PATH", filepath.Join(t.TempDir(), "restored.db"))
	reqResFail := httptest.NewRequest(http.MethodPost, "/admin/db/restore", bytes.NewReader(recBak.Body.Bytes()))
	reqResFail.Header.Set("Authorization", "Bearer "+ownerJWT)
	recResFail := httptest.NewRecorder()
	AdminDBRestoreHandler(recResFail, reqResFail)
	if recResFail.Code != http.StatusForbidden {
		t.Fatalf("expected 403 without X-Admin-Key, got %d", recResFail.Code)
	}
	reqResOK := httptest.NewRequest(http.MethodPost, "/admin/db/restore", bytes.NewReader(recBak.Body.Bytes()))
	reqResOK.Header.Set("Authorization", "Bearer "+ownerJWT)
	reqResOK.Header.Set("X-Admin-Key", "test-restore-key")
	recResOK := httptest.NewRecorder()
	AdminDBRestoreHandler(recResOK, reqResOK)
	if recResOK.Code != http.StatusOK || !strings.Contains(recResOK.Body.String(), `"ok":true`) {
		t.Fatalf("expected 200 ok=true on restore, got %d: %s", recResOK.Code, recResOK.Body.String())
	}

	// 7. Список файлов кеша
	reqFiles := httptest.NewRequest(http.MethodGet, "/admin/cache/files", nil)
	reqFiles.Header.Set("Authorization", "Bearer "+ownerJWT)
	recFiles := httptest.NewRecorder()
	AdminCacheFilesHandler(recFiles, reqFiles)
	if recFiles.Code != http.StatusOK || !strings.Contains(recFiles.Body.String(), `"files"`) {
		t.Fatalf("expected 200 with files list, got %d: %s", recFiles.Code, recFiles.Body.String())
	}

	// 8. Несколько прокси через перенос строки и ротация
	multiProxy := "http://u:p@1.1.1.1:8080\nhttp://u:p@2.2.2.2:8080,socks5://u:p@3.3.3.3:1080"
	_ = db.SetAdminSetting("STREAM_PROXY_URL", multiProxy)
	pList := getStreamProxyList()
	if len(pList) != 3 {
		t.Fatalf("expected 3 parsed proxies, got %d: %+v", len(pList), pList)
	}
	p1 := getStreamProxyURL()
	p2 := getStreamProxyURL()
	p3 := getStreamProxyURL()
	if p1 == p2 || p2 == p3 {
		t.Fatalf("expected round-robin proxy rotation, got %q, %q, %q", p1, p2, p3)
	}

	// 9. Откладывание (cooldown) прокси при ограничении YouTube и удаление мёртвого прокси
	applyStreamProxyTransport(multiProxy)
	defer applyStreamProxyTransport("")
	reportProxyYouTubeLimited("http://u:p@1.1.1.1:8080", "not a bot")
	avail := getAvailableYouTubeProxies()
	if len(avail) != 2 {
		t.Fatalf("expected 2 available proxies after cooldown, got %d: %+v", len(avail), avail)
	}
	act, cd, dead := getProxyHealthCounts()
	if act != 2 || cd != 1 || dead != 0 {
		t.Fatalf("expected (2,1,0) health counts, got (%d,%d,%d)", act, cd, dead)
	}

	reportProxyConnectionFailure("http://u:p@2.2.2.2:8080", "407 Proxy Authentication Required", nil)
	remaining := getStreamProxyList()
	if len(remaining) != 2 {
		t.Fatalf("expected dead proxy evicted leaving 2 proxies, got %d: %+v", len(remaining), remaining)
	}
	if strings.Contains(db.GetAdminSetting("STREAM_PROXY_URL"), "2.2.2.2") {
		t.Fatalf("expected dead proxy 2.2.2.2 removed from admin_settings")
	}
}
