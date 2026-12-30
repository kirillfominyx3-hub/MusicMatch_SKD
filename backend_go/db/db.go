package db

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"log"
	"strings"
	"time"

	_ "modernc.org/sqlite"
)

var DB *sql.DB

// InitDB инициализирует SQLite базу данных
func InitDB(dataSourceName string) error {
	var err error
	DB, err = sql.Open("sqlite", dataSourceName)
	if err != nil {
		return fmt.Errorf("ошибка открытия БД: %w", err)
	}

	// Оптимизация SQLite под высокую нагрузку (WAL mode, busy_timeout, 64MB page cache, temp в RAM, mmap)
	if _, err := DB.Exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA busy_timeout=5000; PRAGMA cache_size=-64000; PRAGMA temp_store=MEMORY; PRAGMA mmap_size=268435456;"); err != nil {
		log.Printf("Предупреждение PRAGMA WAL: %v", err)
	}
	DB.SetMaxOpenConns(1)

	createTableQuery := `
	CREATE TABLE IF NOT EXISTS users (
		id TEXT PRIMARY KEY,
		email TEXT UNIQUE NOT NULL,
		username TEXT UNIQUE NOT NULL,
		hashed_password TEXT NOT NULL,
		public_key TEXT DEFAULT '',
		created_at DATETIME DEFAULT CURRENT_TIMESTAMP
	);
	CREATE INDEX IF NOT EXISTS idx_users_email ON users(email);
	CREATE INDEX IF NOT EXISTS idx_users_username ON users(username);

	CREATE TABLE IF NOT EXISTS messages (
		id TEXT PRIMARY KEY,
		sender_id TEXT NOT NULL,
		recipient_id TEXT NOT NULL,
		payload TEXT NOT NULL,
		timestamp TEXT NOT NULL,
		is_delivered INTEGER DEFAULT 0
	);
	CREATE INDEX IF NOT EXISTS idx_messages_recipient ON messages(recipient_id, is_delivered);
	CREATE INDEX IF NOT EXISTS idx_messages_chat ON messages(sender_id, recipient_id);

	CREATE TABLE IF NOT EXISTS stream_cache (
		video_id TEXT PRIMARY KEY,
		direct_url TEXT NOT NULL,
		expires_at INTEGER NOT NULL
	);
	CREATE INDEX IF NOT EXISTS idx_stream_cache_exp ON stream_cache(expires_at);

	CREATE TABLE IF NOT EXISTS user_profiles (
		user_id TEXT PRIMARY KEY,
		age INTEGER DEFAULT 20,
		city TEXT DEFAULT '',
		bio TEXT DEFAULT '',
		avatar_url TEXT DEFAULT '',
		genres_json TEXT DEFAULT '[]',
		artists_json TEXT DEFAULT '[]',
		tracks_json TEXT DEFAULT '[]',
		updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
	);

	CREATE TABLE IF NOT EXISTS swipes (
		user_id TEXT NOT NULL,
		target_id TEXT NOT NULL,
		action TEXT NOT NULL,
		created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
		PRIMARY KEY (user_id, target_id)
	);
	CREATE INDEX IF NOT EXISTS idx_swipes_target ON swipes(target_id, action);

	CREATE TABLE IF NOT EXISTS matches (
		id TEXT PRIMARY KEY,
		user1_id TEXT NOT NULL,
		user2_id TEXT NOT NULL,
		created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
		UNIQUE(user1_id, user2_id)
	);

	CREATE TABLE IF NOT EXISTS liked_tracks (
		user_id TEXT NOT NULL,
		track_id TEXT NOT NULL,
		track_json TEXT NOT NULL,
		created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
		PRIMARY KEY (user_id, track_id)
	);
	CREATE INDEX IF NOT EXISTS idx_liked_tracks_user ON liked_tracks(user_id, created_at DESC);

	CREATE TABLE IF NOT EXISTS chat_files (
		id TEXT PRIMARY KEY,
		uploader_id TEXT NOT NULL,
		orig_name TEXT NOT NULL,
		mime_type TEXT NOT NULL,
		size_bytes INTEGER NOT NULL,
		is_image INTEGER NOT NULL,
		storage_name TEXT NOT NULL,
		created_at DATETIME DEFAULT CURRENT_TIMESTAMP
	);

	CREATE TABLE IF NOT EXISTS playlists (
		id TEXT PRIMARY KEY,
		user_id TEXT NOT NULL,
		name TEXT NOT NULL,
		description TEXT DEFAULT '',
		cover_color TEXT DEFAULT '#7C4DFF',
		created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
		updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
	);
	CREATE INDEX IF NOT EXISTS idx_playlists_user ON playlists(user_id, updated_at DESC);

	CREATE TABLE IF NOT EXISTS playlist_tracks (
		playlist_id TEXT NOT NULL,
		track_id TEXT NOT NULL,
		track_json TEXT NOT NULL,
		position INTEGER NOT NULL DEFAULT 0,
		added_at DATETIME DEFAULT CURRENT_TIMESTAMP,
		PRIMARY KEY (playlist_id, track_id)
	);
	CREATE INDEX IF NOT EXISTS idx_playlist_tracks_pid ON playlist_tracks(playlist_id, position ASC, added_at DESC);

	CREATE TABLE IF NOT EXISTS telegram_links (
		user_id TEXT PRIMARY KEY,
		chat_id INTEGER NOT NULL,
		tg_username TEXT DEFAULT '',
		linked_at DATETIME DEFAULT CURRENT_TIMESTAMP
	);

	CREATE TABLE IF NOT EXISTS telegram_link_tokens (
		token TEXT PRIMARY KEY,
		user_id TEXT NOT NULL,
		expires_at INTEGER NOT NULL
	);

	CREATE TABLE IF NOT EXISTS telegram_audio_cache (
		video_id TEXT PRIMARY KEY,
		file_id TEXT NOT NULL,
		updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
	);

	CREATE TABLE IF NOT EXISTS discord_links (
		user_id TEXT PRIMARY KEY,
		discord_user_id TEXT UNIQUE NOT NULL,
		discord_username TEXT DEFAULT '',
		guild_id TEXT DEFAULT '',
		guild_name TEXT DEFAULT '',
		linked_at DATETIME DEFAULT CURRENT_TIMESTAMP
	);
	CREATE INDEX IF NOT EXISTS idx_discord_links_duid ON discord_links(discord_user_id);

	CREATE TABLE IF NOT EXISTS discord_link_tokens (
		code TEXT PRIMARY KEY,
		user_id TEXT NOT NULL,
		expires_at INTEGER NOT NULL
	);

	CREATE TABLE IF NOT EXISTS email_verification_codes (
		id TEXT PRIMARY KEY,
		email TEXT NOT NULL,
		purpose TEXT NOT NULL,
		code_hash TEXT NOT NULL,
		expires_at INTEGER NOT NULL,
		attempts INTEGER NOT NULL DEFAULT 0,
		used INTEGER NOT NULL DEFAULT 0,
		created_at INTEGER NOT NULL
	);
	CREATE INDEX IF NOT EXISTS idx_email_codes_lookup ON email_verification_codes(LOWER(email), purpose, used, created_at DESC);

	CREATE TABLE IF NOT EXISTS track_catalog (
		video_id TEXT PRIMARY KEY,
		title TEXT NOT NULL,
		artist TEXT NOT NULL DEFAULT '',
		thumbnail_url TEXT NOT NULL DEFAULT '',
		duration_seconds INTEGER NOT NULL DEFAULT 0,
		source TEXT NOT NULL DEFAULT 'youtube',
		search_text TEXT NOT NULL DEFAULT '',
		has_local INTEGER NOT NULL DEFAULT 0,
		updated_at INTEGER NOT NULL
	);
	CREATE INDEX IF NOT EXISTS idx_track_catalog_local ON track_catalog(has_local DESC, updated_at DESC);

	CREATE TABLE IF NOT EXISTS feed_cache (
		feed_key TEXT PRIMARY KEY,
		tracks_json TEXT NOT NULL,
		expires_at INTEGER NOT NULL,
		updated_at INTEGER NOT NULL
	);

	CREATE TABLE IF NOT EXISTS search_cache (
		cache_key TEXT PRIMARY KEY,
		tracks_json TEXT NOT NULL,
		expires_at INTEGER NOT NULL
	);

	CREATE TABLE IF NOT EXISTS lyrics_store (
		cache_key TEXT PRIMARY KEY,
		title TEXT NOT NULL DEFAULT '',
		artist TEXT NOT NULL DEFAULT '',
		synced INTEGER NOT NULL DEFAULT 0,
		lines_json TEXT NOT NULL DEFAULT '[]',
		plain TEXT NOT NULL DEFAULT '',
		source TEXT NOT NULL DEFAULT '',
		updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
	);

	CREATE TABLE IF NOT EXISTS lyrics_submissions (
		id TEXT PRIMARY KEY,
		cache_key TEXT NOT NULL,
		title TEXT NOT NULL DEFAULT '',
		artist TEXT NOT NULL DEFAULT '',
		plain TEXT NOT NULL,
		submitted_by TEXT NOT NULL,
		status TEXT NOT NULL DEFAULT 'pending',
		ai_verdict TEXT NOT NULL DEFAULT '',
		created_at DATETIME DEFAULT CURRENT_TIMESTAMP
	);
	CREATE INDEX IF NOT EXISTS idx_lyrics_submissions_status ON lyrics_submissions(status, created_at DESC);

	CREATE TABLE IF NOT EXISTS user_listening_daily (
		user_id TEXT NOT NULL,
		day TEXT NOT NULL,
		seconds INTEGER NOT NULL DEFAULT 0,
		PRIMARY KEY (user_id, day)
	);
	CREATE INDEX IF NOT EXISTS idx_listening_daily_day ON user_listening_daily(day, seconds DESC);
	`

	if _, err := DB.Exec(createTableQuery); err != nil {
		return fmt.Errorf("ошибка создания таблиц: %w", err)
	}

	// Миграция: добавляем колонку normalized_email для защиты от накрутки через email-алиасы
	var hasNormalizedEmail int
	_ = DB.QueryRow("SELECT COUNT(*) FROM pragma_table_info('users') WHERE name='normalized_email'").Scan(&hasNormalizedEmail)
	if hasNormalizedEmail == 0 {
		_, _ = DB.Exec("ALTER TABLE users ADD COLUMN normalized_email TEXT DEFAULT ''")
		_, _ = DB.Exec("CREATE INDEX IF NOT EXISTS idx_users_normalized_email ON users(normalized_email)")
		_, _ = DB.Exec("UPDATE users SET normalized_email = LOWER(email) WHERE normalized_email = '' OR normalized_email IS NULL")
	}

	// Миграция: расширение users для display_name и avatar_url
	var hasDisplayName int
	_ = DB.QueryRow("SELECT COUNT(*) FROM pragma_table_info('users') WHERE name='display_name'").Scan(&hasDisplayName)
	if hasDisplayName == 0 {
		_, _ = DB.Exec("ALTER TABLE users ADD COLUMN display_name TEXT DEFAULT ''")
		_, _ = DB.Exec("ALTER TABLE users ADD COLUMN avatar_url TEXT DEFAULT ''")
		_, _ = DB.Exec("UPDATE users SET display_name = username WHERE display_name = '' OR display_name IS NULL")
	}

	// Миграция: счётчик секунд прослушивания для рейтинга слушателей
	var hasListeningSeconds int
	_ = DB.QueryRow("SELECT COUNT(*) FROM pragma_table_info('users') WHERE name='listening_seconds'").Scan(&hasListeningSeconds)
	if hasListeningSeconds == 0 {
		_, _ = DB.Exec("ALTER TABLE users ADD COLUMN listening_seconds INTEGER NOT NULL DEFAULT 0")
	}

	// Миграция: расширение user_profiles для анкет поиска пар Tinder-формата
	var hasGender int
	_ = DB.QueryRow("SELECT COUNT(*) FROM pragma_table_info('user_profiles') WHERE name='gender'").Scan(&hasGender)
	if hasGender == 0 {
		_, _ = DB.Exec("ALTER TABLE user_profiles ADD COLUMN gender TEXT DEFAULT ''")
		_, _ = DB.Exec("ALTER TABLE user_profiles ADD COLUMN target_gender TEXT DEFAULT ''")
		_, _ = DB.Exec("ALTER TABLE user_profiles ADD COLUMN goal TEXT DEFAULT 'Слушать музыку вместе 🎧'")
		_, _ = DB.Exec("ALTER TABLE user_profiles ADD COLUMN photos_json TEXT DEFAULT '[]'")
		_, _ = DB.Exec("ALTER TABLE user_profiles ADD COLUMN is_active INTEGER DEFAULT 1")
	}

	// Миграция: поля бана пользователей для админ-панели
	var hasIsBanned int
	_ = DB.QueryRow("SELECT COUNT(*) FROM pragma_table_info('users') WHERE name='is_banned'").Scan(&hasIsBanned)
	if hasIsBanned == 0 {
		_, _ = DB.Exec("ALTER TABLE users ADD COLUMN is_banned INTEGER DEFAULT 0")
		_, _ = DB.Exec("ALTER TABLE users ADD COLUMN ban_reason TEXT DEFAULT ''")
		_, _ = DB.Exec("ALTER TABLE users ADD COLUMN banned_at TEXT DEFAULT ''")
	}

	// Миграция: время принудительного сброса сессий (Кик / Смена пароля / Бан)
	var hasSessionInvalidated int
	_ = DB.QueryRow("SELECT COUNT(*) FROM pragma_table_info('users') WHERE name='session_invalidated_at'").Scan(&hasSessionInvalidated)
	if hasSessionInvalidated == 0 {
		_, _ = DB.Exec("ALTER TABLE users ADD COLUMN session_invalidated_at INTEGER DEFAULT 0")
	}

	// Миграция: флаг подтверждения email (существующие аккаунты считаются подтверждёнными)
	var hasEmailVerified int
	_ = DB.QueryRow("SELECT COUNT(*) FROM pragma_table_info('users') WHERE name='email_verified'").Scan(&hasEmailVerified)
	if hasEmailVerified == 0 {
		_, _ = DB.Exec("ALTER TABLE users ADD COLUMN email_verified INTEGER DEFAULT 1")
	}

	// Миграция: био, баннер и градиент баннера на users для единого профиля
	var hasUserBanner int
	_ = DB.QueryRow("SELECT COUNT(*) FROM pragma_table_info('users') WHERE name='banner_url'").Scan(&hasUserBanner)
	if hasUserBanner == 0 {
		_, _ = DB.Exec("ALTER TABLE users ADD COLUMN bio TEXT DEFAULT ''")
		_, _ = DB.Exec("ALTER TABLE users ADD COLUMN banner_url TEXT DEFAULT ''")
		_, _ = DB.Exec("ALTER TABLE users ADD COLUMN banner_grad INTEGER DEFAULT 0")
	}

	// Миграция: мягкое удаление истории чата для отправителя/получателя
	var hasDeletedBySender int
	_ = DB.QueryRow("SELECT COUNT(*) FROM pragma_table_info('messages') WHERE name='deleted_by_sender'").Scan(&hasDeletedBySender)
	if hasDeletedBySender == 0 {
		_, _ = DB.Exec("ALTER TABLE messages ADD COLUMN deleted_by_sender INTEGER DEFAULT 0")
		_, _ = DB.Exec("ALTER TABLE messages ADD COLUMN deleted_by_recipient INTEGER DEFAULT 0")
	}

	// Очистка возможных мок-данных из swipes
	_, _ = DB.Exec("DELETE FROM swipes WHERE target_id LIKE 'mock_%' OR user_id LIKE 'mock_%'")

	_, _ = DB.Exec(`CREATE TABLE IF NOT EXISTS admin_settings (
		setting_key TEXT PRIMARY KEY,
		setting_val TEXT NOT NULL DEFAULT '',
		updated_at INTEGER NOT NULL
	)`)

	_, _ = DB.Exec(`CREATE TABLE IF NOT EXISTS deleted_users (
		user_id TEXT PRIMARY KEY,
		deleted_at INTEGER NOT NULL
	)`)

	_ = EnsureAIUsageMetricsTable(DB)
	return nil
}

