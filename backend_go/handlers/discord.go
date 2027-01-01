package handlers

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/models"

	"github.com/google/uuid"
)

const (
	discordHeartbeatTTL   = 45 * time.Second
	discordCommandMaxAge  = 30 * time.Second
	discordLinkCodeTTLSec = 600
	discordMaxPlaylist    = 100
	discordCodeAlphabet   = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789" // 32 chars (no 0/O/1/I)
)

var (
	discordAckTimeout   = 20 * time.Second
	discordLongPollWait = 15 * time.Second
)

var discordAllowedControlActions = map[string]struct{}{
	"pause":    {},
	"resume":   {},
	"skip":     {},
	"previous": {},
	"stop":     {},
	"leave":    {},
	"shuffle":  {},
	"loop":     {},
	"volume":   {},
}

// DiscordNowPlaying представляет текущий трек в голосовом канале Discord
type DiscordNowPlaying struct {
	VideoID         string `json:"video_id"`
	Title           string `json:"title"`
	Artist          string `json:"artist"`
	ThumbnailURL    string `json:"thumbnail_url"`
	DurationSeconds int    `json:"duration_seconds"`
}

// DiscordVoiceSession представляет состояние голосовой сессии пользователя в Discord
type DiscordVoiceSession struct {
	InVoice         bool               `json:"in_voice"`
	GuildID         string             `json:"guild_id"`
	GuildName       string             `json:"guild_name"`
	ChannelName     string             `json:"channel_name"`
	NowPlaying      *DiscordNowPlaying `json:"now_playing"`
	Paused          bool               `json:"paused"`
	Volume          int                `json:"volume"`
	LoopMode        string             `json:"loop_mode"`
	QueueLength     int                `json:"queue_length"`
	PositionSeconds int                `json:"position_seconds"`
}

// DiscordTrackPayload представляет трек в запросах и командах к Discord-боту
type DiscordTrackPayload struct {
	VideoID         string `json:"video_id"`
	Title           string `json:"title"`
	Artist          string `json:"artist"`
	ThumbnailURL    string `json:"thumbnail_url"`
	DurationSeconds int    `json:"duration_seconds"`
	Source          string `json:"source"`
}

// DiscordCommand представляет команду в очереди к Discord-боту
type DiscordCommand struct {
	ID            string                `json:"id"`
	Type          string                `json:"type"`
	DiscordUserID string                `json:"discord_user_id"`
	Track         *DiscordTrackPayload  `json:"track,omitempty"`
	PlayNow       *bool                 `json:"play_now,omitempty"`
	PlaylistName  string                `json:"playlist_name,omitempty"`
	Tracks        []DiscordTrackPayload `json:"tracks,omitempty"`
	Action        string                `json:"action,omitempty"`
	Value         string                `json:"value,omitempty"`
	createdAt     time.Time             `json:"-"`
}

type discordAckResult struct {
	OK      bool
	Message string
}

type discordBridgeState struct {
	mu            sync.RWMutex
	botID         string
	botUsername   string
	inviteURL     string
	guildCount    int
	lastHeartbeat time.Time
	voiceSessions map[string]DiscordVoiceSession

	cmdMu      sync.Mutex
	cmdQueue   []DiscordCommand
	cmdNotify  chan struct{}
	ackWaiters map[string]chan discordAckResult
}

var discordBridge = newDiscordBridgeState()

func newDiscordBridgeState() *discordBridgeState {
	return &discordBridgeState{
		voiceSessions: make(map[string]DiscordVoiceSession),
		ackWaiters:    make(map[string]chan discordAckResult),
	}
}

func resetDiscordBridgeForTest() {
	discordBridge.mu.Lock()
	discordBridge.botID = ""
	discordBridge.botUsername = ""
	discordBridge.inviteURL = ""
	discordBridge.guildCount = 0
	discordBridge.lastHeartbeat = time.Time{}
	discordBridge.voiceSessions = make(map[string]DiscordVoiceSession)
	discordBridge.mu.Unlock()

	discordBridge.cmdMu.Lock()
	discordBridge.cmdQueue = nil
	if discordBridge.cmdNotify != nil {
		close(discordBridge.cmdNotify)
		discordBridge.cmdNotify = nil
	}
	discordBridge.ackWaiters = make(map[string]chan discordAckResult)
	discordBridge.cmdMu.Unlock()
}

func writeDiscordJSON(w http.ResponseWriter, statusCode int, payload interface{}) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(statusCode)
	_ = json.NewEncoder(w).Encode(payload)
}

func writeDiscordError(w http.ResponseWriter, statusCode int, message string) {
	writeDiscordJSON(w, statusCode, map[string]string{
		"error": message,
	})
}

func buildDiscordInviteURL(clientID string) string {
	cid := strings.TrimSpace(clientID)
	if cid == "" {
		return ""
	}
	return fmt.Sprintf(
		"https://discord.com/oauth2/authorize?client_id=%s&permissions=36785152&scope=bot%%20applications.commands",
		cid,
	)
}

func verifyDiscordInternalSecret(r *http.Request) bool {
	expected := strings.TrimSpace(os.Getenv("DISCORD_INTERNAL_SECRET"))
	if expected == "" {
		return false
	}
	provided := strings.TrimSpace(r.Header.Get("X-Discord-Bot-Secret"))
	if provided == "" {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(provided), []byte(expected)) == 1
}

func generateDiscordLinkCode() (string, error) {
	buf := make([]byte, 6)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	out := make([]byte, 6)
	for i := range buf {
		out[i] = discordCodeAlphabet[int(buf[i])&31]
	}
	return "MM-" + string(out), nil
}

