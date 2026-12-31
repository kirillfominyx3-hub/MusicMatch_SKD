package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/middleware"
	"musicmatch-backend/models"
)

func setupStressDB(t *testing.T) func() {
	t.Helper()
	dbPath := filepath.Join(t.TempDir(), "stress_test.db")
	if err := db.InitDB(dbPath); err != nil {
		t.Fatalf("InitDB failed: %v", err)
	}
	return func() {
		if db.DB != nil {
			_ = db.DB.Close()
		}
	}
}

func TestStress_RateLimiterAndAuthBurst(t *testing.T) {
	cleanup := setupStressDB(t)
	defer cleanup()

	// 1. Burst stress на IPRateLimiter по 250 разным IP и 100 горутин
	limiter := middleware.NewIPRateLimiter(5, 3)
	handler := limiter.Limit(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
	})

	var okCount, limitedCount atomic.Int64
	var wg sync.WaitGroup
	for i := 0; i < 100; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			ip := fmt.Sprintf("10.0.%d.%d:1234", idx/25, idx%10)
			for j := 0; j < 6; j++ {
				req := httptest.NewRequest(http.MethodGet, "/music/search?q=test", nil)
				req.RemoteAddr = ip
				rec := httptest.NewRecorder()
				handler(rec, req)
				if rec.Code == http.StatusOK {
					okCount.Add(1)
				} else if rec.Code == http.StatusTooManyRequests {
					limitedCount.Add(1)
				}
			}
		}(i)
	}
	wg.Wait()
	if okCount.Load() == 0 || limitedCount.Load() == 0 {
		t.Fatalf("expected both allowed and rate-limited responses, got ok=%d limited=%d", okCount.Load(), limitedCount.Load())
	}

	// 2. Конкурентная регистрация + honeypot-блокировка + логин
	const regUsers = 24
	var regOK, honeypotBlocked atomic.Int64
	tokens := make([]string, regUsers)
	emails := make([]string, regUsers)

	for i := 0; i < regUsers; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			email := fmt.Sprintf("stress_u_%d@example.com", idx)
			username := fmt.Sprintf("stressu_%d", idx)
			emails[idx] = email
			body := fmt.Sprintf(`{"email":%q,"username":%q,"password":"StrongPass123!"}`, email, username)
			req := httptest.NewRequest(http.MethodPost, "/auth/register", strings.NewReader(body))
			rec := httptest.NewRecorder()
			RegisterHandler(rec, req)
			if rec.Code == http.StatusOK {
				regOK.Add(1)
				var resp models.AuthResponse
				if err := json.Unmarshal(rec.Body.Bytes(), &resp); err == nil {
					tokens[idx] = resp.AccessToken
				}
			} else {
				t.Errorf("register %d failed: %d %s", idx, rec.Code, rec.Body.String())
			}

			// Одновременный запрос с заполненным honeypot должен отклоняться
			hpBody := fmt.Sprintf(`{"email":"bot_%d@example.com","username":"botu_%d","password":"StrongPass123!","website":"https://spam.invalid"}`, idx, idx)
			hpReq := httptest.NewRequest(http.MethodPost, "/auth/register", strings.NewReader(hpBody))
			hpRec := httptest.NewRecorder()
			RegisterHandler(hpRec, hpReq)
			if hpRec.Code == http.StatusBadRequest {
				honeypotBlocked.Add(1)
			}
		}(i)
	}
	wg.Wait()

	if regOK.Load() != regUsers || honeypotBlocked.Load() != regUsers {
		t.Fatalf("auth stress mismatch: regOK=%d honeypotBlocked=%d", regOK.Load(), honeypotBlocked.Load())
	}

	// 3. Параллельные логины по email и @username
	var loginOK atomic.Int64
	for i := 0; i < regUsers; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			ident := emails[idx]
			if idx%2 == 1 {
				ident = fmt.Sprintf("@stressu_%d", idx)
			}
			body := fmt.Sprintf(`{"email":%q,"password":"StrongPass123!"}`, ident)
			req := httptest.NewRequest(http.MethodPost, "/auth/login", strings.NewReader(body))
			rec := httptest.NewRecorder()
			LoginHandler(rec, req)
			if rec.Code == http.StatusOK {
				loginOK.Add(1)
			}
		}(i)
	}
	wg.Wait()
	if loginOK.Load() != regUsers {
		t.Fatalf("expected %d successful logins, got %d", regUsers, loginOK.Load())
	}
}

