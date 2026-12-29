package handlers

import (
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"os"
	"regexp"
	"strings"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/models"

	"github.com/golang-jwt/jwt/v5"
	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
)

// AllowedOriginPatterns defines the strict CORS whitelist for web & WS
var AllowedOriginPatterns = []*regexp.Regexp{
	regexp.MustCompile(`^https://(www\.)?musicmatch\.bond$`),
	regexp.MustCompile(`^https://musicmatch\.gribocekgrib810\.workers\.dev$`),
	regexp.MustCompile(`^https://musicmatch\.iehsbsbjisjshbb\.workers\.dev$`),
	regexp.MustCompile(`^http://localhost(:[0-9]+)?$`),
	regexp.MustCompile(`^http://127\.0\.0\.1(:[0-9]+)?$`),
}

func IsOriginAllowed(origin string) bool {
	if origin == "" {
		return false
	}
	custom := strings.TrimSpace(os.Getenv("ALLOWED_ORIGIN"))
	if custom != "" && custom != "*" {
		for _, allowed := range strings.Split(custom, ",") {
			if strings.TrimSpace(allowed) == origin {
				return true
			}
		}
	}
	for _, pattern := range AllowedOriginPatterns {
		if pattern.MatchString(origin) {
			return true
		}
	}
	return false
}

func getJWTSecret() []byte {
	if secret := os.Getenv("JWT_SECRET"); secret != "" {
		return []byte(secret)
	}
	env := strings.ToLower(strings.TrimSpace(os.Getenv("ENV")))
	if env == "" {
		env = strings.ToLower(strings.TrimSpace(os.Getenv("APP_ENV")))
	}
	if env == "production" || env == "prod" {
		log.Fatal("[FATAL] JWT_SECRET environment variable must be set in production")
	}
	log.Println("[WARN] JWT_SECRET is not set; using insecure development fallback secret")
	return []byte("musicmatch-super-secret-key-change-in-production")
}

var jwtSecret = getJWTSecret()

// Предвычисленный bcrypt-хеш для защиты от timing-атаки (enumeration пользователей в LoginHandler)
var dummyBcryptHash = []byte("$2a$10$N9qo8uLOickgx2ZMRZoMyeIjZAgcfl7p92ldGxad68LJZdL17lhWy")

// decodeJSONLimited ограничивает размер тела запроса (защита от DoS по памяти)
func decodeJSONLimited(w http.ResponseWriter, r *http.Request, dst interface{}, maxBytes int64) error {
	r.Body = http.MaxBytesReader(w, r.Body, maxBytes)
	return json.NewDecoder(r.Body).Decode(dst)
}

// Вспомогательная функция для возврата JSON ошибок
func sendJSONError(w http.ResponseWriter, message string, statusCode int) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(statusCode)
	json.NewEncoder(w).Encode(map[string]string{
		"detail": message,
	})
}

// Создание JWT токена (по умолчанию 90 дней, переопределяется JWT_TTL_DAYS;
// отзыв сессии по бану/kick/смене пароля продолжает работать мгновенно через iat_ms).
func createToken(userID, email string) (string, error) {
	days := envInt("JWT_TTL_DAYS", 90)
	if days < 1 {
		days = 90
	}
	now := time.Now()
	claims := jwt.MapClaims{
		"sub":    userID,
		"email":  email,
		"iat":    now.Unix(),
		"iat_ms": now.UnixMilli(),
		"exp":    now.Add(time.Duration(days) * 24 * time.Hour).Unix(),
	}
	token := jwt.NewWithClaims(jwt.SigningMethodHS256, claims)
	return token.SignedString(jwtSecret)
}