func getDiscordBotSnapshot(discordUserID string) (botOnline bool, botID, botUsername, inviteURL string, voice DiscordVoiceSession) {
	clientID := strings.TrimSpace(os.Getenv("DISCORD_CLIENT_ID"))

	discordBridge.mu.RLock()
	botOnline = !discordBridge.lastHeartbeat.IsZero() && time.Since(discordBridge.lastHeartbeat) <= discordHeartbeatTTL
	botID = discordBridge.botID
	botUsername = discordBridge.botUsername
	inviteURL = strings.TrimSpace(discordBridge.inviteURL)
	if botOnline && discordUserID != "" {
		if sess, ok := discordBridge.voiceSessions[discordUserID]; ok {
			voice = sess
			if sess.NowPlaying != nil {
				npCopy := *sess.NowPlaying
				voice.NowPlaying = &npCopy
			}
		}
	}
	discordBridge.mu.RUnlock()

	if inviteURL == "" {
		if clientID != "" {
			inviteURL = buildDiscordInviteURL(clientID)
		} else if botID != "" {
			inviteURL = buildDiscordInviteURL(botID)
		}
	}
	return botOnline, botID, botUsername, inviteURL, voice
}

func isDiscordBotOnline() bool {
	discordBridge.mu.RLock()
	online := !discordBridge.lastHeartbeat.IsZero() && time.Since(discordBridge.lastHeartbeat) <= discordHeartbeatTTL
	discordBridge.mu.RUnlock()
	return online
}

// pruneExpiredCommandsLocked удаляет команды старше discordCommandMaxAge (вызывать под cmdMu)
func (s *discordBridgeState) pruneExpiredCommandsLocked(now time.Time) {
	if len(s.cmdQueue) == 0 {
		return
	}
	kept := s.cmdQueue[:0]
	for _, cmd := range s.cmdQueue {
		if now.Sub(cmd.createdAt) <= discordCommandMaxAge {
			kept = append(kept, cmd)
		}
	}
	s.cmdQueue = kept
}

func enqueueDiscordCommandAndWait(ctx context.Context, cmd DiscordCommand) (ack discordAckResult, acked bool, ctxErr error) {
	if cmd.ID == "" {
		cmd.ID = uuid.New().String()
	}
	if cmd.createdAt.IsZero() {
		cmd.createdAt = time.Now()
	}

	ackCh := make(chan discordAckResult, 1)

	discordBridge.cmdMu.Lock()
	discordBridge.pruneExpiredCommandsLocked(time.Now())
	discordBridge.cmdQueue = append(discordBridge.cmdQueue, cmd)
	discordBridge.ackWaiters[cmd.ID] = ackCh
	if discordBridge.cmdNotify != nil {
		close(discordBridge.cmdNotify)
		discordBridge.cmdNotify = nil
	}
	discordBridge.cmdMu.Unlock()

	defer func() {
		discordBridge.cmdMu.Lock()
		delete(discordBridge.ackWaiters, cmd.ID)
		discordBridge.cmdMu.Unlock()
	}()

	timer := time.NewTimer(discordAckTimeout)
	defer timer.Stop()

	select {
	case res := <-ackCh:
		return res, true, nil
	case <-timer.C:
		return discordAckResult{}, false, nil
	case <-ctx.Done():
		discordBridge.cmdMu.Lock()
		removeQueuedDiscordCommandLocked(cmd.ID)
		discordBridge.cmdMu.Unlock()
		return discordAckResult{}, false, ctx.Err()
	}
}

func removeQueuedDiscordCommandLocked(id string) {
	if id == "" || len(discordBridge.cmdQueue) == 0 {
		return
	}
	kept := discordBridge.cmdQueue[:0]
	for _, queued := range discordBridge.cmdQueue {
		if queued.ID != id {
			kept = append(kept, queued)
		}
	}
	discordBridge.cmdQueue = kept
}

func drainDiscordCommands() []DiscordCommand {
	discordBridge.cmdMu.Lock()
	defer discordBridge.cmdMu.Unlock()

	discordBridge.pruneExpiredCommandsLocked(time.Now())
	if len(discordBridge.cmdQueue) == 0 {
		return []DiscordCommand{}
	}
	cmds := make([]DiscordCommand, len(discordBridge.cmdQueue))
	copy(cmds, discordBridge.cmdQueue)
	discordBridge.cmdQueue = nil
	return cmds
}

func waitForDiscordCommands(ctx context.Context) ([]DiscordCommand, bool) {
	discordBridge.cmdMu.Lock()
	discordBridge.pruneExpiredCommandsLocked(time.Now())
	if len(discordBridge.cmdQueue) > 0 {
		cmds := make([]DiscordCommand, len(discordBridge.cmdQueue))
		copy(cmds, discordBridge.cmdQueue)
		discordBridge.cmdQueue = nil
		discordBridge.cmdMu.Unlock()
		return cmds, true
	}
	if discordBridge.cmdNotify == nil {
		discordBridge.cmdNotify = make(chan struct{})
	}
	notifyCh := discordBridge.cmdNotify
	discordBridge.cmdMu.Unlock()

	timer := time.NewTimer(discordLongPollWait)
	defer timer.Stop()

	select {
	case <-notifyCh:
		return drainDiscordCommands(), true
	case <-timer.C:
		return drainDiscordCommands(), true
	case <-ctx.Done():
		return nil, false
	}
}

// ============================================================
// PUBLIC JWT ENDPOINTS
// ============================================================

