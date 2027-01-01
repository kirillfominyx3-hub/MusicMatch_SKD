package handlers

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/models"
)

func setupDiscordTestEnv(t *testing.T) func() {
	t.Helper()
	tmpDir := t.TempDir()
	dbPath := filepath.Join(tmpDir, "test_discord.db")
	if err := db.InitDB(dbPath); err != nil {
		t.Fatalf("InitDB failed: %v", err)
	}
	resetDiscordBridgeForTest()

	return func() {
		resetDiscordBridgeForTest()
		if db.DB != nil {
			_ = db.DB.Close()
		}
	}
}

func TestDiscordLinkTokenGenerateConsumeAndExpiry(t *testing.T) {
	cleanup := setupDiscordTestEnv(t)
	defer cleanup()

	// Проверка генератора кода (формат MM-XXXXXX без 0/O/1/I)
	for i := 0; i < 50; i++ {
		code, err := generateDiscordLinkCode()
		if err != nil {
			t.Fatalf("generateDiscordLinkCode failed: %v", err)
		}
		if !strings.HasPrefix(code, "MM-") || len(code) != 9 {
			t.Fatalf("unexpected code format: %q", code)
		}
		suffix := code[3:]
		for _, ch := range suffix {
			if strings.ContainsRune("0O1I", ch) {
				t.Fatalf("forbidden ambiguous char %q in code %q", ch, code)
			}
			if !strings.ContainsRune(discordCodeAlphabet, ch) {
				t.Fatalf("unexpected char %q in code %q", ch, code)
			}
		}
	}

	// Создание и одноразовое потребление с нормализацией регистра/пробелов
	if err := db.CreateDiscordLinkToken("MM-4K9X2P", "user-disc-1", time.Now().Add(10*time.Minute).Unix()); err != nil {
		t.Fatalf("CreateDiscordLinkToken failed: %v", err)
	}
	uid, ok := db.ConsumeDiscordLinkToken("  mm-4k9x2p \n")
	if !ok || uid != "user-disc-1" {
		t.Fatalf("expected (user-disc-1, true), got (%q, %v)", uid, ok)
	}
	// Повторное использование отклоняется
	if uid2, ok2 := db.ConsumeDiscordLinkToken("MM-4K9X2P"); ok2 || uid2 != "" {
		t.Fatalf("expected second consume to fail, got (%q, %v)", uid2, ok2)
	}

	// Протухший код (expires_at <= now) отклоняется
	if err := db.CreateDiscordLinkToken("MM-EXPRD2", "user-disc-1", time.Now().Unix()); err != nil {
		t.Fatalf("CreateDiscordLinkToken (now) failed: %v", err)
	}
	if _, okExp := db.ConsumeDiscordLinkToken("MM-EXPRD2"); okExp {
		t.Fatalf("expected expires_at == now token to be rejected")
	}

	if err := db.CreateDiscordLinkToken("MM-EXPRD3", "user-disc-1", time.Now().Add(-30*time.Second).Unix()); err != nil {
		t.Fatalf("CreateDiscordLinkToken (past) failed: %v", err)
	}
	if _, okExp := db.ConsumeDiscordLinkToken("MM-EXPRD3"); okExp {
		t.Fatalf("expected expired token to be rejected")
	}
}

func TestDiscordLinksSaveGetRelinkAndDelete(t *testing.T) {
	cleanup := setupDiscordTestEnv(t)
	defer cleanup()

	// Сохраняем привязку для user-1
	if err := db.SaveDiscordLink("user-1", "999000111", "alice_dc", "guild-1", "Chill Lounge"); err != nil {
		t.Fatalf("SaveDiscordLink failed: %v", err)
	}

	duid, duser, gid, gname, linkedAt, ok := db.GetDiscordLink("user-1")
	if !ok || duid != "999000111" || duser != "alice_dc" || gid != "guild-1" || gname != "Chill Lounge" || linkedAt == "" {
		t.Fatalf("unexpected GetDiscordLink: %q %q %q %q %q %v", duid, duser, gid, gname, linkedAt, ok)
	}

	uidByDC, duserByDC, okByDC := db.GetDiscordLinkByDiscordID("999000111")
	if !okByDC || uidByDC != "user-1" || duserByDC != "alice_dc" {
		t.Fatalf("unexpected GetDiscordLinkByDiscordID: %q %q %v", uidByDC, duserByDC, okByDC)
	}

	// Перепривязываем тот же discord_user_id к другому user-2 (не должно падать на UNIQUE!)
	if err := db.SaveDiscordLink("user-2", "999000111", "alice_renamed", "guild-2", "Party Room"); err != nil {
		t.Fatalf("re-linking same discord_user_id to user-2 failed: %v", err)
	}
	if _, _, _, _, _, stillLinked := db.GetDiscordLink("user-1"); stillLinked {
		t.Fatalf("expected user-1 to be unlinked after discord_user_id moved to user-2")
	}
	duid2, duser2, gid2, gname2, _, ok2 := db.GetDiscordLink("user-2")
	if !ok2 || duid2 != "999000111" || duser2 != "alice_renamed" || gid2 != "guild-2" || gname2 != "Party Room" {
		t.Fatalf("unexpected GetDiscordLink for user-2: %q %q %q %q %v", duid2, duser2, gid2, gname2, ok2)
	}

	// Обновление существующего user-2 через ON CONFLICT(user_id) DO UPDATE
	if err := db.SaveDiscordLink("user-2", "999000222", "alice_v2", "guild-3", "New Server"); err != nil {
		t.Fatalf("updating existing user link failed: %v", err)
	}
	duid3, _, _, gname3, _, ok3 := db.GetDiscordLink("user-2")
	if !ok3 || duid3 != "999000222" || gname3 != "New Server" {
		t.Fatalf("expected updated link for user-2, got %q %q %v", duid3, gname3, ok3)
	}

	// DeleteDiscordLinkByDiscordID
	if err := db.DeleteDiscordLinkByDiscordID("999000222"); err != nil {
		t.Fatalf("DeleteDiscordLinkByDiscordID failed: %v", err)
	}
	if _, _, exists := db.GetDiscordLinkByDiscordID("999000222"); exists {
		t.Fatalf("expected link to be deleted by discord_user_id")
	}

	// DeleteDiscordLink
	if err := db.SaveDiscordLink("user-3", "999000333", "bob_dc", "", ""); err != nil {
		t.Fatalf("SaveDiscordLink user-3 failed: %v", err)
	}
	if err := db.DeleteDiscordLink("user-3"); err != nil {
		t.Fatalf("DeleteDiscordLink failed: %v", err)
	}
	if _, _, _, _, _, exists := db.GetDiscordLink("user-3"); exists {
		t.Fatalf("expected link to be deleted by user_id")
	}
}

