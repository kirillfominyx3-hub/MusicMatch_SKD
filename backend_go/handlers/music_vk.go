package handlers

import (
	"encoding/json"
	"fmt"
	"html"
	"io"
	"log"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"musicmatch-backend/models"
)

const defaultVKChartURL = "https://vk.com/music/playlist/-147845620_5"

type vkTrackMeta struct {
	Title           string
	Artist          string
	ThumbnailURL    string
	DurationSeconds int
}

type vkResolveCacheItem struct {
	title     string
	tracks    []models.Track
	expiresAt time.Time
}

var (
	vkResolveCacheMu sync.RWMutex
	vkResolveCache   = make(map[string]vkResolveCacheItem)

	reHTMLTitle     = regexp.MustCompile(`(?is)<title[^>]*>(.*?)</title>`)
	reDataAudioAttr = regexp.MustCompile(`data-audio="([^"]+)"`)
	reOGTitle1      = regexp.MustCompile(`(?is)<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']`)
	reOGTitle2      = regexp.MustCompile(`(?is)<meta[^>]+content=["']([^"']+)["'][^>]+property=["']og:title["']`)
)

// Таблица декодирования Windows-1251 для диапазона 0x80..0xFF.
var cp1251Upper = [64]rune{
	0x0402, 0x0403, 0x201A, 0x0453, 0x201E, 0x2026, 0x2020, 0x2021,
	0x20AC, 0x2030, 0x0409, 0x2039, 0x040A, 0x040C, 0x040B, 0x040F,
	0x0452, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
	0xFFFD, 0x2122, 0x0459, 0x203A, 0x045A, 0x045C, 0x045B, 0x045F,
	0x00A0, 0x040E, 0x045E, 0x0408, 0x00A4, 0x0490, 0x00A6, 0x00A7,
	0x0401, 0x00A9, 0x0404, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x0407,
	0x00B0, 0x00B1, 0x0406, 0x0456, 0x0491, 0x00B5, 0x00B6, 0x00B7,
	0x0451, 0x2116, 0x0454, 0x00BB, 0x0458, 0x0405, 0x0455, 0x0457,
}

func decodeWindows1251(b []byte) string {
	var sb strings.Builder
	sb.Grow(len(b) * 2)
	for _, c := range b {
		switch {
		case c < 0x80:
			sb.WriteByte(c)
		case c < 0xC0:
			sb.WriteRune(cp1251Upper[c-0x80])
		default:
			sb.WriteRune(rune(0x0410 + int(c-0xC0)))
		}
	}
	return sb.String()
}

func isAllowedVKHost(host string) bool {
	switch strings.ToLower(strings.TrimSpace(host)) {
	case "vk.com", "www.vk.com", "m.vk.com", "vk.ru", "www.vk.ru", "m.vk.ru":
		return true
	default:
		return false
	}
}

func isVKMusicURL(raw string) bool {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return false
	}
	parsed, err := url.Parse(trimmed)
	if err != nil {
		return false
	}
	scheme := strings.ToLower(parsed.Scheme)
	if scheme != "http" && scheme != "https" {
		return false
	}
	if !isAllowedVKHost(parsed.Hostname()) {
		return false
	}
	pathLower := strings.ToLower(parsed.Path)
	return strings.Contains(pathLower, "/music/playlist/") ||
		strings.Contains(pathLower, "/music/album/") ||
		strings.Contains(pathLower, "/audios") ||
		strings.Contains(pathLower, "/audio")
}

func normalizeVKPublicURL(raw string) (string, error) {
	if !isVKMusicURL(raw) {
		return "", fmt.Errorf("некорректная ссылка VK Музыки")
	}
	parsed, _ := url.Parse(strings.TrimSpace(raw))
	parsed.Scheme = "https"
	parsed.Host = "vk.com"
	parsed.Fragment = ""
	return parsed.String(), nil
}

func cleanVKPageTitle(rawTitle string) string {
	t := html.UnescapeString(strings.TrimSpace(rawTitle))
	for _, suffix := range []string{
		" слушать онлайн бесплатно через Музыку ВКонтакте",
		" слушать онлайн бесплатно | ВКонтакте",
		" — ВКонтакте",
		" | ВКонтакте",
	} {
		t = strings.TrimSuffix(t, suffix)
	}
	t = strings.TrimSpace(t)
	if strings.EqualFold(t, "ВКонтакте") {
		return ""
	}
	return t
}

