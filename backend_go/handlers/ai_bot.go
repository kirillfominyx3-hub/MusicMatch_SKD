package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/models"

	"github.com/google/uuid"
)

const defaultAIProxyURL = "https://ai-proxy.iehsbsbjisjshbb.workers.dev/"

var (
	aiProxyClient      = &http.Client{Timeout: 35 * time.Second}
	botInFlightMu      sync.Mutex
	botInFlight        = make(map[string]bool)
	trackMarkerRe      = regexp.MustCompile(`(?i)\[TRACK:\s*([^\]]+)\]`)
	playlistTagRe      = regexp.MustCompile(`(?is)\[PLAYLIST:\s*([^\]]+)\]`)
	playlistBulkTagRe  = regexp.MustCompile(`(?is)\[PLAYLIST_BULK:\s*([^\]]+)\]`)
	addToPlaylistTagRe = regexp.MustCompile(`(?is)\[ADD_TO_PLAYLIST:\s*([^\]]+)\]`)
	playTagRe          = regexp.MustCompile(`(?is)\[PLAY:\s*([^\]]+)\]`)
	playQueueTagRe     = regexp.MustCompile(`(?is)\[PLAY_QUEUE:\s*([^\]]+)\]`)
	likeTagRe          = regexp.MustCompile(`(?is)\[LIKE:\s*([^\]]+)\]`)
	setPrefsTagRe      = regexp.MustCompile(`(?is)\[SET_PREFS:\s*([^\]]+)\]`)
	controlTagRe       = regexp.MustCompile(`(?is)\[CONTROL:\s*([^\]]+)\]`)
	discordTagRe       = regexp.MustCompile(`(?is)\[DISCORD:\s*([^\]]+)\]`)
	telegramTagRe      = regexp.MustCompile(`(?is)\[TELEGRAM:\s*([^\]]+)\]`)
	navigateTagRe      = regexp.MustCompile(`(?is)\[NAVIGATE:\s*([^\]]+)\]`)
)

type aiHistoryItem struct {
	Role string `json:"role"`
	Text string `json:"text"`
}

type aiProxyRequest struct {
	System      string          `json:"system,omitempty"`
	Prompt      string          `json:"prompt"`
	History     []aiHistoryItem `json:"history,omitempty"`
	Temperature float64         `json:"temperature,omitempty"`
	MaxTokens   int             `json:"maxTokens,omitempty"`
}

type aiProxyResponse struct {
	Answer string `json:"answer"`
	Model  string `json:"model"`
	Error  string `json:"error"`
}

type aiPlaylistSpec struct {
	Name         string
	Description  string
	TrackQueries []string
}

type aiBulkPlaylistSpec struct {
	Name        string
	Description string
	SourceOrQ   string
	Count       int
}

type aiAddToPlaylistSpec struct {
	PlaylistName string
	TrackQueries []string
}

type aiPlayQueueSpec struct {
	SourceOrQ string
	Count     int
}

type aiSetPrefsSpec struct {
	Genres  []string
	Artists []string
}

type aiParsedDirectives struct {
	CleanText     string
	TrackQueries  []string
	Playlist      *aiPlaylistSpec
	BulkPlaylist  *aiBulkPlaylistSpec
	AddToPlaylist *aiAddToPlaylistSpec
	PlayQuery     string
	PlayQueue     *aiPlayQueueSpec
	LikeQueries   []string
	SetPrefs      *aiSetPrefsSpec
	ControlCmd    string
	DiscordQuery  string
	TelegramQuery string
	NavigateRoute string
}

func getAIProxyURL() string {
	if u := strings.TrimSpace(os.Getenv("AI_PROXY_URL")); u != "" {
		return u
	}
	return defaultAIProxyURL
}

// extractPlainChatText распаковывает текст из обычного сообщения или ::mm_msg:: конверта
func extractPlainChatText(raw string) string {
	trimmed := strings.TrimSpace(raw)
	const prefix = "::mm_msg::"
	if !strings.HasPrefix(trimmed, prefix) {
		return trimmed
	}
	var env struct {
		Kind    string `json:"kind"`
		Text    string `json:"text"`
		ReplyTo *struct {
			Preview string `json:"preview"`
		} `json:"reply_to"`
		Track *struct {
			Title  string `json:"title"`
			Artist string `json:"artist"`
		} `json:"track"`
		Playlist *struct {
			Name       string `json:"name"`
			TrackCount int    `json:"track_count"`
		} `json:"playlist"`
		Action *struct {
			Label string `json:"label"`
		} `json:"action"`
	}
	if err := json.Unmarshal([]byte(strings.TrimPrefix(trimmed, prefix)), &env); err != nil {
		return trimmed
	}
	if env.Kind == "track" && env.Track != nil {
		label := strings.TrimSpace(env.Track.Artist + " — " + env.Track.Title)
		if env.Text != "" {
			return env.Text + " (трек: " + label + ")"
		}
		return "Трек: " + label
	}
	if env.Kind == "playlist" && env.Playlist != nil {
		return fmt.Sprintf("Создан плейлист «%s» (%d треков)", env.Playlist.Name, env.Playlist.TrackCount)
	}
	if env.Kind == "action" && env.Action != nil {
		return "Действие в приложении: " + env.Action.Label
	}
	text := strings.TrimSpace(env.Text)
	if env.ReplyTo != nil && strings.TrimSpace(env.ReplyTo.Preview) != "" && text != "" {
		return fmt.Sprintf("[В ответ на: %s]\n%s", strings.TrimSpace(env.ReplyTo.Preview), text)
	}
	return text
}

func loadBotChatHistory(userID string, limit int) []aiHistoryItem {
	if db.DB == nil || userID == "" {
		return nil
	}
	if limit <= 0 {
		limit = 8
	}
	rows, err := db.DB.Query(
		`SELECT sender_id, payload FROM messages
		 WHERE ((sender_id = ? AND recipient_id = 'bot' AND COALESCE(deleted_by_sender, 0) = 0)
		    OR (sender_id = 'bot' AND recipient_id = ? AND COALESCE(deleted_by_recipient, 0) = 0))
		 ORDER BY timestamp DESC LIMIT ?`,
		userID, userID, limit+1,
	)
	if err != nil {
		return nil
	}
	defer rows.Close()

	var rev []aiHistoryItem
	for rows.Next() {
		var senderID, payload string
		if err := rows.Scan(&senderID, &payload); err != nil {
			continue
		}
		if strings.HasPrefix(strings.TrimSpace(payload), "::mm_msg::") {
			continue
		}
		plain := extractPlainChatText(payload)
		if plain == "" {
			continue
		}
		role := "user"
		if senderID == "bot" {
			role = "model"
		}
		rev = append(rev, aiHistoryItem{Role: role, Text: plain})
	}
	// Пропускаем самое последнее сообщение пользователя (оно передаётся в prompt отдельно)
	if len(rev) > 0 && rev[0].Role == "user" {
		rev = rev[1:]
	}
	out := make([]aiHistoryItem, 0, len(rev))
	for i := len(rev) - 1; i >= 0; i-- {
		out = append(out, rev[i])
	}
	return out
}

