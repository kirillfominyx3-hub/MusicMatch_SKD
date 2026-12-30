package handlers

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"regexp"
	"strings"
	"time"
	"unicode"

	"github.com/google/uuid"
	"musicmatch-backend/db"
)

// ============================================================
// 1. ПОСТОЯННАЯ БАЗА ТЕКСТОВ В SQLITE (/app/data/musicmatch.db)
// ============================================================

func loadLyricsFromDB(cacheKey string) (LyricsResponse, bool) {
	if db.DB == nil || cacheKey == "" {
		return LyricsResponse{}, false
	}
	var (
		title     string
		artist    string
		syncedInt int
		linesJSON string
		plain     string
		source    string
	)
	err := db.DB.QueryRow(`
		SELECT title, artist, synced, lines_json, plain, source
		FROM lyrics_store
		WHERE cache_key = ?
	`, cacheKey).Scan(&title, &artist, &syncedInt, &linesJSON, &plain, &source)
	if err != nil {
		return LyricsResponse{}, false
	}

	var lines []LyricsLine
	if strings.TrimSpace(linesJSON) != "" {
		_ = json.Unmarshal([]byte(linesJSON), &lines)
	}
	if len(lines) == 0 && strings.TrimSpace(plain) == "" {
		return LyricsResponse{}, false
	}
	return LyricsResponse{
		Found:         true,
		Synced:        syncedInt == 1 && len(lines) > 0,
		Lines:         lines,
		Plain:         plain,
		Source:        source,
		MatchedTitle:  title,
		MatchedArtist: artist,
	}, true
}

func saveLyricsToDB(cacheKey string, resp LyricsResponse) {
	if db.DB == nil || cacheKey == "" || !resp.Found {
		return
	}
	linesBytes, _ := json.Marshal(resp.Lines)
	syncedInt := 0
	if resp.Synced && len(resp.Lines) > 0 {
		syncedInt = 1
	}
	_, _ = db.DB.Exec(`
		INSERT INTO lyrics_store (cache_key, title, artist, synced, lines_json, plain, source, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP)
		ON CONFLICT(cache_key) DO UPDATE SET
			title = excluded.title,
			artist = excluded.artist,
			synced = excluded.synced,
			lines_json = excluded.lines_json,
			plain = excluded.plain,
			source = excluded.source,
			updated_at = CURRENT_TIMESTAMP
	`, cacheKey, resp.MatchedTitle, resp.MatchedArtist, syncedInt, string(linesBytes), resp.Plain, resp.Source)
}

// ============================================================
// 2. ОФИЦИАЛЬНЫЙ MUSIXMATCH API (база Spotify / Instagram)
// Активируется автоматически при наличии MUSIXMATCH_API_KEY в Railway.
// ============================================================

