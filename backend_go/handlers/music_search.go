package handlers

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"os/exec"
	"sort"
	"strconv"
	"strings"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/models"
)

// Парсинг строки длительности "3:45" или "1:02:30" в секунды
func parseDurationString(s string) int {
	s = strings.TrimSpace(s)
	parts := strings.Split(s, ":")
	if len(parts) == 2 {
		m, _ := strconv.Atoi(parts[0])
		sec, _ := strconv.Atoi(parts[1])
		return m*60 + sec
	} else if len(parts) == 3 {
		h, _ := strconv.Atoi(parts[0])
		m, _ := strconv.Atoi(parts[1])
		sec, _ := strconv.Atoi(parts[2])
		return h*3600 + m*60 + sec
	}
	return 0
}

// Поиск треков СПЕЦИАЛЬНО через YouTube Music API (фильтр: Songs / Песни)
func searchYouTubeMusic(query string, limit int) ([]models.Track, error) {
	reqBody := map[string]interface{}{
		"context": map[string]interface{}{
			"client": map[string]interface{}{
				"clientName":    "WEB_REMIX",
				"clientVersion": "1.20240101.01.00",
				"hl":            "ru",
				"gl":            "RU",
			},
		},
		"query":  query,
		"params": "EgWKAQIIAWoKEAUQAxAEEAkQBQ==", // Протобуф фильтра "Песни" (Songs) в YouTube Music
	}

	jsonBytes, err := json.Marshal(reqBody)
	if err != nil {
		return nil, err
	}

	req, err := http.NewRequest("POST", "https://music.youtube.com/youtubei/v1/search", bytes.NewReader(jsonBytes))
	if err != nil {
		return nil, err
	}

	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36")
	req.Header.Set("Referer", "https://music.youtube.com/")

	resp, err := ytmHTTPClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("ошибка запроса к YouTube Music: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("YouTube Music статус ответа: %d", resp.StatusCode)
	}

	var root struct {
		Contents struct {
			TabbedSearchResultsRenderer struct {
				Tabs []struct {
					TabRenderer struct {
						Content struct {
							SectionListRenderer struct {
								Contents []struct {
									MusicShelfRenderer struct {
										Contents []struct {
											MusicResponsiveListItemRenderer struct {
												PlaylistItemData struct {
													VideoID string `json:"videoId"`
												} `json:"playlistItemData"`
												FlexColumns []struct {
													MusicResponsiveListItemFlexColumnRenderer struct {
														Text struct {
															Runs []struct {
																Text string `json:"text"`
															} `json:"runs"`
														} `json:"text"`
													} `json:"musicResponsiveListItemFlexColumnRenderer"`
												} `json:"flexColumns"`
												Thumbnail struct {
													MusicThumbnailRenderer struct {
														Thumbnail struct {
															Thumbnails []struct {
																URL    string `json:"url"`
																Width  int    `json:"width"`
																Height int    `json:"height"`
															} `json:"thumbnails"`
														} `json:"thumbnail"`
													} `json:"musicThumbnailRenderer"`
												} `json:"thumbnail"`
											} `json:"musicResponsiveListItemRenderer"`
										} `json:"contents"`
									} `json:"musicShelfRenderer"`
								} `json:"contents"`
							} `json:"sectionListRenderer"`
						} `json:"content"`
					} `json:"tabRenderer"`
				} `json:"tabs"`
			} `json:"tabbedSearchResultsRenderer"`
		} `json:"contents"`
	}

	if err := json.NewDecoder(resp.Body).Decode(&root); err != nil {
		return nil, fmt.Errorf("ошибка декодирования ответа YouTube Music: %w", err)
	}

	var tracks []models.Track
	tabs := root.Contents.TabbedSearchResultsRenderer.Tabs
	if len(tabs) == 0 {
		return nil, fmt.Errorf("вкладки поиска не найдены")
	}

	sections := tabs[0].TabRenderer.Content.SectionListRenderer.Contents
	for _, section := range sections {
		shelf := section.MusicShelfRenderer
		if len(shelf.Contents) == 0 {
			continue
		}

		for _, item := range shelf.Contents {
			renderer := item.MusicResponsiveListItemRenderer
			videoID := renderer.PlaylistItemData.VideoID
			if videoID == "" {
				continue
			}

			// 1. Название трека
			title := "Unknown Track"
			if len(renderer.FlexColumns) > 0 {
				runs := renderer.FlexColumns[0].MusicResponsiveListItemFlexColumnRenderer.Text.Runs
				if len(runs) > 0 && runs[0].Text != "" {
					title = runs[0].Text
				}
			}

			// 2. Исполнители, Альбом, Длительность
			artist := "Unknown Artist"
			album := ""
			durationSec := 0

			if len(renderer.FlexColumns) > 1 {
				runs := renderer.FlexColumns[1].MusicResponsiveListItemFlexColumnRenderer.Text.Runs
				var artistParts []string
				var albumParts []string
				var durationStr string
				sectionIndex := 0

				for _, run := range runs {
					t := run.Text
					if strings.TrimSpace(t) == "•" {
						sectionIndex++
						continue
					}
					if sectionIndex == 0 {
						artistParts = append(artistParts, t)
					} else if sectionIndex == 1 {
						albumParts = append(albumParts, t)
					} else if sectionIndex >= 2 {
						durationStr = t
					}
				}

				if len(artistParts) > 0 {
					artist = strings.TrimSpace(strings.Join(artistParts, ""))
				}

				albumCandidate := strings.TrimSpace(strings.Join(albumParts, ""))
				if strings.Contains(albumCandidate, ":") && durationStr == "" {
					durationStr = albumCandidate
					album = ""
				} else {
					album = albumCandidate
				}

				if durationStr != "" {
					durationSec = parseDurationString(durationStr)
				}
			}

			// 3. Обложка высокого качества (заменяем =w60-h60 на =w544-h544)
			thumbURL := ""
			var thumbs []models.TrackThumbnail
			rawThumbs := renderer.Thumbnail.MusicThumbnailRenderer.Thumbnail.Thumbnails
			for _, t := range rawThumbs {
				u := t.URL
				if strings.Contains(u, "=w") {
					u = reSizeRegex.ReplaceAllString(u, "=w544-h544")
				}
				thumbs = append(thumbs, models.TrackThumbnail{
					URL:    u,
					Width:  t.Width,
					Height: t.Height,
				})
				thumbURL = u
			}

			var trackAlbum *models.TrackAlbum
			if album != "" {
				trackAlbum = &models.TrackAlbum{Name: album}
			}

			tracks = append(tracks, models.Track{
				ID:              videoID,
				VideoID:         videoID,
				Title:           title,
				Artist:          artist,
				Artists:         []models.TrackArtist{{Name: artist}},
				Album:           trackAlbum,
				Thumbnails:      thumbs,
				ThumbnailURL:    thumbURL,
				DurationSeconds: durationSec,
				Genres:          []string{},
				Source:          "youtube",
			})

			if limit > 0 && len(tracks) >= limit {
				return tracks, nil
			}
		}
	}

	return tracks, nil
}