// GET /discord/status
func DiscordStatusHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}
	userID := extractBearerUserID(r)
	if userID == "" {
		writeDiscordError(w, http.StatusUnauthorized, "Требуется авторизация")
		return
	}

	discordUserID, discordUsername, guildID, guildName, linkedAt, linked := db.GetDiscordLink(userID)
	botOnline, botID, botUsername, inviteURL, voice := getDiscordBotSnapshot(discordUserID)

	configured := strings.TrimSpace(os.Getenv("DISCORD_INTERNAL_SECRET")) != "" ||
		strings.TrimSpace(os.Getenv("DISCORD_CLIENT_ID")) != "" ||
		botOnline

	writeDiscordJSON(w, http.StatusOK, map[string]interface{}{
		"configured":       configured,
		"bot_online":       botOnline,
		"bot_username":     botUsername,
		"bot_id":           botID,
		"invite_url":       inviteURL,
		"linked":           linked,
		"discord_user_id":  discordUserID,
		"discord_username": discordUsername,
		"guild_id":         guildID,
		"guild_name":       guildName,
		"linked_at":        linkedAt,
		"voice":            voice,
	})
}

// POST /discord/link | DELETE /discord/link
func DiscordLinkHandler(w http.ResponseWriter, r *http.Request) {
	userID := extractBearerUserID(r)
	if userID == "" {
		writeDiscordError(w, http.StatusUnauthorized, "Требуется авторизация")
		return
	}

	if r.Method == http.MethodDelete {
		if err := db.DeleteDiscordLink(userID); err != nil {
			writeDiscordError(w, http.StatusInternalServerError, "Не удалось отвязать Discord")
			return
		}
		writeDiscordJSON(w, http.StatusOK, map[string]bool{"ok": true})
		return
	}

	if r.Method != http.MethodPost {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}

	code, err := generateDiscordLinkCode()
	if err != nil {
		writeDiscordError(w, http.StatusInternalServerError, "Не удалось сгенерировать код привязки")
		return
	}
	expiresAt := time.Now().Unix() + discordLinkCodeTTLSec
	if err := db.CreateDiscordLinkToken(code, userID, expiresAt); err != nil {
		writeDiscordError(w, http.StatusInternalServerError, "Не удалось сохранить код привязки")
		return
	}

	_, _, botUsername, inviteURL, _ := getDiscordBotSnapshot("")
	writeDiscordJSON(w, http.StatusOK, map[string]interface{}{
		"code":               code,
		"command":            "/link " + code,
		"expires_in_seconds": discordLinkCodeTTLSec,
		"bot_username":       botUsername,
		"invite_url":         inviteURL,
	})
}

// POST /discord/play
func DiscordPlayHandler(w http.ResponseWriter, r *http.Request) {
	RecordActiveEvent("discord", extractBearerUserID(r), "", "", "discord: play", r.RemoteAddr, r.UserAgent())
	if r.Method != http.MethodPost {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}
	userID := extractBearerUserID(r)
	if userID == "" {
		writeDiscordError(w, http.StatusUnauthorized, "Требуется авторизация")
		return
	}

	discordUserID, _, _, _, _, linked := db.GetDiscordLink(userID)
	if !linked {
		writeDiscordError(w, http.StatusBadRequest, "Discord не привязан. Привяжите аккаунт в Профиле.")
		return
	}

	if !isDiscordBotOnline() {
		writeDiscordError(w, http.StatusServiceUnavailable, "Discord-бот сейчас не в сети. Попробуйте через пару секунд.")
		return
	}

	var req struct {
		VideoID         string `json:"video_id"`
		Title           string `json:"title"`
		Artist          string `json:"artist"`
		ThumbnailURL    string `json:"thumbnail_url"`
		DurationSeconds int    `json:"duration_seconds"`
		Source          string `json:"source"`
		PlayNow         bool   `json:"play_now"`
	}
	if err := decodeJSONLimited(w, r, &req, 16*1024); err != nil {
		writeDiscordError(w, http.StatusBadRequest, "Некорректный JSON")
		return
	}

	videoID := strings.TrimSpace(req.VideoID)
	if videoID == "" {
		writeDiscordError(w, http.StatusBadRequest, "Не указан video_id")
		return
	}

	playNow := req.PlayNow
	cmd := DiscordCommand{
		ID:            uuid.New().String(),
		Type:          "play",
		DiscordUserID: discordUserID,
		Track: &DiscordTrackPayload{
			VideoID:         videoID,
			Title:           strings.TrimSpace(req.Title),
			Artist:          strings.TrimSpace(req.Artist),
			ThumbnailURL:    strings.TrimSpace(req.ThumbnailURL),
			DurationSeconds: req.DurationSeconds,
			Source:          strings.TrimSpace(req.Source),
		},
		PlayNow:   &playNow,
		createdAt: time.Now(),
	}

	ack, acked, ctxErr := enqueueDiscordCommandAndWait(r.Context(), cmd)
	if ctxErr != nil {
		return
	}
	if !acked {
		writeDiscordError(w, http.StatusGatewayTimeout, "Discord-бот не ответил вовремя. Попробуйте ещё раз.")
		return
	}
	if !ack.OK {
		msg := strings.TrimSpace(ack.Message)
		if msg == "" {
			msg = "Не удалось включить трек в Discord"
		}
		writeDiscordError(w, http.StatusBadRequest, msg)
		return
	}

	writeDiscordJSON(w, http.StatusOK, map[string]interface{}{
		"ok":      true,
		"message": ack.Message,
	})
}

