package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"log"
	"runtime/debug"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/handlers"
	"musicmatch-backend/middleware"
)

func isOriginAllowed(origin string) bool {
	return handlers.IsOriginAllowed(origin)
}

type statusResponseWriter struct {
	http.ResponseWriter
	status int
}

func (w *statusResponseWriter) WriteHeader(code int) {
	w.status = code
	w.ResponseWriter.WriteHeader(code)
}

func (w *statusResponseWriter) Flush() {
	if fl, ok := w.ResponseWriter.(http.Flusher); ok {
		fl.Flush()
	}
}

func (w *statusResponseWriter) Hijack() (net.Conn, *bufio.ReadWriter, error) {
	if hj, ok := w.ResponseWriter.(http.Hijacker); ok {
		return hj.Hijack()
	}
	return nil, nil, errors.New("hijack not supported")
}

// Security & CORS Middleware: запрещает сторонний доступ и выставляет строгие заголовки
func securityAndCORSMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Защитные заголовки от XSS, Clickjacking и сниффинга MIME
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("X-Frame-Options", "DENY")
		w.Header().Set("X-XSS-Protection", "1; mode=block")
		w.Header().Set("Referrer-Policy", "strict-origin-when-cross-origin")
		w.Header().Set("Strict-Transport-Security", "max-age=63072000; includeSubDomains; preload")
		w.Header().Set("Permissions-Policy", "geolocation=(), microphone=(), camera=()")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'; sandbox")

		origin := r.Header.Get("Origin")
		if isOriginAllowed(origin) {
			w.Header().Set("Access-Control-Allow-Origin", origin)
			w.Header().Set("Access-Control-Allow-Credentials", "true")
			w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS")
			w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization, Range, X-Requested-With, X-Admin-Key")
			w.Header().Set("Access-Control-Expose-Headers", "Content-Length, Content-Range, Retry-After, Content-Disposition")
			w.Header().Set("Vary", "Origin")
		}

		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusOK)
			return
		}

		started := time.Now()
		sw := &statusResponseWriter{ResponseWriter: w, status: http.StatusOK}
		next.ServeHTTP(sw, r)

		p := r.URL.Path
		defer func() {
if rec := recover(); rec != nil {
log.Printf("[PANIC] %s %s: %v\n%s", r.Method, r.URL.Path, rec, string(debug.Stack()))
http.Error(w, "internal server error", http.StatusInternalServerError)
}
}()
if p == "/health" || p == "/admin/logs" || p == "/admin/metrics" {
			return
		}
		if sw.status >= 400 ||
			strings.HasPrefix(p, "/music/stream") ||
			strings.HasPrefix(p, "/music/search") ||
			strings.HasPrefix(p, "/auth/") ||
			strings.HasPrefix(p, "/tg/") ||
			strings.HasPrefix(p, "/admin/") {
			log.Printf("[HTTP] %s %s -> %d (%s)", r.Method, p, sw.status, time.Since(started).Round(time.Millisecond))
		}
	})
}