// Проверка JWT токена
func VerifyToken(tokenString string) (jwt.MapClaims, error) {
	token, err := jwt.Parse(tokenString, func(t *jwt.Token) (interface{}, error) {
		if _, ok := t.Method.(*jwt.SigningMethodHMAC); !ok {
			return nil, fmt.Errorf("unexpected signing method: %v", t.Header["alg"])
		}
		return jwtSecret, nil
	}, jwt.WithValidMethods([]string{jwt.SigningMethodHS256.Alg()}))
	if err != nil || !token.Valid {
		return nil, err
	}
	if claims, ok := token.Claims.(jwt.MapClaims); ok {
		return claims, nil
	}
	return nil, jwt.ErrSignatureInvalid
}

// Регистрация: POST /auth/register
func RegisterHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}

	var req models.RegisterRequest
	if err := decodeJSONLimited(w, r, &req, 64*1024); err != nil {
		sendJSONError(w, "Неверный JSON запрос", http.StatusBadRequest)
		return
	}

	req.PublicKey = strings.TrimSpace(req.PublicKey)
	if req.PublicKey != "" {
		decodedPK, err := base64.StdEncoding.DecodeString(req.PublicKey)
		if err != nil || len(decodedPK) != 32 {
			sendJSONError(w, "Неверный формат публичного ключа X25519", http.StatusBadRequest)
			return
		}
	}

	// 1. Проверка honeypot-ловушки (если скрытые поля заполнены — это бот)
	if IsBotTrapTriggered(req) {
		sendJSONError(w, "Регистрация отклонена автоматической системой антиспам защиты", http.StatusBadRequest)
		return
	}

	// 2. Валидация и нормализация email (отсечение временных почт и алиас-трюков)
	normEmail, cleanEmail, err := ValidateAndNormalizeEmail(req.Email)
	if err != nil {
		sendJSONError(w, err.Error(), http.StatusBadRequest)
		return
	}
	req.Email = cleanEmail
	req.Username = strings.TrimPrefix(strings.TrimSpace(req.Username), "@")

	// 3. Валидация юзернейма и пароля (отсечение числовых автогенераторов и слабых паролей)
	if err := ValidateRegistrationCredentials(req.Username, req.Password); err != nil {
		sendJSONError(w, err.Error(), http.StatusBadRequest)
		return
	}

	// 4. Проверка уникальности email, нормализованного email (защита от Gmail dot/plus tricks) и username.
	// Неподтверждённые аккаунты (email_verified = 0), не завершившие регистрацию, не должны блокировать повторную попытку.
	var existingID string
	var existingVerified int
	err = db.DB.QueryRow(
		"SELECT id, COALESCE(email_verified, 1) FROM users WHERE normalized_email = ? OR LOWER(email) = LOWER(?) LIMIT 1",
		normEmail, req.Email,
	).Scan(&existingID, &existingVerified)
	if err == nil {
		if existingVerified != 0 {
			sendJSONError(w, "Этот email адрес (или его алиас) уже зарегистрирован", http.StatusBadRequest)
			return
		}
		_, _ = db.DB.Exec("DELETE FROM users WHERE id = ? AND COALESCE(email_verified, 1) = 0", existingID)
		_, _ = db.DB.Exec("DELETE FROM email_verification_codes WHERE LOWER(email) = LOWER(?)", req.Email)
	}

	err = db.DB.QueryRow(
		"SELECT id, COALESCE(email_verified, 1) FROM users WHERE LOWER(username) = LOWER(?) LIMIT 1",
		req.Username,
	).Scan(&existingID, &existingVerified)
	if err == nil {
		if existingVerified != 0 {
			sendJSONError(w, "Юзернейм @"+req.Username+" уже занят", http.StatusBadRequest)
			return
		}
		_, _ = db.DB.Exec("DELETE FROM users WHERE id = ? AND COALESCE(email_verified, 1) = 0", existingID)
	}

	// 5. Хеширование пароля
	hash, err := bcrypt.GenerateFromPassword([]byte(req.Password), bcrypt.DefaultCost)
	if err != nil {
		sendJSONError(w, "Ошибка хеширования пароля", http.StatusInternalServerError)
		return
	}

	userID := uuid.New().String()
	now := time.Now()
	requiresVerification := IsEmailVerificationEnabled()
	emailVerifiedFlag := 1
	if requiresVerification {
		emailVerifiedFlag = 0
	}

	// 6. Сохранение пользователя с сохранением normalized_email и email_verified
	_, err = db.DB.Exec(
		"INSERT INTO users (id, email, username, hashed_password, public_key, created_at, normalized_email, email_verified) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
		userID, req.Email, req.Username, string(hash), req.PublicKey, now, normEmail, emailVerifiedFlag,
	)
	if err != nil {
		sendJSONError(w, "Ошибка сохранения пользователя", http.StatusInternalServerError)
		return
	}

	if requiresVerification {
		if err := createAndSendEmailCode(req.Email, emailPurposeVerify, req.Username); err != nil {
			_, _ = db.DB.Exec("DELETE FROM users WHERE id = ?", userID)
			sendJSONError(w, err.Error(), http.StatusBadRequest)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusOK)
		json.NewEncoder(w).Encode(models.AuthResponse{
			AccessToken:          "",
			TokenType:            "bearer",
			UserID:               userID,
			Username:             req.Username,
			Email:                req.Email,
			PublicKey:            req.PublicKey,
			RequiresVerification: true,
		})
		return
	}

	token, err := createToken(userID, req.Email)
	if err != nil {
		sendJSONError(w, "Ошибка генерации токена", http.StatusInternalServerError)
		return
	}

	resp := models.AuthResponse{
		AccessToken: token,
		TokenType:   "bearer",
		UserID:      userID,
		Username:    req.Username,
		Email:       req.Email,
		PublicKey:   req.PublicKey,
	}

	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusOK)
	json.NewEncoder(w).Encode(resp)
}