// POST /discord/play-playlist
func DiscordPlayPlaylistHandler(w http.ResponseWriter, r *http.Request) {
	RecordActiveEvent("discord", extractBearerUserID(r), "", "", "discord: play-playlist", r.RemoteAddr, r.UserAgent())
	if r.Method != http.MethodPost {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}
	userID := extractBearerUserID(r)
	if userID == "" {
		writeDiscordError(w, http.StatusUnauthorized, "Требуется авторизация")
		return
	}

	var req struct {
		Name   string                `json:"name"`
		Tracks []DiscordTrackPayload `json:"tracks"`
	}
	if err := decodeJSONLimited(w, r, &req, 256*1024); err != nil {
		writeDiscordError(w, http.StatusBadRequest, "Некорректный JSON")
		return
	}

	valid := make([]DiscordTrackPayload, 0, min(len(req.Tracks), discordMaxPlaylist))
	for _, t := range req.Tracks {
		t.VideoID = strings.TrimSpace(t.VideoID)
		if t.VideoID == "" {
			continue
		}
		t.Title = strings.TrimSpace(t.Title)
		t.Artist = strings.TrimSpace(t.Artist)
		t.ThumbnailURL = strings.TrimSpace(t.ThumbnailURL)
		t.Source = strings.TrimSpace(t.Source)
		valid = append(valid, t)
		if len(valid) >= discordMaxPlaylist {
			break
		}
	}
	if len(valid) == 0 {
		writeDiscordError(w, http.StatusBadRequest, "Плейлист пуст — нечего включать")
		return
	}

	discordUserID, _, _, _, _, linked := db.GetDiscordLink(userID)
	if !linked {
		writeDiscordError(w, http.StatusBadRequest, "Discord не привязан. Привяжите аккаунт в Профиле.")
		return
	}

	if !isDiscordBotOnline() {
		writeDiscordError(w, http.StatusServiceUnavailable, "Discord-бот сейчас не в сети. Попробуйте через пару секунд.")
		return
	}

	playlistName := strings.TrimSpace(req.Name)
	if playlistName == "" {
		playlistName = "Плейлист MusicMatch"
	}

	cmd := DiscordCommand{
		ID:            uuid.New().String(),
		Type:          "play_playlist",
		DiscordUserID: discordUserID,
		PlaylistName:  playlistName,
		Tracks:        valid,
		createdAt:     time.Now(),
	}

	ack, acked, ctxErr := enqueueDiscordCommandAndWait(r.Context(), cmd)
	if ctxErr != nil {
		return
	}
	if !acked {
		writeDiscordError(w, http.StatusGatewayTimeout, "Discord-бот не ответил вовремя. Попробуйте ещё раз.")
		return
	}
	if !ack.OK {
		msg := strings.TrimSpace(ack.Message)
		if msg == "" {
			msg = "Не удалось включить плейлист в Discord"
		}
		writeDiscordError(w, http.StatusBadRequest, msg)
		return
	}

	writeDiscordJSON(w, http.StatusOK, map[string]interface{}{
		"ok":      true,
		"message": ack.Message,
		"queued":  len(valid),
	})
}

// POST /discord/control
func DiscordControlHandler(w http.ResponseWriter, r *http.Request) {
	RecordActiveEvent("discord", extractBearerUserID(r), "", "", "discord: control", r.RemoteAddr, r.UserAgent())
	if r.Method != http.MethodPost {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}
	userID := extractBearerUserID(r)
	if userID == "" {
		writeDiscordError(w, http.StatusUnauthorized, "Требуется авторизация")
		return
	}

	var req struct {
		Action string `json:"action"`
		Value  string `json:"value"`
	}
	if err := decodeJSONLimited(w, r, &req, 8*1024); err != nil {
		writeDiscordError(w, http.StatusBadRequest, "Некорректный JSON")
		return
	}

	action := strings.ToLower(strings.TrimSpace(req.Action))
	if _, ok := discordAllowedControlActions[action]; !ok {
		writeDiscordError(w, http.StatusBadRequest, "Недопустимая команда управления")
		return
	}

	discordUserID, _, _, _, _, linked := db.GetDiscordLink(userID)
	if !linked {
		writeDiscordError(w, http.StatusBadRequest, "Discord не привязан. Привяжите аккаунт в Профиле.")
		return
	}

	if !isDiscordBotOnline() {
		writeDiscordError(w, http.StatusServiceUnavailable, "Discord-бот сейчас не в сети. Попробуйте через пару секунд.")
		return
	}

	cmd := DiscordCommand{
		ID:            uuid.New().String(),
		Type:          "control",
		DiscordUserID: discordUserID,
		Action:        action,
		Value:         strings.TrimSpace(req.Value),
		createdAt:     time.Now(),
	}

	ack, acked, ctxErr := enqueueDiscordCommandAndWait(r.Context(), cmd)
	if ctxErr != nil {
		return
	}
	if !acked {
		writeDiscordError(w, http.StatusGatewayTimeout, "Discord-бот не ответил вовремя. Попробуйте ещё раз.")
		return
	}
	if !ack.OK {
		msg := strings.TrimSpace(ack.Message)
		if msg == "" {
			msg = "Не удалось выполнить команду управления"
		}
		writeDiscordError(w, http.StatusBadRequest, msg)
		return
	}

	writeDiscordJSON(w, http.StatusOK, map[string]interface{}{
		"ok":      true,
		"message": ack.Message,
	})
}

// ============================================================
// INTERNAL BOT-BRIDGE ENDPOINTS
// ============================================================