func main() {
	log.SetOutput(handlers.InitAdminLogBuffer())
	log.Println("========================================================")
	log.Println("  MusicMatch Go Backend (Ultra-fast & Lightweight)")
	log.Println("========================================================")

	// Инициализация SQLite (путь настраивается через DB_PATH для Docker / облака)
	dbPath := strings.TrimSpace(os.Getenv("DB_PATH"))
	if dbPath == "" {
		dbPath = "musicmatch.db"
	}
	if err := db.InitDB(dbPath); err != nil {
		log.Fatalf("Ошибка инициализации базы данных (%s): %v", dbPath, err)
	}
	log.Printf("База данных SQLite (%s) подключена успешно.\n", dbPath)

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	// Инициализация кеша аудиопотоков, Telegram-бота и фоновый прогрев топ-треков
	handlers.InitStreamCache()
	handlers.InitTelegramBot(ctx)
	handlers.StartProxyHarvester(ctx)
	go handlers.WarmupTrending()

	mux := http.NewServeMux()

	// Rate Limiters:
	// - registerLimiter: максимум 3 регистрации подряд, затем 1 регистрация в 5 минут (защита от накрутки аккаунтов)
	// - authLimiter: до 5 запросов сразу, затем 1 запрос в секунду (защита от брутфорса)
	// - apiLimiter: до 60 запросов, затем 25 запросов в секунду (защита от DoS)
	registerLimiter := middleware.NewIPRateLimiter(1.0/300.0, 3.0)
	authLimiter := middleware.NewIPRateLimiter(1.0, 5.0)
	apiLimiter := middleware.NewIPRateLimiter(25.0, 60.0)

	// Health check
	mux.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]string{
			"status":  "ok",
			"version": "1.0.0-go",
		})
	})

	// Auth эндпоинты (защищены строгим rate limiting)
	mux.HandleFunc("/auth/register", registerLimiter.CustomLimit(
		"Слишком много регистраций с вашего IP-адреса. В целях защиты от накрутки аккаунтов повторите попытку через 5 минут.",
		300,
		handlers.RegisterHandler,
	))
	mux.HandleFunc("/auth/login", authLimiter.Limit(handlers.LoginHandler))
	mux.HandleFunc("/auth/verify-email", authLimiter.Limit(handlers.VerifyEmailHandler))
	mux.HandleFunc("/auth/resend-code", authLimiter.Limit(handlers.ResendCodeHandler))
	mux.HandleFunc("/auth/forgot-password", authLimiter.Limit(handlers.ForgotPasswordHandler))
	mux.HandleFunc("/auth/reset-password", authLimiter.Limit(handlers.ResetPasswordHandler))
	mux.HandleFunc("/auth/me", apiLimiter.Limit(handlers.MeHandler))
	mux.HandleFunc("/auth/public-key", apiLimiter.Limit(handlers.PublicKeyHandler))

	// WebSocket Чат (E2E Relay) - защищен apiLimiter при установлении соединения
	mux.HandleFunc("/messaging/ws", apiLimiter.Limit(handlers.WebSocketHandler))
	mux.HandleFunc("/messaging/ws/", apiLimiter.Limit(handlers.WebSocketHandler))
	mux.HandleFunc("/chat/users", apiLimiter.Limit(handlers.ChatUsersHandler))
	mux.HandleFunc("/chat/status", apiLimiter.Limit(handlers.ChatStatusHandler))
	mux.HandleFunc("/chat/sync", apiLimiter.Limit(handlers.ChatSyncHandler))
	mux.HandleFunc("/chat/clear", apiLimiter.Limit(handlers.ChatClearHandler))
	mux.HandleFunc("/chat/upload", apiLimiter.Limit(handlers.ChatUploadHandler))
	mux.HandleFunc("/chat/files/", apiLimiter.Limit(handlers.ChatFileServeHandler))

	// Matching эндпоинты
	mux.HandleFunc("/matching/score", apiLimiter.Limit(handlers.MatchScoreHandler))
	mux.HandleFunc("/matching/profile", apiLimiter.Limit(handlers.MatchProfileHandler))
	mux.HandleFunc("/matching/swipe", apiLimiter.Limit(handlers.MatchSwipeHandler))
	mux.HandleFunc("/matching/listen", apiLimiter.Limit(handlers.MatchListenHandler))
	mux.HandleFunc("/matching/likes-received", apiLimiter.Limit(handlers.MatchLikesReceivedHandler))
	mux.HandleFunc("/matching/candidates/", apiLimiter.Limit(handlers.MatchCandidatesHandler))

	// Плейлисты пользователя (JWT + защита от IDOR)
	mux.HandleFunc("/playlists", apiLimiter.Limit(handlers.PlaylistsHandler))
	mux.HandleFunc("/playlists/import", apiLimiter.Limit(handlers.PlaylistImportHandler))
	mux.HandleFunc("/playlists/", apiLimiter.Limit(handlers.PlaylistItemHandler))

	// Telegram-бот (привязка аккаунта, тест и отправка аудиофайлов/плейлистов)
	mux.HandleFunc("/telegram/status", apiLimiter.Limit(handlers.TelegramStatusHandler))
	mux.HandleFunc("/telegram/link", apiLimiter.Limit(handlers.TelegramLinkHandler))
	mux.HandleFunc("/telegram/send-track", apiLimiter.Limit(handlers.TelegramSendTrackHandler))
	mux.HandleFunc("/telegram/send-playlist", apiLimiter.Limit(handlers.TelegramSendPlaylistHandler))
	mux.HandleFunc("/telegram/test", apiLimiter.Limit(handlers.TelegramTestHandler))

	// Discord-бот (привязка аккаунта, голосовой канал и управление воспроизведением)
	mux.HandleFunc("/discord/status", apiLimiter.Limit(handlers.DiscordStatusHandler))
	mux.HandleFunc("/discord/link", apiLimiter.Limit(handlers.DiscordLinkHandler))
	mux.HandleFunc("/discord/play", apiLimiter.Limit(handlers.DiscordPlayHandler))
	mux.HandleFunc("/discord/play-playlist", apiLimiter.Limit(handlers.DiscordPlayPlaylistHandler))
	mux.HandleFunc("/discord/control", apiLimiter.Limit(handlers.DiscordControlHandler))
	mux.HandleFunc("/discord/internal/heartbeat", apiLimiter.Limit(handlers.DiscordInternalHeartbeatHandler))
	mux.HandleFunc("/discord/internal/consume-link", apiLimiter.Limit(handlers.DiscordInternalConsumeLinkHandler))
	mux.HandleFunc("/discord/internal/unlink", apiLimiter.Limit(handlers.DiscordInternalUnlinkHandler))
	mux.HandleFunc("/discord/internal/commands", apiLimiter.Limit(handlers.DiscordInternalCommandsHandler))
	mux.HandleFunc("/discord/internal/commands/ack", apiLimiter.Limit(handlers.DiscordInternalCommandsAckHandler))
	mux.HandleFunc("/discord/internal/user-likes", apiLimiter.Limit(handlers.DiscordInternalUserLikesHandler))
	mux.HandleFunc("/discord/internal/user-playlists", apiLimiter.Limit(handlers.DiscordInternalUserPlaylistsHandler))
	mux.HandleFunc("/discord/internal/user-playlists/create", apiLimiter.Limit(handlers.DiscordInternalCreatePlaylistHandler))
	mux.HandleFunc("/discord/internal/user-playlists/add-track", apiLimiter.Limit(handlers.DiscordInternalAddTrackToPlaylistHandler))
	mux.HandleFunc("/discord/internal/user-playlists/remove-track", apiLimiter.Limit(handlers.DiscordInternalRemoveTrackFromPlaylistHandler))
	mux.HandleFunc("/discord/internal/user-playlists/delete", apiLimiter.Limit(handlers.DiscordInternalDeletePlaylistHandler))
	mux.HandleFunc("/discord/internal/activity-token", apiLimiter.Limit(handlers.DiscordInternalActivityTokenHandler))
	mux.HandleFunc("/discord/activity-exchange", authLimiter.Limit(handlers.DiscordActivityExchangeHandler))

	// Music эндпоинты (защищены apiLimiter)
	mux.HandleFunc("/music/search", apiLimiter.Limit(handlers.MusicSearchHandler))
	mux.HandleFunc("/music/suggest", apiLimiter.Limit(handlers.MusicSuggestHandler))
	mux.HandleFunc("/music/artwork", handlers.MusicArtworkHandler)
	mux.HandleFunc("/music/stream-url", apiLimiter.Limit(handlers.MusicStreamURLHandler))
	mux.HandleFunc("/music/prewarm", apiLimiter.Limit(handlers.MusicPrewarmHandler))
	mux.HandleFunc("/music/prewarm-batch", apiLimiter.Limit(handlers.MusicPrewarmBatchHandler))
	mux.HandleFunc("/music/cache-status", apiLimiter.Limit(handlers.MusicCacheStatusHandler))
	mux.HandleFunc("/music/recommendations", apiLimiter.Limit(handlers.MusicRecommendationsHandler))
	mux.HandleFunc("/music/for-you", apiLimiter.Limit(handlers.MusicForYouHandler))
	mux.HandleFunc("/music/lyrics", apiLimiter.Limit(handlers.MusicLyricsHandler))
	mux.HandleFunc("/music/lyrics/submit", apiLimiter.Limit(handlers.MusicLyricsSubmitHandler))
	mux.HandleFunc("/music/lyrics/transcribe", apiLimiter.Limit(handlers.MusicLyricsTranscribeHandler))
	mux.HandleFunc("/music/radio", apiLimiter.Limit(handlers.MusicRadioHandler))
	mux.HandleFunc("/music/preferences", apiLimiter.Limit(handlers.MusicPreferencesHandler))
	mux.HandleFunc("/music/ai-playlist", apiLimiter.Limit(handlers.MusicAIPlaylistHandler))
	mux.HandleFunc("/music/trending", apiLimiter.Limit(handlers.MusicTrendingHandler))
	mux.HandleFunc("/music/soundcloud-viral", apiLimiter.Limit(handlers.MusicSoundCloudViralHandler))
	mux.HandleFunc("/music/spotify-hits", apiLimiter.Limit(handlers.MusicSpotifyHitsHandler))
	mux.HandleFunc("/music/vk-hits", apiLimiter.Limit(handlers.MusicVKHitsHandler))
	mux.HandleFunc("/music/vk/resolve", apiLimiter.Limit(handlers.MusicVKResolveHandler))
	mux.HandleFunc("/music/cache-stats", apiLimiter.Limit(handlers.MusicCacheStatsHandler))
	mux.HandleFunc("/music/metadata", apiLimiter.Limit(handlers.MusicMetadataHandler))
	mux.HandleFunc("/music/like", apiLimiter.Limit(handlers.MusicLikeHandler))
	mux.HandleFunc("/music/likes", apiLimiter.Limit(handlers.MusicLikesHandler))
	mux.HandleFunc("/music/listening-time", apiLimiter.Limit(handlers.MusicListeningTimeHandler))
	mux.HandleFunc("/music/leaderboard", apiLimiter.Limit(handlers.MusicLeaderboardHandler))
	mux.HandleFunc("/music/download/", apiLimiter.Limit(handlers.MusicStreamProxyHandler))
	mux.HandleFunc("/music/yt-probe", apiLimiter.Limit(handlers.MusicYouTubeProbeHandler))

	// Центр обновлений и постоянная точка скачивания APK
	mux.HandleFunc("/app/version", apiLimiter.Limit(handlers.AppVersionHandler))
	mux.HandleFunc("/app/download/latest", apiLimiter.Limit(handlers.AppDownloadLatestHandler))

	// Модерация пользовательских текстов песен владельцем
	mux.HandleFunc("/admin/lyrics/pending", apiLimiter.Limit(handlers.AdminLyricsPendingHandler))
	mux.HandleFunc("/admin/lyrics/review", apiLimiter.Limit(handlers.AdminLyricsReviewHandler))

	// Админ-панель владельца (защищена JWT + ADMIN_USER_IDS / ADMIN_EMAILS / ADMIN_ACCESS_KEY из Railway)
	mux.HandleFunc("/admin/me", apiLimiter.Limit(handlers.AdminMeHandler))
	mux.HandleFunc("/admin/verify", authLimiter.Limit(handlers.AdminVerifyHandler))
	handlers.InitAdminSuite()
	mux.HandleFunc("/admin/metrics", apiLimiter.Limit(handlers.AdminMetricsHandler))
	mux.HandleFunc("/admin/sensors", apiLimiter.Limit(handlers.AdminSensorsHandler))