func TestDiscordInternalSecretEnforcement(t *testing.T) {
	cleanup := setupDiscordTestEnv(t)
	defer cleanup()

	endpoints := []struct {
		method  string
		path    string
		handler http.HandlerFunc
	}{
		{http.MethodPost, "/discord/internal/heartbeat", DiscordInternalHeartbeatHandler},
		{http.MethodPost, "/discord/internal/consume-link", DiscordInternalConsumeLinkHandler},
		{http.MethodPost, "/discord/internal/unlink", DiscordInternalUnlinkHandler},
		{http.MethodGet, "/discord/internal/commands", DiscordInternalCommandsHandler},
		{http.MethodPost, "/discord/internal/commands/ack", DiscordInternalCommandsAckHandler},
		{http.MethodGet, "/discord/internal/user-likes?discord_user_id=123", DiscordInternalUserLikesHandler},
		{http.MethodGet, "/discord/internal/user-playlists?discord_user_id=123", DiscordInternalUserPlaylistsHandler},
	}

	// 1. Когда DISCORD_INTERNAL_SECRET пуст — всегда 401
	t.Setenv("DISCORD_INTERNAL_SECRET", "")
	for _, ep := range endpoints {
		req := httptest.NewRequest(ep.method, ep.path, bytes.NewBufferString(`{}`))
		req.Header.Set("X-Discord-Bot-Secret", "any-secret")
		rec := httptest.NewRecorder()
		ep.handler(rec, req)
		if rec.Code != http.StatusUnauthorized {
			t.Fatalf("%s %s with empty env: expected 401, got %d (%s)", ep.method, ep.path, rec.Code, rec.Body.String())
		}
		var body map[string]string
		_ = json.Unmarshal(rec.Body.Bytes(), &body)
		if body["error"] != "unauthorized" {
			t.Fatalf("%s %s: expected error=unauthorized, got %+v", ep.method, ep.path, body)
		}
	}

	// 2. Когда DISCORD_INTERNAL_SECRET задан, но заголовок отсутствует или неверный — 401
	t.Setenv("DISCORD_INTERNAL_SECRET", "test-internal-bridge-secret")
	for _, ep := range endpoints {
		// Без заголовка
		reqMissing := httptest.NewRequest(ep.method, ep.path, bytes.NewBufferString(`{}`))
		recMissing := httptest.NewRecorder()
		ep.handler(recMissing, reqMissing)
		if recMissing.Code != http.StatusUnauthorized {
			t.Fatalf("%s %s missing header: expected 401, got %d", ep.method, ep.path, recMissing.Code)
		}

		// С неверным заголовком
		reqWrong := httptest.NewRequest(ep.method, ep.path, bytes.NewBufferString(`{}`))
		reqWrong.Header.Set("X-Discord-Bot-Secret", "wrong-secret")
		recWrong := httptest.NewRecorder()
		ep.handler(recWrong, reqWrong)
		if recWrong.Code != http.StatusUnauthorized {
			t.Fatalf("%s %s wrong header: expected 401, got %d", ep.method, ep.path, recWrong.Code)
		}
	}
}

