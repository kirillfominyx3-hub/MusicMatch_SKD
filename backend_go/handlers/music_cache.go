package handlers

import (
	"encoding/json"
	"log"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/models"
)

const (
	defaultMaxAudioCacheMB int64 = 190              // 190 MB (гарантирует >250 MB свободного места на 500 MB volume)
	maxSingleAudioBytes    int64 = 18 * 1024 * 1024 // Не хранить 2-часовые миксы (>18 MB)
)

var (
	maxAudioCacheBytes    = resolveMaxAudioCacheBytes()
	targetAudioCacheBytes = resolveTargetAudioCacheBytes(maxAudioCacheBytes)
)

func resolveMaxAudioCacheBytes() int64 {
	if raw := strings.TrimSpace(os.Getenv("MAX_AUDIO_CACHE_MB")); raw != "" {
		if mb, err := strconv.ParseInt(raw, 10, 64); err == nil && mb >= 50 {
			return mb * 1024 * 1024
		}
	}
	return defaultMaxAudioCacheMB * 1024 * 1024
}

func resolveTargetAudioCacheBytes(maxBytes int64) int64 {
	if maxBytes == defaultMaxAudioCacheMB*1024*1024 {
		return 140 * 1024 * 1024
	}
	// LRU-цель ~75% от максимума при пользовательском MAX_AUDIO_CACHE_MB
	return (maxBytes * 3) / 4
}

var activeUserStreams int32
var audioCacheCleanupOnce sync.Once

func getAudioCacheDir() string {
	dbPath := strings.TrimSpace(os.Getenv("DB_PATH"))
	if dbPath != "" {
		dir := filepath.Dir(dbPath)
		if dir != "" && dir != "." {
			return filepath.Join(dir, "audio_cache")
		}
	}
	return "audio_cache"
}

func tracksToCatalogRows(tracks []models.Track) []db.CatalogTrackRow {
	rows := make([]db.CatalogTrackRow, 0, len(tracks))
	cacheDir := getAudioCacheDir()
	for _, t := range tracks {
		vid := strings.TrimSpace(t.VideoID)
		if vid == "" {
			vid = strings.TrimSpace(t.ID)
		}
		if vid == "" {
			continue
		}
		_, statErr := os.Stat(filepath.Join(cacheDir, vid+".m4a"))
		rows = append(rows, db.CatalogTrackRow{
			VideoID:         vid,
			Title:           t.Title,
			Artist:          t.Artist,
			ThumbnailURL:    t.ThumbnailURL,
			DurationSeconds: t.DurationSeconds,
			Source:          t.Source,
			HasLocal:        statErr == nil,
		})
	}
	return rows
}

func catalogRowsToTracks(rows []db.CatalogTrackRow) []models.Track {
	tracks := make([]models.Track, 0, len(rows))
	for _, r := range rows {
		var thumbs []models.TrackThumbnail
		if r.ThumbnailURL != "" {
			thumbs = append(thumbs, models.TrackThumbnail{URL: r.ThumbnailURL, Width: 300, Height: 300})
		}
		tracks = append(tracks, models.Track{
			ID:              r.VideoID,
			VideoID:         r.VideoID,
			Title:           r.Title,
			Artist:          r.Artist,
			Artists:         []models.TrackArtist{{Name: r.Artist}},
			Thumbnails:      thumbs,
			ThumbnailURL:    r.ThumbnailURL,
			DurationSeconds: r.DurationSeconds,
			Genres:          []string{},
			Source:          r.Source,
		})
	}
	return tracks
}

func persistTrackCatalogAsync(tracks []models.Track) {
	if len(tracks) == 0 {
		return
	}
	rows := tracksToCatalogRows(tracks)
	if len(rows) > 0 {
		go db.UpsertTrackCatalog(rows)
	}
}

// Кеш для прямых ссылок на аудиопотоки
type streamCacheItem struct {
	url       string
	expiresAt time.Time
}

type callGroup struct {
	wg  sync.WaitGroup
	val string
	err error
}

var (
	streamCache       = make(map[string]streamCacheItem)
	streamCacheMu     sync.RWMutex
	ytdlpPath         string
	ytmHTTPClient     = &http.Client{Timeout: 15 * time.Second}
	reSizeRegex       = regexp.MustCompile(`=w\d+-h\d+`)
	validVideoIDRegex = regexp.MustCompile(`^[a-zA-Z0-9_:-]{3,64}$`)

	// Выделенный HTTP-клиент с пулом постоянных соединений (Keep-Alive, HTTP/2)
	audioProxyClient = &http.Client{
		Timeout: 120 * time.Second,
		Transport: &http.Transport{
			MaxIdleConns:        100,
			MaxIdleConnsPerHost: 20,
			IdleConnTimeout:     90 * time.Second,
			DisableCompression:  true,
			ForceAttemptHTTP2:   true,
		},
	}

	// Дедупликация одновременных запусков yt-dlp для одного и того же видео (Singleflight)
	inflightMu sync.Mutex
	inflight   = make(map[string]*callGroup)

	// Семафор для ограничения числа одновременных процессов yt-dlp (защита CPU/RAM)
	ytdlpSem = make(chan struct{}, 10)

	// Кеш ленты рекомендаций и трендов в RAM с TTL 30 минут
	homeFeedCache   = make(map[string]homeFeedCacheItem)
	homeFeedCacheMu sync.RWMutex

	// Singleflight для лент главной страницы (исключает дублирование тяжёлых запросов)
	feedInflightMu sync.Mutex
	feedInflight   = make(map[string]*feedCallGroup)

	// Кеш результатов поиска (TTL 15 минут)
	searchCache   = make(map[string]homeFeedCacheItem)
	searchCacheMu sync.RWMutex
)

type feedCallGroup struct {
	wg     sync.WaitGroup
	tracks []models.Track
	err    error
}

type homeFeedCacheItem struct {
	tracks    []models.Track
	expiresAt time.Time
}

func sliceLimitTracks(tracks []models.Track, limit int) []models.Track {
	if limit > 0 && len(tracks) > limit {
		return tracks[:limit]
	}
	return tracks
}

func hasLegacyStaticAnimeID(key string, tracks []models.Track) bool {
	if key != "anime" {
		return false
	}
	for _, t := range tracks {
		if t.ID == "5_iuNaULT5k" || t.VideoID == "5_iuNaULT5k" {
			return true
		}
	}
	return false
}

