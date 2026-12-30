package handlers

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/models"
)

var spotifyFeedQueries = []string{
	"Spotify Top Hits Global",
	"Today's Top Hits Spotify",
	"Spotify Viral 50 Global",
	"The Weeknd top songs",
	"Billie Eilish best songs",
	"Drake top tracks hits",
	"Travis Scott popular songs",
	"Kendrick Lamar greatest hits",
	"Eminem best songs hits",
	"Lady Gaga Bruno Mars hits",
	"Dua Lipa Sabrina Carpenter hits",
	"Taylor Swift top songs",
	"Ariana Grande popular songs",
	"Post Malone best hits",
	"Imagine Dragons top songs",
	"Coldplay greatest hits",
	"Linkin Park popular songs",
	"Arctic Monkeys best tracks",
	"Lana Del Rey popular songs",
	"Rihanna Calvin Harris hits",
	"David Guetta Avicii EDM hits",
	"Daft Punk Justice electronic",
	"Ed Sheeran Shawn Mendes hits",
	"Justin Bieber SZA top songs",
	"Bad Bunny Latin hits",
	"Stray Kids BTS BLACKPINK K-Pop",
	"Metro Boomin Future 21 Savage",
	"Playboi Carti Yeat rage hits",
	"Nirvana Queen rock classics",
	"Red Hot Chili Peppers Muse hits",
	"Tame Impala Gorillaz indie",
	"Fred again Peggy Gou house hits",
	"OneRepublic Maroon 5 pop hits",
	"Twenty One Pilots Panic At The Disco",
}

var soundcloudFeedQueries = []string{
	"Kordhell Murder In My Mind",
	"DVRST Close Eyes",
	"INTERWORLD Metamorphosis",
	"Hensonn Sahara",
	"Oneheart Reidenshi snowfall",
	"Mareux The Perfect Girl",
	"Pastel Ghost Dark Beach",
	"Crystal Castles Transgender",
	"Joji Glimpse of Us",
	"Lil Peep Star Shopping",
	"Juice WRLD Lucid Dreams",
	"XXXTENTACION Jocelyn Flores",
	"Suicideboys Paris",
	"Bones CtrlAltDelete",
	"Yeat Money So Big",
	"Tame Impala The Less I Know The Better",
	"Flume Never Be Like You",
	"Fred again Delilah",
	"Disclosure Latch",
	"Kaytranada 10%",
	"Cigarettes After Sex Apocalypse",
	"Mac DeMarco Chamber of Reflection",
	"TV Girl Lovers Rock",
	"Bakar Hell N Back",
	"Dominic Fike 3 Nights",
	"Frank Ocean Pink + White",
	"Steve Lacy Bad Habit",
	"Clairo Pretty Girl",
	"Men I Trust Show Me How",
	"BoyWithUke Toxic",
}

var feedSpamTitleKeywords = []string{
	"top hits",
	"best songs",
	"best of ",
	"best edm",
	"compilation",
	"nonstop",
	"non stop",
	"megamix",
	"mashup",
	"full album",
	"playlist",
	"1 hour",
	"2 hour",
	"3 hour",
	"hits 202",
	"mix 202",
	"сборник",
	"хиты 202",
	"песни 202",
	"подборка",
	"dj set",
	"live at",
	"karaoke",
	"караоке",
	"backing track",
	"sped up",
	"speed up",
	"slowed",
	"nightcore",
	"8d audio",
	"montagem",
	"brazilian",
	"phonk terror",
	"barudak",
	"slap dat",
	"russian jingle",
}

var feedSpamArtistKeywords = []string{
	"lykyor",
	"black lions beatz",
	"panda remix",
	"bangla too",
	"lumivox",
	"explorers of the inter",
}

func isCleanFeedTrack(t models.Track) bool {
	title := strings.TrimSpace(t.Title)
	if title == "" {
		return false
	}
	if strings.TrimSpace(t.ThumbnailURL) == "" {
		return false
	}
	// Отсеиваем короткие обрывки (<75с) и часовые миксы/сборники (>7 мин)
	if t.DurationSeconds > 0 && (t.DurationSeconds < 75 || t.DurationSeconds > 420) {
		return false
	}
	lt := strings.ToLower(title)
	for _, kw := range feedSpamTitleKeywords {
		if strings.Contains(lt, kw) {
			return false
		}
	}
	la := strings.ToLower(strings.TrimSpace(t.Artist))
	for _, kw := range feedSpamArtistKeywords {
		if strings.Contains(la, kw) {
			return false
		}
	}
	return true
}