func TestDiscordHeartbeatLinkAndStatusFlow(t *testing.T) {
	cleanup := setupDiscordTestEnv(t)
	defer cleanup()

	const testSecret = "test-discord-secret-xyz"
	t.Setenv("DISCORD_INTERNAL_SECRET", testSecret)
	t.Setenv("DISCORD_CLIENT_ID", "123456789012345678")

	_, _ = db.DB.Exec(
		"INSERT INTO users (id, email, username, hashed_password) VALUES (?, ?, ?, ?)",
		"user-dc-1", "dc@test.local", "music_lover", "hash",
	)
	jwtTok := makeTestJWTForUser("user-dc-1")

	// 1. Статус до heartbeat: configured=true, bot_online=false, fallback invite_url из DISCORD_CLIENT_ID
	statusReq := httptest.NewRequest(http.MethodGet, "/discord/status", nil)
	statusReq.Header.Set("Authorization", "Bearer "+jwtTok)
	statusRec := httptest.NewRecorder()
	DiscordStatusHandler(statusRec, statusReq)
	if statusRec.Code != http.StatusOK {
		t.Fatalf("expected 200 on GET /discord/status, got %d: %s", statusRec.Code, statusRec.Body.String())
	}
	var stBefore map[string]interface{}
	if err := json.Unmarshal(statusRec.Body.Bytes(), &stBefore); err != nil {
		t.Fatalf("invalid status JSON: %v", err)
	}
	if stBefore["configured"] != true || stBefore["bot_online"] != false || stBefore["linked"] != false {
		t.Fatalf("unexpected status before heartbeat: %+v", stBefore)
	}
	expectedFallbackInvite := "https://discord.com/oauth2/authorize?client_id=123456789012345678&permissions=36785152&scope=bot%20applications.commands"
	if stBefore["invite_url"] != expectedFallbackInvite {
		t.Fatalf("expected fallback invite_url %q, got %q", expectedFallbackInvite, stBefore["invite_url"])
	}
	voiceBefore, _ := stBefore["voice"].(map[string]interface{})
	if voiceBefore["in_voice"] != false || voiceBefore["now_playing"] != nil {
		t.Fatalf("unexpected voice before heartbeat: %+v", voiceBefore)
	}

	// 2. POST /discord/link -> получаем код MM-XXXXXX
	linkReq := httptest.NewRequest(http.MethodPost, "/discord/link", nil)
	linkReq.Header.Set("Authorization", "Bearer "+jwtTok)
	linkRec := httptest.NewRecorder()
	DiscordLinkHandler(linkRec, linkReq)
	if linkRec.Code != http.StatusOK {
		t.Fatalf("expected 200 on POST /discord/link, got %d: %s", linkRec.Code, linkRec.Body.String())
	}
	var linkResp struct {
		Code             string `json:"code"`
		Command          string `json:"command"`
		ExpiresInSeconds int    `json:"expires_in_seconds"`
		InviteURL        string `json:"invite_url"`
	}
	if err := json.Unmarshal(linkRec.Body.Bytes(), &linkResp); err != nil {
		t.Fatalf("invalid link response JSON: %v", err)
	}
	if !strings.HasPrefix(linkResp.Code, "MM-") || len(linkResp.Code) != 9 ||
		linkResp.Command != "/link "+linkResp.Code || linkResp.ExpiresInSeconds != 600 {
		t.Fatalf("unexpected link response: %+v", linkResp)
	}

	// 3. Бот вызывает POST /discord/internal/consume-link с кодом в нижнем регистре
	consumeBody, _ := json.Marshal(map[string]string{
		"code":             strings.ToLower(linkResp.Code),
		"discord_user_id":  "4455667788",
		"discord_username": "dj_musicmatch",
		"guild_id":         "guild-777",
		"guild_name":       "Music Lounge",
	})
	consumeReq := httptest.NewRequest(http.MethodPost, "/discord/internal/consume-link", bytes.NewReader(consumeBody))
	consumeReq.Header.Set("X-Discord-Bot-Secret", testSecret)
	consumeRec := httptest.NewRecorder()
	DiscordInternalConsumeLinkHandler(consumeRec, consumeReq)
	if consumeRec.Code != http.StatusOK {
		t.Fatalf("expected 200 on consume-link, got %d: %s", consumeRec.Code, consumeRec.Body.String())
	}
	var consumeResp map[string]interface{}
	_ = json.Unmarshal(consumeRec.Body.Bytes(), &consumeResp)
	if consumeResp["ok"] != true || consumeResp["username"] != "music_lover" {
		t.Fatalf("unexpected consume-link response: %+v", consumeResp)
	}

	// Повторный consume тем же кодом -> 400
	consumeReq2 := httptest.NewRequest(http.MethodPost, "/discord/internal/consume-link", bytes.NewReader(consumeBody))
	consumeReq2.Header.Set("X-Discord-Bot-Secret", testSecret)
	consumeRec2 := httptest.NewRecorder()
	DiscordInternalConsumeLinkHandler(consumeRec2, consumeReq2)
	if consumeRec2.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 on reused code, got %d: %s", consumeRec2.Code, consumeRec2.Body.String())
	}

	// 4. Бот отправляет POST /discord/internal/heartbeat с активной голосовой сессией
	hbPayload := map[string]interface{}{
		"bot_id":       "987654321098765432",
		"bot_username": "MusicMatch#0001",
		"invite_url":   "https://discord.com/oauth2/authorize?client_id=987654321098765432&permissions=36785152&scope=bot%20applications.commands",
		"guild_count":  3,
		"voice_sessions": map[string]interface{}{
			"4455667788": map[string]interface{}{
				"in_voice":     true,
				"guild_id":     "guild-777",
				"guild_name":   "Music Lounge",
				"channel_name": "General Voice",
				"now_playing": map[string]interface{}{
					"video_id":         "dQw4w9WgXcQ",
					"title":            "Never Gonna Give You Up",
					"artist":           "Rick Astley",
					"thumbnail_url":    "https://img.youtube.com/vi/dQw4w9WgXcQ/hqdefault.jpg",
					"duration_seconds": 213,
				},
				"paused":           false,
				"volume":           85,
				"loop_mode":        "queue",
				"queue_length":     4,
				"position_seconds": 42,
			},
		},
	}
	hbBytes, _ := json.Marshal(hbPayload)
	hbReq := httptest.NewRequest(http.MethodPost, "/discord/internal/heartbeat", bytes.NewReader(hbBytes))
	hbReq.Header.Set("X-Discord-Bot-Secret", testSecret)
	hbRec := httptest.NewRecorder()
	DiscordInternalHeartbeatHandler(hbRec, hbReq)
	if hbRec.Code != http.StatusOK {
		t.Fatalf("expected 200 on heartbeat, got %d: %s", hbRec.Code, hbRec.Body.String())
	}

	// 5. GET /discord/status после heartbeat и привязки
	statusReq2 := httptest.NewRequest(http.MethodGet, "/discord/status", nil)
	statusReq2.Header.Set("Authorization", "Bearer "+jwtTok)
	statusRec2 := httptest.NewRecorder()
	DiscordStatusHandler(statusRec2, statusReq2)
	if statusRec2.Code != http.StatusOK {
		t.Fatalf("expected 200 on status after heartbeat, got %d", statusRec2.Code)
	}
	var stAfter struct {
		Configured      bool                `json:"configured"`
		BotOnline       bool                `json:"bot_online"`
		BotUsername     string              `json:"bot_username"`
		BotID           string              `json:"bot_id"`
		InviteURL       string              `json:"invite_url"`
		Linked          bool                `json:"linked"`
		DiscordUserID   string              `json:"discord_user_id"`
		DiscordUsername string              `json:"discord_username"`
		GuildID         string              `json:"guild_id"`
		GuildName       string              `json:"guild_name"`
		LinkedAt        string              `json:"linked_at"`
		Voice           DiscordVoiceSession `json:"voice"`
	}
	if err := json.Unmarshal(statusRec2.Body.Bytes(), &stAfter); err != nil {
		t.Fatalf("invalid status JSON after heartbeat: %v", err)
	}
	if !stAfter.BotOnline || !stAfter.Linked || stAfter.BotUsername != "MusicMatch#0001" || stAfter.BotID != "987654321098765432" {
		t.Fatalf("unexpected status after heartbeat: %+v", stAfter)
	}
	if stAfter.DiscordUserID != "4455667788" || stAfter.DiscordUsername != "dj_musicmatch" || stAfter.GuildName != "Music Lounge" {
		t.Fatalf("unexpected link fields in status: %+v", stAfter)
	}
	if !stAfter.Voice.InVoice || stAfter.Voice.ChannelName != "General Voice" || stAfter.Voice.Volume != 85 ||
		stAfter.Voice.LoopMode != "queue" || stAfter.Voice.QueueLength != 4 || stAfter.Voice.PositionSeconds != 42 {
		t.Fatalf("unexpected voice state: %+v", stAfter.Voice)
	}
	if stAfter.Voice.NowPlaying == nil || stAfter.Voice.NowPlaying.VideoID != "dQw4w9WgXcQ" || stAfter.Voice.NowPlaying.DurationSeconds != 213 {
		t.Fatalf("unexpected now_playing: %+v", stAfter.Voice.NowPlaying)
	}

	// 6. Протухший heartbeat (> 45s) -> bot_online=false и voice.in_voice=false
	discordBridge.mu.Lock()
	discordBridge.lastHeartbeat = time.Now().Add(-60 * time.Second)
	discordBridge.mu.Unlock()

	statusReq3 := httptest.NewRequest(http.MethodGet, "/discord/status", nil)
	statusReq3.Header.Set("Authorization", "Bearer "+jwtTok)
	statusRec3 := httptest.NewRecorder()
	DiscordStatusHandler(statusRec3, statusReq3)
	var stStale struct {
		BotOnline bool                `json:"bot_online"`
		Voice     DiscordVoiceSession `json:"voice"`
	}
	_ = json.Unmarshal(statusRec3.Body.Bytes(), &stStale)
	if stStale.BotOnline || stStale.Voice.InVoice {
		t.Fatalf("expected stale heartbeat to report bot_online=false and in_voice=false, got %+v", stStale)
	}

	// 7. DELETE /discord/link -> отвязывает
	delReq := httptest.NewRequest(http.MethodDelete, "/discord/link", nil)
	delReq.Header.Set("Authorization", "Bearer "+jwtTok)
	delRec := httptest.NewRecorder()
	DiscordLinkHandler(delRec, delReq)
	if delRec.Code != http.StatusOK {
		t.Fatalf("expected 200 on DELETE /discord/link, got %d", delRec.Code)
	}
	if _, _, _, _, _, stillLinked := db.GetDiscordLink("user-dc-1"); stillLinked {
		t.Fatalf("expected Discord link to be removed after DELETE /discord/link")
	}
}

