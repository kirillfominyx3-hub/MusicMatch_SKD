package handlers

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"musicmatch-backend/db"

	"github.com/google/uuid"
)

const maxChatUploadBytes = 10 << 20 // 10 МБ

var allowedUploadExtensions = map[string]struct {
	mime    string
	isImage bool
}{
	".jpg":  {mime: "image/jpeg", isImage: true},
	".jpeg": {mime: "image/jpeg", isImage: true},
	".png":  {mime: "image/png", isImage: true},
	".webp": {mime: "image/webp", isImage: true},
	".gif":  {mime: "image/gif", isImage: true},
	".pdf":  {mime: "application/pdf", isImage: false},
	".txt":  {mime: "text/plain; charset=utf-8", isImage: false},
	".doc":  {mime: "application/msword", isImage: false},
	".docx": {mime: "application/vnd.openxmlformats-officedocument.wordprocessingml.document", isImage: false},
	".zip":  {mime: "application/zip", isImage: false},
	".mp3":  {mime: "audio/mpeg", isImage: false},
	".m4a":  {mime: "audio/mp4", isImage: false},
	".ogg":  {mime: "audio/ogg", isImage: false},
	".wav":  {mime: "audio/wav", isImage: false},
	".enc":  {mime: "application/octet-stream", isImage: false},
}

func signFileAccess(fileID string, exp int64) string {
	mac := hmac.New(sha256.New, jwtSecret)
	mac.Write([]byte(fmt.Sprintf("%s:%d", fileID, exp)))
	return hex.EncodeToString(mac.Sum(nil))
}

func verifyFileSignature(fileID, expStr, sig string) bool {
	if fileID == "" || expStr == "" || sig == "" {
		return false
	}
	exp, err := strconv.ParseInt(expStr, 10, 64)
	if err != nil || time.Now().Unix() > exp {
		return false
	}
	expected := signFileAccess(fileID, exp)
	return hmac.Equal([]byte(expected), []byte(strings.ToLower(strings.TrimSpace(sig))))
}

func sanitizeDownloadFilename(name string) string {
	name = strings.TrimSpace(name)
	var sb strings.Builder
	prevSpace := false
	runeCount := 0
	for _, r := range name {
		if r < 32 || r == 127 ||
			r == '"' || r == '\\' || r == '/' || r == ':' ||
			r == '*' || r == '?' || r == '<' || r == '>' || r == '|' ||
			r == '\r' || r == '\n' {
			continue
		}
		if r == ' ' || r == '\t' {
			if prevSpace {
				continue
			}
			prevSpace = true
			r = ' '
		} else {
			prevSpace = false
		}
		if runeCount >= 80 {
			break
		}
		sb.WriteRune(r)
		runeCount++
	}
	res := strings.TrimRight(strings.TrimSpace(sb.String()), ". ")
	if res == "" || res == "." || res == ".." {
		return "file"
	}
	return res
}