func GetAdminSetting(key string) string {
	if DB == nil || strings.TrimSpace(key) == "" {
		return ""
	}
	var val string
	_ = DB.QueryRow("SELECT setting_val FROM admin_settings WHERE setting_key = ?", strings.TrimSpace(key)).Scan(&val)
	return strings.TrimSpace(val)
}

func InvalidateUserSessions(userID string) error {
	if DB == nil || strings.TrimSpace(userID) == "" {
		return nil
	}
	_, err := DB.Exec("UPDATE users SET session_invalidated_at = ? WHERE id = ?", time.Now().UnixMilli(), strings.TrimSpace(userID))
	return err
}

func GetUserSessionInvalidatedAt(userID string) int64 {
	if DB == nil || strings.TrimSpace(userID) == "" {
		return 0
	}
	var ts int64
	_ = DB.QueryRow("SELECT COALESCE(session_invalidated_at, 0) FROM users WHERE id = ?", strings.TrimSpace(userID)).Scan(&ts)
	return ts
}

func MarkUserDeleted(userID string) {
	if DB == nil || strings.TrimSpace(userID) == "" {
		return
	}
	_, _ = DB.Exec(
		`INSERT INTO deleted_users (user_id, deleted_at) VALUES (?, ?)
		 ON CONFLICT(user_id) DO UPDATE SET deleted_at = excluded.deleted_at`,
		strings.TrimSpace(userID), time.Now().Unix(),
	)
}