// POST /discord/internal/heartbeat
func DiscordInternalHeartbeatHandler(w http.ResponseWriter, r *http.Request) {
	RecordActiveEvent("discord", extractBearerUserID(r), "", "", "discord-bot: heartbeat", r.RemoteAddr, r.UserAgent())
	if !verifyDiscordInternalSecret(r) {
		writeDiscordError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if r.Method != http.MethodPost {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}

	var req struct {
		BotID         string                         `json:"bot_id"`
		BotUsername   string                         `json:"bot_username"`
		InviteURL     string                         `json:"invite_url"`
		GuildCount    int                            `json:"guild_count"`
		VoiceSessions map[string]DiscordVoiceSession `json:"voice_sessions"`
	}
	if err := decodeJSONLimited(w, r, &req, 256*1024); err != nil {
		writeDiscordError(w, http.StatusBadRequest, "Некорректный JSON")
		return
	}

	sessions := make(map[string]DiscordVoiceSession, len(req.VoiceSessions))
	for duid, sess := range req.VoiceSessions {
		key := strings.TrimSpace(duid)
		if key == "" {
			continue
		}
		if sess.NowPlaying != nil {
			npCopy := *sess.NowPlaying
			sess.NowPlaying = &npCopy
		}
		sessions[key] = sess
	}

	discordBridge.mu.Lock()
	discordBridge.botID = strings.TrimSpace(req.BotID)
	discordBridge.botUsername = strings.TrimSpace(req.BotUsername)
	discordBridge.inviteURL = strings.TrimSpace(req.InviteURL)
	discordBridge.guildCount = req.GuildCount
	discordBridge.voiceSessions = sessions
	discordBridge.lastHeartbeat = time.Now()
	discordBridge.mu.Unlock()

	writeDiscordJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

// POST /discord/internal/consume-link
func DiscordInternalConsumeLinkHandler(w http.ResponseWriter, r *http.Request) {
	if !verifyDiscordInternalSecret(r) {
		writeDiscordError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if r.Method != http.MethodPost {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}

	var req struct {
		Code            string `json:"code"`
		DiscordUserID   string `json:"discord_user_id"`
		DiscordUsername string `json:"discord_username"`
		GuildID         string `json:"guild_id"`
		GuildName       string `json:"guild_name"`
	}
	if err := decodeJSONLimited(w, r, &req, 16*1024); err != nil {
		writeDiscordError(w, http.StatusBadRequest, "Некорректный JSON")
		return
	}

	code := strings.TrimSpace(req.Code)
	discordUserID := strings.TrimSpace(req.DiscordUserID)
	if code == "" || discordUserID == "" {
		writeDiscordError(w, http.StatusBadRequest, "Не указан код или discord_user_id")
		return
	}

	userID, ok := db.ConsumeDiscordLinkToken(code)
	if !ok {
		writeDiscordError(w, http.StatusBadRequest, "Код недействителен или истёк")
		return
	}

	if err := db.SaveDiscordLink(
		userID,
		discordUserID,
		strings.TrimSpace(req.DiscordUsername),
		strings.TrimSpace(req.GuildID),
		strings.TrimSpace(req.GuildName),
	); err != nil {
		writeDiscordError(w, http.StatusInternalServerError, "Не удалось сохранить привязку Discord")
		return
	}

	username := db.GetUsernameByID(userID)
	writeDiscordJSON(w, http.StatusOK, map[string]interface{}{
		"ok":       true,
		"username": username,
	})
}

// POST /discord/internal/unlink
func DiscordInternalUnlinkHandler(w http.ResponseWriter, r *http.Request) {
	if !verifyDiscordInternalSecret(r) {
		writeDiscordError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if r.Method != http.MethodPost {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}

	var req struct {
		DiscordUserID string `json:"discord_user_id"`
	}
	if err := decodeJSONLimited(w, r, &req, 8*1024); err != nil {
		writeDiscordError(w, http.StatusBadRequest, "Некорректный JSON")
		return
	}

	discordUserID := strings.TrimSpace(req.DiscordUserID)
	if discordUserID == "" {
		writeDiscordError(w, http.StatusBadRequest, "Не указан discord_user_id")
		return
	}

	if err := db.DeleteDiscordLinkByDiscordID(discordUserID); err != nil {
		writeDiscordError(w, http.StatusInternalServerError, "Не удалось отвязать аккаунт")
		return
	}

	writeDiscordJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

// GET /discord/internal/commands
func DiscordInternalCommandsHandler(w http.ResponseWriter, r *http.Request) {
	if !verifyDiscordInternalSecret(r) {
		writeDiscordError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if r.Method != http.MethodGet {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}

	cmds, ok := waitForDiscordCommands(r.Context())
	if !ok {
		return
	}
	if cmds == nil {
		cmds = []DiscordCommand{}
	}

	writeDiscordJSON(w, http.StatusOK, map[string]interface{}{
		"commands": cmds,
	})
}

// POST /discord/internal/commands/ack
func DiscordInternalCommandsAckHandler(w http.ResponseWriter, r *http.Request) {
	if !verifyDiscordInternalSecret(r) {
		writeDiscordError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if r.Method != http.MethodPost {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}

	var req struct {
		ID      string `json:"id"`
		OK      bool   `json:"ok"`
		Message string `json:"message"`
	}
	if err := decodeJSONLimited(w, r, &req, 16*1024); err != nil {
		writeDiscordError(w, http.StatusBadRequest, "Некорректный JSON")
		return
	}

	cmdID := strings.TrimSpace(req.ID)
	if cmdID != "" {
		discordBridge.cmdMu.Lock()
		ch, exists := discordBridge.ackWaiters[cmdID]
		if exists {
			delete(discordBridge.ackWaiters, cmdID)
		}
		discordBridge.cmdMu.Unlock()

		if exists {
			select {
			case ch <- discordAckResult{OK: req.OK, Message: req.Message}:
			default:
			}
		}
	}

	writeDiscordJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

// GET /discord/internal/user-likes?discord_user_id=...
func DiscordInternalUserLikesHandler(w http.ResponseWriter, r *http.Request) {
	if !verifyDiscordInternalSecret(r) {
		writeDiscordError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if r.Method != http.MethodGet {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}

	discordUserID := strings.TrimSpace(r.URL.Query().Get("discord_user_id"))
	if discordUserID == "" {
		writeDiscordError(w, http.StatusBadRequest, "Не указан discord_user_id")
		return
	}

	userID, discordUsername, linked := db.GetDiscordLinkByDiscordID(discordUserID)
	if !linked {
		writeDiscordError(w, http.StatusNotFound, "Аккаунт MusicMatch не привязан")
		return
	}
	if db.DB == nil {
		writeDiscordError(w, http.StatusInternalServerError, "База данных недоступна")
		return
	}

	rows, err := db.DB.Query(
		`SELECT track_json FROM liked_tracks WHERE user_id = ? ORDER BY created_at DESC LIMIT 25`,
		userID,
	)
	if err != nil {
		writeDiscordError(w, http.StatusInternalServerError, "Ошибка чтения лайков")
		return
	}
	defer rows.Close()

	tracks := make([]models.Track, 0)
	for rows.Next() {
		var raw string
		if err := rows.Scan(&raw); err != nil {
			continue
		}
		var t models.Track
		if err := json.Unmarshal([]byte(raw), &t); err == nil {
			if t.VideoID == "" {
				t.VideoID = t.ID
			}
			if t.ID == "" {
				t.ID = t.VideoID
			}
			if t.ID != "" {
				tracks = append(tracks, t)
			}
		}
	}

	username := db.GetUsernameByID(userID)
	if username == "" {
		username = discordUsername
	}

	writeDiscordJSON(w, http.StatusOK, map[string]interface{}{
		"linked":   true,
		"username": username,
		"tracks":   tracks,
	})
}

// GET /discord/internal/user-playlists?discord_user_id=...
func DiscordInternalUserPlaylistsHandler(w http.ResponseWriter, r *http.Request) {
	if !verifyDiscordInternalSecret(r) {
		writeDiscordError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if r.Method != http.MethodGet {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}

	discordUserID := strings.TrimSpace(r.URL.Query().Get("discord_user_id"))
	if discordUserID == "" {
		writeDiscordError(w, http.StatusBadRequest, "Не указан discord_user_id")
		return
	}

	userID, discordUsername, linked := db.GetDiscordLinkByDiscordID(discordUserID)
	if !linked {
		writeDiscordError(w, http.StatusNotFound, "Аккаунт MusicMatch не привязан")
		return
	}
	if db.DB == nil {
		writeDiscordError(w, http.StatusInternalServerError, "База данных недоступна")
		return
	}

	rows, err := db.DB.Query(
		`SELECT id, name, COALESCE(description, ''), COALESCE(cover_color, '#5E5CE6') FROM playlists WHERE user_id = ? ORDER BY updated_at DESC LIMIT 100`,
		userID,
	)
	if err != nil {
		writeDiscordError(w, http.StatusInternalServerError, "Ошибка загрузки плейлистов")
		return
	}

	type discordPlaylistItem struct {
		ID          string         `json:"id"`
		Name        string         `json:"name"`
		Description string         `json:"description"`
		CoverColor  string         `json:"cover_color"`
		Tracks      []models.Track `json:"tracks"`
	}

	playlists := make([]discordPlaylistItem, 0)
	for rows.Next() {
		var p discordPlaylistItem
		if err := rows.Scan(&p.ID, &p.Name, &p.Description, &p.CoverColor); err != nil {
			continue
		}
		p.Tracks = make([]models.Track, 0)
		playlists = append(playlists, p)
	}
	rows.Close()

	// Загружаем треки каждого плейлиста после закрытия rows (DB.SetMaxOpenConns(1))
	for i := range playlists {
		tRows, err := db.DB.Query(
			`SELECT track_json FROM playlist_tracks WHERE playlist_id = ? ORDER BY position ASC, added_at DESC LIMIT 100`,
			playlists[i].ID,
		)
		if err != nil {
			continue
		}
		for tRows.Next() {
			var raw string
			if err := tRows.Scan(&raw); err != nil {
				continue
			}
			var t models.Track
			if err := json.Unmarshal([]byte(raw), &t); err == nil {
				if t.VideoID == "" {
					t.VideoID = t.ID
				}
				if t.ID == "" {
					t.ID = t.VideoID
				}
				if t.ID != "" {
					playlists[i].Tracks = append(playlists[i].Tracks, t)
				}
			}
		}
		tRows.Close()
	}

	username := db.GetUsernameByID(userID)
	if username == "" {
		username = discordUsername
	}

	writeDiscordJSON(w, http.StatusOK, map[string]interface{}{
		"linked":    true,
		"username":  username,
		"playlists": playlists,
	})
}

// POST /discord/internal/user-playlists/create
func DiscordInternalCreatePlaylistHandler(w http.ResponseWriter, r *http.Request) {
	if !verifyDiscordInternalSecret(r) {
		writeDiscordError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if r.Method != http.MethodPost {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}
	var req struct {
		DiscordUserID string `json:"discord_user_id"`
		Name          string `json:"name"`
		Description   string `json:"description"`
		CoverColor    string `json:"cover_color"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(&req); err != nil {
		writeDiscordError(w, http.StatusBadRequest, "Некорректный JSON")
		return
	}
	userID, _, linked := db.GetDiscordLinkByDiscordID(strings.TrimSpace(req.DiscordUserID))
	if !linked {
		writeDiscordError(w, http.StatusNotFound, "Аккаунт MusicMatch не привязан")
		return
	}
	name := sanitizeServerPayload(req.Name)
	if len(name) == 0 {
		writeDiscordError(w, http.StatusBadRequest, "Название плейлиста обязательно")
		return
	}
	if len(name) > 100 {
		name = name[:100]
	}
	desc := sanitizeServerPayload(req.Description)
	if len(desc) > 300 {
		desc = desc[:300]
	}
	color := sanitizeCoverColor(req.CoverColor)
	if db.DB == nil {
		writeDiscordError(w, http.StatusInternalServerError, "База данных недоступна")
		return
	}
	id := uuid.New().String()
	now := time.Now().UTC().Format(time.RFC3339)
	if _, err := db.DB.Exec(
		`INSERT INTO playlists (id, user_id, name, description, cover_color, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?)`,
		id, userID, name, desc, color, now, now,
	); err != nil {
		writeDiscordError(w, http.StatusInternalServerError, "Ошибка создания плейлиста")
		return
	}
	writeDiscordJSON(w, http.StatusCreated, map[string]interface{}{
		"id":          id,
		"name":        name,
		"description": desc,
		"cover_color": color,
		"tracks":      []models.Track{},
	})
}

// POST /discord/internal/user-playlists/add-track
func DiscordInternalAddTrackToPlaylistHandler(w http.ResponseWriter, r *http.Request) {
	if !verifyDiscordInternalSecret(r) {
		writeDiscordError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if r.Method != http.MethodPost {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}
	var req struct {
		DiscordUserID string       `json:"discord_user_id"`
		PlaylistID    string       `json:"playlist_id"`
		Track         models.Track `json:"track"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(&req); err != nil {
		writeDiscordError(w, http.StatusBadRequest, "Некорректный JSON")
		return
	}
	userID, _, linked := db.GetDiscordLinkByDiscordID(strings.TrimSpace(req.DiscordUserID))
	if !linked {
		writeDiscordError(w, http.StatusNotFound, "Аккаунт MusicMatch не привязан")
		return
	}
	playlistID := strings.TrimSpace(req.PlaylistID)
	if playlistID == "" {
		writeDiscordError(w, http.StatusBadRequest, "Не указан playlist_id")
		return
	}
	if db.DB == nil {
		writeDiscordError(w, http.StatusInternalServerError, "База данных недоступна")
		return
	}
	var owner string
	if err := db.DB.QueryRow(`SELECT user_id FROM playlists WHERE id = ?`, playlistID).Scan(&owner); err != nil || owner != userID {
		writeDiscordError(w, http.StatusNotFound, "Плейлист не найден")
		return
	}
	track := req.Track
	tid := strings.TrimSpace(track.ID)
	if tid == "" {
		tid = strings.TrimSpace(track.VideoID)
	}
	if tid == "" {
		writeDiscordError(w, http.StatusBadRequest, "Не указан id трека")
		return
	}
	track.ID = tid
	if track.VideoID == "" {
		track.VideoID = tid
	}
	if track.Source == "" {
		if strings.HasPrefix(tid, "sc_") {
			track.Source = "soundcloud"
		} else {
			track.Source = "youtube"
		}
	}
	rawBytes, err := json.Marshal(track)
	if err != nil {
		writeDiscordError(w, http.StatusInternalServerError, "Ошибка сериализации трека")
		return
	}
	var maxPos int
	_ = db.DB.QueryRow(`SELECT COALESCE(MAX(position), -1) FROM playlist_tracks WHERE playlist_id = ?`, playlistID).Scan(&maxPos)
	now := time.Now().UTC().Format(time.RFC3339)
	if _, err := db.DB.Exec(
		`INSERT INTO playlist_tracks (playlist_id, track_id, track_json, position, added_at)
		 VALUES (?, ?, ?, ?, ?)
		 ON CONFLICT(playlist_id, track_id) DO UPDATE SET track_json = excluded.track_json`,
		playlistID, tid, string(rawBytes), maxPos+1, now,
	); err != nil {
		writeDiscordError(w, http.StatusInternalServerError, "Ошибка добавления трека")
		return
	}
	_, _ = db.DB.Exec(`UPDATE playlists SET updated_at = ? WHERE id = ? AND user_id = ?`, now, playlistID, userID)
	updated, ok := loadOwnedPlaylist(playlistID, userID)
	if !ok {
		writeDiscordJSON(w, http.StatusOK, map[string]interface{}{"ok": true})
		return
	}
	writeDiscordJSON(w, http.StatusOK, updated)
}

// POST /discord/internal/user-playlists/remove-track
func DiscordInternalRemoveTrackFromPlaylistHandler(w http.ResponseWriter, r *http.Request) {
	if !verifyDiscordInternalSecret(r) {
		writeDiscordError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if r.Method != http.MethodPost {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}
	var req struct {
		DiscordUserID string `json:"discord_user_id"`
		PlaylistID    string `json:"playlist_id"`
		TrackID       string `json:"track_id"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 32<<10)).Decode(&req); err != nil {
		writeDiscordError(w, http.StatusBadRequest, "Некорректный JSON")
		return
	}
	userID, _, linked := db.GetDiscordLinkByDiscordID(strings.TrimSpace(req.DiscordUserID))
	if !linked {
		writeDiscordError(w, http.StatusNotFound, "Аккаунт MusicMatch не привязан")
		return
	}
	playlistID := strings.TrimSpace(req.PlaylistID)
	trackID := strings.TrimSpace(req.TrackID)
	if playlistID == "" || trackID == "" {
		writeDiscordError(w, http.StatusBadRequest, "playlist_id и track_id обязательны")
		return
	}
	if db.DB == nil {
		writeDiscordError(w, http.StatusInternalServerError, "База данных недоступна")
		return
	}
	var owner string
	if err := db.DB.QueryRow(`SELECT user_id FROM playlists WHERE id = ?`, playlistID).Scan(&owner); err != nil || owner != userID {
		writeDiscordError(w, http.StatusNotFound, "Плейлист не найден")
		return
	}
	now := time.Now().UTC().Format(time.RFC3339)
	_, _ = db.DB.Exec(`DELETE FROM playlist_tracks WHERE playlist_id = ? AND track_id = ?`, playlistID, trackID)
	_, _ = db.DB.Exec(`UPDATE playlists SET updated_at = ? WHERE id = ? AND user_id = ?`, now, playlistID, userID)
	updated, ok := loadOwnedPlaylist(playlistID, userID)
	if !ok {
		writeDiscordJSON(w, http.StatusOK, map[string]interface{}{"ok": true})
		return
	}
	writeDiscordJSON(w, http.StatusOK, updated)
}

// POST /discord/internal/user-playlists/delete
func DiscordInternalDeletePlaylistHandler(w http.ResponseWriter, r *http.Request) {
	if !verifyDiscordInternalSecret(r) {
		writeDiscordError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if r.Method != http.MethodPost {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}
	var req struct {
		DiscordUserID string `json:"discord_user_id"`
		PlaylistID    string `json:"playlist_id"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 32<<10)).Decode(&req); err != nil {
		writeDiscordError(w, http.StatusBadRequest, "Некорректный JSON")
		return
	}
	userID, _, linked := db.GetDiscordLinkByDiscordID(strings.TrimSpace(req.DiscordUserID))
	if !linked {
		writeDiscordError(w, http.StatusNotFound, "Аккаунт MusicMatch не привязан")
		return
	}
	playlistID := strings.TrimSpace(req.PlaylistID)
	if playlistID == "" {
		writeDiscordError(w, http.StatusBadRequest, "Не указан playlist_id")
		return
	}
	if db.DB == nil {
		writeDiscordError(w, http.StatusInternalServerError, "База данных недоступна")
		return
	}
	var owner string
	if err := db.DB.QueryRow(`SELECT user_id FROM playlists WHERE id = ?`, playlistID).Scan(&owner); err != nil || owner != userID {
		writeDiscordError(w, http.StatusNotFound, "Плейлист не найден")
		return
	}
	_, _ = db.DB.Exec(`DELETE FROM playlist_tracks WHERE playlist_id = ?`, playlistID)
	_, _ = db.DB.Exec(`DELETE FROM playlists WHERE id = ? AND user_id = ?`, playlistID, userID)
	writeDiscordJSON(w, http.StatusOK, map[string]interface{}{"ok": true})
}

type discordActivityToken struct {
	UserID    string
	ExpiresAt time.Time
}

var (
	activityTokensMu sync.Mutex
	activityTokens   = make(map[string]discordActivityToken)
)

const activityTokenTTL = 5 * time.Minute

func pruneActivityTokensLocked(now time.Time) {
	for k, v := range activityTokens {
		if now.After(v.ExpiresAt) {
			delete(activityTokens, k)
		}
	}
}

// POST /discord/internal/activity-token
// Выдаёт одноразовый 5-минутный токен для авто-входа в /activity под привязанным пользователем.
func DiscordInternalActivityTokenHandler(w http.ResponseWriter, r *http.Request) {
	if !verifyDiscordInternalSecret(r) {
		writeDiscordError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if r.Method != http.MethodPost {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}
	var req struct {
		DiscordUserID string `json:"discord_user_id"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10)).Decode(&req); err != nil {
		writeDiscordError(w, http.StatusBadRequest, "Некорректный JSON")
		return
	}
	userID, _, linked := db.GetDiscordLinkByDiscordID(strings.TrimSpace(req.DiscordUserID))
	if !linked {
		writeDiscordError(w, http.StatusNotFound, "Аккаунт MusicMatch не привязан")
		return
	}
	raw := make([]byte, 24)
	if _, err := rand.Read(raw); err != nil {
		writeDiscordError(w, http.StatusInternalServerError, "Ошибка генерации токена")
		return
	}
	tok := fmt.Sprintf("%x", raw)
	now := time.Now()
	activityTokensMu.Lock()
	pruneActivityTokensLocked(now)
	activityTokens[tok] = discordActivityToken{
		UserID:    userID,
		ExpiresAt: now.Add(activityTokenTTL),
	}
	activityTokensMu.Unlock()

	writeDiscordJSON(w, http.StatusOK, map[string]interface{}{
		"token":      tok,
		"username":   db.GetUsernameByID(userID),
		"expires_in": int(activityTokenTTL.Seconds()),
	})
}

// POST /discord/activity-exchange
// Одноразово обменивает токен из ссылки /activity#auth=... на полноценный JWT.
func DiscordActivityExchangeHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeDiscordError(w, http.StatusMethodNotAllowed, "Метод не поддерживается")
		return
	}
	var req struct {
		Token string `json:"token"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10)).Decode(&req); err != nil {
		writeDiscordError(w, http.StatusBadRequest, "Некорректный JSON")
		return
	}
	tok := strings.TrimSpace(req.Token)
	if tok == "" {
		writeDiscordError(w, http.StatusBadRequest, "Токен не указан")
		return
	}
	now := time.Now()
	activityTokensMu.Lock()
	pruneActivityTokensLocked(now)
	entry, ok := activityTokens[tok]
	if ok {
		delete(activityTokens, tok)
	}
	activityTokensMu.Unlock()

	if !ok || now.After(entry.ExpiresAt) {
		writeDiscordError(w, http.StatusUnauthorized, "Ссылка устарела или уже использована. Вызовите /menu снова.")
		return
	}
	if db.IsUserDeleted(entry.UserID) {
		writeDiscordError(w, http.StatusUnauthorized, "Аккаунт удалён.")
		return
	}
	if banned, _ := db.IsUserBanned(entry.UserID); banned {
		writeDiscordError(w, http.StatusForbidden, "Аккаунт заблокирован.")
		return
	}

	var email, username string
	if db.DB != nil {
		_ = db.DB.QueryRow(`SELECT COALESCE(email, ''), COALESCE(username, '') FROM users WHERE id = ?`, entry.UserID).Scan(&email, &username)
	}
	if username == "" {
		username = db.GetUsernameByID(entry.UserID)
	}
	jwtStr, err := createToken(entry.UserID, email)
	if err != nil {
		writeDiscordError(w, http.StatusInternalServerError, "Ошибка выпуска сессии")
		return
	}
	writeDiscordJSON(w, http.StatusOK, map[string]interface{}{
		"token": jwtStr,
		"user": map[string]interface{}{
			"id":       entry.UserID,
			"username": username,
			"email":    email,
		},
	})
}