func getCachedHomeFeed(key string, limit int) ([]models.Track, bool) {
	minExpected := 1
	if limit >= 80 {
		minExpected = 80
	}
	homeFeedCacheMu.RLock()
	item, ok := homeFeedCache[key]
	homeFeedCacheMu.RUnlock()
	if ok && len(item.tracks) >= minExpected && time.Now().Before(item.expiresAt) && !hasLegacyStaticAnimeID(key, item.tracks) {
		return sliceLimitTracks(item.tracks, limit), true
	}

	if raw, dbOK := db.GetFeedCache(key, false); dbOK {
		var tracks []models.Track
		if json.Unmarshal(raw, &tracks) == nil && len(tracks) >= minExpected && !hasLegacyStaticAnimeID(key, tracks) {
			homeFeedCacheMu.Lock()
			homeFeedCache[key] = homeFeedCacheItem{
				tracks:    tracks,
				expiresAt: time.Now().Add(30 * time.Minute),
			}
			homeFeedCacheMu.Unlock()
			return sliceLimitTracks(tracks, limit), true
		}
	}
	return nil, false
}

func getStaleHomeFeed(key string, limit int) ([]models.Track, bool) {
	homeFeedCacheMu.RLock()
	item, ok := homeFeedCache[key]
	homeFeedCacheMu.RUnlock()
	if ok && len(item.tracks) > 0 {
		return sliceLimitTracks(item.tracks, limit), true
	}
	if raw, dbOK := db.GetFeedCache(key, true); dbOK {
		var tracks []models.Track
		if json.Unmarshal(raw, &tracks) == nil && len(tracks) > 0 {
			return sliceLimitTracks(tracks, limit), true
		}
	}
	return nil, false
}

func mergeUniqueFeedTracks(maxPool int, batches ...[]models.Track) []models.Track {
	if maxPool <= 0 {
		maxPool = 450
	}
	seenID := make(map[string]struct{}, maxPool)
	seenSig := make(map[string]struct{}, maxPool)
	out := make([]models.Track, 0, maxPool)

	// Round-robin: сначала берём лучший (#1) результат от каждого запроса,
	// чтобы первые 30 карточек не забивались ремиксами одного и того же трека.
	maxBatchLen := 0
	for _, batch := range batches {
		if len(batch) > maxBatchLen {
			maxBatchLen = len(batch)
		}
	}
	for pos := 0; pos < maxBatchLen; pos++ {
		for _, batch := range batches {
			if pos >= len(batch) {
				continue
			}
			t := batch[pos]
			id := strings.TrimSpace(t.ID)
			if id == "" {
				id = strings.TrimSpace(t.VideoID)
			}
			if id == "" {
				continue
			}
			if _, ok := seenID[id]; ok {
				continue
			}
			sig := strings.ToLower(strings.TrimSpace(t.Artist) + "|" + strings.TrimSpace(t.Title))
			if sig != "|" {
				if _, ok := seenSig[sig]; ok {
					continue
				}
				seenSig[sig] = struct{}{}
			}
			seenID[id] = struct{}{}
			if t.ID == "" {
				t.ID = id
			}
			if t.VideoID == "" {
				t.VideoID = id
			}
			out = append(out, t)
			if len(out) >= maxPool {
				return out
			}
		}
	}
	return out
}

func setCachedHomeFeed(key string, tracks []models.Track) {
	if len(tracks) == 0 {
		return
	}
	homeFeedCacheMu.RLock()
	prev := homeFeedCache[key].tracks
	homeFeedCacheMu.RUnlock()

	var catalogTracks []models.Track
	if key != "" && key != "mixed" {
		catalogTracks = catalogRowsToTracks(db.GetCatalogTracksBySource(key, 400))
	}

	merged := mergeUniqueFeedTracks(450, tracks, prev, catalogTracks)

	homeFeedCacheMu.Lock()
	homeFeedCache[key] = homeFeedCacheItem{
		tracks:    merged,
		expiresAt: time.Now().Add(30 * time.Minute),
	}
	homeFeedCacheMu.Unlock()

	if raw, err := json.Marshal(merged); err == nil {
		go db.SetFeedCache(key, raw, 4*3600)
	}
	persistTrackCatalogAsync(tracks)
}

// Гарантированный резервный список треков (если внешние сервисы временно недоступны)
func getFallbackFeedTracks(key string, limit int) []models.Track {
	if key == "anime" {
		return getFallbackAnimeTracks(limit)
	}
	src := key
	if src == "mixed" || src == "" {
		src = "youtube"
	}
	seed := []models.Track{
		{
			ID:              "4NRXx6U8ABQ",
			VideoID:         "4NRXx6U8ABQ",
			Title:           "Blinding Lights",
			Artist:          "The Weeknd",
			Artists:         []models.TrackArtist{{Name: "The Weeknd"}},
			DurationSeconds: 201,
			Source:          src,
		},
		{
			ID:              "kJQP7kiw5Fk",
			VideoID:         "kJQP7kiw5Fk",
			Title:           "Despacito",
			Artist:          "Luis Fonsi",
			Artists:         []models.TrackArtist{{Name: "Luis Fonsi"}},
			DurationSeconds: 229,
			Source:          src,
		},
		{
			ID:              "fJ9rUzIMcZQ",
			VideoID:         "fJ9rUzIMcZQ",
			Title:           "Bohemian Rhapsody",
			Artist:          "Queen",
			Artists:         []models.TrackArtist{{Name: "Queen"}},
			DurationSeconds: 354,
			Source:          src,
		},
		{
			ID:              "5qap5aO4i9A",
			VideoID:         "5qap5aO4i9A",
			Title:           "Lofi Hip Hop Radio",
			Artist:          "Lofi Girl",
			Artists:         []models.TrackArtist{{Name: "Lofi Girl"}},
			DurationSeconds: 180,
			Source:          src,
		},
	}
	return sliceLimitTracks(seed, limit)
}