// Вход: POST /auth/login (поддерживает вход по Email или @Username)
func LoginHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}

	var req models.LoginRequest
	if err := decodeJSONLimited(w, r, &req, 16*1024); err != nil {
		sendJSONError(w, "Неверный JSON запрос", http.StatusBadRequest)
		return
	}

	identifier := strings.TrimPrefix(strings.TrimSpace(req.Email), "@")

	var user models.User
	var emailVerified int
	var displayName, bio, avatarURL, bannerURL string
	var bannerGrad int
	err := db.DB.QueryRow(
		"SELECT id, email, username, hashed_password, COALESCE(public_key, ''), COALESCE(email_verified, 1), COALESCE(display_name, ''), COALESCE(bio, ''), COALESCE(avatar_url, ''), COALESCE(banner_url, ''), COALESCE(banner_grad, 0) FROM users WHERE LOWER(email) = LOWER(?) OR LOWER(username) = LOWER(?) LIMIT 1",
		identifier, identifier,
	).Scan(&user.ID, &user.Email, &user.Username, &user.HashedPassword, &user.PublicKey, &emailVerified, &displayName, &bio, &avatarURL, &bannerURL, &bannerGrad)

	if err == sql.ErrNoRows {
		// Выполняем фиктивное сравнение bcrypt, чтобы время ответа не выдавало наличие аккаунта
		_ = bcrypt.CompareHashAndPassword(dummyBcryptHash, []byte(req.Password))
		sendJSONError(w, "Неверный логин или пароль", http.StatusUnauthorized)
		return
	} else if err != nil {
		sendJSONError(w, "Ошибка базы данных", http.StatusInternalServerError)
		return
	}

	// Проверка пароля
	if err := bcrypt.CompareHashAndPassword([]byte(user.HashedPassword), []byte(req.Password)); err != nil {
		sendJSONError(w, "Неверный логин или пароль", http.StatusUnauthorized)
		return
	}

	if banned, reason := db.IsUserBanned(user.ID); banned {
		msg := "Аккаунт заблокирован"
		if reason != "" {
			msg += ": " + reason
		}
		sendJSONError(w, msg, http.StatusForbidden)
		return
	}

	if emailVerified == 0 && IsEmailVerificationEnabled() {
		// Если старый код истёк или не был отправлен — попробуем отправить новый (ошибку кулдауна игнорируем)
		_ = createAndSendEmailCode(user.Email, emailPurposeVerify, user.Username)
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusForbidden)
		json.NewEncoder(w).Encode(map[string]interface{}{
			"detail":                "Подтвердите email адрес перед входом",
			"requires_verification": true,
			"email":                 user.Email,
		})
		return
	}

	token, err := createToken(user.ID, user.Email)
	if err != nil {
		sendJSONError(w, "Ошибка генерации токена", http.StatusInternalServerError)
		return
	}

	resp := models.AuthResponse{
		AccessToken: token,
		TokenType:   "bearer",
		UserID:      user.ID,
		Username:    user.Username,
		Email:       user.Email,
		PublicKey:   user.PublicKey,
		DisplayName: displayName,
		Bio:         bio,
		AvatarURL:   avatarURL,
		BannerURL:   bannerURL,
		BannerGrad:  bannerGrad,
	}

	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusOK)
	json.NewEncoder(w).Encode(resp)
}

