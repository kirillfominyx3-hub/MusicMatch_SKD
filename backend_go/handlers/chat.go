package handlers

import (
	"database/sql"
	"encoding/json"
	"log"
	"net/http"
	"strings"
	"sync"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/models"

	"github.com/gorilla/websocket"
)

var upgrader = websocket.Upgrader{
	CheckOrigin: func(r *http.Request) bool {
		origin := r.Header.Get("Origin")
		if origin == "" {
			return true // Разрешаем non-browser клиентам (мобильные, десктоп, CLI)
		}
		return IsOriginAllowed(origin)
	},
	ReadBufferSize:  4096,
	WriteBufferSize: 4096,
}

// Client представляет активное подключение пользователя
type Client struct {
	UserID   string
	Conn     *websocket.Conn
	Send     chan []byte
	isClosed bool
	mu       sync.Mutex
}

// SafeSend отправляет сообщение в канал Send, предотвращая panic: send on closed channel и зависания
func (c *Client) SafeSend(data []byte) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.isClosed {
		return false
	}
	select {
	case c.Send <- data:
		return true
	default:
		return false
	}
}

// Close безопасно закрывает канал и сетевое соединение клиента
func (c *Client) Close() {
	c.mu.Lock()
	defer c.mu.Unlock()
	if !c.isClosed {
		c.isClosed = true
		close(c.Send)
		if c.Conn != nil {
			c.Conn.Close()
		}
	}
}

// RealtimeBroker определяет интерфейс брокера чата (локальный Hub или Redis Pub/Sub)
type RealtimeBroker interface {
	Register(client *Client)
	Unregister(client *Client)
	UnregisterUser(userID string)
	SendToUser(msg models.WSMessage)
	IsOnline(userID string) bool
}

// Hub управляет всеми подключениями и ретрансляцией (поддерживает несколько устройств на одного пользователя)
type Hub struct {
	sync.RWMutex
	clients map[string]map[*Client]struct{}
	pending map[string][]models.WSMessage // Временный буфер для мгновенных событий (typing/bot)
	store   db.MessageStore
}

var ChatHub = &Hub{
	clients: make(map[string]map[*Client]struct{}),
	pending: make(map[string][]models.WSMessage),
	store:   db.DefaultMessageStore,
}

// Подключение пользователя: регистрирует сессию (поддержка нескольких вкладок/устройств)
func (h *Hub) Register(client *Client) {
	h.Lock()
	if h.clients[client.UserID] == nil {
		h.clients[client.UserID] = make(map[*Client]struct{})
	}
	h.clients[client.UserID][client] = struct{}{}
	pendingMsgs := h.pending[client.UserID]
	delete(h.pending, client.UserID)
	activeCount := len(h.clients)
	h.Unlock()

	log.Printf("[Chat] Пользователь подключен: %s (всего онлайн: %d)", client.UserID, activeCount)

	// Доставляем ожидающие сообщения из персистентного хранилища (SQLite / PostgreSQL)
	deliveredSet := make(map[string]bool)
	if h.store != nil {
		undelivered, err := h.store.GetUndeliveredMessages(client.UserID)
		if err == nil && len(undelivered) > 0 {
			var deliveredIDs []string
			for _, item := range undelivered {
				msg := models.WSMessage{
					Type:      "message",
					ID:        item.ID,
					From:      item.SenderID,
					To:        item.ToID,
					Payload:   item.Payload,
					Timestamp: item.Timestamp,
				}
				data, err := json.Marshal(msg)
				if err == nil && client.SafeSend(data) {
					deliveredIDs = append(deliveredIDs, item.ID)
					deliveredSet[item.ID] = true
				}
			}
			_ = h.store.MarkDelivered(deliveredIDs)
		}
	}

	// Доставляем транзиентные сообщения из буфера, если они ещё не были доставлены из БД
	if len(pendingMsgs) > 0 {
		for _, msg := range pendingMsgs {
			if msg.ID != "" && deliveredSet[msg.ID] {
				continue
			}
			data, err := json.Marshal(msg)
			if err == nil {
				client.SafeSend(data)
			}
		}
	}
}