func IsUserDeleted(userID string) bool {
	if DB == nil || strings.TrimSpace(userID) == "" {
		return false
	}
	var cnt int
	if err := DB.QueryRow("SELECT COUNT(*) FROM deleted_users WHERE user_id = ?", strings.TrimSpace(userID)).Scan(&cnt); err != nil {
		return false
	}
	return cnt > 0
}

func SetAdminSetting(key, val string) error {
	if DB == nil || strings.TrimSpace(key) == "" {
		return fmt.Errorf("db unavailable")
	}
	k := strings.TrimSpace(key)
	v := strings.TrimSpace(val)
	if v == "" {
		_, err := DB.Exec("DELETE FROM admin_settings WHERE setting_key = ?", k)
		return err
	}
	_, err := DB.Exec(
		`INSERT INTO admin_settings (setting_key, setting_val, updated_at)
		 VALUES (?, ?, ?)
		 ON CONFLICT(setting_key) DO UPDATE SET setting_val = excluded.setting_val, updated_at = excluded.updated_at`,
		k, v, time.Now().Unix(),
	)
	return err
}

func IsUserBanned(userID string) (bool, string) {
	if DB == nil || strings.TrimSpace(userID) == "" {
		return false, ""
	}
	var banned int
	var reason string
	err := DB.QueryRow(
		"SELECT COALESCE(is_banned, 0), COALESCE(ban_reason, '') FROM users WHERE id = ?",
		strings.TrimSpace(userID),
	).Scan(&banned, &reason)
	if err != nil {
		return false, ""
	}
	return banned > 0, reason
}