// Получить / обновить профиль: GET, POST, PATCH, PUT /auth/me
func MeHandler(w http.ResponseWriter, r *http.Request) {
	var tokenStr string
	authHeader := r.Header.Get("Authorization")
	if strings.HasPrefix(authHeader, "Bearer ") {
		tokenStr = strings.TrimPrefix(authHeader, "Bearer ")
	}

	if tokenStr == "" {
		sendJSONError(w, "Токен отсутствует", http.StatusUnauthorized)
		return
	}

	userID := extractBearerUserID(r)
	if userID == "" {
		sendJSONError(w, "Невалидный или отозванный токен", http.StatusUnauthorized)
		return
	}

	if r.Method == http.MethodPost || r.Method == http.MethodPatch || r.Method == http.MethodPut {
		var req struct {
			DisplayName *string `json:"display_name"`
			Bio         *string `json:"bio"`
			AvatarURL   *string `json:"avatar_url"`
			BannerURL   *string `json:"banner_url"`
			BannerGrad  *int    `json:"banner_grad"`
		}
		if err := decodeJSONLimited(w, r, &req, 6*1024*1024); err != nil {
			sendJSONError(w, "Неверный JSON или слишком большое изображение", http.StatusBadRequest)
			return
		}
		isSafeImageURL := func(s string) bool {
			if s == "" {
				return true
			}
			ls := strings.ToLower(s)
			if strings.HasPrefix(ls, "https://") {
				return len(s) <= 2048
			}
			return strings.HasPrefix(ls, "data:image/png;base64,") ||
				strings.HasPrefix(ls, "data:image/jpeg;base64,") ||
				strings.HasPrefix(ls, "data:image/jpg;base64,") ||
				strings.HasPrefix(ls, "data:image/webp;base64,") ||
				strings.HasPrefix(ls, "data:image/gif;base64,")
		}
		if req.DisplayName != nil {
			dn := strings.TrimSpace(*req.DisplayName)
			if len([]rune(dn)) > 64 {
				dn = string([]rune(dn)[:64])
			}
			_, _ = db.DB.Exec("UPDATE users SET display_name = ? WHERE id = ?", dn, userID)
		}
		if req.Bio != nil {
			b := strings.TrimSpace(*req.Bio)
			if len([]rune(b)) > 240 {
				b = string([]rune(b)[:240])
			}
			_, _ = db.DB.Exec("UPDATE users SET bio = ? WHERE id = ?", b, userID)
			_, _ = db.DB.Exec("UPDATE user_profiles SET bio = ? WHERE user_id = ?", b, userID)
		}
		if req.AvatarURL != nil {
			av := strings.TrimSpace(*req.AvatarURL)
			if !isSafeImageURL(av) {
				sendJSONError(w, "Недопустимый формат ссылки на аватар", http.StatusBadRequest)
				return
			}
			_, _ = db.DB.Exec("UPDATE users SET avatar_url = ? WHERE id = ?", av, userID)
			_, _ = db.DB.Exec("UPDATE user_profiles SET avatar_url = ? WHERE user_id = ?", av, userID)
		}
		if req.BannerURL != nil {
			bn := strings.TrimSpace(*req.BannerURL)
			if !isSafeImageURL(bn) {
				sendJSONError(w, "Недопустимый формат ссылки на баннер", http.StatusBadRequest)
				return
			}
			_, _ = db.DB.Exec("UPDATE users SET banner_url = ? WHERE id = ?", bn, userID)
		}
		if req.BannerGrad != nil {
			_, _ = db.DB.Exec("UPDATE users SET banner_grad = ? WHERE id = ?", *req.BannerGrad, userID)
		}
	}

	var user models.User
	var displayName, bio, avatarURL, bannerURL string
	var bannerGrad int
	err := db.DB.QueryRow(
		"SELECT id, email, username, COALESCE(display_name, ''), COALESCE(bio, ''), COALESCE(avatar_url, ''), COALESCE(banner_url, ''), COALESCE(banner_grad, 0) FROM users WHERE id = ? LIMIT 1",
		userID,
	).Scan(&user.ID, &user.Email, &user.Username, &displayName, &bio, &avatarURL, &bannerURL, &bannerGrad)

	if err != nil {
		sendJSONError(w, "Пользователь не найден", http.StatusNotFound)
		return
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]interface{}{
		"user_id":      user.ID,
		"username":     user.Username,
		"email":        user.Email,
		"display_name": displayName,
		"bio":          bio,
		"avatar_url":   avatarURL,
		"banner_url":   bannerURL,
		"banner_grad":  bannerGrad,
	})
}