// Запасной поиск через yt-dlp если YouTube Music API временно недоступен
func searchYouTubeFallback(query string, limit int) ([]models.Track, error) {
	if limit <= 0 || limit > 50 {
		limit = 20
	}

	searchTarget := fmt.Sprintf("ytsearch%d:%s", limit, query)
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()

	cmd := exec.CommandContext(ctx, ytdlpPath, searchTarget, "--dump-json", "--flat-playlist", "--no-warnings")
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}

	if err := cmd.Start(); err != nil {
		return nil, err
	}

	var tracks []models.Track
	scanner := bufio.NewScanner(stdout)

	for scanner.Scan() {
		line := scanner.Bytes()
		var item struct {
			ID         string `json:"id"`
			Title      string `json:"title"`
			Uploader   string `json:"uploader"`
			Channel    string `json:"channel"`
			Duration   int    `json:"duration"`
			Thumbnails []struct {
				URL    string `json:"url"`
				Width  int    `json:"width"`
				Height int    `json:"height"`
			} `json:"thumbnails"`
		}

		if err := json.Unmarshal(line, &item); err != nil {
			continue
		}
		if item.ID == "" || strings.HasPrefix(item.ID, "UC") {
			continue
		}

		artist := item.Uploader
		if artist == "" {
			artist = item.Channel
		}
		if artist == "" {
			artist = "Unknown"
		}

		thumbURL := ""
		var thumbs []models.TrackThumbnail
		for _, t := range item.Thumbnails {
			thumbs = append(thumbs, models.TrackThumbnail{
				URL:    t.URL,
				Width:  t.Width,
				Height: t.Height,
			})
			thumbURL = t.URL
		}

		tracks = append(tracks, models.Track{
			ID:              item.ID,
			VideoID:         item.ID,
			Title:           item.Title,
			Artist:          artist,
			Artists:         []models.TrackArtist{{Name: artist}},
			Thumbnails:      thumbs,
			ThumbnailURL:    thumbURL,
			DurationSeconds: item.Duration,
			Genres:          []string{},
			Source:          "youtube",
		})
	}

	cmd.Wait()
	return tracks, nil
}