func SetUserBanned(userID string, banned bool, reason string) error {
	if DB == nil || strings.TrimSpace(userID) == "" {
		return fmt.Errorf("invalid user")
	}
	flag := 0
	bannedAt := ""
	cleanReason := strings.TrimSpace(reason)
	if banned {
		flag = 1
		bannedAt = time.Now().UTC().Format(time.RFC3339)
		if cleanReason == "" {
			cleanReason = "Нарушение правил MusicMatch"
		}
	} else {
		cleanReason = ""
	}
	res, err := DB.Exec(
		"UPDATE users SET is_banned = ?, ban_reason = ?, banned_at = ? WHERE id = ?",
		flag, cleanReason, bannedAt, strings.TrimSpace(userID),
	)
	if err != nil {
		return err
	}
	if aff, _ := res.RowsAffected(); aff == 0 {
		return fmt.Errorf("пользователь не найден")
	}
	return nil
}

func DeleteUserCompletely(userID string) error {
	if DB == nil || strings.TrimSpace(userID) == "" {
		return fmt.Errorf("invalid user")
	}
	uid := strings.TrimSpace(userID)
	tx, err := DB.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()

	_, _ = tx.Exec("DELETE FROM playlist_tracks WHERE playlist_id IN (SELECT id FROM playlists WHERE user_id = ?)", uid)
	for _, q := range []string{
		"DELETE FROM playlists WHERE user_id = ?",
		"DELETE FROM liked_tracks WHERE user_id = ?",
		"DELETE FROM user_profiles WHERE user_id = ?",
		"DELETE FROM swipes WHERE user_id = ? OR target_id = ?",
		"DELETE FROM matches WHERE user1_id = ? OR user2_id = ?",
		"DELETE FROM messages WHERE sender_id = ? OR recipient_id = ?",
		"DELETE FROM telegram_links WHERE user_id = ?",
		"DELETE FROM discord_links WHERE user_id = ?",
	} {
		if strings.Count(q, "?") == 2 {
			_, _ = tx.Exec(q, uid, uid)
		} else {
			_, _ = tx.Exec(q, uid)
		}
	}

	res, err := tx.Exec("DELETE FROM users WHERE id = ?", uid)
	if err != nil {
		return err
	}
	if aff, _ := res.RowsAffected(); aff == 0 {
		return fmt.Errorf("пользователь не найден")
	}
	return tx.Commit()
}