// Отключение конкретного клиентского сокета (не затрагивает другие устройства того же пользователя)
func (h *Hub) Unregister(client *Client) {
	if client == nil {
		return
	}
	h.Lock()
	defer h.Unlock()
	if set, ok := h.clients[client.UserID]; ok {
		if _, exists := set[client]; exists {
			delete(set, client)
			client.Close()
			if len(set) == 0 {
				delete(h.clients, client.UserID)
			}
			log.Printf("[Chat] Сессия отключена: %s (всего онлайн: %d)", client.UserID, len(h.clients))
		}
	}
}

// OnlineStats возвращает число уникальных онлайн-пользователей и открытых WebSocket-соединений
func (h *Hub) OnlineStats() (users int, connections int) {
	h.RLock()
	defer h.RUnlock()
	users = len(h.clients)
	for _, set := range h.clients {
		connections += len(set)
	}
	return users, connections
}

// UnregisterUser отключает все сессии пользователя по UserID
func (h *Hub) UnregisterUser(userID string) {
	h.Lock()
	defer h.Unlock()
	if set, ok := h.clients[userID]; ok {
		for client := range set {
			client.Close()
		}
		delete(h.clients, userID)
		log.Printf("[Chat] Пользователь отключен по ID: %s (всего онлайн: %d)", userID, len(h.clients))
	}
}

// ForceLogoutUser мгновенно отправляет клиенту сигнал force_logout и закрывает все его WebSocket-сессии
func (h *Hub) ForceLogoutUser(userID, reason string) {
	if strings.TrimSpace(reason) == "" {
		reason = "Ваша сессия завершена администратором"
	}
	payload, _ := json.Marshal(map[string]string{
		"type":    "force_logout",
		"payload": reason,
	})

	h.RLock()
	set := h.clients[userID]
	recipients := make([]*Client, 0, len(set))
	for c := range set {
		recipients = append(recipients, c)
	}
	h.RUnlock()

	for _, c := range recipients {
		_ = c.SafeSend(payload)
	}
	if len(recipients) > 0 {
		// Даём 80мс на отправку фрейма force_logout перед закрытием сокета
		time.Sleep(80 * time.Millisecond)
	}
	h.UnregisterUser(userID)
}

// Отправка сообщения получателю (на все его активные устройства)
func (h *Hub) SendToUser(msg models.WSMessage) {
	h.RLock()
	set := h.clients[msg.To]
	recipients := make([]*Client, 0, len(set))
	for c := range set {
		recipients = append(recipients, c)
	}
	h.RUnlock()

	data, err := json.Marshal(msg)
	if err != nil {
		return
	}

	deliveredInt := 0
	for _, recipient := range recipients {
		if recipient.SafeSend(data) {
			deliveredInt = 1
		} else {
			h.Unregister(recipient)
		}
	}

	// Сохраняем в постоянную базу данных через MessageStore (ON CONFLICT(id) DO NOTHING предотвращает подделку и перезапись истории)
	if h.store != nil && msg.Type == "message" && msg.ID != "" {
		if msg.Timestamp == "" {
			msg.Timestamp = time.Now().UTC().Format(time.RFC3339)
		}
		_ = h.store.SaveMessage(msg.ID, msg.From, msg.To, msg.Payload, msg.Timestamp, deliveredInt)
	}

	if deliveredInt == 0 && msg.Type == "message" {
		// Временный буфер (максимум 50 сообщений на пользователя; без создания спящих 24h горутин)
		h.Lock()
		if len(h.pending[msg.To]) < 50 {
			h.pending[msg.To] = append(h.pending[msg.To], msg)
		}
		h.Unlock()
	}
}

// Проверка онлайн-статуса
func (h *Hub) IsOnline(userID string) bool {
	h.RLock()
	defer h.RUnlock()
	return len(h.clients[userID]) > 0
}