// Поиск треков через SoundCloud API (через yt-dlp scsearch)
func searchSoundCloud(query string, limit int) ([]models.Track, error) {
	if limit <= 0 || limit > 50 {
		limit = 15
	}

	searchTarget := fmt.Sprintf("scsearch%d:%s", limit, query)
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()

	cmd := exec.CommandContext(ctx, ytdlpPath, searchTarget, "--dump-json", "--flat-playlist", "--no-warnings")
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}

	if err := cmd.Start(); err != nil {
		return nil, err
	}

	var tracks []models.Track
	scanner := bufio.NewScanner(stdout)
	buf := make([]byte, 256*1024)
	scanner.Buffer(buf, 2*1024*1024)

	for scanner.Scan() {
		line := scanner.Bytes()
		var item struct {
			ID           interface{} `json:"id"`
			Title        string      `json:"title"`
			Uploader     string      `json:"uploader"`
			Artist       string      `json:"artist"`
			Duration     float64     `json:"duration"`
			Availability string      `json:"availability"`
			Policy       string      `json:"policy"`
			Snipped      bool        `json:"snipped"`
			Thumbnails   []struct {
				URL    string `json:"url"`
				Width  int    `json:"width"`
				Height int    `json:"height"`
			} `json:"thumbnails"`
		}

		if err := json.Unmarshal(line, &item); err != nil {
			continue
		}

		rawID := strings.TrimSpace(fmt.Sprintf("%v", item.ID))
		if rawID == "" || rawID == "<nil>" {
			continue
		}

		trackID := "sc_" + rawID
		artist := strings.TrimSpace(item.Artist)
		if artist == "" {
			artist = strings.TrimSpace(item.Uploader)
		}
		if artist == "" {
			artist = "SoundCloud"
		}

		thumbURL := ""
		var thumbs []models.TrackThumbnail
		for _, t := range item.Thumbnails {
			if t.URL == "" || strings.Contains(t.URL, "default_avatar") {
				continue
			}
			thumbs = append(thumbs, models.TrackThumbnail{
				URL:    t.URL,
				Width:  t.Width,
				Height: t.Height,
			})
			if thumbURL == "" || strings.Contains(t.URL, "t500x500") || strings.Contains(t.URL, "t300x300") || strings.Contains(t.URL, "large") {
				thumbURL = t.URL
			}
		}
		if thumbURL == "" && len(thumbs) > 0 {
			thumbURL = thumbs[len(thumbs)-1].URL
		}

		durSec := int(item.Duration)
		tracks = append(tracks, models.Track{
			ID:              trackID,
			VideoID:         trackID,
			Title:           item.Title,
			Artist:          artist,
			Artists:         []models.TrackArtist{{Name: artist}},
			Thumbnails:      thumbs,
			ThumbnailURL:    thumbURL,
			DurationSeconds: durSec,
			Genres:          []string{},
			Source:          "soundcloud",
			IsPreview:       isSoundCloudPreview(durSec, item.Availability, item.Policy, item.Snipped),
		})
	}

	_ = cmd.Wait()
	return tracks, nil
}

