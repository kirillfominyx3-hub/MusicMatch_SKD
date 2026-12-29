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

func importYTDLPPlaylist(platform, rawURL string, limit int) (string, []models.Track, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 35*time.Second)
	defer cancel()

	args := appendYTDLPPluginAndRuntimeArgs([]string{
		"--flat-playlist",
		"--dump-single-json",
		"--no-warnings",
		"--playlist-end", fmt.Sprintf("%d", limit),
	})
	if platform == "youtube" {
		if cookiesFile := getYouTubeCookiesFile(); cookiesFile != "" {
			args = append(args, "--cookies", cookiesFile)
		}
	}
	args = append(args, "--", rawURL)

	cmd := exec.CommandContext(ctx, ytdlpPath, args...)
	var outBuf, errBuf bytes.Buffer
	cmd.Stdout = &outBuf
	cmd.Stderr = &errBuf
	if err := cmd.Run(); err != nil {
		return "", nil, fmt.Errorf("не удалось прочитать плейлист (%s)", strings.TrimSpace(truncateRunes(errBuf.String(), 180)))
	}

	var parsed ytdlpFlatPlaylistJSON
	if err := json.Unmarshal(outBuf.Bytes(), &parsed); err != nil {
		return "", nil, fmt.Errorf("не удалось разобрать ответ плейлиста")
	}

	tracks := make([]models.Track, 0, len(parsed.Entries))
	seen := make(map[string]struct{}, len(parsed.Entries))
	for _, e := range parsed.Entries {
		id := strings.TrimSpace(e.ID)
		title := sanitizeServerPayload(strings.TrimSpace(e.Title))
		if id == "" || title == "" || title == "[Private video]" || title == "[Deleted video]" {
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
	return truncateRunes(plTitle, 100), tracks, nil
}

type spotifyEmbedTrack struct {
	Title    string
	Artist   string
	Duration int
}

func importSpotifyPublicPlaylist(parsedURL *url.URL, limit int) (string, []models.Track, error) {
	m := spotifyPlaylistIDRe.FindStringSubmatch(parsedURL.Path)
	if len(m) < 3 {
		return "", nil, fmt.Errorf("укажите ссылку на плейлист или альбом Spotify (open.spotify.com/playlist/...)")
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
		return "", nil, fmt.Errorf("ошибка запроса Spotify")
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36")

	resp, err := client.Do(req)
	if err != nil {
		return "", nil, fmt.Errorf("не удалось открыть плейлист Spotify")
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return "", nil, fmt.Errorf("плейлист Spotify недоступен или приватный (HTTP %d)", resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, 2*1024*1024))
	if err != nil {
		return "", nil, fmt.Errorf("ошибка чтения ответа Spotify")
	}

	sm := nextDataScriptRe.FindSubmatch(body)
	if len(sm) < 2 {
		return "", nil, fmt.Errorf("не удалось прочитать список треков Spotify (возможно, плейлист приватный)")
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
		return "", nil, fmt.Errorf("ошибка разбора данных Spotify")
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
		return "", nil, fmt.Errorf("в этом плейлисте Spotify не найдено доступных треков")
	}

	// Параллельный поиск совпадений (ограничиваем до 4 потоков, чтобы не перегружать сервер)
	resolved := make([]*models.Track, len(rawItems))
	sem := make(chan struct{}, 4)
	var wg sync.WaitGroup
	for i, item := range rawItems {
		wg.Add(1)
		go func(idx int, st spotifyEmbedTrack) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			q := strings.TrimSpace(st.Artist + " " + st.Title)
			if q == "" {
				q = st.Title
			}
			hits, err := searchMusicWithSource(q, "all", 1)
			if err == nil && len(hits) > 0 {
				tr := hits[0]
				if tr.ID == "" {
					tr.ID = tr.VideoID
				}
				if tr.VideoID == "" {
					tr.VideoID = tr.ID
				}
				if tr.DurationSeconds <= 0 && st.Duration > 0 {
					tr.DurationSeconds = st.Duration
				}
				resolved[idx] = &tr
			}
		}(i, item)
	}
	wg.Wait()

	tracks := make([]models.Track, 0, len(rawItems))
	seen := make(map[string]struct{}, len(rawItems))
	for _, tr := range resolved {
		if tr == nil || tr.ID == "" {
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
	return truncateRunes(plTitle, 100), tracks, nil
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

	limit := req.MaxTracks
	if limit <= 0 || limit > 50 {
		limit = 35
	}

	platform, parsedURL, err := detectPlaylistPlatform(req.URL)
	if err != nil {
		sendJSONError(w, err.Error(), http.StatusBadRequest)
		return
	}

	var (
		detectedName string
		tracks       []models.Track
	)
	switch platform {
	case "vk":
		detectedName, tracks, err = resolveVKPublicURL(parsedURL.String(), limit)
	case "youtube", "soundcloud":
		detectedName, tracks, err = importYTDLPPlaylist(platform, parsedURL.String(), limit)
	case "spotify":
		detectedName, tracks, err = importSpotifyPublicPlaylist(parsedURL, limit)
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
		"source_platform": platform,
	})
}