func loadUserMusicContext(userID string) string {
	if db.DB == nil || userID == "" {
		return ""
	}
	var parts []string

	if username := db.GetUsernameByID(userID); username != "" {
		parts = append(parts, "Имя пользователя: "+username)
	}

	var genresJSON, artistsJSON string
	if err := db.DB.QueryRow(
		`SELECT COALESCE(genres_json, '[]'), COALESCE(artists_json, '[]') FROM user_profiles WHERE user_id = ?`,
		userID,
	).Scan(&genresJSON, &artistsJSON); err == nil {
		var genres, artists []string
		_ = json.Unmarshal([]byte(genresJSON), &genres)
		_ = json.Unmarshal([]byte(artistsJSON), &artists)
		if len(genres) > 0 {
			if len(genres) > 6 {
				genres = genres[:6]
			}
			parts = append(parts, "Любимые жанры: "+strings.Join(genres, ", "))
		}
		if len(artists) > 0 {
			if len(artists) > 6 {
				artists = artists[:6]
			}
			parts = append(parts, "Любимые артисты: "+strings.Join(artists, ", "))
		}
	}

	// Последние 5 лайкнутых треков
	if rows, err := db.DB.Query(
		`SELECT track_json FROM liked_tracks WHERE user_id = ? ORDER BY created_at DESC LIMIT 5`,
		userID,
	); err == nil {
		var liked []string
		for rows.Next() {
			var raw string
			if rows.Scan(&raw) == nil {
				var t models.Track
				if json.Unmarshal([]byte(raw), &t) == nil && t.Title != "" {
					liked = append(liked, strings.TrimSpace(t.Artist+" — "+t.Title))
				}
			}
		}
		rows.Close()
		if len(liked) > 0 {
			parts = append(parts, "Недавние лайки: "+strings.Join(liked, "; "))
		}
	}

	// Плейлисты пользователя
	if rows, err := db.DB.Query(
		`SELECT name FROM playlists WHERE user_id = ? ORDER BY updated_at DESC LIMIT 6`,
		userID,
	); err == nil {
		var pNames []string
		for rows.Next() {
			var name string
			if rows.Scan(&name) == nil && name != "" {
				pNames = append(pNames, name)
			}
		}
		rows.Close()
		if len(pNames) > 0 {
			parts = append(parts, "Плейлисты пользователя: "+strings.Join(pNames, ", "))
		}
	}

	_, _, tgLinked := db.GetTelegramLink(userID)
	_, _, _, _, _, dcLinked := db.GetDiscordLink(userID)
	parts = append(parts, fmt.Sprintf("Интеграции: Telegram=%v, Discord=%v", tgLinked, dcLinked))

	return strings.Join(parts, "\n")
}

func truncateRunes(s string, maxRunes int) string {
	if maxRunes <= 0 {
		return ""
	}
	runes := []rune(s)
	if len(runes) <= maxRunes {
		return s
	}
	return string(runes[:maxRunes])
}

func parseAIDirectives(raw string) aiParsedDirectives {
	out := aiParsedDirectives{}

	// [TRACK: ...] (до 8 карточек)
	seen := make(map[string]struct{})
	for _, m := range trackMarkerRe.FindAllStringSubmatch(raw, -1) {
		if len(m) < 2 {
			continue
		}
		q := strings.TrimSpace(m[1])
		if q == "" {
			continue
		}
		key := strings.ToLower(q)
		if _, ok := seen[key]; ok {
			continue
		}
		seen[key] = struct{}{}
		out.TrackQueries = append(out.TrackQueries, q)
		if len(out.TrackQueries) >= 8 {
			break
		}
	}

	// [PLAYLIST_BULK: Название | Описание | категория_или_запрос | количество]
	if m := playlistBulkTagRe.FindStringSubmatch(raw); len(m) >= 2 {
		parts := strings.Split(m[1], "|")
		spec := &aiBulkPlaylistSpec{
			Description: "Собрано MusicMatch Bot из локальной базы",
			SourceOrQ:   "all",
			Count:       50,
		}
		if len(parts) >= 1 {
			spec.Name = sanitizeServerPayload(parts[0])
		}
		if len(parts) >= 2 {
			if desc := sanitizeServerPayload(parts[1]); desc != "" {
				spec.Description = desc
			}
		}
		if len(parts) >= 3 {
			if src := strings.TrimSpace(parts[2]); src != "" {
				spec.SourceOrQ = src
			}
		}
		if len(parts) >= 4 {
			if n, err := strconv.Atoi(strings.TrimSpace(parts[3])); err == nil && n > 0 {
				if n > 200 {
					n = 200
				}
				spec.Count = n
			}
		}
		if spec.Name != "" {
			spec.Name = truncateRunes(spec.Name, 80)
			spec.Description = truncateRunes(spec.Description, 220)
			out.BulkPlaylist = spec
		}
	}

	// [PLAYLIST: Название | Описание | Трек1 ; Трек2 ; ...] (до 25 треков)
	if m := playlistTagRe.FindStringSubmatch(raw); len(m) >= 2 {
		parts := strings.SplitN(m[1], "|", 3)
		spec := &aiPlaylistSpec{}
		if len(parts) >= 1 {
			spec.Name = sanitizeServerPayload(parts[0])
		}
		if len(parts) == 2 {
			spec.Description = "Подобрано MusicMatch Bot"
			rawTracks := parts[1]
			for _, q := range strings.Split(rawTracks, ";") {
				cleanQ := strings.TrimSpace(q)
				if cleanQ != "" {
					spec.TrackQueries = append(spec.TrackQueries, cleanQ)
				}
				if len(spec.TrackQueries) >= 25 {
					break
				}
			}
		} else if len(parts) >= 3 {
			spec.Description = sanitizeServerPayload(parts[1])
			for _, q := range strings.Split(parts[2], ";") {
				cleanQ := strings.TrimSpace(q)
				if cleanQ != "" {
					spec.TrackQueries = append(spec.TrackQueries, cleanQ)
				}
				if len(spec.TrackQueries) >= 25 {
					break
				}
			}
		}
		if spec.Name != "" && len(spec.TrackQueries) > 0 {
			spec.Name = truncateRunes(spec.Name, 80)
			spec.Description = truncateRunes(spec.Description, 220)
			out.Playlist = spec
		}
	}

	// [ADD_TO_PLAYLIST: Название_плейлиста | Трек 1 ; Трек 2]
	if m := addToPlaylistTagRe.FindStringSubmatch(raw); len(m) >= 2 {
		parts := strings.SplitN(m[1], "|", 2)
		if len(parts) == 2 {
			spec := &aiAddToPlaylistSpec{
				PlaylistName: sanitizeServerPayload(parts[0]),
			}
			for _, q := range strings.Split(parts[1], ";") {
				if cq := strings.TrimSpace(q); cq != "" {
					spec.TrackQueries = append(spec.TrackQueries, cq)
				}
				if len(spec.TrackQueries) >= 20 {
					break
				}
			}
			if len(spec.TrackQueries) > 0 {
				out.AddToPlaylist = spec
			}
		}
	}

	// [PLAY_QUEUE: категория_или_запрос | количество]
	if m := playQueueTagRe.FindStringSubmatch(raw); len(m) >= 2 {
		parts := strings.SplitN(m[1], "|", 2)
		spec := &aiPlayQueueSpec{
			SourceOrQ: strings.TrimSpace(parts[0]),
			Count:     25,
		}
		if len(parts) == 2 {
			if n, err := strconv.Atoi(strings.TrimSpace(parts[1])); err == nil && n > 0 {
				if n > 100 {
					n = 100
				}
				spec.Count = n
			}
		}
		if spec.SourceOrQ != "" {
			out.PlayQueue = spec
		}
	}

	// [LIKE: ...]
	for _, m := range likeTagRe.FindAllStringSubmatch(raw, -1) {
		if len(m) >= 2 {
			if q := strings.TrimSpace(m[1]); q != "" {
				out.LikeQueries = append(out.LikeQueries, q)
			}
		}
		if len(out.LikeQueries) >= 5 {
			break
		}
	}

	// [SET_PREFS: жанры=Rock,Anime | артисты=Kenshi Yonezu,YOASOBI]
	if m := setPrefsTagRe.FindStringSubmatch(raw); len(m) >= 2 {
		spec := &aiSetPrefsSpec{}
		for _, seg := range strings.Split(m[1], "|") {
			kv := strings.SplitN(seg, "=", 2)
			if len(kv) != 2 {
				continue
			}
			k := strings.ToLower(strings.TrimSpace(kv[0]))
			for _, v := range strings.Split(kv[1], ",") {
				cv := sanitizeServerPayload(v)
				if cv == "" {
					continue
				}
				if strings.Contains(k, "жанр") || strings.Contains(k, "genre") {
					spec.Genres = append(spec.Genres, cv)
				} else if strings.Contains(k, "артист") || strings.Contains(k, "artist") {
					spec.Artists = append(spec.Artists, cv)
				}
			}
		}
		if len(spec.Genres) > 0 || len(spec.Artists) > 0 {
			out.SetPrefs = spec
		}
	}

	if m := playTagRe.FindStringSubmatch(raw); len(m) >= 2 {
		out.PlayQuery = strings.TrimSpace(m[1])
	}
	if m := controlTagRe.FindStringSubmatch(raw); len(m) >= 2 {
		cmd := strings.ToLower(strings.TrimSpace(m[1]))
		switch cmd {
		case "pause", "resume", "next", "prev", "shuffle":
			out.ControlCmd = cmd
		}
	}
	if m := discordTagRe.FindStringSubmatch(raw); len(m) >= 2 {
		out.DiscordQuery = strings.TrimSpace(m[1])
	}
	if m := telegramTagRe.FindStringSubmatch(raw); len(m) >= 2 {
		out.TelegramQuery = strings.TrimSpace(m[1])
	}
	if m := navigateTagRe.FindStringSubmatch(raw); len(m) >= 2 {
		route := strings.TrimSpace(m[1])
		switch route {
		case "/discover", "/playlists", "/search", "/home", "/profile":
			out.NavigateRoute = route
		}
	}

	clean := raw
	for _, re := range []*regexp.Regexp{
		trackMarkerRe, playlistBulkTagRe, playlistTagRe, addToPlaylistTagRe,
		playQueueTagRe, playTagRe, likeTagRe, setPrefsTagRe,
		controlTagRe, discordTagRe, telegramTagRe, navigateTagRe,
	} {
		clean = re.ReplaceAllString(clean, "")
	}
	out.CleanText = strings.TrimSpace(clean)
	return out
}