func TestStress_MusicPrefsForYouSearchAndLikes(t *testing.T) {
	cleanup := setupStressDB(t)
	defer cleanup()

	const workers = 35
	const trackID = "stress_sp_vid1"

	// Прогреваем кэши поиска и потоков, чтобы не ходить во внешний YouTube
	searchCacheMu.Lock()
	searchCache["spotify:stress"] = homeFeedCacheItem{
		tracks: []models.Track{
			{ID: trackID, VideoID: trackID, Title: "Stress Track", Artist: "Daft Punk", DurationSeconds: 200, Source: "spotify"},
		},
		expiresAt: time.Now().Add(time.Minute),
	}
	searchCache["all:stress"] = homeFeedCacheItem{
		tracks: []models.Track{
			{ID: trackID, VideoID: trackID, Title: "Stress Track", Artist: "Daft Punk", DurationSeconds: 200, Source: "youtube"},
		},
		expiresAt: time.Now().Add(time.Minute),
	}
	searchCacheMu.Unlock()
	streamCacheMu.Lock()
	streamCache[trackID] = streamCacheItem{url: "https://example.invalid/a.m4a", expiresAt: time.Now().Add(time.Minute)}
	streamCacheMu.Unlock()
	defer func() {
		searchCacheMu.Lock()
		delete(searchCache, "spotify:stress")
		delete(searchCache, "all:stress")
		searchCacheMu.Unlock()
		streamCacheMu.Lock()
		delete(streamCache, trackID)
		streamCacheMu.Unlock()
	}()

	var wg sync.WaitGroup
	var errCount atomic.Int64

	for i := 0; i < workers; i++ {
		uid := fmt.Sprintf("u_music_stress_%d", i)
		_, _ = db.DB.Exec(`INSERT INTO users (id, email, username, hashed_password) VALUES (?, ?, ?, ?)`,
			uid, fmt.Sprintf("m%d@test.local", i), fmt.Sprintf("muser%d", i), "h")
		tok := makeTestJWTForUser(uid)

		// Прогреваем персональный кэш for-you для этого пользователя
		queries := buildRecommendationQueries([]string{"🔥 Фонк"}, []string{"Daft Punk"}, nil)
		fk := forYouCacheKey(uid, queries)
		homeFeedCacheMu.Lock()
		homeFeedCache[fk] = homeFeedCacheItem{
			tracks:    []models.Track{{ID: trackID, VideoID: trackID, Title: "Stress Track", Artist: "Daft Punk", Source: "spotify"}},
			expiresAt: time.Now().Add(time.Minute),
		}
		homeFeedCacheMu.Unlock()

		wg.Add(1)
		go func(userID, jwtTok, forYouKey string) {
			defer wg.Done()
			defer func() {
				homeFeedCacheMu.Lock()
				delete(homeFeedCache, forYouKey)
				homeFeedCacheMu.Unlock()
			}()

			// 2. POST + GET /music/preferences
			prefReq := httptest.NewRequest(http.MethodPost, "/music/preferences", strings.NewReader(`{"genres":["🔥 Фонк"],"artists":["Daft Punk"]}`))
			prefReq.Header.Set("Authorization", "Bearer "+jwtTok)
			prefRec := httptest.NewRecorder()
			MusicPreferencesHandler(prefRec, prefReq)
			if prefRec.Code != http.StatusOK {
				errCount.Add(1)
			}

			homeFeedCacheMu.Lock()
			homeFeedCache[forYouKey] = homeFeedCacheItem{
				tracks:    []models.Track{{ID: trackID, VideoID: trackID, Title: "Stress Track", Artist: "Daft Punk", Source: "spotify"}},
				expiresAt: time.Now().Add(time.Minute),
			}
			homeFeedCacheMu.Unlock()

			// 1. GET /music/for-you
			fyReq := httptest.NewRequest(http.MethodGet, "/music/for-you?limit=10", nil)
			fyReq.Header.Set("Authorization", "Bearer "+jwtTok)
			fyRec := httptest.NewRecorder()
			MusicForYouHandler(fyRec, fyReq)
			if fyRec.Code != http.StatusOK {
				errCount.Add(1)
			}

			getPrefReq := httptest.NewRequest(http.MethodGet, "/music/preferences", nil)
			getPrefReq.Header.Set("Authorization", "Bearer "+jwtTok)
			getPrefRec := httptest.NewRecorder()
			MusicPreferencesHandler(getPrefRec, getPrefReq)
			if getPrefRec.Code != http.StatusOK {
				errCount.Add(1)
			}

			// 3. GET /music/search?q=stress&source=spotify
			sReq := httptest.NewRequest(http.MethodGet, "/music/search?q=stress&source=spotify", nil)
			sRec := httptest.NewRecorder()
			MusicSearchHandler(sRec, sReq)
			if sRec.Code != http.StatusOK {
				errCount.Add(1)
			}

			// 4. POST /music/like + GET /music/likes
			likeBody := fmt.Sprintf(`{"track":{"id":%q,"videoId":%q,"title":"Stress Track","artist":"Daft Punk","duration_seconds":200,"source":"spotify"}}`, trackID, trackID)
			lReq := httptest.NewRequest(http.MethodPost, "/music/like", strings.NewReader(likeBody))
			lReq.Header.Set("Authorization", "Bearer "+jwtTok)
			lRec := httptest.NewRecorder()
			MusicLikeHandler(lRec, lReq)
			if lRec.Code != http.StatusOK {
				errCount.Add(1)
			}

			lsReq := httptest.NewRequest(http.MethodGet, "/music/likes", nil)
			lsReq.Header.Set("Authorization", "Bearer "+jwtTok)
			lsRec := httptest.NewRecorder()
			MusicLikesHandler(lsRec, lsReq)
			if lsRec.Code != http.StatusOK {
				errCount.Add(1)
			}
		}(uid, tok, fk)
	}

	wg.Wait()
	if errCount.Load() != 0 {
		t.Fatalf("expected 0 errors across concurrent music/prefs/like operations, got %d", errCount.Load())
	}
}

