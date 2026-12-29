package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"os/exec"
	"regexp"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"
	"musicmatch-backend/db"
	"musicmatch-backend/models"
)

var (
	spotifyPlaylistIDRe = regexp.MustCompile(`^/(?:intl-[a-z]{2}/)?(playlist|album)/([A-Za-z0-9]{15,30})`)
	nextDataScriptRe    = regexp.MustCompile(`(?s)<script[^>]*id="__NEXT_DATA__"[^>]*>(.*?)</script>`)
)

type ytdlpFlatPlaylistJSON struct {
	Title   string `json:"title"`
	Entries []struct {
		ID          string  `json:"id"`
		Title       string  `json:"title"`
		Uploader    string  `json:"uploader"`
		Channel     string  `json:"channel"`
		Duration    float64 `json:"duration"`
		Thumbnail   string  `json:"thumbnail"`
		IEKey       string  `json:"ie_key"`
		Thumbnails  []struct {
			URL string `json:"url"`
		} `json:"thumbnails"`
	} `json:"entries"`
}

func detectPlaylistPlatform(rawURL string) (string, *url.URL, error) {
	trimmed := strings.TrimSpace(rawURL)
	if trimmed == "" {
		return "", nil, fmt.Errorf("укажите ссылку на плейлист")
	}
	parsed, err := url.Parse(trimmed)
	if err != nil || (parsed.Scheme != "https" && parsed.Scheme != "http") {
		return "", nil, fmt.Errorf("некорректная ссылка (нужен https://)")
	}
	if parsed.User != nil {
		return "", nil, fmt.Errorf("недопустимая ссылка")
	}
	host := strings.ToLower(strings.TrimPrefix(parsed.Hostname(), "www."))
	switch {
	case isAllowedVKHost(host):
		return "vk", parsed, nil
	case host == "youtube.com" || host == "m.youtube.com" || host == "music.youtube.com" || host == "youtu.be":
		return "youtube", parsed, nil
	case host == "soundcloud.com" || host == "m.soundcloud.com" || host == "on.soundcloud.com":
		return "soundcloud", parsed, nil
	case host == "open.spotify.com":
		return "spotify", parsed, nil
	default:
		return "", nil, fmt.Errorf("поддерживаются ссылки YouTube, Spotify, VK Музыка и SoundCloud")
	}
}

func importYTDLPPlaylist(platform, rawURL string, limit int) (string, []models.Track, []string, int, error) {
	isYouTubeMix := platform == "youtube" && strings.Contains(rawURL, "list=RD")
	if isYouTubeMix {
		// Для RD-миксов сначала пробуем БЕЗ cookies (как в режиме инкогнито),
		// чтобы не подмешивалась чужая персонализация из серверных куки.
		if title, tracks, missing, total, err := importYTDLPPlaylistOnce(platform, rawURL, limit, false); err == nil && len(tracks) > 0 {
			return title, tracks, missing, total, nil
		}
	}
	return importYTDLPPlaylistOnce(platform, rawURL, limit, true)
}