func extractVKThumbURL(rawField string) string {
	cleaned := strings.ReplaceAll(strings.TrimSpace(rawField), "\\/", "/")
	if cleaned == "" {
		return ""
	}
	parts := strings.Split(cleaned, ",")
	best := ""
	for _, p := range parts {
		u := strings.TrimSpace(p)
		if strings.HasPrefix(u, "https://") || strings.HasPrefix(u, "http://") {
			best = u
		}
	}
	return best
}

func parseVKPublicPlaylistHTML(pageHTML string) (string, []vkTrackMeta) {
	var pageTitle string
	if m := reHTMLTitle.FindStringSubmatch(pageHTML); len(m) > 1 {
		pageTitle = cleanVKPageTitle(m[1])
	}

	seen := make(map[string]struct{})
	var entries []vkTrackMeta

	matches := reDataAudioAttr.FindAllStringSubmatch(pageHTML, -1)
	for _, m := range matches {
		if len(m) < 2 {
			continue
		}
		unescaped := html.UnescapeString(m[1])
		var row []interface{}
		if err := json.Unmarshal([]byte(unescaped), &row); err != nil || len(row) < 6 {
			continue
		}

		titleStr, _ := row[3].(string)
		artistStr, _ := row[4].(string)
		titleStr = strings.Join(strings.Fields(html.UnescapeString(titleStr)), " ")
		artistStr = strings.Join(strings.Fields(html.UnescapeString(artistStr)), " ")
		if titleStr == "" && artistStr == "" {
			continue
		}

		durSec := 0
		if d, ok := row[5].(float64); ok && d > 0 {
			durSec = int(d)
		}

		thumbURL := ""
		if len(row) > 14 {
			if rawThumb, ok := row[14].(string); ok {
				thumbURL = extractVKThumbURL(rawThumb)
			}
		}

		key := strings.ToLower(artistStr + "|" + titleStr)
		if _, exists := seen[key]; exists {
			continue
		}
		seen[key] = struct{}{}

		entries = append(entries, vkTrackMeta{
			Title:           titleStr,
			Artist:          artistStr,
			ThumbnailURL:    thumbURL,
			DurationSeconds: durSec,
		})
	}

	if len(entries) == 0 {
		ogTitle := ""
		if m := reOGTitle1.FindStringSubmatch(pageHTML); len(m) > 1 {
			ogTitle = m[1]
		} else if m := reOGTitle2.FindStringSubmatch(pageHTML); len(m) > 1 {
			ogTitle = m[1]
		}
		ogTitle = cleanVKPageTitle(ogTitle)
		for _, sep := range []string{" — ", " - "} {
			if idx := strings.Index(ogTitle, sep); idx > 0 {
				artist := strings.TrimSpace(ogTitle[:idx])
				title := strings.TrimSpace(ogTitle[idx+len(sep):])
				if artist != "" && title != "" {
					entries = append(entries, vkTrackMeta{
						Title:  title,
						Artist: artist,
					})
					break
				}
			}
		}
	}

	return pageTitle, entries
}

func fetchVKPageHTML(normalizedURL string) (string, error) {
	req, err := http.NewRequest(http.MethodGet, normalizedURL, nil)
	if err != nil {
		return "", err
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)")
	req.Header.Set("Accept-Language", "ru-RU,ru;q=0.9")

	client := &http.Client{
		Timeout: 12 * time.Second,
		CheckRedirect: func(next *http.Request, via []*http.Request) error {
			if len(via) >= 5 {
				return fmt.Errorf("слишком много редиректов")
			}
			if !isAllowedVKHost(next.URL.Hostname()) {
				return fmt.Errorf("редирект вне домена VK заблокирован")
			}
			return nil
		},
	}

	resp, err := client.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("VK вернул статус %d", resp.StatusCode)
	}

	body, err := io.ReadAll(io.LimitReader(resp.Body, 2*1024*1024))
	if err != nil {
		return "", err
	}

	ct := strings.ToLower(resp.Header.Get("Content-Type"))
	if strings.Contains(ct, "1251") {
		return decodeWindows1251(body), nil
	}
	return string(body), nil
}