func splitAPIKeys(raw string) []string {
	var out []string
	for _, part := range strings.Split(raw, ",") {
		k := strings.TrimSpace(part)
		if k != "" {
			out = append(out, k)
		}
	}
	return out
}

func requestDirectGeminiReply(ctx context.Context, apiKey, sysPrompt, userText string, history []aiHistoryItem) (string, error) {
	type geminiPart struct {
		Text string `json:"text"`
	}
	type geminiContent struct {
		Role  string       `json:"role,omitempty"`
		Parts []geminiPart `json:"parts"`
	}

	var contents []geminiContent
	for _, h := range history {
		txt := strings.TrimSpace(h.Text)
		if txt == "" {
			continue
		}
		role := "user"
		if h.Role == "model" || h.Role == "assistant" || h.Role == "bot" {
			role = "model"
		}
		contents = append(contents, geminiContent{
			Role:  role,
			Parts: []geminiPart{{Text: txt}},
		})
	}
	contents = append(contents, geminiContent{
		Role:  "user",
		Parts: []geminiPart{{Text: userText}},
	})

	modelsToTry := []string{
		"gemini-3.1-flash-lite-preview",
		"gemini-flash-lite-latest",
		"gemini-3-flash-preview",
		"gemini-3.1-flash-lite",
	}

	var lastErr error
	for _, modelName := range modelsToTry {
		payload := map[string]interface{}{
			"systemInstruction": map[string]interface{}{
				"parts": []map[string]string{{"text": sysPrompt}},
			},
			"contents": contents,
			"generationConfig": map[string]interface{}{
				"temperature":     0.75,
				"maxOutputTokens": 900,
			},
		}
		rawJSON, _ := json.Marshal(payload)
		mCtx, cancel := context.WithTimeout(ctx, 8*time.Second)
		endpoint := fmt.Sprintf("https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent?key=%s", modelName, apiKey)
		req, err := http.NewRequestWithContext(mCtx, http.MethodPost, endpoint, bytes.NewReader(rawJSON))
		if err != nil {
			cancel()
			lastErr = err
			continue
		}
		req.Header.Set("Content-Type", "application/json; charset=utf-8")
		resp, err := aiProxyClient.Do(req)
		if err != nil {
			cancel()
			lastErr = err
			continue
		}
		bodyBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 256*1024))
		resp.Body.Close()
		cancel()

		if resp.StatusCode != http.StatusOK {
			lastErr = fmt.Errorf("gemini %s status %d: %s", modelName, resp.StatusCode, string(bodyBytes))
			continue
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
		if err := json.Unmarshal(bodyBytes, &parsed); err == nil && len(parsed.Candidates) > 0 {
			var sb strings.Builder
			for _, p := range parsed.Candidates[0].Content.Parts {
				sb.WriteString(p.Text)
			}
			ans := strings.TrimSpace(sb.String())
			if ans != "" {
				return ans, nil
			}
		}
	}
	if lastErr == nil {
		lastErr = fmt.Errorf("gemini returned empty response")
	}
	return "", lastErr
}

func requestOpenAICompatibleReply(ctx context.Context, endpoint, apiKey, modelName, sysPrompt, userText string, history []aiHistoryItem) (string, error) {
	type msg struct {
		Role    string `json:"role"`
		Content string `json:"content"`
	}
	msgs := []msg{{Role: "system", Content: sysPrompt}}
	for _, h := range history {
		txt := strings.TrimSpace(h.Text)
		if txt == "" {
			continue
		}
		role := "user"
		if h.Role == "model" || h.Role == "assistant" || h.Role == "bot" {
			role = "assistant"
		}
		msgs = append(msgs, msg{Role: role, Content: txt})
	}
	msgs = append(msgs, msg{Role: "user", Content: userText})

	payload := map[string]interface{}{
		"model":       modelName,
		"messages":    msgs,
		"temperature": 0.75,
		"max_tokens":  900,
	}
	rawJSON, _ := json.Marshal(payload)
	mCtx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()

	req, err := http.NewRequestWithContext(mCtx, http.MethodPost, endpoint, bytes.NewReader(rawJSON))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json; charset=utf-8")
	req.Header.Set("Authorization", "Bearer "+apiKey)

	resp, err := aiProxyClient.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	bodyBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 256*1024))
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("openai-compat status %d: %s", resp.StatusCode, string(bodyBytes))
	}
	var parsed struct {
		Choices []struct {
			Message struct {
				Content string `json:"content"`
			} `json:"message"`
		} `json:"choices"`
	}
	if err := json.Unmarshal(bodyBytes, &parsed); err == nil && len(parsed.Choices) > 0 {
		ans := strings.TrimSpace(parsed.Choices[0].Message.Content)
		if ans != "" {
			return ans, nil
		}
	}
	return "", fmt.Errorf("empty openai-compat response")
}