// isSoundCloudPreview определяет 30-секундные превью SoundCloud GO+.
func isSoundCloudPreview(durationSec int, availability, policy string, snipped bool) bool {
	if snipped {
		return true
	}
	pol := strings.ToUpper(strings.TrimSpace(policy))
	if pol == "SNIP" || pol == "PREVIEW" {
		return true
	}
	avail := strings.ToLower(strings.TrimSpace(availability))
	if avail == "subscriber_only" || avail == "needs_auth" || avail == "premium_only" {
		return true
	}
	return durationSec >= 28 && durationSec <= 31
}

func normalizeSearchSource(source string) string {
	switch strings.ToLower(strings.TrimSpace(source)) {
	case "youtube", "soundcloud", "spotify", "vk", "anime":
		return strings.ToLower(strings.TrimSpace(source))
	default:
		return "all"
	}
}

// Главная функция поиска музыки (поддерживает source: all, vk, youtube, soundcloud, spotify + ссылки VK + RAM-кэш + таймаут SoundCloud)
func searchMusicWithSource(query, source string, limit int) ([]models.Track, error) {
	if limit <= 0 || limit > 50 {
		limit = 20
	}
	if isVKMusicURL(query) {
		_, tracks, err := resolveVKPublicURL(query, limit)
		return tracks, err
	}
	source = normalizeSearchSource(source)
	if source == "vk" {
		return searchVKMusic(query, limit)
	}

	cacheKey := source + ":" + strings.ToLower(strings.TrimSpace(query))
	searchCacheMu.RLock()
	cachedItem, hasCached := searchCache[cacheKey]
	searchCacheMu.RUnlock()
	if hasCached && len(cachedItem.tracks) > 0 && time.Now().Before(cachedItem.expiresAt) {
		return sliceLimitTracks(cachedItem.tracks, limit), nil
	}

	if rawDB, dbOK := db.GetSearchCache(cacheKey); dbOK {
		var dbTracks []models.Track
		if json.Unmarshal(rawDB, &dbTracks) == nil && len(dbTracks) > 0 {
			searchCacheMu.Lock()
			searchCache[cacheKey] = homeFeedCacheItem{
				tracks:    dbTracks,
				expiresAt: time.Now().Add(15 * time.Minute),
			}
			searchCacheMu.Unlock()
			return sliceLimitTracks(dbTracks, limit), nil
		}
	}

	var (
		ytTracks    []models.Track
		scTracks    []models.Track
		animeTracks []models.Track
		ytDone      = make(chan struct{})
		scCh        = make(chan []models.Track, 1)
		animeDone   = make(chan struct{})
	)

	if source == "anime" || isAnimeIntentQuery(query) {
		go func() {
			defer close(animeDone)
			animeTracks = searchAnimeCatalogTracks(query, 8)
		}()
	} else {
		close(animeDone)
	}

	remoteQuery := query
	if source == "anime" {
		lowQ := strings.ToLower(query)
		if !strings.Contains(lowQ, "anime") && !strings.Contains(lowQ, "opening") && !strings.Contains(lowQ, "опенинг") && !strings.Contains(lowQ, "аниме") {
			remoteQuery = query + " anime opening"
		}
	}

	if source == "all" || source == "youtube" || source == "spotify" || source == "anime" {
		go func() {
			defer close(ytDone)
			tracks, err := searchYouTubeMusic(remoteQuery, limit)
			if err != nil || len(tracks) == 0 {
				tracks, _ = searchYouTubeFallback(remoteQuery, limit)
			}
			for i := range tracks {
				if source == "spotify" {
					tracks[i].Source = "spotify"
				} else if source == "anime" {
					tracks[i].Source = "anime"
				} else if tracks[i].Source == "" {
					tracks[i].Source = "youtube"
				}
			}
			ytTracks = tracks
		}()
	} else {
		close(ytDone)
	}

	if source == "all" || source == "soundcloud" || source == "anime" {
		go func() {
			defer close(scCh)
			scLimit := limit
			if scLimit > 10 {
				scLimit = 10
			}
			if source == "all" {
				scLimit = limit / 2
				if scLimit < 5 {
					scLimit = 5
				}
			}
			tracks, err := searchSoundCloud(remoteQuery, scLimit)
			if err == nil {
				if source == "anime" {
					for i := range tracks {
						tracks[i].Source = "anime"
					}
				}
				scCh <- tracks
			} else {
				log.Printf("[Music] Ошибка поиска SoundCloud: %v", err)
			}
		}()
	} else {
		close(scCh)
	}

	<-animeDone
	<-ytDone
	if (source == "all" || source == "anime") && (len(ytTracks) > 0 || len(animeTracks) > 0) {
		// Если YouTube или каталог аниме уже ответили, ждём SoundCloud максимум 6 секунд, чтобы не ронять весь поиск
		select {
		case res := <-scCh:
			scTracks = res
		case <-time.After(6 * time.Second):
			log.Printf("[Music] SoundCloud не успел за 6s для %q — отдаём YouTube", query)
		}
	} else {
		scTracks = <-scCh
	}

	// Чередование результатов для баланса платформ (сначала точные совпадения аниме-каталога, затем YouTube/SoundCloud)
	var combined []models.Track
	seenIDs := make(map[string]struct{}, limit)
	appendUnique := func(t models.Track) {
		id := t.ID
		if id == "" {
			id = t.VideoID
		}
		if id != "" {
			if _, exists := seenIDs[id]; exists {
				return
			}
			seenIDs[id] = struct{}{}
		}
		combined = append(combined, t)
	}
	for _, t := range animeTracks {
		appendUnique(t)
	}

	maxLen := len(ytTracks)
	if len(scTracks) > maxLen {
		maxLen = len(scTracks)
	}

	for i := 0; i < maxLen; i++ {
		if i < len(ytTracks) {
			appendUnique(ytTracks[i])
		}
		if i < len(scTracks) {
			appendUnique(scTracks[i])
		}
	}

	if len(combined) == 0 {
		if localRows := db.SearchLocalTrackCatalog(query, source, limit); len(localRows) > 0 {
			return catalogRowsToTracks(localRows), nil
		}
		return nil, fmt.Errorf("треки не найдены")
	}

	searchCacheMu.Lock()
	searchCache[cacheKey] = homeFeedCacheItem{
		tracks:    combined,
		expiresAt: time.Now().Add(15 * time.Minute),
	}
	searchCacheMu.Unlock()

	if raw, err := json.Marshal(combined); err == nil {
		go db.SetSearchCache(cacheKey, raw, 6*3600)
	}
	persistTrackCatalogAsync(combined)

	if limit > 0 && len(combined) > limit {
		combined = combined[:limit]
	}

	return combined, nil
}