func filterCleanFeedTracks(tracks []models.Track) []models.Track {
	out := make([]models.Track, 0, len(tracks))
	for _, t := range tracks {
		if isCleanFeedTrack(t) {
			out = append(out, t)
		}
	}
	return out
}

var youtubeFeedQueries = []string{
	"топ чарт хиты",
	"мировые хиты чарт",
	"Billboard Hot 100 hits",
	"most viewed music hits",
	"pop megahits 2024 2025",
	"hip hop rap anthems",
	"rock classics anthems",
	"electronic dance festival hits",
	"eurodance 90s 2000s hits",
	"2010s nostalgic pop hits",
	"80s synthpop classics",
	"R&B soul modern hits",
	"alternative indie rock hits",
	"metalcore hard rock anthems",
	"latin reggaeton global hits",
	"k-pop global chart hits",
	"j-pop city pop hits",
	"synthwave cyberpunk music",
	"workout gym motivation music",
	"chill lounge electronic music",
	"acoustic covers popular songs",
	"sad emotional hits songs",
	"summer beach party hits",
	"car bass music hits",
	"gaming montage electronic music",
	"phonk workout bass hits",
	"популярные русские и мировые хиты",
	"Molchat Doma Ploho post punk",
	"dark pop hits songs",
	"disco funk groove hits",
	"epic soundtrack music hits",
	"dance pop club chart",
	"indie pop viral songs",
	"classic hip hop 2000s",
}

func harvestMultiQueryTracks(queries []string, sourceTag string, targetCount int) []models.Track {
	if targetCount <= 0 {
		targetCount = 350
	}
	results := make([][]models.Track, len(queries))
	sem := make(chan struct{}, 8)
	var wg sync.WaitGroup

	for i, q := range queries {
		wg.Add(1)
		go func(idx int, query string) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			list, err := searchYouTubeMusic(query, 20)
			if err == nil && len(list) > 0 {
				clean := filterCleanFeedTracks(list)
				for j := range clean {
					clean[j].Source = sourceTag
				}
				results[idx] = clean
			}
		}(i, q)
	}
	wg.Wait()

	merged := mergeUniqueFeedTracks(targetCount, results...)
	if len(merged) == 0 && len(queries) > 0 {
		if fb, err := searchYouTubeFallback(queries[0], 20); err == nil {
			for i := range fb {
				fb[i].Source = sourceTag
			}
			merged = fb
		}
	}
	return merged
}

// Топ-хиты Spotify (300+ мировых вирусных треков с тегом spotify)
func getSpotifyTopHits(limit int) ([]models.Track, error) {
	return fetchHomeFeedSingleflight("spotify", limit, func() ([]models.Track, error) {
		tracks := harvestMultiQueryTracks(spotifyFeedQueries, "spotify", 380)
		if len(tracks) == 0 {
			return nil, fmt.Errorf("spotify feed unavailable")
		}
		return tracks, nil
	})
}

// Вирусные треки SoundCloud (отборные треки без спам-ремиксов и пустых обложек)
func getSoundCloudViral(limit int) ([]models.Track, error) {
	return fetchHomeFeedSingleflight("soundcloud", limit, func() ([]models.Track, error) {
		tracks := harvestMultiQueryTracks(soundcloudFeedQueries, "soundcloud", 360)
		tracks = filterCleanFeedTracks(tracks)
		if len(tracks) == 0 {
			return nil, fmt.Errorf("soundcloud feed unavailable")
		}
		return tracks, nil
	})
}

// Чарты YouTube Music (300+ треков)
func getYouTubeTopCharts(limit int) ([]models.Track, error) {
	return fetchHomeFeedSingleflight("youtube", limit, func() ([]models.Track, error) {
		tracks := harvestMultiQueryTracks(youtubeFeedQueries, "youtube", 380)
		if len(tracks) == 0 {
			return nil, fmt.Errorf("youtube feed unavailable")
		}
		return tracks, nil
	})
}