// POST /chat/upload — загрузка фото или документа для отправки в чате (до 10 МБ, строгий whitelist)
func ChatUploadHandler(w http.ResponseWriter, r *http.Request) {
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

	r.Body = http.MaxBytesReader(w, r.Body, maxChatUploadBytes+1024*1024)
	if err := r.ParseMultipartForm(maxChatUploadBytes); err != nil {
		sendJSONError(w, "Файл слишком большой (максимум 10 МБ)", http.StatusRequestEntityTooLarge)
		return
	}

	file, header, err := r.FormFile("file")
	if err != nil {
		sendJSONError(w, "Поле file обязательно", http.StatusBadRequest)
		return
	}
	defer file.Close()

	origName := sanitizeDownloadFilename(header.Filename)
	ext := strings.ToLower(filepath.Ext(origName))
	meta, allowed := allowedUploadExtensions[ext]
	if !allowed {
		sendJSONError(w, "Неподдерживаемый тип файла. Разрешены фото (jpg, png, webp, gif) и документы (pdf, txt, doc, docx, zip, mp3, m4a)", http.StatusBadRequest)
		return
	}

	if err := os.MkdirAll("chat_uploads", 0755); err != nil {
		sendJSONError(w, "Ошибка хранилища файлов", http.StatusInternalServerError)
		return
	}

	fileID := uuid.New().String()
	storageName := fileID + ext
	dstPath := filepath.Join("chat_uploads", storageName)

	dst, err := os.Create(dstPath)
	if err != nil {
		sendJSONError(w, "Не удалось сохранить файл", http.StatusInternalServerError)
		return
	}

	written, copyErr := io.Copy(dst, io.LimitReader(file, maxChatUploadBytes+1))
	_ = dst.Close()
	if copyErr != nil || written > maxChatUploadBytes || written == 0 {
		_ = os.Remove(dstPath)
		sendJSONError(w, "Некорректный размер файла (макс. 10 МБ)", http.StatusBadRequest)
		return
	}

	isImgInt := 0
	if meta.isImage {
		isImgInt = 1
	}

	if db.DB != nil {
		_, err := db.DB.Exec(
			`INSERT INTO chat_files (id, uploader_id, orig_name, mime_type, size_bytes, is_image, storage_name)
			 VALUES (?, ?, ?, ?, ?, ?, ?)`,
			fileID, callerID, origName, meta.mime, written, isImgInt, storageName,
		)
		if err != nil {
			_ = os.Remove(dstPath)
			sendJSONError(w, "Ошибка записи метаданных файла", http.StatusInternalServerError)
			return
		}
	}

	// Выдаём подписанный URL (действует 30 дней) — JWT в ссылку не попадает
	exp := time.Now().Add(30 * 24 * time.Hour).Unix()
	sig := signFileAccess(fileID, exp)
	fileURL := fmt.Sprintf("/chat/files/%s?exp=%d&sig=%s", fileID, exp, sig)

	json.NewEncoder(w).Encode(map[string]interface{}{
		"file_id":  fileID,
		"name":     origName,
		"size":     written,
		"mime":     meta.mime,
		"is_image": meta.isImage,
		"url":      fileURL,
	})
}

// GET /chat/files/{id}?exp=...&sig=... — безопасная отдача загруженных фото и документов
func ChatFileServeHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}

	parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
	if len(parts) < 3 || parts[2] == "" {
		http.Error(w, "file_id не указан", http.StatusBadRequest)
		return
	}
	fileID := parts[2]

	// Проверяем либо HMAC-подпись ссылки, либо Bearer JWT
	expStr := r.URL.Query().Get("exp")
	sig := r.URL.Query().Get("sig")
	if !verifyFileSignature(fileID, expStr, sig) {
		if extractBearerUserID(r) == "" {
			sendJSONError(w, "Доступ к файлу запрещен", http.StatusUnauthorized)
			return
		}
	}

	if db.DB == nil {
		http.Error(w, "БД не доступна", http.StatusInternalServerError)
		return
	}

	var origName, mimeType, storageName string
	var isImgInt int
	err := db.DB.QueryRow(
		"SELECT orig_name, mime_type, storage_name, is_image FROM chat_files WHERE id = ?",
		fileID,
	).Scan(&origName, &mimeType, &storageName, &isImgInt)
	if err != nil {
		http.Error(w, "Файл не найден", http.StatusNotFound)
		return
	}

	safePath := filepath.Join("chat_uploads", filepath.Base(storageName))
	if _, err := os.Stat(safePath); err != nil {
		http.Error(w, "Файл отсутствует на диске", http.StatusNotFound)
		return
	}

	w.Header().Set("Cross-Origin-Resource-Policy", "cross-origin")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Content-Type", mimeType)
	w.Header().Set("Cache-Control", "private, max-age=86400")

	download := r.URL.Query().Get("download") == "1"
	if isImgInt == 0 || download {
		w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, sanitizeDownloadFilename(origName)))
	} else {
		w.Header().Set("Content-Disposition", fmt.Sprintf(`inline; filename="%s"`, sanitizeDownloadFilename(origName)))
	}

	http.ServeFile(w, r, safePath)
}