// GET /music/search?q=...&source=all|youtube|soundcloud|spotify&min_dur=...&max_dur=...&sort=...&limit=20
func MusicSearchHandler(w http.ResponseWriter, r *http.Request) {
	q := sanitizeServerPayload(r.URL.Query().Get("q"))
	if q == "" {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusBadRequest)
		json.NewEncoder(w).Encode(map[string]string{"detail": "Параметр q обязателен"})
		return
	}
	if len(q) > 120 {
		q = q[:120]
	}

	limit := 20
	if l := r.URL.Query().Get("limit"); l != "" {
		if val, err := strconv.Atoi(l); err == nil && val > 0 && val <= 50 {
			limit = val
		}
	}

	source := normalizeSearchSource(r.URL.Query().Get("source"))
	tracks, err := searchMusicWithSource(q, source, limit)
	if err != nil && strings.Contains(err.Error(), "треки не найдены") {
		tracks = []models.Track{}
		err = nil
	}
	if err != nil {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusInternalServerError)
		json.NewEncoder(w).Encode(map[string]string{"detail": fmt.Sprintf("Ошибка поиска: %s", err.Error())})
		return
	}

	// Фильтр по длительности (min_dur / max_dur в секундах)
	minDur, _ := strconv.Atoi(r.URL.Query().Get("min_dur"))
	maxDur, _ := strconv.Atoi(r.URL.Query().Get("max_dur"))
	if minDur > 0 || maxDur > 0 {
		filtered := make([]models.Track, 0, len(tracks))
		for _, t := range tracks {
			if minDur > 0 && t.DurationSeconds < minDur {
				continue
			}
			if maxDur > 0 && t.DurationSeconds > maxDur {
				continue
			}
			filtered = append(filtered, t)
		}
		tracks = filtered
	}

	// Сортировка результатов
	sortParam := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("sort")))
	switch sortParam {
	case "duration_asc":
		sort.SliceStable(tracks, func(i, j int) bool {
			return tracks[i].DurationSeconds < tracks[j].DurationSeconds
		})
	case "duration_desc":
		sort.SliceStable(tracks, func(i, j int) bool {
			return tracks[i].DurationSeconds > tracks[j].DurationSeconds
		})
	case "title":
		sort.SliceStable(tracks, func(i, j int) bool {
			return strings.ToLower(tracks[i].Title) < strings.ToLower(tracks[j].Title)
		})
	}

	// Сразу в фоне прогреваем первые 3 трека из результатов поиска
	PrewarmTracks(tracks, 3)

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]interface{}{
		"query":   q,
		"source":  source,
		"results": tracks,
	})
}