func importYTDLPPlaylistOnce(platform, rawURL string, limit int, useCookies bool) (string, []models.Track, []string, int, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 120*time.Second)
	defer cancel()

	args := appendYTDLPPluginAndRuntimeArgs([]string{
		"--flat-playlist",
		"--dump-single-json",
		"--no-warnings",
		"--ignore-errors",
		"--playlist-end", fmt.Sprintf("%d", limit),
	})
	if platform == "youtube" {
		args = append(args, "--extractor-args", "youtube:lang=ru")
		if useCookies {
			if cookiesFile := getYouTubeCookiesFile(); cookiesFile != "" {
				args = append(args, "--cookies", cookiesFile)
			}
		}
	}
	args = append(args, "--", rawURL)

	cmd := exec.CommandContext(ctx, ytdlpPath, args...)
	var outBuf, errBuf bytes.Buffer
	cmd.Stdout = &outBuf
	cmd.Stderr = &errBuf
	if err := cmd.Run(); err != nil && outBuf.Len() == 0 {
		return "", nil, nil, 0, fmt.Errorf("не удалось прочитать плейлист (%s)", strings.TrimSpace(truncateRunes(errBuf.String(), 180)))
	}

	var parsed ytdlpFlatPlaylistJSON
	if err := json.Unmarshal(outBuf.Bytes(), &parsed); err != nil {
		log.Printf("[PlaylistImport] %s JSON parse failed for %s: %v (stderr=%s)", platform, rawURL, err, strings.TrimSpace(truncateRunes(errBuf.String(), 200)))
		return "", nil, nil, 0, fmt.Errorf("не удалось разобрать ответ плейлиста")
	}
	if len(parsed.Entries) == 0 {
		log.Printf("[PlaylistImport] %s returned 0 entries for %s (stderr=%s)", platform, rawURL, strings.TrimSpace(truncateRunes(errBuf.String(), 200)))
	}

	tracks := make([]models.Track, 0, len(parsed.Entries))
	var missing []string
	seen := make(map[string]struct{}, len(parsed.Entries))
	totalSource := len(parsed.Entries)
	for _, e := range parsed.Entries {
		id := strings.TrimSpace(e.ID)
		title := sanitizeServerPayload(strings.TrimSpace(e.Title))
		if id == "" || title == "" || title == "[Private video]" || title == "[Deleted video]" {
			if title != "" && len(missing) < 15 {
				missing = append(missing, title)
			}
			continue
		}
		if platform == "soundcloud" && !strings.HasPrefix(id, "sc_") {
			id = "sc_" + id
		}
		if _, exists := seen[id]; exists {
			continue
		}
		seen[id] = struct{}{}

		artist := sanitizeServerPayload(strings.TrimSpace(e.Uploader))
		if artist == "" {
			artist = sanitizeServerPayload(strings.TrimSpace(e.Channel))
		}
		artist = strings.TrimSpace(strings.TrimSuffix(artist, " - Topic"))
		if artist == "" {
			if platform == "soundcloud" {
				artist = "SoundCloud"
			} else {
				artist = "YouTube"
			}
		}

		thumb := strings.TrimSpace(e.Thumbnail)
		if thumb == "" && len(e.Thumbnails) > 0 {
			thumb = strings.TrimSpace(e.Thumbnails[len(e.Thumbnails)-1].URL)
		}
		if thumb == "" && platform == "youtube" && validVideoIDRegex.MatchString(id) {
			thumb = fmt.Sprintf("https://i.ytimg.com/vi/%s/hqdefault.jpg", id)
		}

		tracks = append(tracks, models.Track{
			ID:              id,
			VideoID:         id,
			Title:           truncateRunes(title, 200),
			Artist:          truncateRunes(artist, 200),
			ThumbnailURL:    thumb,
			DurationSeconds: int(e.Duration),
			Source:          platform,
		})
		if len(tracks) >= limit {
			break
		}
	}

	plTitle := sanitizeServerPayload(strings.TrimSpace(parsed.Title))
	if plTitle == "" {
		if platform == "soundcloud" {
			plTitle = "Импорт SoundCloud"
		} else {
			plTitle = "Импорт YouTube"
		}
	}
	return truncateRunes(plTitle, 100), tracks, missing, totalSource, nil
}

type spotifyEmbedTrack struct {
	Title    string
	Artist   string
	Duration int
}

var undesiredVariantTokens = []string{
	"slowed", "reverb", "nightcore", "8d", "karaoke", "instrumental",
	"cover", "live", "remix", "sped up", "speed up", "1 hour", "loop", "amv", "edit",
}

func scoreTrackCandidate(wantTitle, wantArtist string, wantDur int, cand models.Track) int {
	wTitle := strings.ToLower(strings.TrimSpace(wantTitle))
	wArtist := strings.ToLower(strings.TrimSpace(wantArtist))
	cTitle := strings.ToLower(strings.TrimSpace(cand.Title))
	cArtist := strings.ToLower(strings.TrimSpace(cand.Artist))
	score := 0

	// Title match
	if cTitle == wTitle {
		score += 80
	} else if strings.Contains(cTitle, wTitle) {
		score += 45
	}
	wWords := strings.Fields(wTitle)
	if len(wWords) > 0 {
		matched := 0
		for _, w := range wWords {
			if len([]rune(w)) < 2 {
				continue
			}
			if strings.Contains(cTitle, w) {
				matched++
			}
		}
		score += (matched * 40) / len(wWords)
	}

	// Artist match (Spotify separates multiple artists with commas)
	primaryArtist := strings.TrimSpace(strings.Split(wArtist, ",")[0])
	if primaryArtist != "" {
		if strings.Contains(cArtist, primaryArtist) || strings.Contains(cTitle, primaryArtist) {
			score += 35
		} else {
			for _, aw := range strings.Fields(primaryArtist) {
				if len([]rune(aw)) >= 3 && (strings.Contains(cArtist, aw) || strings.Contains(cTitle, aw)) {
					score += 12
				}
			}
		}
	}

	// Duration match
	if wantDur > 0 && cand.DurationSeconds > 0 {
		diff := cand.DurationSeconds - wantDur
		if diff < 0 {
			diff = -diff
		}
		switch {
		case diff <= 3:
			score += 40
		case diff <= 8:
			score += 25
		case diff <= 15:
			score += 10
		case diff > 45:
			score -= 35
		case diff > 25:
			score -= 15
		}
	}

	// Penalize unwanted variants not in original title
	for _, tok := range undesiredVariantTokens {
		if strings.Contains(cTitle, tok) && !strings.Contains(wTitle, tok) {
			score -= 25
		}
	}
	return score
}