func fetchHomeFeedSingleflight(key string, limit int, loader func() ([]models.Track, error)) ([]models.Track, error) {
	if cached, ok := getCachedHomeFeed(key, limit); ok {
		return cached, nil
	}

	feedInflightMu.Lock()
	if grp, exists := feedInflight[key]; exists {
		feedInflightMu.Unlock()
		grp.wg.Wait()
		if len(grp.tracks) > 0 {
			return sliceLimitTracks(grp.tracks, limit), nil
		}
		if stale, ok := getStaleHomeFeed(key, limit); ok {
			return stale, nil
		}
		return getFallbackFeedTracks(key, limit), nil
	}
	grp := &feedCallGroup{}
	grp.wg.Add(1)
	feedInflight[key] = grp
	feedInflightMu.Unlock()

	defer func() {
		feedInflightMu.Lock()
		delete(feedInflight, key)
		feedInflightMu.Unlock()
		grp.wg.Done()
	}()

	tracks, err := loader()
	if err == nil && len(tracks) > 0 {
		setCachedHomeFeed(key, tracks)
		grp.tracks = tracks
		return sliceLimitTracks(tracks, limit), nil
	}

	if stale, ok := getStaleHomeFeed(key, limit); ok {
		grp.tracks = stale
		return stale, nil
	}
	fb := getFallbackFeedTracks(key, limit)
	grp.tracks = fb
	return fb, nil
}

// InitStreamCache загружает все активные ссылки на потоки и ленты из SQLite в RAM и запускает LRU-очистку аудиокэша
func InitStreamCache() {
	cacheDir := getAudioCacheDir()
	_ = os.MkdirAll(cacheDir, 0755)
	// Одноразовая очистка кэшированного до фикса 54ae657 файла dJZd8tcIZv0 (неверный SoundCloud fallback)
	if db.GetAdminSetting("AUDIO_CACHE_PURGE_DJZD_V1") != "1" {
		_ = os.Remove(filepath.Join(cacheDir, "dJZd8tcIZv0.m4a"))
		db.DeleteCachedStreamURL("dJZd8tcIZv0")
		db.MarkTrackLocalCached("dJZd8tcIZv0", false)
		db.SetAdminSetting("AUDIO_CACHE_PURGE_DJZD_V1", "1")
		log.Printf("[Music Cache] Удалён устаревший ошибочный кэш dJZd8tcIZv0")
	}
	// Одноразовая полная очистка audio_cache/stream_urls (v5) по запросу пользователя
	if db.GetAdminSetting("AUDIO_CACHE_PURGE_EXACT_V5") != "1" {
		removedFiles := 0
		if entries, err := os.ReadDir(cacheDir); err == nil {
			for _, e := range entries {
				if e.IsDir() {
					continue
				}
				name := e.Name()
				if strings.HasSuffix(name, ".m4a") || strings.HasSuffix(name, ".raw") {
					if os.Remove(filepath.Join(cacheDir, name)) == nil {
						removedFiles++
					}
					if vid := strings.TrimSuffix(name, ".m4a"); vid != name {
						db.DeleteCachedStreamURL(vid)
						db.MarkTrackLocalCached(vid, false)
					}
				}
			}
		}
		removedRows := 0
		for id := range db.LoadValidStreamCache(time.Now().Unix()) {
			db.DeleteCachedStreamURL(id)
			db.MarkTrackLocalCached(id, false)
			removedRows++
		}
		db.SetAdminSetting("AUDIO_CACHE_PURGE_EXACT_V5", "1")
		log.Printf("[Music Cache] Одноразовая очистка exact v5: удалено файлов=%d, записей stream_urls=%d", removedFiles, removedRows)
	}
	// Одноразовая очистка кэша всех треков из плейлистов (+ scfb_* fallback-файлов) в диске, SQLite и Backblaze B2
	if db.GetAdminSetting("AUDIO_CACHE_PURGE_PLAYLISTS_V1") != "1" {
		ids := db.GetAllPlaylistTrackIDs()
		removedLocal := 0
		for _, id := range ids {
			if os.Remove(filepath.Join(cacheDir, id+".m4a")) == nil {
				removedLocal++
			}
			db.DeleteCachedStreamURL(id)
			db.MarkTrackLocalCached(id, false)
			db.DeleteTelegramCachedFileID(id)
		}
		removedFallback := 0
		if entries, err := os.ReadDir(cacheDir); err == nil {
			for _, e := range entries {
				if e.IsDir() {
					continue
				}
				name := e.Name()
				if strings.HasPrefix(name, "scfb_") && (strings.HasSuffix(name, ".m4a") || strings.HasSuffix(name, ".raw")) {
					if os.Remove(filepath.Join(cacheDir, name)) == nil {
						removedFallback++
					}
					if vid := strings.TrimSuffix(name, ".m4a"); vid != name {
						db.DeleteCachedStreamURL(vid)
						db.MarkTrackLocalCached(vid, false)
					}
				}
			}
		}
		if isS3CacheEnabled() && len(ids) > 0 {
			s3Copy := append([]string(nil), ids...)
			go func() {
				for _, id := range s3Copy {
					deleteAudioFromS3(id)
					time.Sleep(40 * time.Millisecond)
				}
				log.Printf("[Music Cache] Удалены объекты плейлистов из Backblaze B2: %d треков", len(s3Copy))
			}()
		}
		db.SetAdminSetting("AUDIO_CACHE_PURGE_PLAYLISTS_V1", "1")
		log.Printf("[Music Cache] Очистка кэша плейлистов v1: треков=%d, локальных файлов=%d, scfb=%d", len(ids), removedLocal, removedFallback)
	}
	now := time.Now().Unix()
	dbItems := db.LoadValidStreamCache(now)
	streamCacheMu.Lock()
	streamCache = make(map[string]streamCacheItem, len(dbItems))
	loaded := 0
	for id, item := range dbItems {
		// Не переносим старые/эфемерные googlevideo ссылки из прошлых деплоев —
		// при первом запросе они перепроверятся и при 403 уйдут в надёжный локальный кэш.
		if !strings.HasPrefix(item.URL, "local:") && strings.Contains(item.URL, "googlevideo.com") {
			db.DeleteCachedStreamURL(id)
			continue
		}
		if strings.HasPrefix(item.URL, "local:") {
			localFile := filepath.Join(cacheDir, filepath.Base(strings.TrimPrefix(item.URL, "local:")))
			if fi, err := os.Stat(localFile); err != nil || fi.Size() < 10000 {
				db.DeleteCachedStreamURL(id)
				db.MarkTrackLocalCached(id, false)
				continue
			}
			db.MarkTrackLocalCached(id, true)
		}
		streamCache[id] = streamCacheItem{
			url:       item.URL,
			expiresAt: time.Unix(item.ExpiresAt, 0),
		}
		loaded++
	}
	streamCacheMu.Unlock()
	log.Printf("[Music Cache] Загружено %d валидных потоковых ссылок из SQLite (dir=%s)", loaded, cacheDir)

	// Мгновенно поднимаем сохранённые ленты главной страницы из SQLite после рестарта
	skipFeedHydrate := db.GetAdminSetting("FEED_CLEANUP_V4") != "1"
	if skipFeedHydrate {
		if db.DB != nil {
			if res, err := db.DB.Exec("DELETE FROM feed_cache"); err == nil {
				n, _ := res.RowsAffected()
				log.Printf("[Music Cache] Одноразовый сброс старых лент (FEED_CLEANUP_V4): удалено %d записей feed_cache", n)
			}
		}
		db.SetAdminSetting("FEED_CLEANUP_V4", "1")
	}
	hydratedFeeds := 0
	for _, feedKey := range []string{"mixed", "vk", "spotify", "soundcloud", "youtube", "anime"} {
		if skipFeedHydrate {
			continue
		}
		if raw, ok := db.GetFeedCache(feedKey, true); ok {
			var tracks []models.Track
			if json.Unmarshal(raw, &tracks) == nil && len(tracks) > 0 {
				exp := time.Now().Add(20 * time.Minute)
				// Если в старом кэше меньше 80 треков, помечаем как просроченный, чтобы сразу догрузить базу 300+
				if len(tracks) < 80 {
					exp = time.Now().Add(-1 * time.Second)
				}
				homeFeedCacheMu.Lock()
				homeFeedCache[feedKey] = homeFeedCacheItem{
					tracks:    tracks,
					expiresAt: exp,
				}
				homeFeedCacheMu.Unlock()
				hydratedFeeds++
			}
		}
	}
	if hydratedFeeds > 0 {
		log.Printf("[Music Cache] Мгновенно восстановлено %d лент из SQLite", hydratedFeeds)
	}

	// Сразу при старте очищаем незавершённые tmp/part/ytdl файлы и проверяем лимит диска
	purgeAllTempAudioFiles()
	cleanupOldAudioCache()
	startS3BackgroundPrewarmer()

	// Фоновый LRU-контроль размера audio_cache на диске (однократный запуск, без утечки при restore БД)
	audioCacheCleanupOnce.Do(func() {
		go func() {
			ticker := time.NewTicker(30 * time.Minute)
			defer ticker.Stop()
			for range ticker.C {
				cleanupOldAudioCache()
			}
		}()
	})
}