func queryMusixmatchLyrics(ctx context.Context, client *http.Client, artist, title string) (LyricsResponse, bool) {
	apiKey := strings.TrimSpace(os.Getenv("MUSIXMATCH_API_KEY"))
	if apiKey == "" || title == "" {
		return LyricsResponse{}, false
	}

	mCtx, cancel := context.WithTimeout(ctx, 4500*time.Millisecond)
	defer cancel()

	params := url.Values{}
	params.Set("q_track", title)
	if !isGenericArtist(artist) {
		params.Set("q_artist", artist)
	}
	params.Set("apikey", apiKey)

	endpoint := "https://api.musixmatch.com/ws/1.1/matcher.lyrics.get?" + params.Encode()
	req, err := http.NewRequestWithContext(mCtx, http.MethodGet, endpoint, nil)
	if err != nil {
		return LyricsResponse{}, false
	}
	resp, err := client.Do(req)
	if err != nil {
		return LyricsResponse{}, false
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return LyricsResponse{}, false
	}

	var payload struct {
		Message struct {
			Header struct {
				StatusCode int `json:"status_code"`
			} `json:"header"`
			Body struct {
				Lyrics struct {
					LyricsBody string `json:"lyrics_body"`
				} `json:"lyrics"`
			} `json:"body"`
		} `json:"message"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 256*1024)).Decode(&payload); err != nil {
		return LyricsResponse{}, false
	}
	if payload.Message.Header.StatusCode != 200 {
		return LyricsResponse{}, false
	}
	body := strings.TrimSpace(payload.Message.Body.Lyrics.LyricsBody)
	// Убираем стандартную подпись бесплатного тарифа Musixmatch
	if idx := strings.Index(body, "*******"); idx > 0 {
		body = strings.TrimSpace(body[:idx])
	}
	if !isPlausibleLyricsText(body) {
		return LyricsResponse{}, false
	}
	return LyricsResponse{
		Found:         true,
		Synced:        false,
		Plain:         body,
		Source:        "musixmatch",
		MatchedTitle:  title,
		MatchedArtist: artist,
	}, true
}

// ============================================================
// 3. УМНАЯ ТРАНСЛИТЕРАЦИЯ КИРИЛЛИЦА ↔ ЛАТИНИЦА (Кишлак ↔ Kishlak)
// ============================================================

var ruToLatMap = map[rune]string{
	'а': "a", 'б': "b", 'в': "v", 'г': "g", 'д': "d", 'е': "e", 'ё': "yo",
	'ж': "zh", 'з': "z", 'и': "i", 'й': "y", 'к': "k", 'л': "l", 'м': "m",
	'н': "n", 'о': "o", 'п': "p", 'р': "r", 'с': "s", 'т': "t", 'у': "u",
	'ф': "f", 'х': "kh", 'ц': "ts", 'ч': "ch", 'ш': "sh", 'щ': "shch",
	'ъ': "", 'ы': "y", 'ь': "", 'э': "e", 'ю': "yu", 'я': "ya",
}

func containsCyrillic(s string) bool {
	for _, r := range s {
		if unicode.In(r, unicode.Cyrillic) {
			return true
		}
	}
	return false
}

func containsLatin(s string) bool {
	for _, r := range s {
		if unicode.In(r, unicode.Latin) {
			return true
		}
	}
	return false
}

func transliterateRuToLat(s string) string {
	var sb strings.Builder
	for _, r := range strings.ToLower(strings.TrimSpace(s)) {
		if repl, ok := ruToLatMap[r]; ok {
			sb.WriteString(repl)
		} else {
			sb.WriteRune(r)
		}
	}
	return strings.TrimSpace(sb.String())
}

func transliterateLatToRu(s string) string {
	low := strings.ToLower(strings.TrimSpace(s))
	replacer := strings.NewReplacer(
		"shch", "щ",
		"zh", "ж", "kh", "х", "ts", "ц", "ch", "ч", "sh", "ш",
		"yo", "ё", "yu", "ю", "ya", "я",
		"a", "а", "b", "б", "v", "в", "g", "г", "d", "д", "e", "е",
		"z", "з", "i", "и", "y", "й", "k", "к", "l", "л", "m", "м",
		"n", "н", "o", "о", "p", "п", "r", "р", "s", "с", "t", "т",
		"u", "у", "f", "ф", "h", "х", "c", "к", "w", "в", "j", "дж",
	)
	return strings.TrimSpace(replacer.Replace(low))
}

// altScriptPair возвращает альтернативное написание (кириллица ↔ латиница), если оно отличается.
func altScriptPair(title, artist string) (string, string, bool) {
	combined := title + " " + artist
	if containsCyrillic(combined) {
		t2 := transliterateRuToLat(title)
		a2 := transliterateRuToLat(artist)
		if !strings.EqualFold(t2, title) || !strings.EqualFold(a2, artist) {
			return t2, a2, true
		}
	} else if containsLatin(combined) {
		t2 := transliterateLatToRu(title)
		a2 := transliterateLatToRu(artist)
		if !strings.EqualFold(t2, title) || !strings.EqualFold(a2, artist) {
			return t2, a2, true
		}
	}
	return "", "", false
}

// ============================================================
// 4. ПОЛЬЗОВАТЕЛЬСКОЕ ДОБАВЛЕНИЕ ТЕКСТА + ИИ-МОДЕРАЦИЯ (и ручная очередь владельца)
// ============================================================

var spamURLRe = regexp.MustCompile(`(?i)(https?://|t\.me/|www\.|\.ru/|\.com/|@everyone)`)

type lyricsModerationVerdict struct {
	Approved  bool
	Uncertain bool
	Reason    string
}

func moderateSubmittedLyrics(ctx context.Context, title, artist, plain string) lyricsModerationVerdict {
	if spamURLRe.MatchString(plain) {
		return lyricsModerationVerdict{
			Approved: false,
			Reason:   "Текст не должен содержать ссылки или рекламу",
		}
	}

	stage1 := GuardLyricsSubmissionStage1(plain)
	if stage1.Status == "reject" {
		return lyricsModerationVerdict{
			Approved: false,
			Reason:   "Текст не прошёл базовую проверку: " + stage1.ReasonCode,
		}
	}
	if stage1.Status == "pending" {
		return lyricsModerationVerdict{
			Approved:  false,
			Uncertain: true,
			Reason:    "Отправлено на ручную модерацию (" + stage1.ReasonCode + ")",
		}
	}

	apiKey := strings.TrimSpace(GetAISetting("GEMINI_API_KEY"))
	if apiKey == "" {
		return lyricsModerationVerdict{
			Approved:  false,
			Uncertain: true,
			Reason:    "Отправлено на ручную модерацию",
		}
	}

	mCtx, cancel := context.WithTimeout(ctx, 7*time.Second)
	defer cancel()

	sample := plain
	if runes := []rune(sample); len(runes) > 2500 {
		sample = string(runes[:2500])
	}

	prompt := fmt.Sprintf(
		"Ты модератор текстов песен для музыкального приложения MusicMatch.\n"+
			"Песня: %s — %s\n"+
			"Проверь текст ниже. Одобряй, если это реальный текст песни (даже если есть сленг/лирика), "+
			"и отклоняй, если это спам, реклама, бессмысленный набор символов, ссылки, доксинг, угрозы или не текст песни.\n"+
			"Ответь СТРОГО в JSON без markdown: {\"approved\": true/false, \"reason\": \"короткая причина на русском\"}\n\n"+
			"Текст:\n%s",
		artist, title, sample,
	)

	payload := map[string]interface{}{
		"contents": []map[string]interface{}{
			{
				"role":  "user",
				"parts": []map[string]string{{"text": prompt}},
			},
		},
		"generationConfig": map[string]interface{}{
			"temperature":      0.0,
			"maxOutputTokens":  160,
			"responseMimeType": "application/json",
		},
	}
	rawJSON, _ := json.Marshal(payload)
	endpoint := fmt.Sprintf(
		"https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=%s",
		apiKey,
	)
	req, err := http.NewRequestWithContext(mCtx, http.MethodPost, endpoint, bytes.NewReader(rawJSON))
	if err != nil {
		return lyricsModerationVerdict{Uncertain: true, Reason: "Отправлено на ручную модерацию"}
	}
	req.Header.Set("Content-Type", "application/json; charset=utf-8")

	client := &http.Client{Timeout: 7 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return lyricsModerationVerdict{Uncertain: true, Reason: "Отправлено на ручную модерацию"}
	}
	bodyBytes, readErr := io.ReadAll(io.LimitReader(resp.Body, 64*1024))
	resp.Body.Close()
	if readErr != nil || resp.StatusCode != http.StatusOK {
		return lyricsModerationVerdict{Uncertain: true, Reason: "Отправлено на ручную модерацию"}
	}

	var parsed struct {
		Candidates []struct {
			Content struct {
				Parts []struct {
					Text string `json:"text"`
				} `json:"parts"`
			} `json:"content"`
		} `json:"candidates"`
	}
	if err := json.Unmarshal(bodyBytes, &parsed); err != nil || len(parsed.Candidates) == 0 {
		return lyricsModerationVerdict{Uncertain: true, Reason: "Отправлено на ручную модерацию"}
	}
	var sb strings.Builder
	for _, p := range parsed.Candidates[0].Content.Parts {
		sb.WriteString(p.Text)
	}
	rawVerdict := strings.TrimSpace(sb.String())
	rawVerdict = strings.TrimPrefix(rawVerdict, "```json")
	rawVerdict = strings.TrimPrefix(rawVerdict, "```")
	rawVerdict = strings.TrimSuffix(rawVerdict, "```")
	rawVerdict = strings.TrimSpace(rawVerdict)

	var v struct {
		Approved bool   `json:"approved"`
		Reason   string `json:"reason"`
	}
	if err := json.Unmarshal([]byte(rawVerdict), &v); err != nil {
		return lyricsModerationVerdict{Uncertain: true, Reason: "Отправлено на ручную модерацию"}
	}
	return lyricsModerationVerdict{
		Approved: v.Approved,
		Reason:   strings.TrimSpace(v.Reason),
	}
}

// POST /music/lyrics/submit — пользователь отправляет текст песни, проходит ИИ-модерацию (или попадает в очередь владельца).
func MusicLyricsSubmitHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	callerID := extractBearerUserID(r)
	if callerID == "" {
		sendJSONError(w, "Войдите в аккаунт, чтобы добавить текст", http.StatusUnauthorized)
		return
	}

	var req struct {
		Title  string `json:"title"`
		Artist string `json:"artist"`
		Plain  string `json:"plain"`
	}
	if err := decodeJSONLimited(w, r, &req, 32*1024); err != nil {
		sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
		return
	}

	title, artist := splitCombinedTitleArtist(req.Title, req.Artist)
	plain := strings.TrimSpace(req.Plain)
	if title == "" {
		sendJSONError(w, "Не указано название трека", http.StatusBadRequest)
		return
	}
	if !isPlausibleLyricsText(plain) {
		sendJSONError(w, "Текст слишком короткий (минимум 4 строки и 80 символов) или некорректный", http.StatusBadRequest)
		return
	}

	cacheKey := strings.ToLower(fmt.Sprintf("%s|%s", artist, title))
	verdict := moderateSubmittedLyrics(r.Context(), title, artist, plain)

	status := "rejected"
	if verdict.Approved {
		status = "approved"
	} else if verdict.Uncertain {
		status = "pending"
	}

	subID := uuid.NewString()
	if db.DB != nil {
		_, _ = db.DB.Exec(`
			INSERT INTO lyrics_submissions (id, cache_key, title, artist, plain, submitted_by, status, ai_verdict)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?)
		`, subID, cacheKey, title, artist, plain, callerID, status, verdict.Reason)
	}

	if status == "approved" {
		resp := LyricsResponse{
			Found:         true,
			Synced:        false,
			Plain:         plain,
			Source:        "community",
			MatchedTitle:  title,
			MatchedArtist: artist,
		}
		saveLyricsToDB(cacheKey, resp)
		lyricsCacheMu.Lock()
		lyricsCache[cacheKey] = lyricsCacheItem{resp: resp, expiresAt: time.Now().Add(24 * time.Hour)}
		lyricsCacheMu.Unlock()
	}

	json.NewEncoder(w).Encode(map[string]interface{}{
		"id":     subID,
		"status": status, // "approved" | "pending" | "rejected"
		"reason": verdict.Reason,
	})
}

// GET /admin/lyrics/pending — список пользовательских текстов, ожидающих ручной модерации владельца.
func AdminLyricsPendingHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if _, ok := requireAdmin(w, r); !ok {
		return
	}
	if db.DB == nil {
		json.NewEncoder(w).Encode(map[string]interface{}{"submissions": []interface{}{}})
		return
	}

	rows, err := db.DB.Query(`
		SELECT id, cache_key, title, artist, plain, submitted_by, ai_verdict, created_at
		FROM lyrics_submissions
		WHERE status = 'pending'
		ORDER BY created_at DESC
		LIMIT 50
	`)
	if err != nil {
		sendJSONError(w, "Ошибка чтения очереди модерации", http.StatusInternalServerError)
		return
	}
	defer rows.Close()

	type subRow struct {
		ID          string `json:"id"`
		CacheKey    string `json:"cache_key"`
		Title       string `json:"title"`
		Artist      string `json:"artist"`
		Plain       string `json:"plain"`
		SubmittedBy string `json:"submitted_by"`
		AIVerdict   string `json:"ai_verdict"`
		CreatedAt   string `json:"created_at"`
	}
	out := make([]subRow, 0)
	for rows.Next() {
		var s subRow
		if err := rows.Scan(&s.ID, &s.CacheKey, &s.Title, &s.Artist, &s.Plain, &s.SubmittedBy, &s.AIVerdict, &s.CreatedAt); err == nil {
			out = append(out, s)
		}
	}
	json.NewEncoder(w).Encode(map[string]interface{}{"submissions": out})
}

// POST /admin/lyrics/review — ручное одобрение или отклонение текста владельцем.
func AdminLyricsReviewHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	if _, ok := requireAdmin(w, r); !ok {
		return
	}

	var req struct {
		ID      string `json:"id"`
		Approve bool   `json:"approve"`
	}
	if err := decodeJSONLimited(w, r, &req, 4096); err != nil || strings.TrimSpace(req.ID) == "" {
		sendJSONError(w, "Укажите id заявки", http.StatusBadRequest)
		return
	}

	var cacheKey, title, artist, plain string
	err := db.DB.QueryRow(`
		SELECT cache_key, title, artist, plain FROM lyrics_submissions WHERE id = ?
	`, req.ID).Scan(&cacheKey, &title, &artist, &plain)
	if err != nil {
		sendJSONError(w, "Заявка не найдена", http.StatusNotFound)
		return
	}

	newStatus := "rejected"
	if req.Approve {
		newStatus = "approved"
		resp := LyricsResponse{
			Found:         true,
			Synced:        false,
			Plain:         plain,
			Source:        "community",
			MatchedTitle:  title,
			MatchedArtist: artist,
		}
		saveLyricsToDB(cacheKey, resp)
		lyricsCacheMu.Lock()
		lyricsCache[cacheKey] = lyricsCacheItem{resp: resp, expiresAt: time.Now().Add(24 * time.Hour)}
		lyricsCacheMu.Unlock()
	}
	_, _ = db.DB.Exec(`UPDATE lyrics_submissions SET status = ? WHERE id = ?`, newStatus, req.ID)
	json.NewEncoder(w).Encode(map[string]interface{}{"status": newStatus, "id": req.ID})
}

