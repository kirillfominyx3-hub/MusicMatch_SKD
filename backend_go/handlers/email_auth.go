package handlers

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"io"
	"log"
	"math/big"
	"net/http"
	"os"
	"strings"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/models"

	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
)

const (
	emailPurposeVerify = "verify_email"
	emailPurposeReset  = "reset_password"
	emailCodeTTL       = 10 * time.Minute
	emailResendDelay   = 45 * time.Second
	emailMaxAttempts   = 5
)

// emailSenderOverride allows unit tests to intercept outgoing emails cleanly.
var emailSenderOverride func(toEmail, subject, htmlBody string) error

// IsEmailVerificationEnabled returns true when Resend API key (or test override) is configured.
func IsEmailVerificationEnabled() bool {
	return emailSenderOverride != nil || strings.TrimSpace(os.Getenv("RESEND_API_KEY")) != ""
}

func generate6DigitCode() (string, error) {
	n, err := rand.Int(rand.Reader, big.NewInt(1000000))
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%06d", n.Int64()), nil
}

func hashVerificationCode(email, purpose, code string) string {
	sum := sha256.Sum256([]byte(strings.ToLower(strings.TrimSpace(email)) + ":" + purpose + ":" + strings.TrimSpace(code)))
	return hex.EncodeToString(sum[:])
}

func sendEmailViaResend(toEmail, subject, htmlBody string) error {
	if emailSenderOverride != nil {
		return emailSenderOverride(toEmail, subject, htmlBody)
	}

	apiKey := strings.TrimSpace(os.Getenv("RESEND_API_KEY"))
	if apiKey == "" {
		return errors.New("RESEND_API_KEY не настроен на сервере")
	}
	fromAddr := strings.TrimSpace(os.Getenv("EMAIL_FROM"))
	if fromAddr == "" {
		fromAddr = "MusicMatch <onboarding@resend.dev>"
	}

	payload, err := json.Marshal(map[string]interface{}{
		"from":    fromAddr,
		"to":      []string{toEmail},
		"subject": subject,
		"html":    htmlBody,
	})
	if err != nil {
		return err
	}

	req, err := http.NewRequest(http.MethodPost, "https://api.resend.com/emails", bytes.NewReader(payload))
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+apiKey)
	req.Header.Set("Content-Type", "application/json")

	client := &http.Client{Timeout: 8 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return fmt.Errorf("ошибка соединения с почтовым сервисом: %w", err)
	}
	defer resp.Body.Close()

	bodyBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 8192))
	if resp.StatusCode >= 200 && resp.StatusCode < 300 {
		return nil
	}

	var errResp struct {
		Message string `json:"message"`
		Name    string `json:"name"`
	}
	_ = json.Unmarshal(bodyBytes, &errResp)
	log.Printf("[EMAIL] Resend error status=%d name=%s msg=%s", resp.StatusCode, errResp.Name, errResp.Message)
	return errors.New("не удалось отправить письмо с кодом, попробуйте позже")
}

func buildVerificationEmailHTML(title, subtitle, code, username string) string {
	safeUser := html.EscapeString(username)
	safeTitle := html.EscapeString(title)
	safeSubtitle := html.EscapeString(subtitle)
	safeCode := html.EscapeString(code)
	greeting := "Привет!"
	if safeUser != "" {
		greeting = "Привет, @" + safeUser + "!"
	}

	return fmt.Sprintf(`<!DOCTYPE html>
<html lang="ru">
<body style="margin:0;padding:24px;background:#070811;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;color:#ffffff;">
  <div style="max-width:460px;margin:0 auto;background:#121526;border:1px solid rgba(255,255,255,0.12);border-radius:20px;padding:28px;">
    <div style="font-size:20px;font-weight:800;letter-spacing:-0.4px;margin-bottom:8px;">MusicMatch</div>
    <div style="font-size:16px;font-weight:700;color:#00E5FF;margin-bottom:10px;">%s</div>
    <p style="font-size:14px;line-height:1.5;color:rgba(255,255,255,0.82);margin:0 0 18px 0;">%s %s</p>
    <div style="background:#0A0C15;border:1px solid rgba(0,229,255,0.35);border-radius:14px;padding:18px;text-align:center;margin-bottom:18px;">
      <div style="font-size:32px;font-weight:800;letter-spacing:8px;color:#ffffff;font-family:monospace;">%s</div>
    </div>
    <p style="font-size:12px;line-height:1.45;color:rgba(255,255,255,0.55);margin:0;">Код действует 10 минут. Если это были не вы, просто проигнорируйте письмо.</p>
  </div>
</body>
</html>`, safeTitle, greeting, safeSubtitle, safeCode)
}