func TestDiscordPlayControlPlaylistCommandAckRoundtrip(t *testing.T) {
	cleanup := setupDiscordTestEnv(t)
	defer cleanup()

	const testSecret = "test-discord-cmd-secret"
	t.Setenv("DISCORD_INTERNAL_SECRET", testSecret)

	// Ускоряем таймауты на время теста
	origAckTimeout := discordAckTimeout
	origLongPoll := discordLongPollWait
	discordAckTimeout = 300 * time.Millisecond
	discordLongPollWait = 500 * time.Millisecond
	defer func() {
		discordAckTimeout = origAckTimeout
		discordLongPollWait = origLongPoll
	}()

	jwtTok := makeTestJWTForUser("user-cmd-1")

	// 1. Unlinked user -> 400
	unlinkedReq := httptest.NewRequest(http.MethodPost, "/discord/play", bytes.NewBufferString(`{"video_id":"abc123"}`))
	unlinkedReq.Header.Set("Authorization", "Bearer "+jwtTok)
	unlinkedRec := httptest.NewRecorder()
	DiscordPlayHandler(unlinkedRec, unlinkedReq)
	if unlinkedRec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 when unlinked, got %d: %s", unlinkedRec.Code, unlinkedRec.Body.String())
	}

	// Привязываем пользователя, но бот ещё не онлайн -> 503
	if err := db.SaveDiscordLink("user-cmd-1", "dc-uid-555", "player_one", "g1", "Guild 1"); err != nil {
		t.Fatalf("SaveDiscordLink failed: %v", err)
	}
	offlineReq := httptest.NewRequest(http.MethodPost, "/discord/play", bytes.NewBufferString(`{"video_id":"abc123"}`))
	offlineReq.Header.Set("Authorization", "Bearer "+jwtTok)
	offlineRec := httptest.NewRecorder()
	DiscordPlayHandler(offlineRec, offlineReq)
	if offlineRec.Code != http.StatusServiceUnavailable {
		t.Fatalf("expected 503 when bot offline, got %d: %s", offlineRec.Code, offlineRec.Body.String())
	}

	// Отмечаем бота онлайн через heartbeat
	hbReq := httptest.NewRequest(http.MethodPost, "/discord/internal/heartbeat", bytes.NewBufferString(`{"bot_id":"111","bot_username":"Bot"}`))
	hbReq.Header.Set("X-Discord-Bot-Secret", testSecret)
	hbRec := httptest.NewRecorder()
	DiscordInternalHeartbeatHandler(hbRec, hbReq)
	if hbRec.Code != http.StatusOK {
		t.Fatalf("heartbeat failed: %d", hbRec.Code)
	}

	// Валидация пустого video_id -> 400
	emptyVidReq := httptest.NewRequest(http.MethodPost, "/discord/play", bytes.NewBufferString(`{"video_id":"   "}`))
	emptyVidReq.Header.Set("Authorization", "Bearer "+jwtTok)
	emptyVidRec := httptest.NewRecorder()
	DiscordPlayHandler(emptyVidRec, emptyVidReq)
	if emptyVidRec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for empty video_id, got %d", emptyVidRec.Code)
	}

	// Валидация недопустимого control action -> 400
	badCtrlReq := httptest.NewRequest(http.MethodPost, "/discord/control", bytes.NewBufferString(`{"action":"drop_database"}`))
	badCtrlReq.Header.Set("Authorization", "Bearer "+jwtTok)
	badCtrlRec := httptest.NewRecorder()
	DiscordControlHandler(badCtrlRec, badCtrlReq)
	if badCtrlRec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for invalid control action, got %d", badCtrlRec.Code)
	}

	// Валидация пустого плейлиста -> 400
	emptyPlReq := httptest.NewRequest(http.MethodPost, "/discord/play-playlist", bytes.NewBufferString(`{"name":"Mix","tracks":[]}`))
	emptyPlReq.Header.Set("Authorization", "Bearer "+jwtTok)
	emptyPlRec := httptest.NewRecorder()
	DiscordPlayPlaylistHandler(emptyPlRec, emptyPlReq)
	if emptyPlRec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for empty playlist, got %d", emptyPlRec.Code)
	}

	// 2. Roundtrip: concurrent GET /discord/internal/commands + POST /discord/play + POST /discord/internal/commands/ack (ok: true)
	runRoundtrip := func(
		trigger func() *httptest.ResponseRecorder,
		ackOK bool,
		ackMsg string,
		inspectCmd func(t *testing.T, cmd DiscordCommand),
	) *httptest.ResponseRecorder {
		t.Helper()
		var wg sync.WaitGroup
		wg.Add(1)
		var polledCmds []DiscordCommand
		var pollStatus int

		go func() {
			defer wg.Done()
			pollReq := httptest.NewRequest(http.MethodGet, "/discord/internal/commands", nil)
			pollReq.Header.Set("X-Discord-Bot-Secret", testSecret)
			pollRec := httptest.NewRecorder()
			DiscordInternalCommandsHandler(pollRec, pollReq)
			pollStatus = pollRec.Code

			var resp struct {
				Commands []DiscordCommand `json:"commands"`
			}
			_ = json.Unmarshal(pollRec.Body.Bytes(), &resp)
			polledCmds = resp.Commands

			for _, cmd := range resp.Commands {
				ackBody, _ := json.Marshal(map[string]interface{}{
					"id":      cmd.ID,
					"ok":      ackOK,
					"message": ackMsg,
				})
				ackReq := httptest.NewRequest(http.MethodPost, "/discord/internal/commands/ack", bytes.NewReader(ackBody))
				ackReq.Header.Set("X-Discord-Bot-Secret", testSecret)
				ackRec := httptest.NewRecorder()
				DiscordInternalCommandsAckHandler(ackRec, ackReq)
			}
		}()

		// Небольшая пауза, чтобы long-poll успел встать на ожидание notifyCh
		time.Sleep(25 * time.Millisecond)
		resRec := trigger()
		wg.Wait()

		if pollStatus != http.StatusOK {
			t.Fatalf("expected 200 on commands poll, got %d", pollStatus)
		}
		if len(polledCmds) != 1 {
			t.Fatalf("expected 1 polled command, got %d", len(polledCmds))
		}
		if inspectCmd != nil {
			inspectCmd(t, polledCmds[0])
		}
		return resRec
	}

	// 2a. POST /discord/play -> ACK ok=true -> 200
	playRec := runRoundtrip(func() *httptest.ResponseRecorder {
		body := `{"video_id":"vid_999","title":"Blinding Lights","artist":"The Weeknd","thumbnail_url":"https://img/1.jpg","duration_seconds":200,"source":"youtube","play_now":true}`
		req := httptest.NewRequest(http.MethodPost, "/discord/play", bytes.NewBufferString(body))
		req.Header.Set("Authorization", "Bearer "+jwtTok)
		rec := httptest.NewRecorder()
		DiscordPlayHandler(rec, req)
		return rec
	}, true, "Включил в голосовом канале!", func(t *testing.T, cmd DiscordCommand) {
		if cmd.Type != "play" || cmd.DiscordUserID != "dc-uid-555" || cmd.Track == nil || cmd.Track.VideoID != "vid_999" {
			t.Fatalf("unexpected play command: %+v", cmd)
		}
		if cmd.PlayNow == nil || !*cmd.PlayNow {
			t.Fatalf("expected play_now=true, got %+v", cmd.PlayNow)
		}
	})
	if playRec.Code != http.StatusOK {
		t.Fatalf("expected 200 on play ack ok, got %d: %s", playRec.Code, playRec.Body.String())
	}
	var playResp map[string]interface{}
	_ = json.Unmarshal(playRec.Body.Bytes(), &playResp)
	if playResp["ok"] != true || playResp["message"] != "Включил в голосовом канале!" {
		t.Fatalf("unexpected play response: %+v", playResp)
	}

	// 2b. POST /discord/control -> ACK ok=false -> 400
	ctrlRec := runRoundtrip(func() *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodPost, "/discord/control", bytes.NewBufferString(`{"action":"volume","value":"120"}`))
		req.Header.Set("Authorization", "Bearer "+jwtTok)
		rec := httptest.NewRecorder()
		DiscordControlHandler(rec, req)
		return rec
	}, false, "Вы не находитесь в голосовом канале", func(t *testing.T, cmd DiscordCommand) {
		if cmd.Type != "control" || cmd.Action != "volume" || cmd.Value != "120" {
			t.Fatalf("unexpected control command: %+v", cmd)
		}
	})
	if ctrlRec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 on control ack !ok, got %d: %s", ctrlRec.Code, ctrlRec.Body.String())
	}
	var ctrlErr map[string]string
	_ = json.Unmarshal(ctrlRec.Body.Bytes(), &ctrlErr)
	if ctrlErr["error"] != "Вы не находитесь в голосовом канале" {
		t.Fatalf("unexpected control error response: %+v", ctrlErr)
	}

	// 2c. POST /discord/play-playlist (120 tracks -> capped at 100) -> ACK ok=true -> 200 {"ok":true,"queued":100}
	tracks := make([]DiscordTrackPayload, 120)
	for i := range tracks {
		tracks[i] = DiscordTrackPayload{
			VideoID: fmt.Sprintf("vid_%03d", i),
			Title:   fmt.Sprintf("Song %d", i),
			Artist:  "Artist",
			Source:  "youtube",
		}
	}
	plBody, _ := json.Marshal(map[string]interface{}{
		"name":   "Roadtrip Mix",
		"tracks": tracks,
	})
	plRec := runRoundtrip(func() *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodPost, "/discord/play-playlist", bytes.NewReader(plBody))
		req.Header.Set("Authorization", "Bearer "+jwtTok)
		rec := httptest.NewRecorder()
		DiscordPlayPlaylistHandler(rec, req)
		return rec
	}, true, "Плейлист добавлен в очередь", func(t *testing.T, cmd DiscordCommand) {
		if cmd.Type != "play_playlist" || cmd.PlaylistName != "Roadtrip Mix" || len(cmd.Tracks) != 100 {
			t.Fatalf("unexpected play_playlist command: type=%s name=%s len=%d", cmd.Type, cmd.PlaylistName, len(cmd.Tracks))
		}
	})
	if plRec.Code != http.StatusOK {
		t.Fatalf("expected 200 on play-playlist, got %d: %s", plRec.Code, plRec.Body.String())
	}
	var plResp map[string]interface{}
	_ = json.Unmarshal(plRec.Body.Bytes(), &plResp)
	if plResp["ok"] != true || int(plResp["queued"].(float64)) != 100 {
		t.Fatalf("unexpected play-playlist response: %+v", plResp)
	}

	// 3. Таймаут ожидания ACK -> 504
	timeoutReq := httptest.NewRequest(http.MethodPost, "/discord/control", bytes.NewBufferString(`{"action":"skip"}`))
	timeoutReq.Header.Set("Authorization", "Bearer "+jwtTok)
	timeoutRec := httptest.NewRecorder()
	DiscordControlHandler(timeoutRec, timeoutReq)
	if timeoutRec.Code != http.StatusGatewayTimeout {
		t.Fatalf("expected 504 on ACK timeout, got %d: %s", timeoutRec.Code, timeoutRec.Body.String())
	}

	// Очищаем протухшую команду старше 30s — должна быть выброшена при поллинге
	discordBridge.cmdMu.Lock()
	discordBridge.cmdQueue = []DiscordCommand{
		{ID: "old-cmd", Type: "control", Action: "pause", createdAt: time.Now().Add(-45 * time.Second)},
	}
	discordBridge.cmdMu.Unlock()
	if drained := drainDiscordCommands(); len(drained) != 0 {
		t.Fatalf("expected expired command (>30s) to be pruned, got %+v", drained)
	}
}