func purgeAllTempAudioFiles() {
	cacheDir := getAudioCacheDir()
	entries, err := os.ReadDir(cacheDir)
	if err != nil {
		return
	}
	removed := 0
	for _, entry := range entries {
		if entry.IsDir() {
			continue
		}
		name := entry.Name()
		if strings.HasPrefix(name, "tmp_") ||
			strings.HasPrefix(name, "aac_") ||
			strings.HasSuffix(name, ".part") ||
			strings.HasSuffix(name, ".ytdl") ||
			strings.HasSuffix(name, ".raw") ||
			!strings.HasSuffix(name, ".m4a") {
			if os.Remove(filepath.Join(cacheDir, name)) == nil {
				removed++
			}
			continue
		}
		if info, err := entry.Info(); err == nil && info.Size() > maxSingleAudioBytes {
			if os.Remove(filepath.Join(cacheDir, name)) == nil {
				vid := strings.TrimSuffix(name, ".m4a")
				db.DeleteCachedStreamURL(vid)
				db.MarkTrackLocalCached(vid, false)
				removed++
			}
		}
	}
	if removed > 0 {
		log.Printf("[Music Cache] Очищено %d временных/огромных файлов в %s", removed, cacheDir)
	}
}

func forceEvictAudioCache(bytesToFree int64) {
	cacheDir := getAudioCacheDir()
	entries, err := os.ReadDir(cacheDir)
	if err != nil {
		return
	}
	type cachedFile struct {
		name    string
		size    int64
		modTime time.Time
	}
	var files []cachedFile
	for _, entry := range entries {
		if entry.IsDir() {
			continue
		}
		name := entry.Name()
		if !strings.HasSuffix(name, ".m4a") || strings.HasPrefix(name, "tmp_") || strings.HasPrefix(name, "aac_") {
			_ = os.Remove(filepath.Join(cacheDir, name))
			continue
		}
		if info, err := entry.Info(); err == nil {
			files = append(files, cachedFile{name: name, size: info.Size(), modTime: info.ModTime()})
		}
	}
	sort.Slice(files, func(i, j int) bool {
		return files[i].modTime.Before(files[j].modTime)
	})
	var freed int64
	for _, f := range files {
		if freed >= bytesToFree {
			break
		}
		if os.Remove(filepath.Join(cacheDir, f.name)) == nil {
			freed += f.size
			vid := strings.TrimSuffix(f.name, ".m4a")
			db.DeleteCachedStreamURL(vid)
			db.MarkTrackLocalCached(vid, false)
		}
	}
}

func cleanupOldAudioCache() {
	cacheDir := getAudioCacheDir()
	entries, err := os.ReadDir(cacheDir)
	if err != nil {
		return
	}

	type cachedFile struct {
		name    string
		size    int64
		modTime time.Time
	}

	var files []cachedFile
	var totalSize int64
	staleTempCutoff := time.Now().Add(-2 * time.Minute)
	oldCutoff := time.Now().Add(-14 * 24 * time.Hour)

	for _, entry := range entries {
		if entry.IsDir() {
			continue
		}
		info, err := entry.Info()
		if err != nil {
			continue
		}
		name := entry.Name()
		isTemp := strings.HasPrefix(name, "tmp_") ||
			strings.HasPrefix(name, "aac_") ||
			strings.HasSuffix(name, ".part") ||
			strings.HasSuffix(name, ".ytdl") ||
			strings.HasSuffix(name, ".raw") ||
			!strings.HasSuffix(name, ".m4a")
		if isTemp {
			if info.ModTime().Before(staleTempCutoff) {
				_ = os.Remove(filepath.Join(cacheDir, name))
			}
			continue
		}
		if info.Size() > maxSingleAudioBytes || info.ModTime().Before(oldCutoff) {
			_ = os.Remove(filepath.Join(cacheDir, name))
			vid := strings.TrimSuffix(name, ".m4a")
			db.DeleteCachedStreamURL(vid)
			db.MarkTrackLocalCached(vid, false)
			continue
		}
		files = append(files, cachedFile{name: name, size: info.Size(), modTime: info.ModTime()})
		totalSize += info.Size()
	}

	if totalSize <= maxAudioCacheBytes {
		return
	}

	// LRU: удаляем самые давно неиспользуемые файлы, пока размер не опустится до targetAudioCacheBytes
	sort.Slice(files, func(i, j int) bool {
		return files[i].modTime.Before(files[j].modTime)
	})
	for _, f := range files {
		if totalSize <= targetAudioCacheBytes {
			break
		}
		if err := os.Remove(filepath.Join(cacheDir, f.name)); err == nil {
			totalSize -= f.size
			vid := strings.TrimSuffix(f.name, ".m4a")
			db.DeleteCachedStreamURL(vid)
			db.MarkTrackLocalCached(vid, false)
		}
	}
}