// MusicSuggestHandler мгновенно отдаёт подсказки из локального SQLite-каталога (для Discord autocomplete, <50ms)
// и при нехватке результатов в фоне прогревает обычный поиск.
func MusicSuggestHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	q := sanitizeServerPayload(strings.TrimSpace(r.URL.Query().Get("q")))
	if len(q) < 2 {
		json.NewEncoder(w).Encode(map[string]interface{}{"query": q, "results": []models.Track{}})
		return
	}
	if len([]rune(q)) > 100 {
		q = truncateRunes(q, 100)
	}
	limit := 10
	if l := r.URL.Query().Get("limit"); l != "" {
		if val, err := strconv.Atoi(l); err == nil && val > 0 && val <= 25 {
			limit = val
		}
	}

	// 1. Проверяем кэш недавнего поиска
	cacheKey := fmt.Sprintf("all:%d:%s", limit, strings.ToLower(q))
	searchCacheMu.RLock()
	if item, ok := searchCache[cacheKey]; ok && time.Now().Before(item.expiresAt) && len(item.tracks) > 0 {
		tracks := item.tracks
		searchCacheMu.RUnlock()
		if len(tracks) > limit {
			tracks = tracks[:limit]
		}
		json.NewEncoder(w).Encode(map[string]interface{}{"query": q, "results": tracks, "cached": true})
		return
	}
	searchCacheMu.RUnlock()

	// 2. Мгновенный поиск по локальному каталогу SQLite (~13 600+ треков)
	localRows := db.SearchLocalTrackCatalog(q, "all", limit)
	tracks := catalogRowsToTracks(localRows)

	// 3. Если в локальном каталоге мало совпадений — в фоне прогреваем живой поиск
	if len(tracks) < 3 {
		go func(query string) {
			_, _ = searchMusicWithSource(query, "all", 10)
		}(q)
	}

	json.NewEncoder(w).Encode(map[string]interface{}{
		"query":   q,
		"results": tracks,
	})
}