// GetCachedStreamURL возвращает прямой URL аудиопотока из БД, если он ещё не истёк
func GetCachedStreamURL(videoID string) (string, bool) {
	if DB == nil {
		return "", false
	}
	now := time.Now().Unix()
	var url string
	var expiresAt int64
	err := DB.QueryRow("SELECT direct_url, expires_at FROM stream_cache WHERE video_id = ?", videoID).Scan(&url, &expiresAt)
	if err != nil {
		return "", false
	}
	if expiresAt <= now {
		// Истёкший кеш
		return "", false
	}
	return url, true
}

// SetCachedStreamURL сохраняет прямой URL в БД
func SetCachedStreamURL(videoID, directURL string, expiresAt int64) {
	if DB == nil || videoID == "" || directURL == "" {
		return
	}
	_, _ = DB.Exec(
		"INSERT INTO stream_cache (video_id, direct_url, expires_at) VALUES (?, ?, ?) ON CONFLICT(video_id) DO UPDATE SET direct_url = excluded.direct_url, expires_at = excluded.expires_at",
		videoID, directURL, expiresAt,
	)
}

// DeleteCachedStreamURL удаляет протухший или нерабочий URL из БД
func DeleteCachedStreamURL(videoID string) {
	if DB == nil || videoID == "" {
		return
	}
	_, _ = DB.Exec("DELETE FROM stream_cache WHERE video_id = ?", videoID)
}

// LoadValidStreamCache загружает все активные кешированные ссылки в память при старте
func LoadValidStreamCache(now int64) map[string]struct {
	URL       string
	ExpiresAt int64
} {
	result := make(map[string]struct {
		URL       string
		ExpiresAt int64
	})
	if DB == nil {
		return result
	}
	rows, err := DB.Query("SELECT video_id, direct_url, expires_at FROM stream_cache WHERE expires_at > ?", now)
	if err != nil {
		return result
	}
	defer rows.Close()

	for rows.Next() {
		var id, url string
		var exp int64
		if err := rows.Scan(&id, &url, &exp); err == nil {
			result[id] = struct {
				URL       string
				ExpiresAt int64
			}{URL: url, ExpiresAt: exp}
		}
	}
	return result
}