func cleanTitleForAudioSearch(title string) string {
	t := strings.TrimSpace(title)
	if idx := strings.Index(t, " • "); idx > 0 {
		t = strings.TrimSpace(t[:idx])
	}
	for _, noise := range []string{"(Official Video)", "(Official Audio)", "[Official Video]", "[Official Audio]", "(Official Music Video)"} {
		if idx := strings.Index(strings.ToLower(t), strings.ToLower(noise)); idx > 0 {
			t = strings.TrimSpace(t[:idx])
		}
	}
	return t
}

func precacheAudioLibrary(tracks []models.Track, maxDownloads int) {
	cacheDir := getAudioCacheDir()
	_ = os.MkdirAll(cacheDir, 0755)
	downloaded := 0
	attempts := 0
	maxAttempts := maxDownloads + 4

	tryCacheOne := func(vid, artist, title string) {
		if downloaded >= maxDownloads || attempts >= maxAttempts || vid == "" || !validVideoIDRegex.MatchString(vid) {
			return
		}
		// Уступаем 100% ресурсов, если пользователь прямо сейчас включает трек
		for atomic.LoadInt32(&activeUserStreams) > 0 {
			time.Sleep(3 * time.Second)
		}
		localPath := filepath.Join(cacheDir, vid+".m4a")
		if fi, err := os.Stat(localPath); err == nil && fi.Size() > 10000 {
			db.MarkTrackLocalCached(vid, true)
			return
		}
		target := ""
		if strings.HasPrefix(vid, "sc_") {
			rawID := strings.TrimPrefix(vid, "sc_")
			target = "https://api.soundcloud.com/tracks/" + rawID
		} else {
			cleanT := cleanTitleForAudioSearch(title)
			q := strings.TrimSpace(artist + " " + cleanT)
			if q == "" {
				return
			}
			target = "scsearch1:" + q
		}
		attempts++
		if _, err := downloadAndCacheAudio(vid, target); err == nil {
			downloaded++
		}
		time.Sleep(4 * time.Second)
	}

	for _, t := range tracks {
		if downloaded >= maxDownloads || attempts >= maxAttempts {
			break
		}
		vid := strings.TrimSpace(t.VideoID)
		if vid == "" {
			vid = strings.TrimSpace(t.ID)
		}
		tryCacheOne(vid, t.Artist, t.Title)
	}

	// Также подкачиваем треки из лайков и плейлистов пользователей
	if downloaded < maxDownloads && attempts < maxAttempts {
		for _, ref := range db.GetUserSavedTrackRefs(20) {
			if downloaded >= maxDownloads || attempts >= maxAttempts {
				break
			}
			tryCacheOne(ref.VideoID, ref.Artist, ref.Title)
		}
	}

	if downloaded > 0 {
		log.Printf("[Music Cache] В фоне сохранено %d аудиофайлов в локальную базу (%s)", downloaded, cacheDir)
	}
}

// WarmupTrending запускается в фоне при старте и периодически обновляет ленты и локальную базу аудио
func WarmupTrending() {
	time.Sleep(2 * time.Second)
	refreshAll := func() {
		log.Println("[Music Warmup] Начало обновления лент (300+ треков в каждой категории) и локальной базы музыки...")
		animeTracks, _ := getAnimeOpeningsFeed(350)
		vkTracks, _ := getVKTopHits(350)
		spTracks, _ := getSpotifyTopHits(350)
		scTracks, _ := getSoundCloudViral(350)
		ytTracks, _ := getYouTubeTopCharts(350)
		tracks, _ := getMixedRecommendations(400)

		log.Printf("[Music Warmup] Ленты готовы: anime=%d, vk=%d, spotify=%d, soundcloud=%d, youtube=%d, mixed=%d",
			len(animeTracks), len(vkTracks), len(spTracks), len(scTracks), len(ytTracks), len(tracks))

		combinedSeed := make([]models.Track, 0, 30)
		for i := 0; i < 8 && i < len(tracks); i++ {
			combinedSeed = append(combinedSeed, tracks[i])
		}
		for i := 0; i < 8 && i < len(animeTracks); i++ {
			combinedSeed = append(combinedSeed, animeTracks[i])
		}

		if len(combinedSeed) > 0 {
			PrewarmTracks(combinedSeed, 6)
			precacheAudioLibrary(combinedSeed, 14)
		} else {
			precacheAudioLibrary(nil, 8)
		}
	}
	refreshAll()

	ticker := time.NewTicker(4 * time.Hour)
	defer ticker.Stop()
	for range ticker.C {
		homeFeedCacheMu.Lock()
		for k, v := range homeFeedCache {
			v.expiresAt = time.Now().Add(-1 * time.Second)
			homeFeedCache[k] = v
		}
		homeFeedCacheMu.Unlock()
		refreshAll()
	}
}

var (
	streamProxyCursor uint64
	proxyHealthMu     sync.RWMutex
	proxyHealthMap    = make(map[string]*proxyHealthState)
)

type proxyHealthState struct {
	dead            bool
	ytCooldownUntil time.Time
	ytCooldownCount int
	connFailCount   int
	avgLatency      time.Duration
	useCount        int
	lastUsed        time.Time
}

func maskProxyHost(raw string) string {
	u, err := url.Parse(raw)
	if err != nil || u.Host == "" {
		return raw
	}
	return u.Host
}

func parseProxyList(raw string) []string {
	parts := strings.FieldsFunc(raw, func(r rune) bool {
		return r == '\n' || r == '\r' || r == ',' || r == ';'
	})
	out := make([]string, 0, len(parts))
	seen := make(map[string]bool, len(parts))
	for _, p := range parts {
		p = strings.TrimSpace(p)
		if p == "" || seen[p] {
			continue
		}
		if strings.HasPrefix(p, "http://") || strings.HasPrefix(p, "https://") ||
			strings.HasPrefix(p, "socks5://") || strings.HasPrefix(p, "socks5h://") {
			seen[p] = true
			out = append(out, p)
		}
	}
	return out
}