func requestAIReply(ctx context.Context, userText string, history []aiHistoryItem, userContext string) (string, error) {
	proxyURL := getAIProxyURL()
	sysPrompt := `Ты — MusicMatch Bot, мощный AI-ассистент внутри приложения MusicMatch с полными правами управления библиотекой, плеером и интеграциями.
Отвечай строго на текущий вопрос пользователя живо, точно и кратко на русском языке (1–4 предложения).
Если пользователь задал обычный, бытовой или математический вопрос (например «2+3», «привет», «кто такой...») — просто ответь по существу и НЕ вызывай никакие команды.

Команды действий (пиши их ТОЛЬКО в самом конце ответа на отдельных строках и ТОЛЬКО когда пользователь прямо об этом просит):
1. Собрать БОЛЬШОЙ плейлист (от 10 до 200 треков мгновенно из базы: anime, vk, spotify, soundcloud, youtube, all, liked или любой жанр/запрос, например если просят «100 аниме опенингов» или «50 треков фонка»):
[PLAYLIST_BULK: Название плейлиста | Короткое описание | категория_или_запрос | количество]
2. Собрать точечный плейлист с конкретными треками (до 25 треков через точку с запятой):
[PLAYLIST: Название | Описание | Исполнитель 1 - Трек 1 ; Исполнитель 2 - Трек 2]
3. Добавить треки в уже существующий плейлист пользователя:
[ADD_TO_PLAYLIST: Название_или_последний | Исполнитель - Трек 1 ; Исполнитель - Трек 2]
4. Включить конкретный трек сразу в плеере приложения:
[PLAY: Исполнитель - Название]
5. Запустить целую очередь / радио из категории или по запросу (anime, vk, spotify, soundcloud, youtube, all или жанр):
[PLAY_QUEUE: категория_или_запрос | количество]
6. Посоветовать 1–8 треков карточками в чате (без автозапуска):
[TRACK: Исполнитель - Название]
7. Добавить трек в «Любимые» пользователя:
[LIKE: Исполнитель - Название]
8. Обновить музыкальные вкусы/предпочтения пользователя:
[SET_PREFS: жанры=Anime,Phonk | артисты=Kenshi Yonezu,YOASOBI]
9. Управлять текущим плеером:
[CONTROL: pause] или [CONTROL: resume] или [CONTROL: next] или [CONTROL: prev] или [CONTROL: shuffle]
10. Отправить трек в Telegram-бот:
[TELEGRAM: Исполнитель - Название]
11. Включить трек в голосовом канале Discord:
[DISCORD: Исполнитель - Название]
12. Дать кнопку перехода на экран приложения (/discover, /playlists, /search, /home, /profile):
[NAVIGATE: /playlists]

13. Расширенные действия (когда пользователь просит почистить дубли, переименовать, удалить трек, пересортировать, объединить плейлисты, сделать разбор вкусов или умное радио без уже лайкнутых) — верни ОДИН JSON-объект без markdown-блоков:
{"reply":"Короткий ответ","intent":"dedupe_playlist","actions":[{"type":"dedupe_playlist","playlist_name":"Название или последний","query":"параметр","count":15}]}
Доступные type в actions:
- dedupe_playlist: убрать дубли (playlist_name)
- rename_playlist: переименовать (playlist_name = старое, query = новое)
- delete_playlist_track: удалить трек из плейлиста (playlist_name, query = артист/название)
- reorder_playlist: пересортировать (playlist_name, query = short|long|artist|title|reverse)
- merge_playlists: объединить плейлисты (playlist_name = новое имя, query = "Плейлист 1 | Плейлист 2")
- taste_summary: разбор медиатеки, лайков и топ-5 артистов
- smart_radio: умная очередь без уже лайкнутых (query = запрос, count = 15, можно добавить "без ремиксов")
- play / like / create_playlist / add_tracks / set_prefs / telegram_send / discord_play

Для обычных вопросов не пиши сырой JSON или код, если об этом не просили.`

	if strings.TrimSpace(userContext) != "" {
		sysPrompt += "\n\nДанные текущего пользователя в MusicMatch:\n" + userContext
	}

	// Если AI_PROXY_URL не переопределён тестом, сначала используем прямые быстрые ключи (GROQ_API_KEY / GEMINI_API_KEY / OPENROUTER_API_KEY)
	getAISetting := func(envKey string) string {
		if dbVal := db.GetAdminSetting(envKey); dbVal != "" {
			return dbVal
		}
		return os.Getenv(envKey)
	}
	customProxy := strings.TrimSpace(os.Getenv("AI_PROXY_URL"))
	if customProxy == "" || customProxy == defaultAIProxyURL {
		for _, groqKey := range splitAPIKeys(getAISetting("GROQ_API_KEY")) {
			if ans, err := requestOpenAICompatibleReply(ctx, "https://api.groq.com/openai/v1/chat/completions", groqKey, "llama-3.3-70b-versatile", sysPrompt, userText, history); err == nil && ans != "" {
				return ans, nil
			}
		}
		for _, gemKey := range splitAPIKeys(getAISetting("GEMINI_API_KEY")) {
			if ans, err := requestDirectGeminiReply(ctx, gemKey, sysPrompt, userText, history); err == nil && ans != "" {
				return ans, nil
			} else if err != nil {
				log.Printf("[AI Bot] Gemini direct key err: %v", err)
			}
		}
		for _, orKey := range splitAPIKeys(getAISetting("OPENROUTER_API_KEY")) {
			if ans, err := requestOpenAICompatibleReply(ctx, "https://openrouter.ai/api/v1/chat/completions", orKey, "meta-llama/llama-3.3-70b-instruct:free", sysPrompt, userText, history); err == nil && ans != "" {
				return ans, nil
			}
		}
	}

	reqBody := aiProxyRequest{
		System:      sysPrompt,
		Prompt:      userText,
		History:     history,
		Temperature: 0.75,
		MaxTokens:   900,
	}

	rawJSON, err := json.Marshal(reqBody)
	if err != nil {
		return "", err
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, proxyURL, bytes.NewReader(rawJSON))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json; charset=utf-8")
	if secret := strings.TrimSpace(os.Getenv("AI_WORKER_SECRET")); secret != "" {
		req.Header.Set("X-Worker-Secret", secret)
	}

	resp, err := aiProxyClient.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()

	bodyBytes, err := io.ReadAll(io.LimitReader(resp.Body, 256*1024))
	if err != nil {
		return "", err
	}

	var parsed aiProxyResponse
	if err := json.Unmarshal(bodyBytes, &parsed); err != nil {
		return "", fmt.Errorf("bad AI proxy response (%d)", resp.StatusCode)
	}
	if resp.StatusCode != http.StatusOK || strings.TrimSpace(parsed.Answer) == "" {
		if parsed.Error != "" {
			return "", fmt.Errorf("AI proxy %d: %s", resp.StatusCode, parsed.Error)
		}
		return "", fmt.Errorf("AI proxy status %d", resp.StatusCode)
	}
	return strings.TrimSpace(parsed.Answer), nil
}

func resolveTrackForBot(query string) (models.Track, bool) {
	q := strings.TrimSpace(query)
	if q == "" {
		return models.Track{}, false
	}
	if localRows := db.SearchLocalTrackCatalog(q, "all", 1); len(localRows) > 0 {
		trs := catalogRowsToTracks(localRows)
		if len(trs) > 0 {
			return trs[0], true
		}
	}
	tracks, err := searchVKMusic(q, 1)
	if err != nil || len(tracks) == 0 {
		tracks, err = searchYouTubeMusic(q, 1)
	}
	if err != nil || len(tracks) == 0 {
		tracks, err = searchSoundCloud(q, 1)
	}
	if err != nil || len(tracks) == 0 {
		return models.Track{}, false
	}
	t := tracks[0]
	if strings.TrimSpace(t.VideoID) == "" {
		t.VideoID = t.ID
	}
	return t, true
}