func resolveVKTrackEntry(entry vkTrackMeta) (models.Track, bool) {
	query := strings.TrimSpace(entry.Artist + " " + entry.Title)
	if query == "" {
		return models.Track{}, false
	}

	want := spotifyEmbedTrack{
		Title:    entry.Title,
		Artist:   entry.Artist,
		Duration: entry.DurationSeconds,
	}

	var matched *models.Track
	// Ищем строго на одной площадке (YouTube Music) и проверяем совпадение по названию, исполнителю и длительности
	if tracks, err := searchYouTubeMusic(query, 6); err == nil && len(tracks) > 0 {
		if best := pickBestTrackMatch(want, tracks); best != nil {
			if scoreTrackCandidate(want.Title, want.Artist, want.Duration, *best) >= 35 {
				matched = best
			}
		}
	}
	if matched == nil {
		ct := cleanSearchTitle(entry.Title)
		q2 := strings.TrimSpace(entry.Artist + " " + ct)
		if q2 != "" && q2 != query {
			if tracks, err := searchYouTubeMusic(q2, 6); err == nil && len(tracks) > 0 {
				if best := pickBestTrackMatch(want, tracks); best != nil {
					if scoreTrackCandidate(want.Title, want.Artist, want.Duration, *best) >= 35 {
						matched = best
					}
				}
			}
		}
	}
	if matched == nil {
		return models.Track{}, false
	}

	resolved := *matched
	if entry.Title != "" {
		resolved.Title = entry.Title
	}
	if entry.Artist != "" {
		resolved.Artist = entry.Artist
		resolved.Artists = []models.TrackArtist{{Name: entry.Artist}}
	}
	if entry.DurationSeconds > 0 {
		resolved.DurationSeconds = entry.DurationSeconds
	}
	if entry.ThumbnailURL != "" {
		resolved.ThumbnailURL = entry.ThumbnailURL
		resolved.Thumbnails = []models.TrackThumbnail{{URL: entry.ThumbnailURL, Width: 300, Height: 300}}
	}
	resolved.Source = "vk"
	return resolved, true
}

func resolveVKPublicURL(rawURL string, limit int) (string, []models.Track, error) {
	if limit <= 0 {
		limit = 15
	}
	if limit > 1000 {
		limit = 1000
	}

	normURL, err := normalizeVKPublicURL(rawURL)
	if err != nil {
		return "", nil, err
	}

	cacheKey := fmt.Sprintf("%s#%d", normURL, limit)
	vkResolveCacheMu.RLock()
	cached, ok := vkResolveCache[cacheKey]
	vkResolveCacheMu.RUnlock()
	if ok && time.Now().Before(cached.expiresAt) && len(cached.tracks) > 0 {
		return cached.title, cached.tracks, nil
	}

	pageHTML, err := fetchVKPageHTML(normURL)
	if err != nil {
		return "", nil, err
	}

	title, entries := parseVKPublicPlaylistHTML(pageHTML)
	if len(entries) == 0 {
		return title, nil, fmt.Errorf("не удалось извлечь треки по ссылке VK (возможно, плейлист приватный)")
	}
	if len(entries) > limit {
		entries = entries[:limit]
	}

	results := make([]models.Track, len(entries))
	valid := make([]bool, len(entries))
	sem := make(chan struct{}, 4)
	var wg sync.WaitGroup

	for idx, entry := range entries {
		wg.Add(1)
		go func(i int, meta vkTrackMeta) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			if tr, found := resolveVKTrackEntry(meta); found {
				results[i] = tr
				valid[i] = true
			}
		}(idx, entry)
	}
	wg.Wait()

	var tracks []models.Track
	for i := range results {
		if valid[i] {
			tracks = append(tracks, results[i])
		}
	}
	if len(tracks) == 0 {
		return title, nil, fmt.Errorf("треки VK не удалось сопоставить для воспроизведения")
	}

	vkResolveCacheMu.Lock()
	vkResolveCache[cacheKey] = vkResolveCacheItem{
		title:     title,
		tracks:    tracks,
		expiresAt: time.Now().Add(30 * time.Minute),
	}
	vkResolveCacheMu.Unlock()

	PrewarmTracks(tracks, 3)
	return title, tracks, nil
}