// POST /auth/public-key — обновить свой публичный E2E-ключ
// GET /auth/public-key?user_id=... — получить публичный ключ пользователя
func PublicKeyHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")

	callerID := extractBearerUserID(r)
	if callerID == "" {
		sendJSONError(w, "Требуется авторизация", http.StatusUnauthorized)
		return
	}

	if r.Method == http.MethodGet {
		targetID := strings.TrimSpace(r.URL.Query().Get("user_id"))
		if targetID == "" {
			targetID = callerID
		}
		var pubKey string
		err := db.DB.QueryRow("SELECT COALESCE(public_key, '') FROM users WHERE id = ? LIMIT 1", targetID).Scan(&pubKey)
		if err != nil {
			sendJSONError(w, "Пользователь не найден", http.StatusNotFound)
			return
		}
		json.NewEncoder(w).Encode(map[string]string{
			"user_id":    targetID,
			"public_key": pubKey,
		})
		return
	}

	if r.Method != http.MethodPost && r.Method != http.MethodPut {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}

	var req struct {
		PublicKey string `json:"public_key"`
	}
	if err := decodeJSONLimited(w, r, &req, 16*1024); err != nil {
		sendJSONError(w, "Неверный JSON запрос", http.StatusBadRequest)
		return
	}

	pubKey := strings.TrimSpace(req.PublicKey)
	if pubKey == "" {
		sendJSONError(w, "Публичный ключ не может быть пустым", http.StatusBadRequest)
		return
	}
	decoded, err := base64.StdEncoding.DecodeString(pubKey)
	if err != nil || len(decoded) != 32 {
		sendJSONError(w, "Неверный формат публичного ключа X25519", http.StatusBadRequest)
		return
	}

	if _, err := db.DB.Exec("UPDATE users SET public_key = ? WHERE id = ?", pubKey, callerID); err != nil {
		sendJSONError(w, "Ошибка обновления ключа", http.StatusInternalServerError)
		return
	}

	json.NewEncoder(w).Encode(map[string]string{
		"status":     "ok",
		"user_id":    callerID,
		"public_key": pubKey,
	})
}