func trackToCardMap(t models.Track) map[string]interface{} {
	videoID := strings.TrimSpace(t.VideoID)
	if videoID == "" {
		videoID = strings.TrimSpace(t.ID)
	}
	return map[string]interface{}{
		"id":               t.ID,
		"videoId":          videoID,
		"title":            t.Title,
		"artist":           t.Artist,
		"thumbnailUrl":     t.ThumbnailURL,
		"duration_seconds": t.DurationSeconds,
		"source":           t.Source,
	}
}

func buildTrackCardPayload(t models.Track) string {
	envelope := map[string]interface{}{
		"kind":  "track",
		"track": trackToCardMap(t),
	}
	b, _ := json.Marshal(envelope)
	return "::mm_msg::" + string(b)
}

func buildActionCardPayload(action map[string]interface{}) string {
	envelope := map[string]interface{}{
		"kind":   "action",
		"action": action,
	}
	b, _ := json.Marshal(envelope)
	return "::mm_msg::" + string(b)
}

func resolveBatchTracksForBot(sourceOrQ string, count int) []models.Track {
	if count <= 0 {
		count = 25
	}
	if count > 200 {
		count = 200
	}
	q := strings.TrimSpace(sourceOrQ)
	low := strings.ToLower(q)

	var out []models.Track
	switch low {
	case "anime", "аниме", "опенинги", "anime openings":
		if cached, ok := getCachedHomeFeed("anime", count); ok && len(cached) > 0 {
			out = append(out, cached...)
		}
		if len(out) < count {
			out = mergeUniqueFeedTracks(count, out, catalogRowsToTracks(db.GetCatalogTracksBySource("anime", count)))
		}
	case "vk", "вк", "русские", "russian":
		if cached, ok := getCachedHomeFeed("vk", count); ok && len(cached) > 0 {
			out = append(out, cached...)
		}
		if len(out) < count {
			out = mergeUniqueFeedTracks(count, out, catalogRowsToTracks(db.GetCatalogTracksBySource("vk", count)))
		}
	case "spotify", "спотифай":
		if cached, ok := getCachedHomeFeed("spotify", count); ok && len(cached) > 0 {
			out = append(out, cached...)
		}
		if len(out) < count {
			out = mergeUniqueFeedTracks(count, out, catalogRowsToTracks(db.GetCatalogTracksBySource("spotify", count)))
		}
	case "soundcloud", "саундклауд", "phonk", "фонк":
		if cached, ok := getCachedHomeFeed("soundcloud", count); ok && len(cached) > 0 {
			out = append(out, cached...)
		}
		if len(out) < count {
			out = mergeUniqueFeedTracks(count, out, catalogRowsToTracks(db.GetCatalogTracksBySource("soundcloud", count)))
		}
	case "youtube", "ютуб":
		if cached, ok := getCachedHomeFeed("youtube", count); ok && len(cached) > 0 {
			out = append(out, cached...)
		}
		if len(out) < count {
			out = mergeUniqueFeedTracks(count, out, catalogRowsToTracks(db.GetCatalogTracksBySource("youtube", count)))
		}
	case "all", "mixed", "микс", "":
		if cached, ok := getCachedHomeFeed("mixed", count); ok && len(cached) > 0 {
			out = append(out, cached...)
		}
		if len(out) < count {
			out = mergeUniqueFeedTracks(count, out, catalogRowsToTracks(db.GetCatalogTracksBySource("all", count)))
		}
	default:
		if rows := db.SearchLocalTrackCatalog(q, "all", count); len(rows) > 0 {
			out = append(out, catalogRowsToTracks(rows)...)
		}
		if len(out) < count {
			if vk, err := searchVKMusic(q, count); err == nil {
				out = mergeUniqueFeedTracks(count, out, vk)
			}
		}
		if len(out) < count {
			if yt, err := searchYouTubeMusic(q, count); err == nil {
				out = mergeUniqueFeedTracks(count, out, yt)
			}
		}
		if len(out) < count {
			if sc, err := searchSoundCloud(q, count); err == nil {
				out = mergeUniqueFeedTracks(count, out, sc)
			}
		}
	}

	if len(out) > count {
		out = out[:count]
	}
	return out
}

func saveTracksAsPlaylistInDB(userID, name, description string, resolved []models.Track) (string, error) {
	if db.DB == nil || len(resolved) == 0 {
		return "", fmt.Errorf("не удалось собрать плейлист")
	}

	palette := []string{"#7C4DFF", "#00E5FF", "#FF4081", "#5865F2", "#10B981"}
	color := palette[int(time.Now().UnixNano()%int64(len(palette)))]
	if color == "" {
		color = "#7C4DFF"
	}

	playlistID := uuid.New().String()
	now := time.Now().UTC().Format(time.RFC3339)

	tx, err := db.DB.Begin()
	if err != nil {
		return "", err
	}
	defer tx.Rollback()

	_, err = tx.Exec(
		`INSERT INTO playlists (id, user_id, name, description, cover_color, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?)`,
		playlistID, userID, name, description, color, now, now,
	)
	if err != nil {
		return "", err
	}

	cardTracks := make([]map[string]interface{}, 0, len(resolved))
	for idx, tr := range resolved {
		if strings.TrimSpace(tr.VideoID) == "" {
			tr.VideoID = tr.ID
		}
		rawTrack, _ := json.Marshal(tr)
		_, _ = tx.Exec(
			`INSERT INTO playlist_tracks (playlist_id, track_id, track_json, position, added_at)
			 VALUES (?, ?, ?, ?, ?)
			 ON CONFLICT(playlist_id, track_id) DO NOTHING`,
			playlistID, tr.ID, string(rawTrack), idx+1, now,
		)
		cardTracks = append(cardTracks, trackToCardMap(tr))
	}

	if err := tx.Commit(); err != nil {
		return "", err
	}

	envelope := map[string]interface{}{
		"kind": "playlist",
		"playlist": map[string]interface{}{
			"id":          playlistID,
			"name":        name,
			"description": description,
			"cover_color": color,
			"track_count": len(cardTracks),
			"tracks":      cardTracks,
		},
	}
	b, _ := json.Marshal(envelope)
	return "::mm_msg::" + string(b), nil
}

func getUserLikedTracksForBot(userID string, count int) []models.Track {
	if db.DB == nil || strings.TrimSpace(userID) == "" {
		return nil
	}
	if count <= 0 {
		count = 25
	}
	rows, err := db.DB.Query(
		`SELECT track_json FROM liked_tracks WHERE user_id = ? ORDER BY created_at DESC LIMIT ?`,
		userID, count,
	)
	if err != nil {
		return nil
	}
	defer rows.Close()

	var out []models.Track
	for rows.Next() {
		var raw string
		if rows.Scan(&raw) == nil {
			var tr models.Track
			if json.Unmarshal([]byte(raw), &tr) == nil && tr.ID != "" {
				out = append(out, tr)
			}
		}
	}
	return out
}