mux.HandleFunc("/admin/metrics/history", apiLimiter.Limit(handlers.AdminMetricsHistoryHandler))
mux.HandleFunc("/admin/logs/persisted", apiLimiter.Limit(handlers.AdminPersistedLogsHandler))
mux.HandleFunc("/admin/db/integrity", apiLimiter.Limit(handlers.AdminDBIntegrityHandler))
mux.HandleFunc("/admin/track", apiLimiter.Limit(handlers.AdminTrackInspectHandler))
	mux.HandleFunc("/admin/active", apiLimiter.Limit(handlers.AdminActiveUsersHandler))
	mux.HandleFunc("/admin/users", apiLimiter.Limit(handlers.AdminUsersHandler))
	mux.HandleFunc("/admin/users/ban", apiLimiter.Limit(handlers.AdminUserBanHandler))
	mux.HandleFunc("/admin/users/delete", apiLimiter.Limit(handlers.AdminUserDeleteHandler))
	mux.HandleFunc("/admin/users/kick", apiLimiter.Limit(handlers.AdminUserKickHandler))
	mux.HandleFunc("/admin/users/password", apiLimiter.Limit(handlers.AdminUserPasswordHandler))
	mux.HandleFunc("/admin/db/tables", apiLimiter.Limit(handlers.AdminDBTablesHandler))
	mux.HandleFunc("/admin/db/rows", apiLimiter.Limit(handlers.AdminDBRowsHandler))
	mux.HandleFunc("/admin/db/delete-row", apiLimiter.Limit(handlers.AdminDBDeleteRowHandler))
	mux.HandleFunc("/admin/db/backup", apiLimiter.Limit(handlers.AdminDBBackupHandler))
	mux.HandleFunc("/admin/db/restore", apiLimiter.Limit(handlers.AdminDBRestoreHandler))
	mux.HandleFunc("/admin/cache/cleanup", apiLimiter.Limit(handlers.AdminCacheCleanupHandler))
	mux.HandleFunc("/admin/cache/files", apiLimiter.Limit(handlers.AdminCacheFilesHandler))
	mux.HandleFunc("/admin/cache/delete-file", apiLimiter.Limit(handlers.AdminCacheDeleteFileHandler))
	mux.HandleFunc("/admin/logs", apiLimiter.Limit(handlers.AdminLogsHandler))
	mux.HandleFunc("/admin/console", apiLimiter.Limit(handlers.AdminConsoleHandler))
	mux.HandleFunc("/admin/config", apiLimiter.Limit(handlers.AdminConfigHandler))
	mux.HandleFunc("/admin/feeds/refresh", apiLimiter.Limit(handlers.AdminFeedsRefreshHandler))
	mux.HandleFunc("/admin/proxy/harvest", apiLimiter.Limit(handlers.AdminProxyHarvestHandler))
	mux.HandleFunc("/admin/broadcast", apiLimiter.Limit(handlers.AdminBroadcastHandler))
	handlers.InitTransportConfig()
	mux.HandleFunc("/transport/config", apiLimiter.Limit(handlers.TransportConfigHandler))
	mux.HandleFunc("/admin/transport/config", apiLimiter.Limit(handlers.AdminTransportConfigHandler))

	// Роутер для /music/stream/{video_id} (защищен apiLimiter от перегрузки процессора)
	mux.HandleFunc("/music/stream/", apiLimiter.Limit(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasPrefix(r.URL.Path, "/music/stream-url") {
			handlers.MusicStreamURLHandler(w, r)
			return
		}
		handlers.MusicStreamProxyHandler(w, r)
	}))

	handler := securityAndCORSMiddleware(handlers.TrackActiveMiddleware(mux))

	port := strings.TrimSpace(os.Getenv("PORT"))
	if port == "" {
		port = "8000"
	}
	addr := ":" + strings.TrimPrefix(port, ":")
	srv := &http.Server{
		Addr:              addr,
		Handler:           handler,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       120 * time.Second,
		MaxHeaderBytes:    1 << 20,
	}

	go func() {
		log.Printf("Сервер запущен и слушает на http://0.0.0.0%s\n", addr)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatalf("Ошибка работы сервера: %v", err)
		}
	}()

	<-ctx.Done()
	log.Println("Получен сигнал остановки, корректно завершаем работу сервера...")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		log.Printf("Ошибка при остановке HTTP-сервера: %v", err)
	}
	if db.DB != nil {
		_ = db.DB.Close()
	}
	log.Println("Сервер остановлен.")
}