func createAndSendEmailCode(email, purpose, username string) error {
	cleanEmail := strings.TrimSpace(email)
	now := time.Now()

	// Проверка кулдауна (не чаще 1 письма в 45 секунд на один email и цель)
	var lastCreated int64
	err := db.DB.QueryRow(
		"SELECT created_at FROM email_verification_codes WHERE LOWER(email) = LOWER(?) AND purpose = ? ORDER BY created_at DESC LIMIT 1",
		cleanEmail, purpose,
	).Scan(&lastCreated)
	if err == nil && now.Unix()-lastCreated < int64(emailResendDelay.Seconds()) {
		waitSec := int64(emailResendDelay.Seconds()) - (now.Unix() - lastCreated)
		return fmt.Errorf("повторная отправка возможна через %d сек", waitSec)
	}

	code, err := generate6DigitCode()
	if err != nil {
		return errors.New("ошибка генерации кода")
	}

	codeHash := hashVerificationCode(cleanEmail, purpose, code)
	expiresAt := now.Add(emailCodeTTL).Unix()
	codeID := uuid.New().String()

	// Деактивируем старые коды для этой почты и цели
	_, _ = db.DB.Exec(
		"UPDATE email_verification_codes SET used = 1 WHERE LOWER(email) = LOWER(?) AND purpose = ? AND used = 0",
		cleanEmail, purpose,
	)

	_, err = db.DB.Exec(
		"INSERT INTO email_verification_codes (id, email, purpose, code_hash, expires_at, attempts, used, created_at) VALUES (?, ?, ?, ?, ?, 0, 0, ?)",
		codeID, cleanEmail, purpose, codeHash, expiresAt, now.Unix(),
	)
	if err != nil {
		return errors.New("ошибка сохранения кода")
	}

	var subject, title, subtitle string
	if purpose == emailPurposeReset {
		subject = "Сброс пароля в MusicMatch"
		title = "Восстановление пароля"
		subtitle = "Ваш 6-значный код для смены пароля:"
	} else {
		subject = "Подтверждение почты в MusicMatch"
		title = "Подтверждение email"
		subtitle = "Введите этот 6-значный код, чтобы завершить регистрацию:"
	}

	htmlBody := buildVerificationEmailHTML(title, subtitle, code, username)
	if err := sendEmailViaResend(cleanEmail, subject, htmlBody); err != nil {
		_, _ = db.DB.Exec("DELETE FROM email_verification_codes WHERE id = ?", codeID)
		return err
	}
	return nil
}

func verifyEmailCode(email, purpose, code string) (int, string) {
	cleanEmail := strings.TrimSpace(email)
	cleanCode := strings.TrimSpace(code)
	if len(cleanCode) != 6 {
		return http.StatusBadRequest, "Введите 6-значный код из письма"
	}

	var id, expectedHash string
	var expiresAt int64
	var attempts int
	err := db.DB.QueryRow(
		"SELECT id, code_hash, expires_at, attempts FROM email_verification_codes WHERE LOWER(email) = LOWER(?) AND purpose = ? AND used = 0 ORDER BY created_at DESC LIMIT 1",
		cleanEmail, purpose,
	).Scan(&id, &expectedHash, &expiresAt, &attempts)
	if err == sql.ErrNoRows {
		return http.StatusBadRequest, "Код не найден или уже использован. Запросите новый"
	} else if err != nil {
		return http.StatusInternalServerError, "Ошибка базы данных"
	}

	if time.Now().Unix() > expiresAt {
		_, _ = db.DB.Exec("UPDATE email_verification_codes SET used = 1 WHERE id = ?", id)
		return http.StatusBadRequest, "Срок действия кода истёк. Запросите новый"
	}

	if attempts >= emailMaxAttempts {
		_, _ = db.DB.Exec("UPDATE email_verification_codes SET used = 1 WHERE id = ?", id)
		return http.StatusTooManyRequests, "Превышено число попыток. Запросите новый код"
	}

	actualHash := hashVerificationCode(cleanEmail, purpose, cleanCode)
	if subtle.ConstantTimeCompare([]byte(actualHash), []byte(expectedHash)) != 1 {
		nextAttempts := attempts + 1
		usedFlag := 0
		if nextAttempts >= emailMaxAttempts {
			usedFlag = 1
		}
		_, _ = db.DB.Exec(
			"UPDATE email_verification_codes SET attempts = ?, used = ? WHERE id = ?",
			nextAttempts, usedFlag, id,
		)
		return http.StatusBadRequest, "Неверный код подтверждения"
	}

	_, _ = db.DB.Exec("UPDATE email_verification_codes SET used = 1 WHERE id = ?", id)
	return http.StatusOK, ""
}