// ============================================================
// 5. ИИ-РАСПОЗНАВАНИЕ ТЕКСТА ПО АУДИО (Gemini Audio — по запросу, кэшируется навсегда в SQLite)
// ============================================================

func fetchAudioForTranscribe(ctx context.Context, directURL string) ([]byte, string, error) {
	const maxAudioBytes = 8 * 1024 * 1024
	const ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

	if strings.HasPrefix(directURL, "file://") {
		localPath := strings.TrimPrefix(directURL, "file://")
		f, err := os.Open(localPath)
		if err != nil {
			return nil, "", err
		}
		defer f.Close()
		data, err := io.ReadAll(io.LimitReader(f, maxAudioBytes))
		if err != nil || len(data) < 4096 {
			return nil, "", fmt.Errorf("cached audio too small")
		}
		mime := "audio/mp4"
		lower := strings.ToLower(localPath)
		if strings.HasSuffix(lower, ".mp3") {
			mime = "audio/mpeg"
		} else if strings.HasSuffix(lower, ".webm") {
			mime = "audio/webm"
		}
		return data, mime, nil
	}

	transcodeViaFFmpeg := func() ([]byte, string, error) {
		ffCtx, cancel := context.WithTimeout(ctx, 25*time.Second)
		defer cancel()
		cmd := exec.CommandContext(
			ffCtx,
			"ffmpeg",
			"-y",
			"-v", "error",
			"-user_agent", ua,
			"-i", directURL,
			"-t", "240",
			"-vn",
			"-ac", "1",
			"-ar", "16000",
			"-b:a", "48k",
			"-f", "mp3",
			"pipe:1",
		)
		var out bytes.Buffer
		cmd.Stdout = &out
		if err := cmd.Run(); err != nil {
			return nil, "", err
		}
		data := out.Bytes()
		if len(data) > maxAudioBytes {
			data = data[:maxAudioBytes]
		}
		if len(data) < 4096 {
			return nil, "", fmt.Errorf("ffmpeg output too small")
		}
		return data, "audio/mpeg", nil
	}

	lowerURL := strings.ToLower(directURL)
	isHLS := strings.Contains(lowerURL, ".m3u8") ||
		strings.Contains(lowerURL, "/hls/") ||
		strings.Contains(lowerURL, "hls_mp3") ||
		strings.Contains(lowerURL, "vkuseraudio")

	if isHLS {
		return transcodeViaFFmpeg()
	}

	// Сначала пробуем прямой HTTP-запрос (с нормальным User-Agent и проверкой Content-Type)
	dlCtx, cancel := context.WithTimeout(ctx, 18*time.Second)
	defer cancel()
	aReq, err := http.NewRequestWithContext(dlCtx, http.MethodGet, directURL, nil)
	if err == nil {
		aReq.Header.Set("User-Agent", ua)
		aReq.Header.Set("Accept", "*/*")
		client := &http.Client{Timeout: 18 * time.Second}
		if aResp, doErr := client.Do(aReq); doErr == nil {
			ct := strings.ToLower(aResp.Header.Get("Content-Type"))
			data, readErr := io.ReadAll(io.LimitReader(aResp.Body, maxAudioBytes))
			aResp.Body.Close()
			isTextOrManifest := strings.Contains(ct, "mpegurl") ||
				strings.Contains(ct, "text/") ||
				strings.Contains(ct, "html") ||
				strings.Contains(ct, "json") ||
				bytes.HasPrefix(bytes.TrimSpace(data), []byte("#EXTM3U"))
			if readErr == nil && aResp.StatusCode >= 200 && aResp.StatusCode < 300 && len(data) >= 4096 && !isTextOrManifest {
				mime := "audio/mp4"
				if strings.Contains(ct, "mpeg") || strings.Contains(ct, "mp3") {
					mime = "audio/mpeg"
				} else if strings.Contains(ct, "webm") {
					mime = "audio/webm"
				} else if strings.Contains(ct, "ogg") {
					mime = "audio/ogg"
				}
				return data, mime, nil
			}
		}
	}

	// Fallback: ffmpeg умеет скачивать и перекодировать любые потоки (HLS, YouTube, SoundCloud, VK)
	return transcodeViaFFmpeg()
}