// Смешанные рекомендации из разных стримингов (VK + Spotify + SoundCloud + YouTube Music + Anime, 350+ треков)
func getMixedRecommendations(limit int) ([]models.Track, error) {
	return fetchHomeFeedSingleflight("mixed", limit, func() ([]models.Track, error) {
		var (
			vkTracks    []models.Track
			spTracks    []models.Track
			scTracks    []models.Track
			ytTracks    []models.Track
			animeTracks []models.Track
			wg          sync.WaitGroup
		)

		wg.Add(5)
		go func() {
			defer wg.Done()
			if t, err := getVKTopHits(100); err == nil {
				vkTracks = t
			}
		}()
		go func() {
			defer wg.Done()
			if t, err := getSpotifyTopHits(100); err == nil {
				spTracks = t
			}
		}()
		go func() {
			defer wg.Done()
			if t, err := getSoundCloudViral(100); err == nil {
				scTracks = t
			}
		}()
		go func() {
			defer wg.Done()
			if t, err := getYouTubeTopCharts(100); err == nil {
				ytTracks = t
			}
		}()
		go func() {
			defer wg.Done()
			if t, err := getAnimeOpeningsFeed(100); err == nil {
				animeTracks = t
			}
		}()
		wg.Wait()

		maxLen := len(vkTracks)
		for _, n := range []int{len(spTracks), len(scTracks), len(ytTracks), len(animeTracks)} {
			if n > maxLen {
				maxLen = n
			}
		}

		// Приоритет на известные мировые хиты (Spotify + YouTube), затем VK, SoundCloud и Anime,
		// чтобы лента «В тренде» не дублировала первые карточки из полок ниже и не мешала мусор.
		var combined []models.Track
		for i := 0; i < maxLen; i++ {
			if i < len(spTracks) {
				combined = append(combined, spTracks[i])
			}
			if i < len(ytTracks) {
				combined = append(combined, ytTracks[i])
			}
			if i < len(vkTracks) {
				combined = append(combined, vkTracks[i])
			}
			if i < len(scTracks) {
				combined = append(combined, scTracks[i])
			}
			if i < len(animeTracks) {
				combined = append(combined, animeTracks[i])
			}
		}

		combined = mergeUniqueFeedTracks(450, filterCleanFeedTracks(combined))
		if len(combined) == 0 {
			return nil, fmt.Errorf("не удалось загрузить смешанные рекомендации")
		}
		return combined, nil
	})
}

func loadFeedBySource(src string, limit int) ([]models.Track, error) {
	switch src {
	case "vk":
		return getVKTopHits(limit)
	case "spotify":
		return getSpotifyTopHits(limit)
	case "soundcloud":
		return getSoundCloudViral(limit)
	case "youtube":
		return getYouTubeTopCharts(limit)
	case "anime":
		return getAnimeOpeningsFeed(limit)
	default:
		return getMixedRecommendations(limit)
	}
}

// GET /music/recommendations?source=all|anime|vk|spotify|soundcloud|youtube&limit=300
func MusicRecommendationsHandler(w http.ResponseWriter, r *http.Request) {
	src := r.URL.Query().Get("source")
	limit := 300
	if l := r.URL.Query().Get("limit"); l != "" {
		if val, err := strconv.Atoi(l); err == nil && val > 0 && val <= 500 {
			limit = val
		}
	}

	tracks, err := loadFeedBySource(src, limit)
	if err != nil || len(tracks) == 0 {
		tracks = getFallbackFeedTracks(src, limit)
	} else {
		PrewarmTracks(tracks, 4)
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]interface{}{
		"source": src,
		"tracks": tracks,
	})
}

// GET /music/trending?source=all|anime|vk|spotify|soundcloud|youtube&limit=40
func MusicTrendingHandler(w http.ResponseWriter, r *http.Request) {
	src := r.URL.Query().Get("source")
	limit := 40
	if l := r.URL.Query().Get("limit"); l != "" {
		if val, err := strconv.Atoi(l); err == nil && val > 0 && val <= 350 {
			limit = val
		}
	}

	tracks, err := loadFeedBySource(src, limit)
	if err != nil || len(tracks) == 0 {
		tracks = getFallbackFeedTracks(src, limit)
	} else {
		PrewarmTracks(tracks, 4)
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]interface{}{
		"source": src,
		"tracks": tracks,
	})
}