// ============================================================
// ИНТЕРФЕЙСЫ ХРАНИЛИЩ (для масштабирования на PostgreSQL / Redis)
// ============================================================

// MessageStore определяет контракт хранения и доставки офлайн-сообщений
type MessageStore interface {
	SaveMessage(id, senderID, recipientID, payload, timestamp string, isDelivered int) error
	GetUndeliveredMessages(recipientID string) ([]struct {
		ID        string
		SenderID  string
		ToID      string
		Payload   string
		Timestamp string
	}, error)
	MarkDelivered(ids []string) error
}

// SQLiteMessageStore реализует MessageStore поверх SQLite (или любой SQL БД)
type SQLiteMessageStore struct{}

var DefaultMessageStore MessageStore = &SQLiteMessageStore{}

func (s *SQLiteMessageStore) SaveMessage(id, senderID, recipientID, payload, timestamp string, isDelivered int) error {
	if DB == nil || id == "" {
		return nil
	}
	_, err := DB.Exec(
		"INSERT INTO messages (id, sender_id, recipient_id, payload, timestamp, is_delivered) VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO NOTHING",
		id, senderID, recipientID, payload, timestamp, isDelivered,
	)
	return err
}

func (s *SQLiteMessageStore) GetUndeliveredMessages(recipientID string) ([]struct {
	ID        string
	SenderID  string
	ToID      string
	Payload   string
	Timestamp string
}, error) {
	if DB == nil {
		return nil, nil
	}
	rows, err := DB.Query(
		"SELECT id, sender_id, recipient_id, payload, timestamp FROM messages WHERE recipient_id = ? AND is_delivered = 0 ORDER BY timestamp ASC LIMIT 200",
		recipientID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var list []struct {
		ID        string
		SenderID  string
		ToID      string
		Payload   string
		Timestamp string
	}
	for rows.Next() {
		var item struct {
			ID        string
			SenderID  string
			ToID      string
			Payload   string
			Timestamp string
		}
		if err := rows.Scan(&item.ID, &item.SenderID, &item.ToID, &item.Payload, &item.Timestamp); err == nil {
			list = append(list, item)
		}
	}
	return list, nil
}

func (s *SQLiteMessageStore) MarkDelivered(ids []string) error {
	if DB == nil || len(ids) == 0 {
		return nil
	}
	for _, id := range ids {
		_, _ = DB.Exec("UPDATE messages SET is_delivered = 1 WHERE id = ?", id)
	}
	return nil
}

// ============================================================
// TELEGRAM BOT ПРИВЯЗКА АККАУНТОВ
// ============================================================

func CreateTelegramLinkToken(token, userID string, expiresAt int64) error {
	if DB == nil {
		return fmt.Errorf("DB not initialized")
	}
	_, _ = DB.Exec("DELETE FROM telegram_link_tokens WHERE expires_at < ?", time.Now().Unix())
	_, err := DB.Exec(
		"INSERT OR REPLACE INTO telegram_link_tokens (token, user_id, expires_at) VALUES (?, ?, ?)",
		token, userID, expiresAt,
	)
	return err
}

func ConsumeTelegramLinkToken(token string) (string, bool) {
	if DB == nil || token == "" {
		return "", false
	}

	tx, err := DB.Begin()
	if err != nil {
		return "", false
	}
	defer func() {
		_ = tx.Rollback()
	}()

	var userID string
	var exp int64
	if err := tx.QueryRow(
		"SELECT user_id, expires_at FROM telegram_link_tokens WHERE token = ?",
		token,
	).Scan(&userID, &exp); err != nil {
		return "", false
	}

	res, err := tx.Exec("DELETE FROM telegram_link_tokens WHERE token = ?", token)
	if err != nil {
		return "", false
	}
	affected, err := res.RowsAffected()
	if err != nil || affected == 0 {
		return "", false
	}
	if err := tx.Commit(); err != nil {
		return "", false
	}
	if time.Now().Unix() > exp {
		return "", false
	}
	return userID, true
}

func SaveTelegramLink(userID string, chatID int64, tgUsername string) error {
	if DB == nil {
		return fmt.Errorf("DB not initialized")
	}
	_, err := DB.Exec(
		`INSERT INTO telegram_links (user_id, chat_id, tg_username, linked_at)
		 VALUES (?, ?, ?, CURRENT_TIMESTAMP)
		 ON CONFLICT(user_id) DO UPDATE SET chat_id = excluded.chat_id, tg_username = excluded.tg_username, linked_at = CURRENT_TIMESTAMP`,
		userID, chatID, tgUsername,
	)
	return err
}

func GetTelegramLink(userID string) (int64, string, bool) {
	if DB == nil || userID == "" {
		return 0, "", false
	}
	var chatID int64
	var tgUsername string
	err := DB.QueryRow(
		"SELECT chat_id, COALESCE(tg_username, '') FROM telegram_links WHERE user_id = ?",
		userID,
	).Scan(&chatID, &tgUsername)
	if err != nil || chatID == 0 {
		return 0, "", false
	}
	return chatID, tgUsername, true
}

func DeleteTelegramLink(userID string) error {
	if DB == nil || userID == "" {
		return nil
	}
	_, err := DB.Exec("DELETE FROM telegram_links WHERE user_id = ?", userID)
	return err
}

func GetTelegramLinkWithMeta(userID string) (int64, string, string, bool) {
	if DB == nil || userID == "" {
		return 0, "", "", false
	}
	var chatID int64
	var tgUsername, linkedAt string
	err := DB.QueryRow(
		"SELECT chat_id, COALESCE(tg_username, ''), COALESCE(linked_at, '') FROM telegram_links WHERE user_id = ?",
		userID,
	).Scan(&chatID, &tgUsername, &linkedAt)
	if err != nil || chatID == 0 {
		return 0, "", "", false
	}
	return chatID, tgUsername, linkedAt, true
}

func GetTelegramLinkByChatID(chatID int64) (string, string, string, bool) {
	if DB == nil || chatID == 0 {
		return "", "", "", false
	}
	var userID, username, linkedAt string
	err := DB.QueryRow(
		"SELECT t.user_id, COALESCE(u.username, ''), COALESCE(t.linked_at, '') FROM telegram_links t LEFT JOIN users u ON u.id = t.user_id WHERE t.chat_id = ? LIMIT 1",
		chatID,
	).Scan(&userID, &username, &linkedAt)
	if err != nil || userID == "" {
		return "", "", "", false
	}
	return userID, username, linkedAt, true
}

func DeleteTelegramLinkByChatID(chatID int64) error {
	if DB == nil || chatID == 0 {
		return nil
	}
	_, err := DB.Exec("DELETE FROM telegram_links WHERE chat_id = ?", chatID)
	return err
}

func GetUsernameByID(userID string) string {
	if DB == nil || userID == "" {
		return ""
	}
	var username string
	_ = DB.QueryRow("SELECT COALESCE(username, '') FROM users WHERE id = ?", userID).Scan(&username)
	return username
}

func GetTelegramCachedFileID(videoID string) string {
	if DB == nil || videoID == "" {
		return ""
	}
	var fileID string
	_ = DB.QueryRow("SELECT file_id FROM telegram_audio_cache WHERE video_id = ?", videoID).Scan(&fileID)
	return fileID
}

func SaveTelegramCachedFileID(videoID, fileID string) {
	if DB == nil || videoID == "" || fileID == "" {
		return
	}
	_, _ = DB.Exec(
		`INSERT INTO telegram_audio_cache (video_id, file_id, updated_at)
		 VALUES (?, ?, CURRENT_TIMESTAMP)
		 ON CONFLICT(video_id) DO UPDATE SET file_id = excluded.file_id, updated_at = CURRENT_TIMESTAMP`,
		videoID, fileID,
	)
}

func DeleteTelegramCachedFileID(videoID string) {
	if DB == nil || videoID == "" {
		return
	}
	_, _ = DB.Exec("DELETE FROM telegram_audio_cache WHERE video_id = ?", videoID)
}

// ============================================================
// DISCORD BOT ПРИВЯЗКА АККАУНТОВ
// ============================================================

func CreateDiscordLinkToken(code, userID string, expiresAt int64) error {
	if DB == nil {
		return fmt.Errorf("DB not initialized")
	}
	normCode := strings.ToUpper(strings.TrimSpace(code))
	uid := strings.TrimSpace(userID)
	if normCode == "" || uid == "" {
		return fmt.Errorf("code and userID must not be empty")
	}
	_, _ = DB.Exec("DELETE FROM discord_link_tokens WHERE expires_at <= ?", time.Now().Unix())
	_, err := DB.Exec(
		"INSERT OR REPLACE INTO discord_link_tokens (code, user_id, expires_at) VALUES (?, ?, ?)",
		normCode, uid, expiresAt,
	)
	return err
}

func ConsumeDiscordLinkToken(code string) (userID string, ok bool) {
	if DB == nil {
		return "", false
	}
	normCode := strings.ToUpper(strings.TrimSpace(code))
	if normCode == "" {
		return "", false
	}

	tx, err := DB.Begin()
	if err != nil {
		return "", false
	}
	defer func() {
		_ = tx.Rollback()
	}()

	var uid string
	var expiresAt int64
	if err := tx.QueryRow(
		"SELECT user_id, expires_at FROM discord_link_tokens WHERE code = ?",
		normCode,
	).Scan(&uid, &expiresAt); err != nil {
		return "", false
	}

	res, err := tx.Exec("DELETE FROM discord_link_tokens WHERE code = ?", normCode)
	if err != nil {
		return "", false
	}
	affected, err := res.RowsAffected()
	if err != nil || affected == 0 {
		return "", false
	}

	if err := tx.Commit(); err != nil {
		return "", false
	}

	if expiresAt <= time.Now().Unix() {
		return "", false
	}
	return uid, true
}

func SaveDiscordLink(userID, discordUserID, discordUsername, guildID, guildName string) error {
	if DB == nil {
		return fmt.Errorf("DB not initialized")
	}
	uid := strings.TrimSpace(userID)
	duid := strings.TrimSpace(discordUserID)
	if uid == "" || duid == "" {
		return fmt.Errorf("userID and discordUserID must not be empty")
	}

	tx, err := DB.Begin()
	if err != nil {
		return err
	}
	defer func() {
		_ = tx.Rollback()
	}()

	if _, err := tx.Exec(
		"DELETE FROM discord_links WHERE discord_user_id = ? AND user_id != ?",
		duid, uid,
	); err != nil {
		return err
	}

	if _, err := tx.Exec(
		`INSERT INTO discord_links (user_id, discord_user_id, discord_username, guild_id, guild_name, linked_at)
		 VALUES (?, ?, ?, ?, ?, CURRENT_TIMESTAMP)
		 ON CONFLICT(user_id) DO UPDATE SET
		     discord_user_id = excluded.discord_user_id,
		     discord_username = excluded.discord_username,
		     guild_id = excluded.guild_id,
		     guild_name = excluded.guild_name,
		     linked_at = CURRENT_TIMESTAMP`,
		uid, duid, strings.TrimSpace(discordUsername), strings.TrimSpace(guildID), strings.TrimSpace(guildName),
	); err != nil {
		return err
	}

	return tx.Commit()
}

func GetDiscordLink(userID string) (discordUserID, discordUsername, guildID, guildName, linkedAt string, ok bool) {
	if DB == nil || strings.TrimSpace(userID) == "" {
		return "", "", "", "", "", false
	}
	err := DB.QueryRow(
		`SELECT discord_user_id, COALESCE(discord_username, ''), COALESCE(guild_id, ''), COALESCE(guild_name, ''), COALESCE(linked_at, '')
		 FROM discord_links WHERE user_id = ?`,
		strings.TrimSpace(userID),
	).Scan(&discordUserID, &discordUsername, &guildID, &guildName, &linkedAt)
	if err != nil || discordUserID == "" {
		return "", "", "", "", "", false
	}
	return discordUserID, discordUsername, guildID, guildName, linkedAt, true
}

func GetDiscordLinkByDiscordID(discordUserID string) (userID, discordUsername string, ok bool) {
	if DB == nil || strings.TrimSpace(discordUserID) == "" {
		return "", "", false
	}
	err := DB.QueryRow(
		`SELECT user_id, COALESCE(discord_username, '')
		 FROM discord_links WHERE discord_user_id = ?`,
		strings.TrimSpace(discordUserID),
	).Scan(&userID, &discordUsername)
	if err != nil || userID == "" {
		return "", "", false
	}
	return userID, discordUsername, true
}

func DeleteDiscordLink(userID string) error {
	if DB == nil || strings.TrimSpace(userID) == "" {
		return nil
	}
	_, err := DB.Exec("DELETE FROM discord_links WHERE user_id = ?", strings.TrimSpace(userID))
	return err
}

func DeleteDiscordLinkByDiscordID(discordUserID string) error {
	if DB == nil || strings.TrimSpace(discordUserID) == "" {
		return nil
	}
	_, err := DB.Exec("DELETE FROM discord_links WHERE discord_user_id = ?", strings.TrimSpace(discordUserID))
	return err
}

// GetAllPlaylistTrackIDs возвращает уникальные track_id (и video_id/id из track_json) из всех плейлистов.
func GetAllPlaylistTrackIDs() []string {
	if DB == nil {
		return nil
	}
	rows, err := DB.Query("SELECT DISTINCT track_id, track_json FROM playlist_tracks")
	if err != nil {
		return nil
	}
	defer rows.Close()

	seen := make(map[string]struct{})
	add := func(id string) {
		id = strings.TrimSpace(id)
		if id == "" {
			return
		}
		seen[id] = struct{}{}
	}

	for rows.Next() {
		var tid, tjson string
		if err := rows.Scan(&tid, &tjson); err != nil {
			continue
		}
		add(tid)
		if tjson != "" {
			var m struct {
				ID      string `json:"id"`
				VideoID string `json:"video_id"`
			}
			if json.Unmarshal([]byte(tjson), &m) == nil {
				add(m.ID)
				add(m.VideoID)
			}
		}
	}

	out := make([]string, 0, len(seen))
	for id := range seen {
		out = append(out, id)
	}
	return out
}