// VerifyEmailHandler: POST /auth/verify-email
func VerifyEmailHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	var req models.VerifyEmailRequest
	if err := decodeJSONLimited(w, r, &req, 8*1024); err != nil {
		sendJSONError(w, "Неверный JSON запрос", http.StatusBadRequest)
		return
	}

	req.Email = strings.TrimSpace(req.Email)
	if req.Email == "" {
		sendJSONError(w, "Укажите email", http.StatusBadRequest)
		return
	}

	if status, msg := verifyEmailCode(req.Email, emailPurposeVerify, req.Code); status != http.StatusOK {
		sendJSONError(w, msg, status)
		return
	}

	var user models.User
	err := db.DB.QueryRow(
		"SELECT id, email, username, COALESCE(public_key, '') FROM users WHERE LOWER(email) = LOWER(?) LIMIT 1",
		req.Email,
	).Scan(&user.ID, &user.Email, &user.Username, &user.PublicKey)
	if err != nil {
		sendJSONError(w, "Пользователь не найден", http.StatusNotFound)
		return
	}

	_, _ = db.DB.Exec("UPDATE users SET email_verified = 1 WHERE id = ?", user.ID)

	token, err := createToken(user.ID, user.Email)
	if err != nil {
		sendJSONError(w, "Ошибка генерации токена", http.StatusInternalServerError)
		return
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(models.AuthResponse{
		AccessToken: token,
		TokenType:   "bearer",
		UserID:      user.ID,
		Username:    user.Username,
		Email:       user.Email,
		PublicKey:   user.PublicKey,
	})
}

// ResendCodeHandler: POST /auth/resend-code
func ResendCodeHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	var req models.ResendCodeRequest
	if err := decodeJSONLimited(w, r, &req, 8*1024); err != nil {
		sendJSONError(w, "Неверный JSON запрос", http.StatusBadRequest)
		return
	}

	purpose := strings.TrimSpace(req.Purpose)
	if purpose != emailPurposeReset {
		purpose = emailPurposeVerify
	}
	cleanEmail := strings.TrimSpace(req.Email)
	if cleanEmail == "" {
		sendJSONError(w, "Укажите email", http.StatusBadRequest)
		return
	}

	var userEmail, username string
	err := db.DB.QueryRow(
		"SELECT email, username FROM users WHERE LOWER(email) = LOWER(?) LIMIT 1",
		cleanEmail,
	).Scan(&userEmail, &username)
	if err == sql.ErrNoRows {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]string{
			"detail": "Если аккаунт с такой почтой существует, мы отправили код",
		})
		return
	} else if err != nil {
		sendJSONError(w, "Ошибка базы данных", http.StatusInternalServerError)
		return
	}

	if err := createAndSendEmailCode(userEmail, purpose, username); err != nil {
		sendJSONError(w, err.Error(), http.StatusTooManyRequests)
		return
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]string{
		"detail": "Код отправлен на почту",
	})
}

// ForgotPasswordHandler: POST /auth/forgot-password
func ForgotPasswordHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	var req models.ForgotPasswordRequest
	if err := decodeJSONLimited(w, r, &req, 8*1024); err != nil {
		sendJSONError(w, "Неверный JSON запрос", http.StatusBadRequest)
		return
	}

	cleanEmail := strings.TrimSpace(req.Email)
	if cleanEmail == "" || !strings.Contains(cleanEmail, "@") {
		sendJSONError(w, "Введите корректный email", http.StatusBadRequest)
		return
	}

	var userEmail, username string
	err := db.DB.QueryRow(
		"SELECT email, username FROM users WHERE LOWER(email) = LOWER(?) LIMIT 1",
		cleanEmail,
	).Scan(&userEmail, &username)
	if err == nil {
		if sendErr := createAndSendEmailCode(userEmail, emailPurposeReset, username); sendErr != nil {
			log.Printf("[EmailReset] Пропуск отправки для %s: %v", userEmail, sendErr)
		}
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]string{
		"detail": "Если аккаунт с такой почтой существует, мы отправили 6-значный код восстановления",
	})
}

// ResetPasswordHandler: POST /auth/reset-password
func ResetPasswordHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	var req models.ResetPasswordRequest
	if err := decodeJSONLimited(w, r, &req, 8*1024); err != nil {
		sendJSONError(w, "Неверный JSON запрос", http.StatusBadRequest)
		return
	}

	req.Email = strings.TrimSpace(req.Email)
	if req.Email == "" {
		sendJSONError(w, "Укажите email", http.StatusBadRequest)
		return
	}
	if len(req.NewPassword) < 6 {
		sendJSONError(w, "Новый пароль должен быть не короче 6 символов", http.StatusBadRequest)
		return
	}

	if status, msg := verifyEmailCode(req.Email, emailPurposeReset, req.Code); status != http.StatusOK {
		sendJSONError(w, msg, status)
		return
	}

	hash, err := bcrypt.GenerateFromPassword([]byte(req.NewPassword), bcrypt.DefaultCost)
	if err != nil {
		sendJSONError(w, "Ошибка хеширования пароля", http.StatusInternalServerError)
		return
	}

	res, err := db.DB.Exec(
		"UPDATE users SET hashed_password = ?, email_verified = 1, session_invalidated_at = ? WHERE LOWER(email) = LOWER(?)",
		string(hash), time.Now().UnixMilli(), req.Email,
	)
	if err != nil {
		sendJSONError(w, "Ошибка обновления пароля", http.StatusInternalServerError)
		return
	}
	if affected, _ := res.RowsAffected(); affected == 0 {
		sendJSONError(w, "Пользователь не найден", http.StatusNotFound)
		return
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]string{
		"detail": "Пароль успешно обновлён. Теперь можно войти",
	})
}