func createBulkPlaylistInDB(userID string, spec *aiBulkPlaylistSpec) (string, error) {
	if spec == nil {
		return "", fmt.Errorf("empty bulk spec")
	}
	low := strings.ToLower(strings.TrimSpace(spec.SourceOrQ))
	var resolved []models.Track
	if low == "liked" || low == "любимые" || low == "избранное" {
		resolved = getUserLikedTracksForBot(userID, spec.Count)
	} else {
		resolved = resolveBatchTracksForBot(spec.SourceOrQ, spec.Count)
	}
	if len(resolved) == 0 {
		return "", fmt.Errorf("не удалось найти треки по запросу «%s»", spec.SourceOrQ)
	}
	return saveTracksAsPlaylistInDB(userID, spec.Name, spec.Description, resolved)
}

func createBotPlaylistInDB(userID string, spec *aiPlaylistSpec) (string, error) {
	if db.DB == nil || spec == nil || len(spec.TrackQueries) == 0 {
		return "", fmt.Errorf("не удалось собрать плейлист")
	}

	resolved := make([]models.Track, 0, len(spec.TrackQueries))
	seenIDs := make(map[string]struct{})
	for _, q := range spec.TrackQueries {
		tr, ok := resolveTrackForBot(q)
		if !ok {
			continue
		}
		if _, dup := seenIDs[tr.ID]; dup {
			continue
		}
		seenIDs[tr.ID] = struct{}{}
		resolved = append(resolved, tr)
	}
	if len(resolved) == 0 {
		return "", fmt.Errorf("не удалось найти подходящие треки")
	}
	return saveTracksAsPlaylistInDB(userID, spec.Name, spec.Description, resolved)
}

func addTracksToExistingPlaylistInDB(userID string, spec *aiAddToPlaylistSpec) (string, int, error) {
	if db.DB == nil || spec == nil || len(spec.TrackQueries) == 0 {
		return "", 0, fmt.Errorf("нет треков для добавления")
	}
	var plID, plName string
	nameQ := strings.ToLower(strings.TrimSpace(spec.PlaylistName))
	if nameQ == "" || nameQ == "последний" || nameQ == "last" {
		err := db.DB.QueryRow(
			`SELECT id, name FROM playlists WHERE user_id = ? ORDER BY updated_at DESC LIMIT 1`,
			userID,
		).Scan(&plID, &plName)
		if err != nil {
			return "", 0, fmt.Errorf("плейлист не найден")
		}
	} else {
		rows, err := db.DB.Query(
			`SELECT id, name FROM playlists WHERE user_id = ? ORDER BY updated_at DESC LIMIT 50`,
			userID,
		)
		if err != nil {
			return "", 0, err
		}
		for rows.Next() {
			var id, nm string
			if rows.Scan(&id, &nm) == nil {
				if strings.Contains(strings.ToLower(nm), nameQ) {
					plID, plName = id, nm
					break
				}
			}
		}
		rows.Close()
		if plID == "" {
			return "", 0, fmt.Errorf("плейлист «%s» не найден", spec.PlaylistName)
		}
	}

	var maxPos int
	_ = db.DB.QueryRow(`SELECT COALESCE(MAX(position), 0) FROM playlist_tracks WHERE playlist_id = ?`, plID).Scan(&maxPos)

	now := time.Now().UTC().Format(time.RFC3339)
	added := 0
	for _, q := range spec.TrackQueries {
		tr, ok := resolveTrackForBot(q)
		if !ok {
			continue
		}
		rawTrack, _ := json.Marshal(tr)
		maxPos++
		res, err := db.DB.Exec(
			`INSERT INTO playlist_tracks (playlist_id, track_id, track_json, position, added_at)
			 VALUES (?, ?, ?, ?, ?)
			 ON CONFLICT(playlist_id, track_id) DO NOTHING`,
			plID, tr.ID, string(rawTrack), maxPos, now,
		)
		if err == nil {
			if aff, _ := res.RowsAffected(); aff > 0 {
				added++
			}
		}
	}
	if added > 0 {
		_, _ = db.DB.Exec(`UPDATE playlists SET updated_at = ? WHERE id = ?`, now, plID)
	}
	return plName, added, nil
}

func likeTrackForBotInDB(userID, query string) (models.Track, bool) {
	if db.DB == nil || userID == "" {
		return models.Track{}, false
	}
	tr, ok := resolveTrackForBot(query)
	if !ok {
		return models.Track{}, false
	}
	rawBytes, _ := json.Marshal(tr)
	_, err := db.DB.Exec(
		`INSERT INTO liked_tracks (user_id, track_id, track_json, created_at)
		 VALUES (?, ?, ?, CURRENT_TIMESTAMP)
		 ON CONFLICT(user_id, track_id) DO UPDATE SET track_json=excluded.track_json, created_at=CURRENT_TIMESTAMP`,
		userID, tr.ID, string(rawBytes),
	)
	if err != nil {
		return models.Track{}, false
	}
	return tr, true
}

func updateUserMusicPrefsForBotInDB(userID string, spec *aiSetPrefsSpec) error {
	if db.DB == nil || userID == "" || spec == nil {
		return fmt.Errorf("db unavailable")
	}
	var genresJSON, artistsJSON string
	_ = db.DB.QueryRow(
		`SELECT COALESCE(genres_json, '[]'), COALESCE(artists_json, '[]') FROM user_profiles WHERE user_id = ?`,
		userID,
	).Scan(&genresJSON, &artistsJSON)

	var curGenres, curArtists []string
	_ = json.Unmarshal([]byte(genresJSON), &curGenres)
	_ = json.Unmarshal([]byte(artistsJSON), &curArtists)

	mergeStr := func(base, extra []string) []string {
		seen := make(map[string]struct{}, len(base)+len(extra))
		var res []string
		for _, v := range append(base, extra...) {
			c := strings.TrimSpace(v)
			if c == "" {
				continue
			}
			k := strings.ToLower(c)
			if _, ok := seen[k]; ok {
				continue
			}
			seen[k] = struct{}{}
			res = append(res, c)
		}
		return res
	}
	if len(spec.Genres) > 0 {
		curGenres = mergeStr(curGenres, spec.Genres)
	}
	if len(spec.Artists) > 0 {
		curArtists = mergeStr(curArtists, spec.Artists)
	}

	gBytes, _ := json.Marshal(curGenres)
	aBytes, _ := json.Marshal(curArtists)
	_, err := db.DB.Exec(
		`INSERT INTO user_profiles (user_id, genres_json, artists_json, updated_at)
		 VALUES (?, ?, ?, CURRENT_TIMESTAMP)
		 ON CONFLICT(user_id) DO UPDATE SET genres_json = excluded.genres_json, artists_json = excluded.artists_json, updated_at = CURRENT_TIMESTAMP`,
		userID, string(gBytes), string(aBytes),
	)
	return err
}

func sendBotChatPayload(toUserID, idPrefix, payload string) {
	ChatHub.SendToUser(models.WSMessage{
		Type:      "message",
		ID:        fmt.Sprintf("%s_%d", idPrefix, time.Now().UnixNano()),
		From:      "bot",
		To:        toUserID,
		Payload:   payload,
		Timestamp: time.Now().UTC().Format(time.RFC3339),
	})
}