func getRawStreamProxySetting() string {
	if dbVal := db.GetAdminSetting("STREAM_PROXY_URL"); dbVal != "" {
		return dbVal
	}
	for _, k := range []string{"STREAM_PROXY_URL", "YTDLP_PROXY", "MUSIC_PROXY_URL"} {
		if v := strings.TrimSpace(os.Getenv(k)); v != "" {
			return v
		}
	}
	return ""
}

func getStreamProxyList() []string {
	manual := parseProxyList(getRawStreamProxySetting())
	harvested := getHarvestedYouTubeProxies()
	if len(manual) == 0 && len(harvested) == 0 {
		return nil
	}
	seen := make(map[string]bool, len(manual)+len(harvested))
	proxyHealthMu.RLock()
	defer proxyHealthMu.RUnlock()
	active := make([]string, 0, len(manual)+len(harvested))
	for _, list := range [][]string{manual, harvested} {
		for _, p := range list {
			if seen[p] {
				continue
			}
			seen[p] = true
			if st := proxyHealthMap[p]; st != nil && st.dead {
				continue
			}
			active = append(active, p)
		}
	}
	return active
}

func getAvailableYouTubeProxies() []string {
	active := getStreamProxyList()
	if len(active) == 0 {
		return nil
	}
	now := time.Now()
	proxyHealthMu.RLock()
	defer proxyHealthMu.RUnlock()
	ready := make([]string, 0, len(active))
	for _, p := range active {
		if st := proxyHealthMap[p]; st != nil && now.Before(st.ytCooldownUntil) {
			continue
		}
		ready = append(ready, p)
	}
	if len(ready) > 1 {
		// Умная сортировка: свежие/быстрые прокси впереди, сильно заезженные или медленные (>3.5s) — в конце.
		const slowPenalty = 3500 * time.Millisecond
		sort.SliceStable(ready, func(i, j int) bool {
			si, sj := proxyHealthMap[ready[i]], proxyHealthMap[ready[j]]
			var li, lj time.Duration
			if si != nil {
				li = si.avgLatency
				if si.useCount >= 5 && li > slowPenalty {
					li += 10 * time.Second
				}
			}
			if sj != nil {
				lj = sj.avgLatency
				if sj.useCount >= 5 && lj > slowPenalty {
					lj += 10 * time.Second
				}
			}
			// Ещё не использованные в этой сессии прокси (avgLatency == 0) не штрафуем
			if li == 0 && lj > slowPenalty {
				return true
			}
			if lj == 0 && li > slowPenalty {
				return false
			}
			return li < lj
		})
	}
	return ready
}

func getProxyHealthCounts() (activeCount int, cooldownCount int, deadCount int) {
	all := parseProxyList(getRawStreamProxySetting())
	now := time.Now()
	proxyHealthMu.RLock()
	defer proxyHealthMu.RUnlock()
	for _, p := range all {
		st := proxyHealthMap[p]
		if st != nil && st.dead {
			deadCount++
			continue
		}
		if st != nil && now.Before(st.ytCooldownUntil) {
			cooldownCount++
			continue
		}
		activeCount++
	}
	return activeCount, cooldownCount, deadCount
}

func getStreamProxyURL() string {
	list := getStreamProxyList()
	if len(list) == 0 {
		return ""
	}
	if len(list) == 1 {
		return list[0]
	}
	idx := atomic.AddUint64(&streamProxyCursor, 1) - 1
	return list[idx%uint64(len(list))]
}

func pickYouTubeProxy(tried map[string]bool) string {
	ready := getAvailableYouTubeProxies()
	if len(ready) == 0 {
		return ""
	}
	start := atomic.AddUint64(&streamProxyCursor, 1) - 1
	for i := 0; i < len(ready); i++ {
		cand := ready[(int(start)+i)%len(ready)]
		if !tried[cand] {
			return cand
		}
	}
	return ""
}

func reportProxySuccess(proxyURL string) {
	reportProxySuccessWithLatency(proxyURL, 0)
}

func reportProxySuccessWithLatency(proxyURL string, elapsed time.Duration) {
	if proxyURL == "" {
		return
	}
	proxyHealthMu.Lock()
	st := proxyHealthMap[proxyURL]
	if st == nil {
		st = &proxyHealthState{}
		proxyHealthMap[proxyURL] = st
	}
	st.connFailCount = 0
	st.ytCooldownCount = 0
	st.ytCooldownUntil = time.Time{}
	st.useCount++
	st.lastUsed = time.Now()
	if elapsed > 0 {
		if st.avgLatency == 0 {
			st.avgLatency = elapsed
		} else {
			// EWMA: плавно отслеживаем деградацию скорости прокси (70% старое + 30% новое)
			st.avgLatency = (st.avgLatency*7 + elapsed*3) / 10
		}
	}
	avg := st.avgLatency
	uses := st.useCount
	proxyHealthMu.Unlock()

	// Если прокси начал регулярно тормозить (>3.5s после нескольких использований) — временно откладываем его,
	// чтобы трафик сразу переключался на более быстрый прокси из пула.
	if elapsed > 3500*time.Millisecond && (avg > 3500*time.Millisecond || uses >= 3) {
		reportProxySlow(proxyURL, "замедлился (>3.5s)")
	}
}

func reportProxyYouTubeLimited(proxyURL string, reason string) {
	if proxyURL == "" {
		return
	}
	proxyHealthMu.Lock()
	st := proxyHealthMap[proxyURL]
	if st == nil {
		st = &proxyHealthState{}
		proxyHealthMap[proxyURL] = st
	}
	st.connFailCount = 0
	st.ytCooldownCount++
	mins := 10 * st.ytCooldownCount
	if mins > 60 {
		mins = 60
	}
	dur := time.Duration(mins) * time.Minute
	st.ytCooldownUntil = time.Now().Add(dur)
	proxyHealthMu.Unlock()

	log.Printf("[Proxy] %s отложен на %dm (%s)", maskProxyHost(proxyURL), mins, reason)
}