// GET /music/soundcloud-viral
func MusicSoundCloudViralHandler(w http.ResponseWriter, r *http.Request) {
	limit := 80
	if l := r.URL.Query().Get("limit"); l != "" {
		if val, err := strconv.Atoi(l); err == nil && val > 0 && val <= 350 {
			limit = val
		}
	}
	tracks, err := getSoundCloudViral(limit)
	if err != nil {
		tracks = []models.Track{}
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]interface{}{
		"tracks": tracks,
	})
}

// GET /music/vk-hits -> in music_vk.go
// GET /music/cache-stats
func MusicCacheStatsHandler(w http.ResponseWriter, r *http.Request) {
	catalogTotal, catalogLocal := db.GetCatalogStats()
	bySource := db.GetCatalogCountsBySource()
	feedSizes := make(map[string]int)
	homeFeedCacheMu.RLock()
	for k, v := range homeFeedCache {
		feedSizes[k] = len(v.tracks)
	}
	homeFeedCacheMu.RUnlock()

	cacheDir := getAudioCacheDir()
	var fileCount int
	var totalBytes int64
	if entries, err := os.ReadDir(cacheDir); err == nil {
		for _, e := range entries {
			if e.IsDir() || !strings.HasSuffix(e.Name(), ".m4a") {
				continue
			}
			if info, err := e.Info(); err == nil {
				fileCount++
				totalBytes += info.Size()
			}
		}
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]interface{}{
		"catalog_tracks":    catalogTotal,
		"catalog_cached":    catalogLocal,
		"catalog_by_source": bySource,
		"feed_sizes":        feedSizes,
		"audio_cache_files": fileCount,
		"audio_cache_mb":    float64(totalBytes) / (1024 * 1024),
		"audio_cache_dir":   cacheDir,
	})
}

// GET /music/spotify-hits
func MusicSpotifyHitsHandler(w http.ResponseWriter, r *http.Request) {
	limit := 80
	if l := r.URL.Query().Get("limit"); l != "" {
		if val, err := strconv.Atoi(l); err == nil && val > 0 && val <= 350 {
			limit = val
		}
	}
	tracks, err := getSpotifyTopHits(limit)
	if err != nil {
		tracks = []models.Track{}
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]interface{}{
		"tracks": tracks,
	})
}

// GET /music/metadata
func MusicMetadataHandler(w http.ResponseWriter, r *http.Request) {
	artist := sanitizeServerPayload(r.URL.Query().Get("artist"))
	title := sanitizeServerPayload(r.URL.Query().Get("title"))
	if len(artist) > 120 {
		artist = artist[:120]
	}
	if len(title) > 120 {
		title = title[:120]
	}

	if artist == "" || title == "" {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]interface{}{"found": false})
		return
	}

	apiURL := fmt.Sprintf(
		"https://musicbrainz.org/ws/2/recording?query=artist:%s+AND+recording:%s&fmt=json&limit=1",
		url.QueryEscape(artist),
		url.QueryEscape(title),
	)

	req, _ := http.NewRequest(http.MethodGet, apiURL, nil)
	req.Header.Set("User-Agent", "MusicMatch/1.0 (contact@musicmatch.app)")

	client := &http.Client{Timeout: 5 * time.Second}
	resp, err := client.Do(req)
	if err != nil || resp.StatusCode != http.StatusOK {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]interface{}{"found": false})
		return
	}
	defer resp.Body.Close()

	var mbData struct {
		Recordings []struct {
			ID           string `json:"id"`
			Title        string `json:"title"`
			ArtistCredit []struct {
				Artist struct {
					Name string `json:"name"`
				} `json:"artist"`
			} `json:"artist-credit"`
			Releases []struct {
				Title string `json:"title"`
				Date  string `json:"date"`
			} `json:"releases"`
			Tags []struct {
				Name  string `json:"name"`
				Count int    `json:"count"`
			} `json:"tags"`
		} `json:"recordings"`
	}

	if err := json.NewDecoder(resp.Body).Decode(&mbData); err != nil || len(mbData.Recordings) == 0 {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]interface{}{"found": false})
		return
	}

	rec := mbData.Recordings[0]
	year := ""
	release := ""
	if len(rec.Releases) > 0 {
		release = rec.Releases[0].Title
		if len(rec.Releases[0].Date) >= 4 {
			year = rec.Releases[0].Date[:4]
		}
	}

	var genres []string
	for _, t := range rec.Tags {
		if t.Count > 0 {
			genres = append(genres, t.Name)
		}
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]interface{}{
		"found":   true,
		"mbid":    rec.ID,
		"title":   rec.Title,
		"artist":  artist,
		"release": release,
		"year":    year,
		"genres":  genres,
	})
}