func executeBotTelegramAction(ctx context.Context, userID, query string) {
	chatID, _, linked := db.GetTelegramLink(userID)
	if !linked || chatID == 0 {
		sendBotChatPayload(userID, "bot_act", buildActionCardPayload(map[string]interface{}{
			"type":  "open_tab",
			"route": "/profile",
			"label": "Привязать Telegram в Профиле",
		}))
		return
	}
	tgMu.RLock()
	botToken := tgBotToken
	tgMu.RUnlock()
	if botToken == "" {
		sendBotChatPayload(userID, "bot_err", "Telegram-бот на сервере временно недоступен.")
		return
	}
	tr, ok := resolveTrackForBot(query)
	if !ok {
		sendBotChatPayload(userID, "bot_err", fmt.Sprintf("Не удалось найти трек «%s» для отправки в Telegram.", query))
		return
	}
	vid := tr.VideoID
	if vid == "" {
		vid = tr.ID
	}
	payload := telegramTrackPayload{
		VideoID:         vid,
		Title:           tr.Title,
		Artist:          tr.Artist,
		ThumbnailURL:    tr.ThumbnailURL,
		DurationSeconds: tr.DurationSeconds,
	}
	if _, _, err := deliverTrackToTelegramChat(ctx, botToken, chatID, payload); err != nil {
		sendBotChatPayload(userID, "bot_err", fmt.Sprintf("Не получилось отправить в Telegram: %v", err))
		return
	}
	sendBotChatPayload(userID, "bot_act", buildActionCardPayload(map[string]interface{}{
		"type":  "telegram_sent",
		"label": fmt.Sprintf("Отправлено в Telegram: %s — %s", tr.Artist, tr.Title),
		"track": trackToCardMap(tr),
	}))
}

func executeBotDiscordAction(ctx context.Context, userID, query string) {
	duid, _, _, _, _, linked := db.GetDiscordLink(userID)
	if !linked || duid == "" {
		sendBotChatPayload(userID, "bot_act", buildActionCardPayload(map[string]interface{}{
			"type":  "open_tab",
			"route": "/profile",
			"label": "Привязать Discord в Профиле",
		}))
		return
	}
	if !isDiscordBotOnline() {
		sendBotChatPayload(userID, "bot_err", "Discord-бот сейчас подключается, попробуй через пару секунд.")
		return
	}
	tr, ok := resolveTrackForBot(query)
	if !ok {
		sendBotChatPayload(userID, "bot_err", fmt.Sprintf("Не удалось найти трек «%s» для Discord.", query))
		return
	}
	vid := tr.VideoID
	if vid == "" {
		vid = tr.ID
	}
	playNow := true
	cmd := DiscordCommand{
		ID:            uuid.New().String(),
		Type:          "play",
		DiscordUserID: duid,
		PlayNow:       &playNow,
		Track: &DiscordTrackPayload{
			VideoID:         vid,
			Title:           tr.Title,
			Artist:          tr.Artist,
			ThumbnailURL:    tr.ThumbnailURL,
			DurationSeconds: tr.DurationSeconds,
			Source:          tr.Source,
		},
	}
	ackCtx, cancel := context.WithTimeout(ctx, discordAckTimeout)
	defer cancel()
	ack, acked, _ := enqueueDiscordCommandAndWait(ackCtx, cmd)
	if !acked || !ack.OK {
		msg := ack.Message
		if msg == "" {
			msg = "Зайди в голосовой канал Discord и попробуй ещё раз."
		}
		sendBotChatPayload(userID, "bot_err", msg)
		return
	}
	sendBotChatPayload(userID, "bot_act", buildActionCardPayload(map[string]interface{}{
		"type":  "discord_queued",
		"label": fmt.Sprintf("Играет в Discord: %s — %s", tr.Artist, tr.Title),
		"track": trackToCardMap(tr),
	}))
}

func buildSmartLocalBotReply(userText string) string {
	low := strings.ToLower(strings.TrimSpace(userText))
	src := "all"
	plTitle := "Подборка для тебя"
	plDesc := "Персональный микс из лучших треков каталога MusicMatch"
	if strings.Contains(low, "аниме") || strings.Contains(low, "опенинг") || strings.Contains(low, "anime") {
		src = "anime"
		plTitle = "Топ Аниме Опенингов"
		plDesc = "Культовые опенинги из каталога MusicMatch"
	} else if strings.Contains(low, "фонк") || strings.Contains(low, "phonk") || strings.Contains(low, "soundcloud") {
		src = "soundcloud"
		plTitle = "SoundCloud & Phonk Mix"
		plDesc = "Драйвовый фонк и электроника"
	} else if strings.Contains(low, "русск") || strings.Contains(low, "вк") || strings.Contains(low, "vk") {
		src = "vk"
		plTitle = "Русские Хиты"
		plDesc = "Топ-чарт русскоязычных треков"
	}

	if strings.Contains(low, "плейлист") || strings.Contains(low, "собери") || strings.Contains(low, "подборк") {
		count := 15
		if numRe := regexp.MustCompile(`\b(\d{1,3})\b`).FindStringSubmatch(low); len(numRe) >= 2 {
			if n, err := strconv.Atoi(numRe[1]); err == nil && n > 0 {
				if n > 200 {
					n = 200
				}
				count = n
			}
		}
		if src == "all" {
			stopWords := map[string]bool{
				"плейлист": true, "собери": true, "сделай": true, "создай": true,
				"подборку": true, "подборка": true, "треков": true, "песен": true,
				"музыки": true, "из": true, "для": true, "про": true, "мне": true,
			}
			var kept []string
			for _, w := range strings.Fields(userText) {
				lw := strings.ToLower(strings.Trim(w, ",.!?\"'«»()"))
				if lw == "" || stopWords[lw] {
					continue
				}
				if _, err := strconv.Atoi(lw); err == nil {
					continue
				}
				kept = append(kept, w)
			}
			customQ := strings.TrimSpace(strings.Join(kept, " "))
			if len([]rune(customQ)) >= 2 {
				src = customQ
				plTitle = customQ
				plDesc = "Подборка треков по запросу «" + customQ + "»"
			}
		}
		return fmt.Sprintf("Собираю для тебя плейлист «%s»!\n[PLAYLIST_BULK: %s | %s | %s | %d]",
			plTitle, plTitle, plDesc, src, count)
	}
	rows := db.GetCatalogTracksBySource(src, 30)

	if len(rows) >= 3 && (strings.Contains(low, "посоветуй") || strings.Contains(low, "трек") || strings.Contains(low, "музык") || strings.Contains(low, "песн")) {
		offset := int(time.Now().Unix() % int64(len(rows)-2))
		return fmt.Sprintf("Вот отличные треки под твоё настроение:\n[TRACK: %s - %s]\n[TRACK: %s - %s]\n[TRACK: %s - %s]",
			rows[offset].Artist, cleanTitleForAudioSearch(rows[offset].Title),
			rows[offset+1].Artist, cleanTitleForAudioSearch(rows[offset+1].Title),
			rows[offset+2].Artist, cleanTitleForAudioSearch(rows[offset+2].Title))
	}

	return getBotReply(userText)
}