func TestStress_TelegramBotConcurrency(t *testing.T) {
	cleanup := setupStressDB(t)
	defer cleanup()

	var tgSendMsgCalls, tgSendAudioCalls atomic.Int64
	mockTG := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case strings.HasSuffix(r.URL.Path, "/sendMessage"):
			tgSendMsgCalls.Add(1)
		case strings.HasSuffix(r.URL.Path, "/sendAudio"):
			tgSendAudioCalls.Add(1)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"ok":true,"result":{"message_id":1}}`))
	}))
	defer mockTG.Close()

	tgMu.Lock()
	origBase, origTok, origUser := tgAPIBaseURL, tgBotToken, tgBotUsername
	tgAPIBaseURL = mockTG.URL
	tgBotToken = "stress_dummy_tg_token"
	tgBotUsername = "Tech23123_bot"
	tgMu.Unlock()
	defer func() {
		tgMu.Lock()
		tgAPIBaseURL, tgBotToken, tgBotUsername = origBase, origTok, origUser
		tgMu.Unlock()
	}()

	// 1. Гонка 100 горутин за один одноразовый токен привязки
	const raceToken = "tg_race_once_token"
	if err := db.CreateTelegramLinkToken(raceToken, "tg_race_winner", time.Now().Add(5*time.Minute).Unix()); err != nil {
		t.Fatalf("CreateTelegramLinkToken failed: %v", err)
	}
	var tokenWins atomic.Int64
	var wg sync.WaitGroup
	for i := 0; i < 100; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if uid, ok := db.ConsumeTelegramLinkToken(raceToken); ok && uid == "tg_race_winner" {
				tokenWins.Add(1)
			}
		}()
	}
	wg.Wait()
	if tokenWins.Load() != 1 {
		t.Fatalf("expected strictly 1 winner for one-time TG token, got %d", tokenWins.Load())
	}

	// 2. Массовые команды бота (/start, /status, /help, /search короткий, /unknown, /unlink)
	const tgWorkers = 40
	for i := 0; i < tgWorkers; i++ {
		uid := fmt.Sprintf("u_tg_stress_%d", i)
		chatID := int64(500000 + i)
		_, _ = db.DB.Exec(`INSERT INTO users (id, email, username, hashed_password) VALUES (?, ?, ?, ?)`,
			uid, fmt.Sprintf("tg%d@test.local", i), fmt.Sprintf("tguser%d", i), "h")
		linkTok := fmt.Sprintf("tok_tg_s_%d", i)
		_ = db.CreateTelegramLinkToken(linkTok, uid, time.Now().Add(5*time.Minute).Unix())
		db.SaveTelegramCachedFileID("cached_vid_"+fmt.Sprintf("%d", i), "FILE_ID_"+fmt.Sprintf("%d", i))

		wg.Add(1)
		go func(idx int, userID string, cID int64, lTok string) {
			defer wg.Done()
			ctx := context.Background()
			handleTelegramMessage(ctx, "stress_dummy_tg_token", cID, fmt.Sprintf("tguser%d", idx), "/start "+lTok)
			handleTelegramMessage(ctx, "stress_dummy_tg_token", cID, fmt.Sprintf("tguser%d", idx), "/status")
			handleTelegramMessage(ctx, "stress_dummy_tg_token", cID, fmt.Sprintf("tguser%d", idx), "/help")
			handleTelegramMessage(ctx, "stress_dummy_tg_token", cID, fmt.Sprintf("tguser%d", idx), "/search a")
			handleTelegramMessage(ctx, "stress_dummy_tg_token", cID, fmt.Sprintf("tguser%d", idx), "/unknown_cmd")

			// Отправка трека с сайта по кэшированному file_id
			jwtTok := makeTestJWTForUser(userID)
			vid := fmt.Sprintf("cached_vid_%d", idx)
			body := fmt.Sprintf(`{"video_id":%q,"title":"Track %d","artist":"Artist","duration_seconds":180}`, vid, idx)
			req := httptest.NewRequest(http.MethodPost, "/telegram/send-track", strings.NewReader(body))
			req.Header.Set("Authorization", "Bearer "+jwtTok)
			rec := httptest.NewRecorder()
			TelegramSendTrackHandler(rec, req)
			if rec.Code != http.StatusOK {
				t.Errorf("TelegramSendTrackHandler %d failed: %d %s", idx, rec.Code, rec.Body.String())
			}

			handleTelegramMessage(ctx, "stress_dummy_tg_token", cID, fmt.Sprintf("tguser%d", idx), "/unlink")
		}(i, uid, chatID, linkTok)
	}
	wg.Wait()

	if tgSendMsgCalls.Load() < tgWorkers*5 {
		t.Fatalf("expected >= %d sendMessage calls, got %d", tgWorkers*5, tgSendMsgCalls.Load())
	}
	if tgSendAudioCalls.Load() != tgWorkers {
		t.Fatalf("expected %d sendAudio calls, got %d", tgWorkers, tgSendAudioCalls.Load())
	}
}

func TestStress_DiscordBridgeStorm(t *testing.T) {
	cleanup := setupDiscordTestEnv(t)
	defer cleanup()

	const testSecret = "stress-discord-secret"
	t.Setenv("DISCORD_INTERNAL_SECRET", testSecret)

	// 1. Гонка 100 горутин за один код привязки Discord
	const raceCode = "MM-STRS99"
	if err := db.CreateDiscordLinkToken(raceCode, "dc_race_user", time.Now().Add(5*time.Minute).Unix()); err != nil {
		t.Fatalf("CreateDiscordLinkToken failed: %v", err)
	}
	var codeWins atomic.Int64
	var wg sync.WaitGroup
	for i := 0; i < 100; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if uid, ok := db.ConsumeDiscordLinkToken(raceCode); ok && uid == "dc_race_user" {
				codeWins.Add(1)
			}
		}()
	}
	wg.Wait()
	if codeWins.Load() != 1 {
		t.Fatalf("expected strictly 1 winner for Discord link code, got %d", codeWins.Load())
	}

	// 2. Регистрируем heartbeat бота
	hbBody := `{"bot_id":"bot_stress","bot_username":"MusicMatch","guild_count":10,"voice_sessions":{}}`
	hbReq := httptest.NewRequest(http.MethodPost, "/discord/internal/heartbeat", strings.NewReader(hbBody))
	hbReq.Header.Set("X-Discord-Bot-Secret", testSecret)
	hbRec := httptest.NewRecorder()
	DiscordInternalHeartbeatHandler(hbRec, hbReq)
	if hbRec.Code != http.StatusOK {
		t.Fatalf("heartbeat failed: %d", hbRec.Code)
	}

	// Подготавливаем 20 привязанных пользователей
	const cmdCount = 30
	tokens := make([]string, cmdCount)
	for i := 0; i < cmdCount; i++ {
		uid := fmt.Sprintf("u_dc_s_%d", i)
		dcID := fmt.Sprintf("dc_uid_%d", i)
		_, _ = db.DB.Exec(`INSERT INTO users (id, email, username, hashed_password) VALUES (?, ?, ?, ?)`,
			uid, fmt.Sprintf("dc%d@test.local", i), fmt.Sprintf("dcuser%d", i), "h")
		_ = db.SaveDiscordLink(uid, dcID, fmt.Sprintf("dc_nick_%d", i), "g_1", "Stress Guild")
		tokens[i] = makeTestJWTForUser(uid)
	}

	// Запускаем фонового воркера-поллера команд с сайта + ACK
	stopPoll := make(chan struct{})
	var ackedCount atomic.Int64
	var pollWG sync.WaitGroup
	pollWG.Add(1)
	go func() {
		defer pollWG.Done()
		for {
			select {
			case <-stopPoll:
				return
			default:
			}
			// Сразу забираем накопленные команды из очереди bridge или ждём чуть-чуть
			discordBridge.cmdMu.Lock()
			hasQueued := len(discordBridge.cmdQueue) > 0
			discordBridge.cmdMu.Unlock()
			if !hasQueued {
				time.Sleep(5 * time.Millisecond)
				continue
			}
			pReq := httptest.NewRequest(http.MethodGet, "/discord/internal/commands", nil)
			pReq.Header.Set("X-Discord-Bot-Secret", testSecret)
			pRec := httptest.NewRecorder()
			DiscordInternalCommandsHandler(pRec, pReq)
			var resp struct {
				Commands []DiscordCommand `json:"commands"`
			}
			_ = json.Unmarshal(pRec.Body.Bytes(), &resp)
			for _, cmd := range resp.Commands {
				ackBytes, _ := json.Marshal(map[string]interface{}{
					"id":      cmd.ID,
					"ok":      true,
					"message": "OK",
				})
				aReq := httptest.NewRequest(http.MethodPost, "/discord/internal/commands/ack", bytes.NewReader(ackBytes))
				aReq.Header.Set("X-Discord-Bot-Secret", testSecret)
				aRec := httptest.NewRecorder()
				DiscordInternalCommandsAckHandler(aRec, aReq)
				if aRec.Code == http.StatusOK {
					ackedCount.Add(1)
				}
			}
		}
	}()

	var playOK atomic.Int64
	for i := 0; i < cmdCount; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			if idx%2 == 0 {
				body := fmt.Sprintf(`{"video_id":"vid_%d","title":"Track %d","artist":"Artist","duration_seconds":180,"source":"youtube","play_now":true}`, idx, idx)
				req := httptest.NewRequest(http.MethodPost, "/discord/play", strings.NewReader(body))
				req.Header.Set("Authorization", "Bearer "+tokens[idx])
				rec := httptest.NewRecorder()
				DiscordPlayHandler(rec, req)
				if rec.Code == http.StatusOK {
					playOK.Add(1)
				}
			} else {
				req := httptest.NewRequest(http.MethodPost, "/discord/control", strings.NewReader(`{"action":"skip"}`))
				req.Header.Set("Authorization", "Bearer "+tokens[idx])
				rec := httptest.NewRecorder()
				DiscordControlHandler(rec, req)
				if rec.Code == http.StatusOK {
					playOK.Add(1)
				}
			}
		}(i)
	}
	wg.Wait()
	close(stopPoll)
	pollWG.Wait()

	if playOK.Load() != cmdCount || ackedCount.Load() != cmdCount {
		t.Fatalf("discord bridge storm mismatch: playOK=%d acked=%d want=%d", playOK.Load(), ackedCount.Load(), cmdCount)
	}
}