func pickBestTrackMatch(want spotifyEmbedTrack, hits []models.Track) *models.Track {
	if len(hits) == 0 {
		return nil
	}
	bestIdx := 0
	bestScore := -9999
	for i, h := range hits {
		sc := scoreTrackCandidate(want.Title, want.Artist, want.Duration, h)
		if sc > bestScore {
			bestScore = sc
			bestIdx = i
		}
	}
	tr := hits[bestIdx]
	if tr.ID == "" {
		tr.ID = tr.VideoID
	}
	if tr.VideoID == "" {
		tr.VideoID = tr.ID
	}
	if tr.DurationSeconds <= 0 && want.Duration > 0 {
		tr.DurationSeconds = want.Duration
	}
	return &tr
}

var cleanFeatRe = regexp.MustCompile(`(?i)\s*[\(\[]\s*(?:feat|ft|with)\.?\s+[^\)\]]+[\)\]]`)

func cleanSearchTitle(title string) string {
	s := cleanFeatRe.ReplaceAllString(title, "")
	if idx := strings.Index(s, " - "); idx > 3 {
		s = s[:idx]
	}
	return strings.TrimSpace(s)
}

func importSpotifyPublicPlaylist(parsedURL *url.URL, limit int) (string, []models.Track, []string, int, error) {
	m := spotifyPlaylistIDRe.FindStringSubmatch(parsedURL.Path)
	if len(m) < 3 {
		return "", nil, nil, 0, fmt.Errorf("укажите ссылку на плейлист или альбом Spotify (open.spotify.com/playlist/...)")
	}
	kind, spID := m[1], m[2]
	embedURL := fmt.Sprintf("https://open.spotify.com/embed/%s/%s", kind, spID)

	client := &http.Client{
		Timeout: 10 * time.Second,
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			if len(via) >= 3 {
				return fmt.Errorf("too many redirects")
			}
			h := strings.ToLower(strings.TrimPrefix(req.URL.Hostname(), "www."))
			if h != "open.spotify.com" {
				return fmt.Errorf("blocked redirect host")
			}
			return nil
		},
	}
	req, err := http.NewRequest(http.MethodGet, embedURL, nil)
	if err != nil {
		return "", nil, nil, 0, fmt.Errorf("ошибка запроса Spotify")
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36")

	resp, err := client.Do(req)
	if err != nil {
		return "", nil, nil, 0, fmt.Errorf("не удалось открыть плейлист Spotify")
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return "", nil, nil, 0, fmt.Errorf("плейлист Spotify недоступен или приватный (HTTP %d)", resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, 2*1024*1024))
	if err != nil {
		return "", nil, nil, 0, fmt.Errorf("ошибка чтения ответа Spotify")
	}

	sm := nextDataScriptRe.FindSubmatch(body)
	if len(sm) < 2 {
		return "", nil, nil, 0, fmt.Errorf("не удалось прочитать список треков Spotify (возможно, плейлист приватный)")
	}

	var nextData struct {
		Props struct {
			PageProps struct {
				State struct {
					Data struct {
						Entity struct {
							Name      string `json:"name"`
							Title     string `json:"title"`
							TrackList []struct {
								Title    string `json:"title"`
								Subtitle string `json:"subtitle"`
								Duration int    `json:"duration"`
							} `json:"trackList"`
						} `json:"entity"`
					} `json:"data"`
				} `json:"state"`
			} `json:"pageProps"`
		} `json:"props"`
	}
	if err := json.Unmarshal(sm[1], &nextData); err != nil {
		return "", nil, nil, 0, fmt.Errorf("ошибка разбора данных Spotify")
	}

	entity := nextData.Props.PageProps.State.Data.Entity
	rawItems := make([]spotifyEmbedTrack, 0, len(entity.TrackList))
	for _, it := range entity.TrackList {
		t := strings.TrimSpace(it.Title)
		a := strings.TrimSpace(strings.ReplaceAll(it.Subtitle, "\u00a0", " "))
		if t == "" {
			continue
		}
		rawItems = append(rawItems, spotifyEmbedTrack{
			Title:    t,
			Artist:   a,
			Duration: it.Duration / 1000,
		})
		if len(rawItems) >= limit {
			break
		}
	}
	if len(rawItems) == 0 {
		return "", nil, nil, 0, fmt.Errorf("в этом плейлисте Spotify не найдено доступных треков")
	}

	// Параллельный поиск совпадений (4 потока + retry по очищенному названию)
	resolved := make([]*models.Track, len(rawItems))
	sem := make(chan struct{}, 4)
	var wg sync.WaitGroup
	for i, item := range rawItems {
		wg.Add(1)
		go func(idx int, st spotifyEmbedTrack) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			primaryArtist := strings.TrimSpace(strings.Split(st.Artist, ",")[0])
			q1 := strings.TrimSpace(primaryArtist + " " + st.Title)
			if q1 == "" {
				q1 = st.Title
			}
			// Ищем строго на YouTube Music (единая площадка, без перемешивания с SoundCloud/VK)
			hits, err := searchYouTubeMusic(q1, 6)
			if err == nil && len(hits) > 0 {
				if best := pickBestTrackMatch(st, hits); best != nil {
					if scoreTrackCandidate(st.Title, st.Artist, st.Duration, *best) >= 35 {
						resolved[idx] = best
						return
					}
				}
			}
			// Fallback: очищенное название без (feat. ...) и ремикс-суффиксов
			// Строгий порог: не добавляем чужой/неподходящий трек
			ct := cleanSearchTitle(st.Title)
			q2 := strings.TrimSpace(primaryArtist + " " + ct)
			if q2 != "" && q2 != q1 {
				hits2, err2 := searchYouTubeMusic(q2, 6)
				if err2 == nil && len(hits2) > 0 {
					if best := pickBestTrackMatch(st, hits2); best != nil {
						if scoreTrackCandidate(st.Title, st.Artist, st.Duration, *best) >= 35 {
							resolved[idx] = best
							return
						}
					}
				}
			}
		}(i, item)
	}
	wg.Wait()

	tracks := make([]models.Track, 0, len(rawItems))
	var missing []string
	seen := make(map[string]struct{}, len(rawItems))
	for i, tr := range resolved {
		if tr == nil || tr.ID == "" {
			if len(missing) < 15 {
				missing = append(missing, strings.TrimSpace(rawItems[i].Artist+" — "+rawItems[i].Title))
			}
			continue
		}
		if _, exists := seen[tr.ID]; exists {
			continue
		}
		seen[tr.ID] = struct{}{}
		tracks = append(tracks, *tr)
	}

	plTitle := sanitizeServerPayload(strings.TrimSpace(entity.Name))
	if plTitle == "" {
		plTitle = sanitizeServerPayload(strings.TrimSpace(entity.Title))
	}
	if plTitle == "" {
		plTitle = "Импорт Spotify"
	}
	return truncateRunes(plTitle, 100), tracks, missing, len(rawItems), nil
}