func handleBotMessage(senderID, rawPayload string) {
	defer func() {
		if r := recover(); r != nil {
			log.Printf("[AI Bot] recovered panic for %s: %v", senderID, r)
		}
	}()

	userText := extractPlainChatText(rawPayload)
	if userText == "" {
		return
	}

	// Защита от одновременного флуда: не запускаем несколько параллельных генераций для одного пользователя
	botInFlightMu.Lock()
	if botInFlight[senderID] {
		botInFlightMu.Unlock()
		return
	}
	botInFlight[senderID] = true
	botInFlightMu.Unlock()
	defer func() {
		botInFlightMu.Lock()
		delete(botInFlight, senderID)
		botInFlightMu.Unlock()
	}()

	sendTyping := func(active bool) {
		ChatHub.SendToUser(models.WSMessage{
			Type:     "typing",
			From:     "bot",
			To:       senderID,
			IsTyping: active,
		})
	}

	// Показываем и периодически продлеваем индикатор «печатает...», пока ИИ ищет треки/создаёт плейлист
	sendTyping(true)
	stopTyping := make(chan struct{})
	go func() {
		defer func() {
			if r := recover(); r != nil {
				log.Printf("[AI Bot] typing ticker panic for %s: %v", senderID, r)
			}
		}()
		ticker := time.NewTicker(3 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-stopTyping:
				return
			case <-ticker.C:
				sendTyping(true)
			}
		}
	}()
	defer func() {
		close(stopTyping)
		sendTyping(false)
	}()

	history := loadBotChatHistory(senderID, 8)
	userCtx := loadUserMusicContext(senderID)

	ctx, cancel := context.WithTimeout(context.Background(), 40*time.Second)
	defer cancel()

	reply, err := requestAIReply(ctx, userText, history, userCtx)
	if err != nil {
		log.Printf("[AI Bot] fallback для %s: %v", senderID, err)
		reply = buildSmartLocalBotReply(userText)
	}

	directives := parseAIDirectives(reply)
	cleanText := directives.CleanText
	if strings.HasPrefix(strings.TrimSpace(reply), "{") {
		envRes := ExecuteEnvelopeWithRepair(ctx, reply, nil, func(_ string) string {
			return directives.CleanText
		})
		if envRes.Envelope.Reply != "" {
			cleanText = envRes.Envelope.Reply
		}
		if len(envRes.Envelope.Actions) > 0 {
			executeEnvelopeActions(ctx, senderID, envRes.Envelope.Actions)
		}
	}
	if cleanText != "" {
		sendBotChatPayload(senderID, "bot", cleanText)
	}

	// 1. Массовая сборка плейлиста (10–200 треков мгновенно из локальной базы)
	if directives.BulkPlaylist != nil {
		if plPayload, plErr := createBulkPlaylistInDB(senderID, directives.BulkPlaylist); plErr == nil {
			sendBotChatPayload(senderID, "bot_pl", plPayload)
		} else {
			log.Printf("[AI Bot] ошибка массового плейлиста для %s: %v", senderID, plErr)
			sendBotChatPayload(senderID, "bot_err", "Не удалось найти подходящие треки по этому запросу. Попробуйте уточнить название или исполнителя.")
		}
	}

	// 2. Создание точечного плейлиста в профиле пользователя + карточка в чат
	if directives.Playlist != nil {
		if plPayload, plErr := createBotPlaylistInDB(senderID, directives.Playlist); plErr == nil {
			sendBotChatPayload(senderID, "bot_pl", plPayload)
		} else {
			log.Printf("[AI Bot] ошибка создания плейлиста для %s: %v", senderID, plErr)
			sendBotChatPayload(senderID, "bot_err", "Не удалось найти указанные треки в каталоге. Попробуйте другой запрос.")
		}
	}

	// 3. Добавление треков в существующий плейлист
	if directives.AddToPlaylist != nil {
		if plName, added, addErr := addTracksToExistingPlaylistInDB(senderID, directives.AddToPlaylist); addErr == nil && added > 0 {
			sendBotChatPayload(senderID, "bot_act", buildActionCardPayload(map[string]interface{}{
				"type":  "open_tab",
				"route": "/playlists",
				"label": fmt.Sprintf("Добавлено %d трек(ов) в «%s»", added, plName),
			}))
		}
	}

	// 4. Автозапуск конкретного трека в плеере приложения
	if directives.PlayQuery != "" {
		if tr, ok := resolveTrackForBot(directives.PlayQuery); ok {
			sendBotChatPayload(senderID, "bot_play", buildActionCardPayload(map[string]interface{}{
				"type":  "play_track",
				"label": fmt.Sprintf("Включаю: %s — %s", tr.Artist, tr.Title),
				"track": trackToCardMap(tr),
			}))
		}
	}

	// 5. Запуск целой очереди / радио из категории или запроса
	if directives.PlayQueue != nil {
		lowQ := strings.ToLower(strings.TrimSpace(directives.PlayQueue.SourceOrQ))
		var qTracks []models.Track
		if lowQ == "liked" || lowQ == "любимые" || lowQ == "избранное" {
			qTracks = getUserLikedTracksForBot(senderID, directives.PlayQueue.Count)
		} else {
			qTracks = resolveBatchTracksForBot(directives.PlayQueue.SourceOrQ, directives.PlayQueue.Count)
		}
		if len(qTracks) > 0 {
			cardMaps := make([]map[string]interface{}, 0, len(qTracks))
			for _, qt := range qTracks {
				cardMaps = append(cardMaps, trackToCardMap(qt))
			}
			sendBotChatPayload(senderID, "bot_queue", buildActionCardPayload(map[string]interface{}{
				"type":   "play_queue",
				"label":  fmt.Sprintf("Запустить поток: %s (%d треков)", directives.PlayQueue.SourceOrQ, len(cardMaps)),
				"tracks": cardMaps,
			}))
		}
	}

	// 6. Добавление треков в «Любимые»
	for _, lq := range directives.LikeQueries {
		if tr, ok := likeTrackForBotInDB(senderID, lq); ok {
			sendBotChatPayload(senderID, "bot_like", buildActionCardPayload(map[string]interface{}{
				"type":  "play_track",
				"label": fmt.Sprintf("❤️ В любимые: %s — %s", tr.Artist, tr.Title),
				"track": trackToCardMap(tr),
			}))
		}
	}

	// 7. Обновление музыкальных вкусов/предпочтений
	if directives.SetPrefs != nil {
		if err := updateUserMusicPrefsForBotInDB(senderID, directives.SetPrefs); err == nil {
			sendBotChatPayload(senderID, "bot_prefs", buildActionCardPayload(map[string]interface{}{
				"type":  "open_tab",
				"route": "/home",
				"label": "Вкусы обновлены • Открыть «Для вас»",
			}))
		}
	}

	// 3. Команда управления плеером
	if directives.ControlCmd != "" {
		labels := map[string]string{
			"pause":   "Пауза в плеере",
			"resume":  "Продолжаем воспроизведение",
			"next":    "Следующий трек",
			"prev":    "Предыдущий трек",
			"shuffle": "Перемешиваем очередь",
		}
		sendBotChatPayload(senderID, "bot_ctrl", buildActionCardPayload(map[string]interface{}{
			"type":    "player_control",
			"command": directives.ControlCmd,
			"label":   labels[directives.ControlCmd],
		}))
	}

	// 4. Карточки рекомендованных треков
	for _, q := range directives.TrackQueries {
		if tr, ok := resolveTrackForBot(q); ok {
			sendBotChatPayload(senderID, "bot_trk", buildTrackCardPayload(tr))
		}
	}

	// 5. Прямая доставка трека в Telegram-бот
	if directives.TelegramQuery != "" {
		executeBotTelegramAction(ctx, senderID, directives.TelegramQuery)
	}

	// 6. Прямой запуск трека в голосовом канале Discord
	if directives.DiscordQuery != "" {
		executeBotDiscordAction(ctx, senderID, directives.DiscordQuery)
	}

	// 7. Кнопка перехода в нужный экран приложения
	if directives.NavigateRoute != "" {
		navLabels := map[string]string{
			"/playlists": "Открыть «Плейлисты»",
			"/discover":  "Открыть «Знакомства»",
			"/search":    "Открыть «Поиск»",
			"/home":      "Открыть «Главную»",
			"/profile":   "Открыть «Профиль»",
		}
		sendBotChatPayload(senderID, "bot_nav", buildActionCardPayload(map[string]interface{}{
			"type":  "open_tab",
			"route": directives.NavigateRoute,
			"label": navLabels[directives.NavigateRoute],
		}))
	}
}