func isDeadProxyError(stderr string, runErr error) bool {
	s := strings.ToLower(stderr)
	if runErr != nil {
		s += " " + strings.ToLower(runErr.Error())
	}
	markers := []string{
		"proxyerror",
		"unable to connect to proxy",
		"tunnel connection failed",
		"407 proxy authentication required",
		"proxy authentication required",
		"connection refused",
		"no such host",
		"socks",
		"remote error: tls",
		"signal: killed",
		"context deadline exceeded",
		"timed out",
	}
	for _, m := range markers {
		if strings.Contains(s, m) {
			return true
		}
	}
	return false
}

func evictDeadProxy(proxyURL string, reason string) {
	if proxyURL == "" {
		return
	}
	proxyHealthMu.Lock()
	st := proxyHealthMap[proxyURL]
	if st == nil {
		st = &proxyHealthState{}
		proxyHealthMap[proxyURL] = st
	}
	if st.dead {
		proxyHealthMu.Unlock()
		return
	}
	st.dead = true
	proxyHealthMu.Unlock()

	log.Printf("[Proxy] Удалён нерабочий прокси %s (%s)", maskProxyHost(proxyURL), reason)
	removeHarvestedProxy(proxyURL)

	// Если список хранится в БД (admin_settings), автоматически вычищаем мёртвый прокси из сохранённого списка
	if dbVal := db.GetAdminSetting("STREAM_PROXY_URL"); dbVal != "" {
		all := parseProxyList(dbVal)
		kept := make([]string, 0, len(all))
		for _, p := range all {
			if p != proxyURL {
				kept = append(kept, p)
			}
		}
		if len(kept) != len(all) {
			_ = db.SetAdminSetting("STREAM_PROXY_URL", strings.Join(kept, "\n"))
		}
	}

	// ВАЖНО: всегда пересобираем транспорт audioProxyClient из актуального активного списка,
	// независимо от источника конфигурации (ENV или admin_settings). Иначе при настройке прокси
	// через переменные окружения (STREAM_PROXY_URL/YTDLP_PROXY/MUSIC_PROXY_URL) мёртвый прокси
	// остаётся в транспорте и продолжает использоваться для скачивания/проверок.
	// getStreamProxyList() уже отфильтровывает dead-прокси по proxyHealthMap.
	refreshProxyTransportFromList(getStreamProxyList())
}

func reportProxyConnectionFailure(proxyURL string, stderr string, runErr error) {
	if proxyURL == "" {
		return
	}
	// Моментально выкидываем при явной ошибке авторизации/недоступности прокси,
	// либо после 2 подряд сетевых сбоев этого прокси
	instant := strings.Contains(strings.ToLower(stderr), "407") ||
		strings.Contains(strings.ToLower(stderr), "unable to connect to proxy") ||
		strings.Contains(strings.ToLower(stderr), "no such host")

	proxyHealthMu.Lock()
	st := proxyHealthMap[proxyURL]
	if st == nil {
		st = &proxyHealthState{}
		proxyHealthMap[proxyURL] = st
	}
	st.connFailCount++
	fails := st.connFailCount
	proxyHealthMu.Unlock()

	if instant || fails >= 2 {
		evictDeadProxy(proxyURL, "прокси не отвечает / ошибка подключения")
	}
}

// isProxyConnectionError отличает сетевые сбои самого прокси (требуют вытеснения)
// от обычных таймаутов/убийства процесса yt-dlp (достаточно временной паузы).
func isProxyConnectionError(stderr string, runErr error) bool {
	s := strings.ToLower(stderr)
	if runErr != nil {
		s += " " + strings.ToLower(runErr.Error())
	}
	markers := []string{
		"proxyerror",
		"unable to connect to proxy",
		"tunnel connection failed",
		"407 proxy authentication required",
		"proxy authentication required",
		"connection refused",
		"no such host",
		"remote error: tls",
	}
	for _, m := range markers {
		if strings.Contains(s, m) {
			return true
		}
	}
	return false
}

// reportProxySlow ставит прокси на короткую паузу (без вытеснения), когда он не успевает
// отдать ответ в отведённый таймаут (например, signal: killed при 22с probe холодного видео).
func reportProxySlow(proxyURL string, reason string) {
	if proxyURL == "" {
		return
	}
	proxyHealthMu.Lock()
	st := proxyHealthMap[proxyURL]
	if st == nil {
		st = &proxyHealthState{}
		proxyHealthMap[proxyURL] = st
	}
	st.ytCooldownCount++
	mins := 3 * st.ytCooldownCount
	if mins > 30 {
		mins = 30
	}
	st.ytCooldownUntil = time.Now().Add(time.Duration(mins) * time.Minute)
	proxyHealthMu.Unlock()

	log.Printf("[Proxy] %s на паузе %dm (медленный: %s)", maskProxyHost(proxyURL), mins, reason)
}

// reportProxyFailureFromErr классифицирует ошибку попытки по прокси и обновляет его здоровье:
// connection-сбой -> вытеснение, таймаут/замедление -> временная пауза.
func reportProxyFailureFromErr(proxyURL, stderr string, err error) {
	if proxyURL == "" {
		return
	}
	if isProxyConnectionError(stderr, err) {
		reportProxyConnectionFailure(proxyURL, stderr, err)
	} else if isDeadProxyError(stderr, err) {
		reportProxySlow(proxyURL, "таймаут загрузки аудио")
	}
}

// youtubeBotBlockedActive сообщает, активна ли сейчас пауза из-за анти-бота YouTube на IP сервера.
func youtubeBotBlockedActive() bool {
	return time.Now().Unix() < atomic.LoadInt64(&youtubeBotBlockedUntil)
}

func refreshProxyTransportFromList(list []string) {
	tr, ok := audioProxyClient.Transport.(*http.Transport)
	if !ok {
		return
	}
	var parsed []*url.URL
	for _, item := range list {
		if u, err := url.Parse(item); err == nil && (u.Scheme == "http" || u.Scheme == "https") {
			parsed = append(parsed, u)
		}
	}
	if len(parsed) == 0 {
		tr.Proxy = http.ProxyFromEnvironment
		return
	}
	tr.Proxy = func(req *http.Request) (*url.URL, error) {
		h := req.URL.Hostname()
		if h == "127.0.0.1" || h == "localhost" {
			return nil, nil
		}
		// Если YouTube googlevideo-ссылка привязана к конкретному IP (&ip=...), идём строго через этот же прокси
		if urlIP := req.URL.Query().Get("ip"); urlIP != "" {
			for _, pu := range parsed {
				if pu.Hostname() == urlIP {
					return pu, nil
				}
			}
		}
		idx := atomic.AddUint64(&streamProxyCursor, 1) - 1
		return parsed[idx%uint64(len(parsed))], nil
	}
}