// POST /music/like — поставить/снять лайк треку (JWT обязателен)
func MusicLikeHandler(w http.ResponseWriter, r *http.Request) {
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
		Track   models.Track `json:"track"`
		TrackID string       `json:"track_id,omitempty"`
		Liked   *bool        `json:"liked,omitempty"`
	}
	if err := decodeJSONLimited(w, r, &req, 32*1024); err != nil {
		sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
		return
	}

	track := req.Track
	trackID := strings.TrimSpace(track.ID)
	if trackID == "" {
		trackID = strings.TrimSpace(track.VideoID)
	}
	if trackID == "" {
		trackID = strings.TrimSpace(req.TrackID)
	}
	if trackID == "" || len(trackID) > 128 {
		sendJSONError(w, "Некорректный ID трека", http.StatusBadRequest)
		return
	}

	track.ID = trackID
	if strings.TrimSpace(track.VideoID) == "" {
		track.VideoID = trackID
	}
	track.Title = sanitizeServerPayload(track.Title)
	if len(track.Title) > 200 {
		track.Title = track.Title[:200]
	}
	track.Artist = sanitizeServerPayload(track.Artist)
	if len(track.Artist) > 200 {
		track.Artist = track.Artist[:200]
	}
	if track.Source == "" {
		if strings.HasPrefix(trackID, "sc_") {
			track.Source = "soundcloud"
		} else {
			track.Source = "youtube"
		}
	}

	var exists int
	_ = db.DB.QueryRow(`SELECT COUNT(*) FROM liked_tracks WHERE user_id = ? AND track_id = ?`, callerID, trackID).Scan(&exists)

	targetLiked := exists == 0
	if req.Liked != nil {
		targetLiked = *req.Liked
	}

	if targetLiked {
		if track.Title == "" {
			track.Title = "Unknown Track"
		}
		if track.Artist == "" {
			track.Artist = "Unknown Artist"
		}
		rawBytes, err := json.Marshal(track)
		if err != nil {
			sendJSONError(w, "Ошибка сериализации трека", http.StatusInternalServerError)
			return
		}
		_, err = db.DB.Exec(
			`INSERT INTO liked_tracks (user_id, track_id, track_json, created_at)
			 VALUES (?, ?, ?, CURRENT_TIMESTAMP)
			 ON CONFLICT(user_id, track_id) DO UPDATE SET track_json=excluded.track_json, created_at=CURRENT_TIMESTAMP`,
			callerID, trackID, string(rawBytes),
		)
		if err != nil {
			sendJSONError(w, "Ошибка сохранения лайка", http.StatusInternalServerError)
			return
		}
	} else {
		if _, err := db.DB.Exec(`DELETE FROM liked_tracks WHERE user_id = ? AND track_id = ?`, callerID, trackID); err != nil {
			sendJSONError(w, "Ошибка удаления лайка", http.StatusInternalServerError)
			return
		}
	}

	json.NewEncoder(w).Encode(map[string]interface{}{
		"liked":    targetLiked,
		"track_id": trackID,
	})
}

// GET /music/likes — список понравившихся треков текущего пользователя
func MusicLikesHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.Method != http.MethodGet {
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

	rows, err := db.DB.Query(`SELECT track_json FROM liked_tracks WHERE user_id = ? ORDER BY created_at DESC LIMIT 200`, callerID)
	if err != nil {
		sendJSONError(w, "Ошибка чтения лайков", http.StatusInternalServerError)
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
		if err := json.Unmarshal([]byte(raw), &t); err == nil && t.ID != "" {
			tracks = append(tracks, t)
		}
	}

	json.NewEncoder(w).Encode(map[string]interface{}{
		"tracks": tracks,
	})
}