func TestDiscordInternalUserLikesAndPlaylists(t *testing.T) {
	cleanup := setupDiscordTestEnv(t)
	defer cleanup()

	const testSecret = "test-discord-library-secret"
	t.Setenv("DISCORD_INTERNAL_SECRET", testSecret)

	// 1. Непривязанный пользователь -> 404
	unlinkedLikesReq := httptest.NewRequest(http.MethodGet, "/discord/internal/user-likes?discord_user_id=unknown_dc", nil)
	unlinkedLikesReq.Header.Set("X-Discord-Bot-Secret", testSecret)
	unlinkedLikesRec := httptest.NewRecorder()
	DiscordInternalUserLikesHandler(unlinkedLikesRec, unlinkedLikesReq)
	if unlinkedLikesRec.Code != http.StatusNotFound {
		t.Fatalf("expected 404 for unlinked user-likes, got %d: %s", unlinkedLikesRec.Code, unlinkedLikesRec.Body.String())
	}

	unlinkedPlReq := httptest.NewRequest(http.MethodGet, "/discord/internal/user-playlists?discord_user_id=unknown_dc", nil)
	unlinkedPlReq.Header.Set("X-Discord-Bot-Secret", testSecret)
	unlinkedPlRec := httptest.NewRecorder()
	DiscordInternalUserPlaylistsHandler(unlinkedPlRec, unlinkedPlReq)
	if unlinkedPlRec.Code != http.StatusNotFound {
		t.Fatalf("expected 404 for unlinked user-playlists, got %d: %s", unlinkedPlRec.Code, unlinkedPlRec.Body.String())
	}

	// 2. Создаём пользователя, привязку, лайки и плейлисты
	_, _ = db.DB.Exec(
		"INSERT INTO users (id, email, username, hashed_password) VALUES (?, ?, ?, ?)",
		"user-lib-1", "lib@test.local", "dj_ruby", "hash",
	)
	if err := db.SaveDiscordLink("user-lib-1", "dc-lib-777", "ruby_dc", "g1", "Main"); err != nil {
		t.Fatalf("SaveDiscordLink failed: %v", err)
	}

	// Добавляем 2 лайкнутых трека
	t1 := models.Track{ID: "yt_1", VideoID: "yt_1", Title: "First Track", Artist: "Artist A", DurationSeconds: 180, Source: "youtube"}
	t2 := models.Track{ID: "sc_2", VideoID: "sc_2", Title: "Second Track", Artist: "Artist B", DurationSeconds: 210, Source: "soundcloud"}
	raw1, _ := json.Marshal(t1)
	raw2, _ := json.Marshal(t2)
	_, _ = db.DB.Exec(
		"INSERT INTO liked_tracks (user_id, track_id, track_json, created_at) VALUES (?, ?, ?, ?)",
		"user-lib-1", "yt_1", string(raw1), "2026-01-01 10:00:00",
	)
	_, _ = db.DB.Exec(
		"INSERT INTO liked_tracks (user_id, track_id, track_json, created_at) VALUES (?, ?, ?, ?)",
		"user-lib-1", "sc_2", string(raw2), "2026-01-02 10:00:00",
	)

	// Добавляем плейлист с 2 треками в порядке position
	_, _ = db.DB.Exec(
		"INSERT INTO playlists (id, user_id, name, created_at, updated_at) VALUES (?, ?, ?, ?, ?)",
		"pl-1", "user-lib-1", "Night Drive", "2026-01-01 10:00:00", "2026-01-02 10:00:00",
	)
	_, _ = db.DB.Exec(
		"INSERT INTO playlist_tracks (playlist_id, track_id, track_json, position, added_at) VALUES (?, ?, ?, ?, ?)",
		"pl-1", "sc_2", string(raw2), 1, "2026-01-01 10:00:00",
	)
	_, _ = db.DB.Exec(
		"INSERT INTO playlist_tracks (playlist_id, track_id, track_json, position, added_at) VALUES (?, ?, ?, ?, ?)",
		"pl-1", "yt_1", string(raw1), 0, "2026-01-01 10:00:00",
	)

	// Проверяем GET /discord/internal/user-likes
	likesReq := httptest.NewRequest(http.MethodGet, "/discord/internal/user-likes?discord_user_id=dc-lib-777", nil)
	likesReq.Header.Set("X-Discord-Bot-Secret", testSecret)
	likesRec := httptest.NewRecorder()
	DiscordInternalUserLikesHandler(likesRec, likesReq)
	if likesRec.Code != http.StatusOK {
		t.Fatalf("expected 200 on user-likes, got %d: %s", likesRec.Code, likesRec.Body.String())
	}
	var likesResp struct {
		Linked   bool           `json:"linked"`
		Username string         `json:"username"`
		Tracks   []models.Track `json:"tracks"`
	}
	if err := json.Unmarshal(likesRec.Body.Bytes(), &likesResp); err != nil {
		t.Fatalf("bad user-likes JSON: %v", err)
	}
	if !likesResp.Linked || likesResp.Username != "dj_ruby" || len(likesResp.Tracks) != 2 {
		t.Fatalf("unexpected user-likes response: %+v", likesResp)
	}
	// ORDER BY created_at DESC -> sc_2 первый
	if likesResp.Tracks[0].VideoID != "sc_2" || likesResp.Tracks[1].VideoID != "yt_1" {
		t.Fatalf("expected DESC order [sc_2, yt_1], got [%s, %s]", likesResp.Tracks[0].VideoID, likesResp.Tracks[1].VideoID)
	}

	// Проверяем GET /discord/internal/user-playlists
	plReq := httptest.NewRequest(http.MethodGet, "/discord/internal/user-playlists?discord_user_id=dc-lib-777", nil)
	plReq.Header.Set("X-Discord-Bot-Secret", testSecret)
	plRec := httptest.NewRecorder()
	DiscordInternalUserPlaylistsHandler(plRec, plReq)
	if plRec.Code != http.StatusOK {
		t.Fatalf("expected 200 on user-playlists, got %d: %s", plRec.Code, plRec.Body.String())
	}
	var plResp struct {
		Linked    bool   `json:"linked"`
		Username  string `json:"username"`
		Playlists []struct {
			ID     string         `json:"id"`
			Name   string         `json:"name"`
			Tracks []models.Track `json:"tracks"`
		} `json:"playlists"`
	}
	if err := json.Unmarshal(plRec.Body.Bytes(), &plResp); err != nil {
		t.Fatalf("bad user-playlists JSON: %v", err)
	}
	if !plResp.Linked || plResp.Username != "dj_ruby" || len(plResp.Playlists) != 1 {
		t.Fatalf("unexpected user-playlists response: %+v", plResp)
	}
	if plResp.Playlists[0].ID != "pl-1" || plResp.Playlists[0].Name != "Night Drive" || len(plResp.Playlists[0].Tracks) != 2 {
		t.Fatalf("unexpected playlist item: %+v", plResp.Playlists[0])
	}
	// ORDER BY position ASC -> yt_1 (pos 0) первый, sc_2 (pos 1) второй
	if plResp.Playlists[0].Tracks[0].VideoID != "yt_1" || plResp.Playlists[0].Tracks[1].VideoID != "sc_2" {
		t.Fatalf("expected position ASC [yt_1, sc_2], got [%s, %s]", plResp.Playlists[0].Tracks[0].VideoID, plResp.Playlists[0].Tracks[1].VideoID)
	}

	// Проверяем POST /discord/internal/unlink -> последующий user-likes даёт 404
	unlinkReq := httptest.NewRequest(http.MethodPost, "/discord/internal/unlink", bytes.NewBufferString(`{"discord_user_id":"dc-lib-777"}`))
	unlinkReq.Header.Set("X-Discord-Bot-Secret", testSecret)
	unlinkRec := httptest.NewRecorder()
	DiscordInternalUnlinkHandler(unlinkRec, unlinkReq)
	if unlinkRec.Code != http.StatusOK {
		t.Fatalf("expected 200 on internal unlink, got %d: %s", unlinkRec.Code, unlinkRec.Body.String())
	}
	likesAfterUnlink := httptest.NewRequest(http.MethodGet, "/discord/internal/user-likes?discord_user_id=dc-lib-777", nil)
	likesAfterUnlink.Header.Set("X-Discord-Bot-Secret", testSecret)
	likesAfterRec := httptest.NewRecorder()
	DiscordInternalUserLikesHandler(likesAfterRec, likesAfterUnlink)
	if likesAfterRec.Code != http.StatusNotFound {
		t.Fatalf("expected 404 after internal unlink, got %d", likesAfterRec.Code)
	}
}