func applyStreamProxyTransport(rawProxy string) {
	// При смене или сбросе прокси сбрасываем статистику здоровья и 2-часовую паузу YouTube
	atomic.StoreInt64(&youtubeBotBlockedUntil, 0)
	proxyHealthMu.Lock()
	proxyHealthMap = make(map[string]*proxyHealthState)
	proxyHealthMu.Unlock()

	list := parseProxyList(rawProxy)
	refreshProxyTransportFromList(list)
}

var (
	ytCookiesMu             sync.Mutex
	ytCookiesLastWrittenEnv string
)

func getYouTubeCookiesPath() string {
	return filepath.Join(filepath.Dir(getAudioCacheDir()), "yt_cookies.txt")
}

func syncYouTubeCookiesFile(raw string) {
	atomic.StoreInt64(&youtubeBotBlockedUntil, 0)
	ytCookiesMu.Lock()
	defer ytCookiesMu.Unlock()

	p := getYouTubeCookiesPath()
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		ytCookiesLastWrittenEnv = ""
		_ = os.Remove(p)
		return
	}
	wantStr := trimmed + "\n"
	_ = os.MkdirAll(filepath.Dir(p), 0755)
	_ = os.WriteFile(p, []byte(wantStr), 0600)
	ytCookiesLastWrittenEnv = wantStr
}

func getYouTubeCookiesFile() string {
	// Приоритет у свежих кук, сохранённых владельцем через админ-панель (SQLite);
	// переменная окружения YOUTUBE_COOKIES из Railway используется как fallback, если в админке пусто.
	raw := strings.TrimSpace(db.GetAdminSetting("YOUTUBE_COOKIES"))
	if raw == "" {
		raw = strings.TrimSpace(os.Getenv("YOUTUBE_COOKIES"))
	}
	if raw == "" {
		return ""
	}
	wantStr := raw + "\n"
	want := []byte(wantStr)
	p := getYouTubeCookiesPath()
	ytCookiesMu.Lock()
	defer ytCookiesMu.Unlock()
	// Обновляем файл на диске только если его нет/он пуст или реально изменилась переменная окружения/настройка.
	// Иначе yt-dlp обновляет сессионные токены внутри yt_cookies.txt, а мы бы каждый раз затирали их старыми!
	fi, statErr := os.Stat(p)
	if statErr != nil || fi.Size() == 0 || wantStr != ytCookiesLastWrittenEnv {
		_ = os.MkdirAll(filepath.Dir(p), 0755)
		if err := os.WriteFile(p, want, 0600); err != nil {
			return ""
		}
		ytCookiesLastWrittenEnv = wantStr
		log.Printf("[YouTube Cookies] Обновлён файл %s (%d байт)", p, len(want))
	}
	return p
}

func refreshAllFeedsNow() {
	homeFeedCacheMu.Lock()
	for k, v := range homeFeedCache {
		v.expiresAt = time.Now().Add(-1 * time.Second)
		homeFeedCache[k] = v
	}
	homeFeedCacheMu.Unlock()

	animeTracks, _ := getAnimeOpeningsFeed(350)
	vkTracks, _ := getVKTopHits(350)
	spTracks, _ := getSpotifyTopHits(350)
	scTracks, _ := getSoundCloudViral(350)
	ytTracks, _ := getYouTubeTopCharts(350)
	tracks, _ := getMixedRecommendations(400)

	log.Printf("[Admin Refresh] Ленты обновлены: anime=%d, vk=%d, spotify=%d, soundcloud=%d, youtube=%d, mixed=%d",
		len(animeTracks), len(vkTracks), len(spTracks), len(scTracks), len(ytTracks), len(tracks))
}

func init() {
	if rawProxy := getStreamProxyURL(); rawProxy != "" {
		if u, err := url.Parse(rawProxy); err == nil && (u.Scheme == "http" || u.Scheme == "https") {
			if tr, ok := audioProxyClient.Transport.(*http.Transport); ok {
				tr.Proxy = http.ProxyURL(u)
			}
			log.Printf("[Music Stream] Потоковый HTTP-прокси включён (%s)", u.Host)
		} else if u != nil && u.Host != "" {
			log.Printf("[Music Stream] Прокси для yt-dlp включён (%s://%s)", u.Scheme, u.Host)
		}
	}

	// 1. Явная переменная окружения YTDLP_PATH
	if envPath := strings.TrimSpace(os.Getenv("YTDLP_PATH")); envPath != "" {
		ytdlpPath = envPath
		return
	}

	// 2. Ищем yt-dlp / yt-dlp.exe рядом с бинарником
	exeDir, err := os.Executable()
	if err == nil {
		for _, binName := range []string{"yt-dlp.exe", "yt-dlp"} {
			localPath := filepath.Join(filepath.Dir(exeDir), binName)
			if _, err := os.Stat(localPath); err == nil {
				ytdlpPath = localPath
				return
			}
		}
	}

	// 3. Ищем в рабочей директории
	for _, binName := range []string{"yt-dlp.exe", "yt-dlp"} {
		if _, err := os.Stat(binName); err == nil {
			ytdlpPath = binName
			return
		}
	}

	// 4. Ищем в системном PATH (Linux / macOS / Windows)
	if p, err := exec.LookPath("yt-dlp"); err == nil {
		ytdlpPath = p
	} else {
		ytdlpPath = "yt-dlp"
	}
}

// PrewarmTracks синхронизирует уже закэшированные в SQLite ссылки в RAM без запуска фоновых штормов yt-dlp
func PrewarmTracks(tracks []models.Track, max int) {
	if len(tracks) == 0 {
		return
	}
	go func() {
		for i, t := range tracks {
			if i >= 30 {
				break
			}
			id := strings.TrimSpace(t.VideoID)
			if id == "" {
				id = strings.TrimSpace(t.ID)
			}
			if id == "" || !validVideoIDRegex.MatchString(id) {
				continue
			}

			streamCacheMu.RLock()
			item, ok := streamCache[id]
			streamCacheMu.RUnlock()
			if ok && time.Now().Before(item.expiresAt) {
				continue
			}

			if dbURL, found := db.GetCachedStreamURL(id); found && dbURL != "" {
				streamCacheMu.Lock()
				streamCache[id] = streamCacheItem{
					url:       dbURL,
					expiresAt: time.Now().Add(4 * time.Hour),
				}
				streamCacheMu.Unlock()
			}
		}
	}()
}