// POST /music/lyrics/transcribe
func MusicLyricsTranscribeHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.Method != http.MethodPost {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	if extractBearerUserID(r) == "" {
		sendJSONError(w, "Войдите в аккаунт для ИИ-распознавания текста", http.StatusUnauthorized)
		return
	}

	rawGemKeys := strings.TrimSpace(db.GetAdminSetting("GEMINI_API_KEY"))
	if rawGemKeys == "" {
		rawGemKeys = strings.TrimSpace(GetAISetting("GEMINI_API_KEY"))
	}
	gemKeys := splitAPIKeys(rawGemKeys)
	if len(gemKeys) == 0 {
		sendJSONError(w, "ИИ-распознавание не настроено на сервере", http.StatusServiceUnavailable)
		return
	}
	apiKey := gemKeys[0]

	var req struct {
		VideoID string `json:"video_id"`
		Title   string `json:"title"`
		Artist  string `json:"artist"`
	}
	if err := decodeJSONLimited(w, r, &req, 4096); err != nil || strings.TrimSpace(req.VideoID) == "" {
		sendJSONError(w, "Не указан video_id трека", http.StatusBadRequest)
		return
	}

	title, artist := splitCombinedTitleArtist(req.Title, req.Artist)
	cacheKey := strings.ToLower(fmt.Sprintf("%s|%s", artist, title))

	// Если текст уже есть в постоянной SQLite — отдаём мгновенно!
	if cached, ok := loadLyricsFromDB(cacheKey); ok {
		json.NewEncoder(w).Encode(cached)
		return
	}

	// Получаем аудиофайл в строгом exact-режиме (без подмены на SoundCloud)
	directURL, err := extractAudioURLWithOptions(strings.TrimSpace(req.VideoID), req.Title, req.Artist, false)
	if err != nil || strings.TrimSpace(directURL) == "" {
		sendJSONError(w, "Не удалось получить аудио для распознавания", http.StatusBadGateway)
		return
	}

	audioBytes, mimeType, dlErr := fetchAudioForTranscribe(r.Context(), directURL)
	if dlErr != nil || len(audioBytes) < 4096 {
		sendJSONError(w, "Не удалось скачать аудиопоток для распознавания", http.StatusBadGateway)
		return
	}

	b64Audio := base64.StdEncoding.EncodeToString(audioBytes)
	prompt := fmt.Sprintf(
		"Расшифруй слова (вокал) этой песни «%s — %s» построчно на языке оригинала.\n"+
			"Раздели куплеты и припевы пустой строкой.\n"+
			"Верни ТОЛЬКО текст песни, без вступлений, комментариев и таймкодов.\n"+
			"Если в треке нет вокала (инструментал) — верни ровно одно слово: NOT_FOUND.",
		artist, title,
	)

	payload := map[string]interface{}{
		"contents": []map[string]interface{}{
			{
				"role": "user",
				"parts": []map[string]interface{}{
					{"text": prompt},
					{
						"inline_data": map[string]string{
							"mime_type": mimeType,
							"data":      b64Audio,
						},
					},
				},
			},
		},
		"generationConfig": map[string]interface{}{
			"temperature":     0.1,
			"maxOutputTokens": 2048,
		},
	}
	rawJSON, _ := json.Marshal(payload)

	modelsToTry := []string{"gemini-2.5-flash", "gemini-2.0-flash"}
	var gBytes []byte
	var gotOK bool
	for _, modelName := range modelsToTry {
		gCtx, cancel := context.WithTimeout(r.Context(), 36*time.Second)
		endpoint := fmt.Sprintf(
			"https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent?key=%s",
			modelName,
			apiKey,
		)
		gReq, err := http.NewRequestWithContext(gCtx, http.MethodPost, endpoint, bytes.NewReader(rawJSON))
		if err != nil {
			cancel()
			continue
		}
		gReq.Header.Set("Content-Type", "application/json; charset=utf-8")

		client := &http.Client{Timeout: 36 * time.Second}
		gResp, err := client.Do(gReq)
		if err != nil {
			cancel()
			continue
		}
		body, readErr := io.ReadAll(io.LimitReader(gResp.Body, 256*1024))
		gResp.Body.Close()
		cancel()
		if readErr == nil && gResp.StatusCode == http.StatusOK {
			gBytes = body
			gotOK = true
			break
		}
	}
	if !gotOK {
		sendJSONError(w, "ИИ не смог распознать аудио, попробуйте позже", http.StatusBadGateway)
		return
	}

	var parsed struct {
		Candidates []struct {
			Content struct {
				Parts []struct {
					Text string `json:"text"`
				} `json:"parts"`
			} `json:"content"`
		} `json:"candidates"`
	}
	if err := json.Unmarshal(gBytes, &parsed); err != nil || len(parsed.Candidates) == 0 {
		json.NewEncoder(w).Encode(LyricsResponse{Found: false})
		return
	}
	var sb strings.Builder
	for _, p := range parsed.Candidates[0].Content.Parts {
		sb.WriteString(p.Text)
	}
	ans := strings.TrimSpace(sb.String())
	cleanedAns, isInstrumental := FilterWhisperTranscript(ans)
	if isInstrumental {
		json.NewEncoder(w).Encode(LyricsResponse{Found: false})
		return
	}
	ans = cleanedAns
	if ans == "" || strings.Contains(strings.ToUpper(ans), "NOT_FOUND") || !isPlausibleLyricsText(ans) {
		json.NewEncoder(w).Encode(LyricsResponse{Found: false})
		return
	}

	result := LyricsResponse{
		Found:         true,
		Synced:        false,
		Plain:         ans,
		Source:        "ai_audio",
		MatchedTitle:  title,
		MatchedArtist: artist,
	}
	saveLyricsToDB(cacheKey, result)
	lyricsCacheMu.Lock()
	lyricsCache[cacheKey] = lyricsCacheItem{resp: result, expiresAt: time.Now().Add(24 * time.Hour)}
	lyricsCacheMu.Unlock()

	json.NewEncoder(w).Encode(result)
}