var vkFeedQueries = []string{
	"VK Музыка топ чарт хиты",
	"русские хиты чарт 2025",
	"русский рэп и хип хоп хиты",
	"русская поп музыка хиты",
	"русский рок лучшие песни",
	"кальян рэп хиты",
	"Miyagi Эндшпиль лучшие песни",
	"Баста лучшие песни хиты",
	"Macan популярные треки",
	"Anna Asti лучшие песни",
	"Три дня дождя популярные треки",
	"Кино Виктор Цой лучшие песни",
	"Король и Шут лучшие песни",
	"Скриптонит популярные треки",
	"Zivert лучшие песни",
	"Руки Вверх главные хиты",
	"Мот лучшие песни",
	"JONY популярные хиты",
	"Big Baby Tape kizaru треки",
	"PHARAOH популярные песни",
	"Би-2 Сплин рок хиты",
	"Земфира лучшие песни",
	"Егор Крид популярные хиты",
	"HammAli Navai лучшие песни",
	"OG Buda MAYOT треки",
	"Saluki Markul хиты",
	"Серёга Пират треки",
	"Клава Кока Мари Краймбрери хиты",
	"Xolidayboy Niletto хиты",
	"Наутилус Помпилиус Агата Кристи",
	"русские хиты 2000-х",
	"русские хиты 90-х",
	"Макс Корж лучшие песни",
	"ЛСП популярные треки",
}

// Топ-чарт VK Музыки (публичный плейлист + большая база 300+ русских хитов)
func getVKTopHits(limit int) ([]models.Track, error) {
	return fetchHomeFeedSingleflight("vk", limit, func() ([]models.Track, error) {
		var (
			chartTracks []models.Track
			multiTracks []models.Track
			wg          sync.WaitGroup
		)
		wg.Add(2)
		go func() {
			defer wg.Done()
			if _, t, err := resolveVKPublicURL(defaultVKChartURL, 25); err == nil && len(t) > 0 {
				chartTracks = t
			} else if err != nil {
				log.Printf("[VK] Чарт %s недоступен (%v), используем мульти-базу VK", defaultVKChartURL, err)
			}
		}()
		go func() {
			defer wg.Done()
			multiTracks = harvestMultiQueryTracks(vkFeedQueries, "vk", 380)
		}()
		wg.Wait()

		tracks := mergeUniqueFeedTracks(380, chartTracks, multiTracks)
		if len(tracks) == 0 {
			return nil, fmt.Errorf("vk feed unavailable")
		}
		return tracks, nil
	})
}

func searchVKMusic(query string, limit int) ([]models.Track, error) {
	if isVKMusicURL(query) {
		_, tracks, err := resolveVKPublicURL(query, limit)
		return tracks, err
	}
	tracks, err := searchYouTubeMusic(query, limit)
	if err != nil || len(tracks) == 0 {
		tracks, err = searchSoundCloud(query, limit)
	}
	if err != nil {
		return nil, err
	}
	for i := range tracks {
		tracks[i].Source = "vk"
	}
	return tracks, nil
}

// GET /music/vk-hits?limit=80
func MusicVKHitsHandler(w http.ResponseWriter, r *http.Request) {
	limit := 80
	if l := r.URL.Query().Get("limit"); l != "" {
		if val, err := strconv.Atoi(l); err == nil && val > 0 && val <= 350 {
			limit = val
		}
	}
	tracks, err := getVKTopHits(limit)
	if err != nil || len(tracks) == 0 {
		tracks = []models.Track{}
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]interface{}{
		"source": "vk",
		"tracks": tracks,
	})
}

// GET /music/vk/resolve?url=...&limit=20
func MusicVKResolveHandler(w http.ResponseWriter, r *http.Request) {
	rawURL := strings.TrimSpace(r.URL.Query().Get("url"))
	if !isVKMusicURL(rawURL) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusBadRequest)
		json.NewEncoder(w).Encode(map[string]string{
			"detail": "Укажите корректную публичную ссылку на трек или плейлист VK Музыки (vk.com / vk.ru)",
		})
		return
	}

	limit := 20
	if l := r.URL.Query().Get("limit"); l != "" {
		if val, err := strconv.Atoi(l); err == nil && val > 0 && val <= 25 {
			limit = val
		}
	}

	title, tracks, err := resolveVKPublicURL(rawURL, limit)
	if err != nil || len(tracks) == 0 {
		msg := "Не удалось загрузить треки из VK Музыки"
		if err != nil {
			msg = err.Error()
		}
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusBadGateway)
		json.NewEncoder(w).Encode(map[string]string{"detail": msg})
		return
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]interface{}{
		"title":  title,
		"source": "vk",
		"url":    rawURL,
		"tracks": tracks,
	})
}