// POST /playlists/import
func PlaylistImportHandler(w http.ResponseWriter, r *http.Request) {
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
	if db.DB == nil {
		sendJSONError(w, "База данных недоступна", http.StatusInternalServerError)
		return
	}

	var req struct {
		URL         string `json:"url"`
		Name        string `json:"name"`
		Description string `json:"description"`
		CoverColor  string `json:"cover_color"`
		MaxTracks   int    `json:"max_tracks"`
	}
	if err := decodeJSONLimited(w, r, &req, 16*1024); err != nil {
		sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
		return
	}

	// Всегда используем серверный лимит 1000, чтобы старые сборки клиента (которые слали max_tracks=35) не резали плейлист
	limit := 1000

	platform, parsedURL, err := detectPlaylistPlatform(req.URL)
	if err != nil {
		sendJSONError(w, err.Error(), http.StatusBadRequest)
		return
	}

	// Normalize YouTube watch URLs that carry a playlist ID (?list=PL..., ?list=RD..., etc.)
	// Строго разделяем хост: music.youtube.com остаётся music.youtube.com, youtube.com/youtu.be — www.youtube.com.
	if platform == "youtube" {
		if listID := strings.TrimSpace(parsedURL.Query().Get("list")); listID != "" {
			targetHost := "www.youtube.com"
			if strings.EqualFold(strings.TrimPrefix(parsedURL.Hostname(), "www."), "music.youtube.com") {
				targetHost = "music.youtube.com"
			}
			if strings.HasPrefix(listID, "RD") {
				if limit > 50 {
					limit = 50
				}
				// Для YouTube Mix/Radio (RD...) нужен /watch?v=...&list=RD... (а не /playlist?list=RD...)
				seedVID := strings.TrimSpace(parsedURL.Query().Get("v"))
				if seedVID == "" && len(listID) > 2 {
					candidate := strings.TrimPrefix(listID, "RD")
					if validVideoIDRegex.MatchString(candidate) {
						seedVID = candidate
					}
				}
				if seedVID != "" {
					parsedURL = &url.URL{
						Scheme:   "https",
						Host:     targetHost,
						Path:     "/watch",
						RawQuery: url.Values{"v": {seedVID}, "list": {listID}, "start_radio": {"1"}}.Encode(),
					}
				}
			} else {
				parsedURL = &url.URL{
					Scheme:   "https",
					Host:     targetHost,
					Path:     "/playlist",
					RawQuery: url.Values{"list": {listID}}.Encode(),
				}
			}
		}
	}

	var (
		detectedName  string
		tracks        []models.Track
		missingTracks []string
		totalSource   int
	)
	switch platform {
	case "vk":
		detectedName, tracks, err = resolveVKPublicURL(parsedURL.String(), limit)
		totalSource = len(tracks)
	case "youtube", "soundcloud":
		detectedName, tracks, missingTracks, totalSource, err = importYTDLPPlaylist(platform, parsedURL.String(), limit)
	case "spotify":
		detectedName, tracks, missingTracks, totalSource, err = importSpotifyPublicPlaylist(parsedURL, limit)
	}
	if err != nil {
		log.Printf("[PlaylistImport] %s failed for %s: %v", platform, callerID, err)
		sendJSONError(w, err.Error(), http.StatusBadGateway)
		return
	}
	if len(tracks) == 0 {
		sendJSONError(w, "Не удалось найти треки по этой ссылке (проверьте, что плейлист публичный)", http.StatusNotFound)
		return
	}

	name := sanitizeServerPayload(strings.TrimSpace(req.Name))
	if name == "" {
		name = detectedName
	}
	name = truncateRunes(name, 100)
	if name == "" {
		name = "Импортированный плейлист"
	}
	desc := sanitizeServerPayload(strings.TrimSpace(req.Description))
	if desc == "" {
		desc = fmt.Sprintf("Импортировано из %s", strings.ToUpper(platform))
	}
	desc = truncateRunes(desc, 300)
	color := sanitizeCoverColor(req.CoverColor)

	id := "pl_" + uuid.New().String()[:12]
	now := time.Now().UTC().Format(time.RFC3339)

	_, err = db.DB.Exec(
		`INSERT INTO playlists (id, user_id, name, description, cover_color, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?)`,
		id, callerID, name, desc, color, now, now,
	)
	if err != nil {
		sendJSONError(w, "Ошибка создания плейлиста", http.StatusInternalServerError)
		return
	}

	imported := 0
	for idx, tr := range tracks {
		tid := strings.TrimSpace(tr.ID)
		if tid == "" {
			tid = strings.TrimSpace(tr.VideoID)
		}
		if tid == "" {
			continue
		}
		tr.ID = tid
		if tr.VideoID == "" {
			tr.VideoID = tid
		}
		tr.Title = truncateRunes(sanitizeServerPayload(tr.Title), 200)
		tr.Artist = truncateRunes(sanitizeServerPayload(tr.Artist), 200)
		rawBytes, merr := json.Marshal(tr)
		if merr != nil {
			continue
		}
		_, ierr := db.DB.Exec(
			`INSERT INTO playlist_tracks (playlist_id, track_id, track_json, position, added_at)
			 VALUES (?, ?, ?, ?, ?)
			 ON CONFLICT(playlist_id, track_id) DO NOTHING`,
			id, tid, string(rawBytes), idx, now,
		)
		if ierr == nil {
			imported++
		}
	}

	created, ok := loadOwnedPlaylist(id, callerID)
	if !ok {
		sendJSONError(w, "Ошибка загрузки созданного плейлиста", http.StatusInternalServerError)
		return
	}

	log.Printf("[PlaylistImport] user=%s platform=%s id=%s tracks=%d", callerID, platform, id, imported)
	json.NewEncoder(w).Encode(map[string]interface{}{
		"id":              created.ID,
		"name":            created.Name,
		"description":     created.Description,
		"cover_color":     created.CoverColor,
		"track_count":     created.TrackCount,
		"tracks":          created.Tracks,
		"created_at":      created.CreatedAt,
		"updated_at":      created.UpdatedAt,
		"imported_count":  imported,
		"total_found":     len(tracks),
		"total_source":    totalSource,
		"skipped_count":   max(0, totalSource-imported),
		"missing_tracks":  missingTracks,
		"source_platform": platform,
	})
}