type UserChatInfo struct {
	ID          string `json:"id"`
	Username    string `json:"username"`
	DisplayName string `json:"display_name,omitempty"`
	AvatarURL   string `json:"avatar_url,omitempty"`
	PublicKey   string `json:"public_key,omitempty"`
	IsOnline    bool   `json:"is_online"`
}

// GET /chat/users?q={search_query}
func ChatUsersHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")

	// Проверяем токен авторизации (строго Authorization: Bearer <token>)
	authHeader := r.Header.Get("Authorization")
	var tokenStr string
	if strings.HasPrefix(authHeader, "Bearer ") {
		tokenStr = strings.TrimPrefix(authHeader, "Bearer ")
	}

	if tokenStr == "" {
		sendJSONError(w, "Требуется авторизация для доступа к контактам", http.StatusUnauthorized)
		return
	}

	callerID := extractBearerUserID(r)
	if callerID == "" {
		sendJSONError(w, "Невалидный или отозванный токен", http.StatusUnauthorized)
		return
	}

	q := strings.TrimSpace(strings.TrimPrefix(r.URL.Query().Get("q"), "@"))

	var rows *sql.Rows
	var err error

	if q != "" {
		if len(q) < 2 {
			sendJSONError(w, "Поисковый запрос должен содержать минимум 2 символа", http.StatusBadRequest)
			return
		}
		// Экранируем специальные символы LIKE (% и _) для защиты от wildcard-инъекций
		escapedQ := strings.ReplaceAll(q, `\`, `\\`)
		escapedQ = strings.ReplaceAll(escapedQ, `%`, `\%`)
		escapedQ = strings.ReplaceAll(escapedQ, `_`, `\_`)
		pattern := "%" + escapedQ + "%"

		// Ищем ТОЛЬКО по юзернейму, НИКОГДА по email (защита от утечки PII)
		rows, err = db.DB.Query(
			"SELECT id, username, COALESCE(NULLIF(display_name, ''), username), COALESCE(avatar_url, ''), COALESCE(public_key, '') FROM users WHERE id != ? AND LOWER(username) LIKE LOWER(?) ESCAPE '\\' ORDER BY username ASC LIMIT 20",
			callerID, pattern,
		)
	} else {
		// Возвращаем только пользователей, с которыми есть история сообщений
		rows, err = db.DB.Query(`
			SELECT DISTINCT u.id, u.username, COALESCE(NULLIF(u.display_name, ''), u.username), COALESCE(u.avatar_url, ''), COALESCE(u.public_key, '') FROM users u
			WHERE u.id IN (
				SELECT sender_id FROM messages WHERE recipient_id = ?
				UNION
				SELECT recipient_id FROM messages WHERE sender_id = ?
			) AND u.id != ?
			ORDER BY u.username ASC LIMIT 50
		`, callerID, callerID, callerID)
	}

	if err != nil {
		log.Printf("[Chat] Ошибка получения пользователей: %v", err)
		sendJSONError(w, "Внутренняя ошибка сервера", http.StatusInternalServerError)
		return
	}
	defer rows.Close()

	users := make([]UserChatInfo, 0)
	for rows.Next() {
		var u UserChatInfo
		if err := rows.Scan(&u.ID, &u.Username, &u.DisplayName, &u.AvatarURL, &u.PublicKey); err == nil {
			u.IsOnline = ChatHub.IsOnline(u.ID)
			users = append(users, u)
		}
	}

	json.NewEncoder(w).Encode(users)
}

// GET /chat/status?user_id={id}
func ChatStatusHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")

	authHeader := r.Header.Get("Authorization")
	var tokenStr string
	if strings.HasPrefix(authHeader, "Bearer ") {
		tokenStr = strings.TrimPrefix(authHeader, "Bearer ")
	}

	if tokenStr == "" {
		sendJSONError(w, "Требуется авторизация (отсутствует токен)", http.StatusUnauthorized)
		return
	}

	if extractBearerUserID(r) == "" {
		sendJSONError(w, "Невалидный или отозванный токен", http.StatusUnauthorized)
		return
	}

	userID := r.URL.Query().Get("user_id")
	if userID == "" {
		sendJSONError(w, "Параметр user_id обязателен", http.StatusBadRequest)
		return
	}

	isOnline := ChatHub.IsOnline(userID)
	json.NewEncoder(w).Encode(map[string]interface{}{
		"user_id":   userID,
		"is_online": isOnline,
	})
}

type SyncMessageItem struct {
	ID        string `json:"id"`
	SenderID  string `json:"sender_id"`
	ToID      string `json:"to_id"`
	Payload   string `json:"payload"`
	Timestamp string `json:"timestamp"`
	Status    string `json:"status"`
}

// GET /chat/sync?me={user_id}&since={timestamp}
func ChatSyncHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")

	authHeader := r.Header.Get("Authorization")
	var tokenStr string
	if strings.HasPrefix(authHeader, "Bearer ") {
		tokenStr = strings.TrimPrefix(authHeader, "Bearer ")
	}

	if tokenStr == "" {
		sendJSONError(w, "Требуется авторизация (отсутствует токен)", http.StatusUnauthorized)
		return
	}

	callerID := extractBearerUserID(r)
	if callerID == "" {
		sendJSONError(w, "Невалидный или отозванный токен", http.StatusUnauthorized)
		return
	}

	// Защита от IDOR: если указан ?me=, он обязан совпадать с callerID из JWT токена
	me := r.URL.Query().Get("me")
	if me != "" && me != callerID {
		sendJSONError(w, "Доступ запрещен: идентификатор пользователя не совпадает с токеном", http.StatusForbidden)
		return
	}
	me = callerID

	since := r.URL.Query().Get("since")
	var rows *sql.Rows
	var err error

	if since != "" {
		rows, err = db.DB.Query(
			`SELECT id, sender_id, recipient_id, payload, timestamp, is_delivered
			 FROM messages
			 WHERE ((sender_id = ? AND COALESCE(deleted_by_sender, 0) = 0)
			     OR (recipient_id = ? AND COALESCE(deleted_by_recipient, 0) = 0))
			   AND timestamp > ?
			 ORDER BY timestamp ASC LIMIT 300`,
			me, me, since,
		)
	} else {
		rows, err = db.DB.Query(
			`SELECT id, sender_id, recipient_id, payload, timestamp, is_delivered
			 FROM messages
			 WHERE ((sender_id = ? AND COALESCE(deleted_by_sender, 0) = 0)
			     OR (recipient_id = ? AND COALESCE(deleted_by_recipient, 0) = 0))
			 ORDER BY timestamp ASC LIMIT 300`,
			me, me,
		)
	}

	if err != nil {
		log.Printf("[Chat] Ошибка синхронизации сообщений: %v", err)
		sendJSONError(w, "Внутренняя ошибка сервера", http.StatusInternalServerError)
		return
	}
	defer rows.Close()

	list := make([]SyncMessageItem, 0)
	for rows.Next() {
		var item SyncMessageItem
		var delivered int
		if err := rows.Scan(&item.ID, &item.SenderID, &item.ToID, &item.Payload, &item.Timestamp, &delivered); err == nil {
			if delivered == 1 {
				item.Status = "delivered"
			} else {
				item.Status = "sent"
			}
			list = append(list, item)
		}
	}

	json.NewEncoder(w).Encode(list)
}

type chatClearRequest struct {
	PeerID      string `json:"peer_id"`
	ForEveryone bool   `json:"for_everyone"`
}

// ChatClearHandler очищает историю переписки с указанным собеседником (только для себя или для обоих)
func ChatClearHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")

	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}

	authHeader := r.Header.Get("Authorization")
	var tokenStr string
	if strings.HasPrefix(authHeader, "Bearer ") {
		tokenStr = strings.TrimPrefix(authHeader, "Bearer ")
	}
	if tokenStr == "" {
		sendJSONError(w, "Требуется авторизация (отсутствует токен)", http.StatusUnauthorized)
		return
	}

	callerID := extractBearerUserID(r)
	if callerID == "" {
		sendJSONError(w, "Невалидный или отозванный токен", http.StatusUnauthorized)
		return
	}

	var req chatClearRequest
	if err := decodeJSONLimited(w, r, &req, 4096); err != nil {
		sendJSONError(w, "Некорректный JSON", http.StatusBadRequest)
		return
	}

	peerID := strings.TrimSpace(req.PeerID)
	if peerID == "" {
		sendJSONError(w, "peer_id обязателен", http.StatusBadRequest)
		return
	}

	var err error
	if db.DB != nil {
		if req.ForEveryone || peerID == "bot" {
			_, err = db.DB.Exec(
				`DELETE FROM messages
				 WHERE (sender_id = ? AND recipient_id = ?)
				    OR (sender_id = ? AND recipient_id = ?)`,
				callerID, peerID, peerID, callerID,
			)
		} else {
			_, err = db.DB.Exec(
				`UPDATE messages SET deleted_by_sender = 1
				 WHERE sender_id = ? AND recipient_id = ?`,
				callerID, peerID,
			)
			if err == nil {
				_, err = db.DB.Exec(
					`UPDATE messages SET deleted_by_recipient = 1
					 WHERE recipient_id = ? AND sender_id = ?`,
					callerID, peerID,
				)
			}
			if err == nil {
				_, _ = db.DB.Exec(
					`DELETE FROM messages
					 WHERE COALESCE(deleted_by_sender, 0) = 1
					   AND COALESCE(deleted_by_recipient, 0) = 1`,
				)
			}
		}
		if err != nil {
			log.Printf("[Chat] Ошибка очистки истории (%s <-> %s): %v", callerID, peerID, err)
			sendJSONError(w, "Ошибка очистки истории", http.StatusInternalServerError)
			return
		}
	}

	// Уведомляем собеседника в реальном времени, если история удалена для обоих
	if req.ForEveryone && ChatHub != nil && peerID != "bot" {
		ChatHub.SendToUser(models.WSMessage{
			Type: "chat_cleared",
			From: callerID,
			To:   peerID,
		})
	}

	json.NewEncoder(w).Encode(map[string]interface{}{
		"status":       "cleared",
		"peer_id":      peerID,
		"for_everyone": req.ForEveryone,
	})
}

func getBotReply(input string) string {
	lower := strings.ToLower(input)
	if strings.Contains(lower, "привет") || strings.Contains(lower, "здравствуй") || strings.Contains(lower, "хай") || strings.Contains(lower, "hello") || strings.Contains(lower, "hey") {
		return "Привет! Рад тебя слышать в MusicMatch 🎵 Твой чат работает на ультрабыстром Go WebSocket сервере! Как твоё настроение?"
	}
	if strings.Contains(lower, "дела") || strings.Contains(lower, "как ты") {
		return "Отлично! Слушаю треки и мгновенно пересылаю сообщения ⚡ А что сейчас играет у тебя?"
	}
	if strings.Contains(lower, "музык") || strings.Contains(lower, "песн") || strings.Contains(lower, "трек") || strings.Contains(lower, "посоветуй") {
		return "Попробуй заглянуть во вкладку «Поиск»! Мы как раз обновили поиск — теперь там исключительно студийные релизы из YouTube Music без лишних роликов 🎧"
	}
	if strings.Contains(lower, "рок") || strings.Contains(lower, "metal") || strings.Contains(lower, "queen") {
		return "Рок — это вечная классика! 🎸 Попробуй найти треки Queen во вкладке «Поиск»!"
	}
	if strings.Contains(lower, "рэп") || strings.Contains(lower, "хип") || strings.Contains(lower, "rap") {
		return "Отличный выбор битов! 🎤 В разделе «Знакомства» можно найти единомышленников по рэпу."
	}
	if strings.Contains(lower, "поп") || strings.Contains(lower, "pop") {
		return "Поп-хиты всегда поднимают настроение ✨ Загляни в блок настроения на главной странице!"
	}
	return "Сообщение доставлено мгновенно через Go WebSocket relay! ⚡ Можешь открыть второе окно браузера (Инкогнито), зарегистрировать второй аккаунт и переписываться в реальном времени между пользователями!"
}

// sanitizeServerPayload удаляет непечатные управляющие символы и нулевые байты
func sanitizeServerPayload(s string) string {
	var sb strings.Builder
	for _, r := range s {
		if r == '\n' || r == '\r' || r == '\t' {
			sb.WriteRune(r)
			continue
		}
		if (r >= 0 && r < 32) || (r >= 127 && r < 160) {
			continue
		}
		sb.WriteRune(r)
	}
	return strings.TrimSpace(sb.String())
}

// wsMessageLimiter реализует Token Bucket ограничение для каждого отдельного WebSocket соединения
type wsMessageLimiter struct {
	tokens     float64
	capacity   float64
	rate       float64
	lastUpdate time.Time
}

func newWSMessageLimiter(rate, capacity float64) *wsMessageLimiter {
	return &wsMessageLimiter{
		tokens:     capacity,
		capacity:   capacity,
		rate:       rate,
		lastUpdate: time.Now(),
	}
}

func (l *wsMessageLimiter) Allow() bool {
	now := time.Now()
	elapsed := now.Sub(l.lastUpdate).Seconds()
	l.tokens += elapsed * l.rate
	if l.tokens > l.capacity {
		l.tokens = l.capacity
	}
	l.lastUpdate = now
	if l.tokens >= 1.0 {
		l.tokens -= 1.0
		return true
	}
	return false
}

// WebSocket обработчик: поддерживает безопасный вход через JSON auth payload (без токена в URL!)
func WebSocketHandler(w http.ResponseWriter, r *http.Request) {
	conn, err := upgrader.Upgrade(w, r, nil)
	if err != nil {
		log.Printf("[Chat] Ошибка апгрейда WS: %v", err)
		return
	}

	var userID string

	// 1. Проверяем токен из query параметра ?token=... (для обратной совместимости)
	tokenStr := r.URL.Query().Get("token")
	if tokenStr != "" {
		if claims, err := VerifyToken(tokenStr); err == nil {
			sub, rejectReason := validateActiveTokenClaims(claims)
			if rejectReason != "" {
				conn.WriteJSON(map[string]string{"type": "force_logout", "payload": rejectReason})
				conn.Close()
				return
			}
			userID = sub
		}
	}

	// 2. Если токена нет в URL (безопасный режим без утечек в логах), требуем handshake сообщение
	conn.SetReadLimit(131072)
	if userID == "" {
		conn.SetReadDeadline(time.Now().Add(5 * time.Second))
		_, raw, err := conn.ReadMessage()
		if err != nil {
			conn.WriteJSON(map[string]string{"type": "auth_error", "message": "Таймаут ожидания авторизации"})
			conn.Close()
			return
		}
		var authMsg struct {
			Type  string `json:"type"`
			Token string `json:"token"`
		}
		if err := json.Unmarshal(raw, &authMsg); err != nil || authMsg.Type != "auth" || authMsg.Token == "" {
			conn.WriteJSON(map[string]string{"type": "auth_error", "message": "Требуется авторизация"})
			conn.Close()
			return
		}
		claims, err := VerifyToken(authMsg.Token)
		if err != nil {
			conn.WriteJSON(map[string]string{"type": "force_logout", "payload": "Сессия устарела. Войдите снова."})
			conn.Close()
			return
		}
		sub, rejectReason := validateActiveTokenClaims(claims)
		if rejectReason != "" {
			conn.WriteJSON(map[string]string{"type": "force_logout", "payload": rejectReason})
			conn.Close()
			return
		}
		if sub == "" {
			conn.WriteJSON(map[string]string{"type": "auth_error", "message": "Неверный идентификатор пользователя"})
			conn.Close()
			return
		}
		userID = sub
		// Подтверждаем клиенту успешную авторизацию
		conn.WriteJSON(map[string]string{"type": "auth_ok", "user_id": userID})
	}

	client := &Client{
		UserID: userID,
		Conn:   conn,
		Send:   make(chan []byte, 256),
	}

	ChatHub.Register(client)

	// Ограничитель частоты сообщений: 15 сообщений/сек с всплеском до 30
	msgLimiter := newWSMessageLimiter(15.0, 30.0)

	// Горутина записи сообщений в сокет
	go func() {
		defer func() {
			client.Close()
		}()
		for message := range client.Send {
			conn.SetWriteDeadline(time.Now().Add(10 * time.Second))
			if err := conn.WriteMessage(websocket.TextMessage, message); err != nil {
				return
			}
		}
	}()

	// Цикл чтения сообщений от клиента
	defer func() {
		ChatHub.Unregister(client)
		client.Close()
	}()

	conn.SetReadLimit(131072)
	conn.SetReadDeadline(time.Now().Add(60 * time.Second))
	conn.SetPongHandler(func(string) error {
		conn.SetReadDeadline(time.Now().Add(60 * time.Second))
		return nil
	})

	for {
		_, raw, err := conn.ReadMessage()
		if err != nil {
			break
		}
		conn.SetReadDeadline(time.Now().Add(60 * time.Second))

		var msg models.WSMessage
		if err := json.Unmarshal(raw, &msg); err != nil {
			continue
		}

		// Проверка частоты сообщений от данного соединения
		if !msgLimiter.Allow() {
			client.SafeSend([]byte(`{"type":"error","message":"Слишком много сообщений. Пожалуйста, подождите."}`))
			continue
		}

		switch msg.Type {
		case "message":
			msg.ID = sanitizeServerPayload(msg.ID)
			if msg.To == "" || msg.Payload == "" || msg.ID == "" || len(msg.ID) > 128 {
				continue
			}

			// Серверное ограничение длины сообщения (макс. 16000 символов для E2E-конвертов карточек/файлов)
			if len(msg.Payload) > 16000 {
				client.SafeSend([]byte(`{"type":"error","message":"Длина сообщения превышает лимит (макс. 16000 символов)"}`))
				continue
			}

			cleanedPayload := sanitizeServerPayload(msg.Payload)
			if cleanedPayload == "" {
				continue
			}
			msg.Payload = cleanedPayload

			timestamp := time.Now().UTC().Format(time.RFC3339)
			isDelivered := ChatHub.IsOnline(msg.To)

			// Ретранслируем получателю
			outgoing := models.WSMessage{
				Type:      "message",
				ID:        msg.ID,
				From:      userID,
				To:        msg.To,
				Payload:   msg.Payload,
				Timestamp: timestamp,
			}
			ChatHub.SendToUser(outgoing)

			// Подтверждение (ACK) отправителю
			status := "pending"
			if isDelivered || msg.To == "bot" {
				status = "delivered"
			}
			ack := models.WSMessage{
				Type:   "ack",
				ID:     msg.ID,
				Status: status,
			}
			ackData, _ := json.Marshal(ack)
			client.SafeSend(ackData)

			// Если сообщение боту — отвечаем через AI-прокси (с fallback на быстрые локальные ответы)
			if msg.To == "bot" {
				go handleBotMessage(userID, msg.Payload)
			}

		case "typing":
			if msg.To != "" {
				ChatHub.SendToUser(models.WSMessage{
					Type:     "typing",
					From:     userID,
					To:       msg.To,
					IsTyping: msg.IsTyping,
				})
			}

		case "ping":
			pongData, _ := json.Marshal(models.WSMessage{Type: "pong"})
			client.SafeSend(pongData)
		}
	}
}
