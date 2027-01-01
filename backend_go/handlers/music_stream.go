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
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"musicmatch-backend/db"
)

var youtubeBotBlockedUntil int64

var (
	potHealthMu       sync.Mutex
	potHealthOK       bool
	potHealthChecked  time.Time
)

func isPotServerHealthy() bool {
	potHealthMu.Lock()
	if time.Since(potHealthChecked) < 15*time.Second {
		ok := potHealthOK
		potHealthMu.Unlock()
		return ok
	}
	potHealthMu.Unlock()

	baseURL := strings.TrimRight(strings.TrimSpace(os.Getenv("BGUTIL_POT_URL")), "/")
	if baseURL == "" {
		baseURL = "http://127.0.0.1:4416"
	}
	client := &http.Client{Timeout: 350 * time.Millisecond}
	resp, err := client.Get(baseURL + "/ping")
	ok := false
	if err == nil {
		ok = resp.StatusCode == http.StatusOK
		_ = resp.Body.Close()
	}

	potHealthMu.Lock()
	potHealthOK = ok
	potHealthChecked = time.Now()
	potHealthMu.Unlock()
	return ok
}

// Извлечение прямой ссылки на аудиопоток с двухуровневым кешем (RAM + SQLite) и Singleflight
func extractAudioURL(videoID string) (string, error) {
	return extractAudioURLWithHint(videoID, "", "")
}

func extractAudioURLWithHint(videoID, titleHint, artistHint string) (string, error) {
	return extractAudioURLWithOptions(videoID, titleHint, artistHint, true)
}

func isPoisonedCrossSourceURL(videoID, u string) bool {
	if strings.HasPrefix(videoID, "sc_") || strings.HasPrefix(videoID, "vk_") {
		return false
	}
	lu := strings.ToLower(u)
	return strings.Contains(lu, "sndcdn") || strings.Contains(lu, "soundcloud.com")
}

func extractAudioURLWithOptions(videoID, titleHint, artistHint string, allowSoundCloudFallback bool) (string, error) {
	videoID = strings.TrimSpace(videoID)
	if !validVideoIDRegex.MatchString(videoID) {
		return "", fmt.Errorf("недопустимый формат идентификатора трека")
	}

	// 0. Проверяем наличие готового файла на диске /app/data/audio_cache/<videoID>.m4a (0 мс)
	diskPath := filepath.Join(getAudioCacheDir(), videoID+".m4a")
	if fi, err := os.Stat(diskPath); err == nil && fi.Size() > 10000 && fi.Size() <= maxSingleAudioBytes {
		resURL := "local:" + diskPath
		streamCacheMu.Lock()
		streamCache[videoID] = streamCacheItem{url: resURL, expiresAt: time.Now().Add(72 * time.Hour)}
		streamCacheMu.Unlock()
		return resURL, nil
	}

	// Подтягиваем title/artist из локального каталога SQLite или каталога аниме, если клиент передал только video_id
	if titleHint == "" || artistHint == "" {
		if row, ok := db.GetCatalogTrackByID(videoID); ok {
			if titleHint == "" {
				titleHint = row.Title
			}
			if artistHint == "" {
				artistHint = row.Artist
			}
		}
		if titleHint == "" || artistHint == "" {
			if aTitle, aArtist := lookupAnimeCatalogByID(videoID); aTitle != "" {
				if titleHint == "" {
					titleHint = aTitle
				}
				if artistHint == "" {
					artistHint = aArtist
				}
			}
		}
	}

	// 1. Проверяем сверхбыстрый RAM кеш (0 миллисекунд)
	streamCacheMu.RLock()
	item, ok := streamCache[videoID]
	streamCacheMu.RUnlock()
	if ok && time.Now().Before(item.expiresAt) {
		if !allowSoundCloudFallback && isPoisonedCrossSourceURL(videoID, item.url) {
			streamCacheMu.Lock()
			delete(streamCache, videoID)
			streamCacheMu.Unlock()
			db.DeleteCachedStreamURL(videoID)
		} else if strings.HasPrefix(item.url, "local:") {
			p := strings.TrimPrefix(item.url, "local:")
			if fi, err := os.Stat(p); err == nil && fi.Size() > 10000 {
				return item.url, nil
			}
		} else {
			return item.url, nil
		}
	}

	// 2. Проверяем персистентный SQLite кеш (0.5 миллисекунды)
	if dbURL, found := db.GetCachedStreamURL(videoID); found && dbURL != "" {
		if !allowSoundCloudFallback && isPoisonedCrossSourceURL(videoID, dbURL) {
			db.DeleteCachedStreamURL(videoID)
		} else if strings.HasPrefix(dbURL, "local:") {
			p := strings.TrimPrefix(dbURL, "local:")
			if fi, err := os.Stat(p); err == nil && fi.Size() > 10000 {
				streamCacheMu.Lock()
				streamCache[videoID] = streamCacheItem{
					url:       dbURL,
					expiresAt: time.Now().Add(72 * time.Hour),
				}
				streamCacheMu.Unlock()
				return dbURL, nil
			}
		} else {
			streamCacheMu.Lock()
			streamCache[videoID] = streamCacheItem{
				url:       dbURL,
				expiresAt: time.Now().Add(4 * time.Hour),
			}
			streamCacheMu.Unlock()
			return dbURL, nil
		}
	}

	// 3. Защита от дублирующих параллельных запусков yt-dlp (Singleflight)
	inflightMu.Lock()
	if c, inProgress := inflight[videoID]; inProgress {
		inflightMu.Unlock()
		c.wg.Wait()
		return c.val, c.err
	}
	c := &callGroup{}
	c.wg.Add(1)
	inflight[videoID] = c
	inflightMu.Unlock()

	defer func() {
		inflightMu.Lock()
		delete(inflight, videoID)
		inflightMu.Unlock()
		c.wg.Done()
	}()

	// 4. SoundCloud треки: сначала пробуем мгновенный прямой progressive URL (MP3/M4A),
	// чтобы начать стриминг за 1-2с, а в фоне прогреваем локальный .m4a файл для будущих 0ms стартов.
	if strings.HasPrefix(videoID, "sc_") {
		rawID := strings.TrimPrefix(videoID, "sc_")
		scTarget := fmt.Sprintf("https://api.soundcloud.com/tracks/%s", rawID)
		if directSC, scDirectErr := extractSoundCloudDirectFn(rawID); scDirectErr == nil && directSC != "" {
			exp := time.Now().Add(2 * time.Hour)
			streamCacheMu.Lock()
			streamCache[videoID] = streamCacheItem{url: directSC, expiresAt: exp}
			streamCacheMu.Unlock()
			db.SetCachedStreamURL(videoID, directSC, exp.Unix())
			go func(id, target string) {
				_, _ = downloadAndCacheAudio(id, target)
			}(videoID, scTarget)
			c.val = directSC
			return directSC, nil
		}

		resURL, err := downloadAndCacheAudio(videoID, scTarget)
		if err != nil {
			if allowSoundCloudFallback {
				log.Printf("[Stream] SoundCloud %s напрямую не загрузился: %v — пробуем fallback", videoID, err)
				if fbRes, fbErr := fallbackSoundCloudTrack(videoID, rawID, titleHint, artistHint); fbErr == nil {
					c.val = fbRes
					return fbRes, nil
				} else {
					log.Printf("[Stream] SoundCloud fallback для %s не удался: %v", videoID, fbErr)
				}
			} else {
				log.Printf("[Stream] SoundCloud %s напрямую не загрузился (exact=1, подмена запрещена): %v", videoID, err)
			}
			c.err = err
			return "", err
		}
		c.val = resURL
		return resURL, nil
	}

	// 4.4. Быстрый путь: когда заданы YOUTUBE_COOKIES и поднят локальный bgutil-pot,
	// сразу качаем точный оригинал .m4a через yt-dlp+cookies+pot -> file, пропуская ~9с
	// заведомо падающих попыток (IOS InnerTube 403, мёртвые зеркала, -g + probe 403).
	if cookiesFile := getYouTubeCookiesFile(); cookiesFile != "" && isPotServerHealthy() {
		fastStart := time.Now()
		videoURL := fmt.Sprintf("https://www.youtube.com/watch?v=%s", videoID)
		if ytLocal, ytDlErr := downloadAndCacheAudioWithOptions(videoID, videoURL, "", true); ytDlErr == nil && ytLocal != "" {
			log.Printf("[Stream] fast-path yt-dlp (cookies+pot -> file) для %s за %dms", videoID, time.Since(fastStart).Milliseconds())
			c.val = ytLocal
			return ytLocal, nil
		} else {
			log.Printf("[Stream] fast-path yt-dlp (cookies+pot -> file) для %s не удался (%dms): %v — переходим на fallback", videoID, time.Since(fastStart).Milliseconds(), ytDlErr)
		}
	}

	// 4.5. Сверхбыстрый прямой YouTube InnerTube IOS (exact оригинал audio/mp4, без cookies и прокси)
	if iosRes, iosErr := resolveYouTubeIOSDirectAudio(videoID); iosErr == nil && iosRes != "" {
		c.val = iosRes
		return iosRes, nil
	} else {
		log.Printf("[Stream] IOS InnerTube для %s не удался: %v", videoID, iosErr)
	}

	// 5. Если IP сервера временно заблокирован YouTube анти-ботом, не тратим время на заведомо падающий yt-dlp YouTube,
	// а сразу пробуем мгновенный прямой поток с зеркал Invidious/Piped, затем (если разрешён) SoundCloud-кэш
	mirrorAttempted := false
	if time.Now().Unix() < atomic.LoadInt64(&youtubeBotBlockedUntil) {
		mirrorAttempted = true
		if mirrorRes, mErr := resolveYouTubeMirrorDirectURL(videoID, videoID, nil); mErr == nil {
			c.val = mirrorRes
			return mirrorRes, nil
		} else {
			log.Printf("[Stream] YouTube mirror fallback для %s не удался: %v", videoID, mErr)
		}
		if allowSoundCloudFallback {
			if scRes, scErr := fallbackYouTubeToSoundCloud(videoID, titleHint, artistHint); scErr == nil {
				c.val = scRes
				return scRes, nil
			}
		}
	}

	// Параллельно с yt-dlp запускаем гонку зеркал Invidious/Piped (3с),
	// чтобы при мёртвых зеркалах не тратить по 10 секунд впустую.
	mirrorCtx, mirrorCancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer mirrorCancel()
	type raceResult struct {
		url string
		err error
	}
	mirrorReadyCh := make(chan raceResult, 1)
	if !mirrorAttempted {
		go func() {
			p, err := probeMirrorsFn(mirrorCtx, videoID)
			if err != nil || p == nil {
				mirrorReadyCh <- raceResult{err: err}
				return
			}
			if mirrorCtx.Err() != nil {
				mirrorReadyCh <- raceResult{err: mirrorCtx.Err()}
				return
			}
			mirrorURL, mErr := resolveYouTubeMirrorDirectURL(videoID, videoID, p)
			mirrorReadyCh <- raceResult{url: mirrorURL, err: mErr}
		}()
	}

	// 6. Оптимизированный запуск yt-dlp (ограничен семафором для защиты CPU/RAM)
	// Приоритет 1: Прокси БЕЗ куков (чтобы не было конфликта IP сессии "The page needs to be reloaded").
	// Приоритет 2: Куки на стабильном IP сервера (если прокси не сработали или не заданы).
	ytdlpParentCtx, ytdlpCancel := context.WithCancel(context.Background())
	defer ytdlpCancel()

	videoURL := fmt.Sprintf("https://www.youtube.com/watch?v=%s", videoID)
	runYTDLPExtract := func(parent context.Context, proxyURL, cookiesFile string) (string, string, error) {
		select {
		case ytdlpSem <- struct{}{}:
		case <-parent.Done():
			return "", "", fmt.Errorf("сервер перегружен, попробуйте позже")
		}
		defer func() { <-ytdlpSem }()

		attemptTO := proxyRaceAttemptTO
		if !allowSoundCloudFallback {
			attemptTO = 16 * time.Second
		}
		ctx, cancel := context.WithTimeout(parent, attemptTO)
		defer cancel()

		clientArgs := "youtube:player_client=ios,tv,android_vr"
		if cookiesFile != "" {
			clientArgs = "youtube:player_client=web,mweb,web_safari,ios,tv"
		}
		ytArgs := appendYTDLPPluginAndRuntimeArgs([]string{
			"--no-playlist",
			"--no-warnings",
			"-f", "140/251/18/bestaudio[ext=m4a]/bestaudio/best",
			"--extractor-args", clientArgs,
		})
		if cookiesFile != "" {
			ytArgs = append(ytArgs, "--cookies", cookiesFile)
		}
		if proxyURL != "" {
			ytArgs = append(ytArgs, "--proxy", proxyURL)
		}
		ytArgs = append(ytArgs, "-g", videoURL)
		cmd := exec.CommandContext(ctx, ytdlpPath, ytArgs...)
		var out bytes.Buffer
		var errBuf bytes.Buffer
		cmd.Stdout = &out
		cmd.Stderr = &errBuf

		err := cmd.Run()

		// Если cookies прошли анти-бот проверку, но запрошенный формат не нашёлся —
		// пробуем широкий fallback -f bestaudio/best с default + fetch_pot=always (bgutil-pot v0.8.1).
		if err != nil && strings.Contains(errBuf.String(), "Requested format is not available") && cookiesFile != "" {
			retryCtx, retryCancel := context.WithTimeout(parent, 20*time.Second)
			retryArgs := appendYTDLPPluginAndRuntimeArgs([]string{
				"--no-playlist",
				"--no-warnings",
				"-f", "bestaudio/best",
				"--extractor-args", "youtube:fetch_pot=always",
				"--cookies", cookiesFile,
			})
			if proxyURL != "" {
				retryArgs = append(retryArgs, "--proxy", proxyURL)
			}
			retryArgs = append(retryArgs, "-g", videoURL)
			out.Reset()
			errBuf.Reset()
			cmd2 := exec.CommandContext(retryCtx, ytdlpPath, retryArgs...)
			cmd2.Stdout = &out
			cmd2.Stderr = &errBuf
			err = cmd2.Run()
			retryCancel()
			if err != nil {
				// Короткий -F дамп, чтобы точно видеть доступные форматы в логах Railway
				listCtx, listCancel := context.WithTimeout(parent, 12*time.Second)
				listArgs := appendYTDLPPluginAndRuntimeArgs([]string{
					"--no-playlist",
					"--no-warnings",
					"-F",
					"--extractor-args", "youtube:player_client=web,mweb,web_embedded,web_safari,tv",
					"--cookies", cookiesFile,
				})
				if proxyURL != "" {
					listArgs = append(listArgs, "--proxy", proxyURL)
				}
				listArgs = append(listArgs, videoURL)
				listOut, _ := exec.CommandContext(listCtx, ytdlpPath, listArgs...).CombinedOutput()
				listCancel()
				log.Printf("[Stream] yt-dlp retry bestaudio для %s не удался: err=%v, stderr=%s | formats=%s", videoID, err, strings.TrimSpace(truncateRunes(errBuf.String(), 220)), strings.TrimSpace(truncateRunes(string(listOut), 500)))
			}
		}

		urlOut := ""
		if err == nil {
			lines := strings.Split(strings.TrimSpace(out.String()), "\n")
			if len(lines) > 0 {
				urlOut = strings.TrimSpace(lines[0])
			}
		}
		return urlOut, strings.TrimSpace(errBuf.String()), err
	}

	ytdlpDoneCh := make(chan raceResult, 1)
	go func() {
		var runErr error
		var directURL string
		var probeOK bool

		// Этап 1: hedged-гонка прокси без куков (порог переключения proxyHedgeDelay = 3с).
		// Для exact=1 (прямые ссылки Discord/TG-ботов) расширяем пул и таймаут, чтобы
		// пропустить заблокированные YouTube прокси и гарантированно найти рабочий из пула.
		raceLimit := 4
		raceTotalTO := proxyRaceAttemptTO
		raceHedge := time.Duration(0)
		if !allowSoundCloudFallback {
			raceLimit = 4
			raceTotalTO = 25 * time.Second
			raceHedge = 0
		}
		candidates := rotateProxies(getAvailableYouTubeProxies())
		if len(candidates) > raceLimit {
			candidates = candidates[:raceLimit]
		}

		// Этап 1: Если заданы YOUTUBE_COOKIES — пробуем сначала на стабильном IP сервера (2–4с)
		cookiesFile := getYouTubeCookiesFile()
		if !probeOK && cookiesFile != "" && ytdlpParentCtx.Err() == nil {
			var stderrStr string
			directURL, stderrStr, runErr = runYTDLPExtract(ytdlpParentCtx, "", cookiesFile)
			if ytdlpParentCtx.Err() == nil {
				if runErr == nil && directURL != "" {
					if probeDirectAudioURLFn(directURL) {
						probeOK = true
						log.Printf("[Stream] yt-dlp YouTube (cookies) успешно для %s", videoID)
					} else {
						log.Printf("[Stream] googlevideo probe failed (403/unavailable) для %s (cookies) — пробуем прямое скачивание yt-dlp+pot", videoID)
						if ytLocal, ytDlErr := downloadAndCacheAudioWithOptions(videoID, videoURL, "", true); ytDlErr == nil {
							directURL = ytLocal
							probeOK = true
							log.Printf("[Stream] yt-dlp YouTube (cookies+pot -> file) успешно для %s", videoID)
						} else {
							log.Printf("[Stream] yt-dlp YouTube (cookies+pot -> file) для %s не удался: %v", videoID, ytDlErr)
						}
					}
				} else {
					log.Printf("[Stream] yt-dlp YouTube (cookies) для %s: err=%v, stderr=%s", videoID, runErr, stderrStr)
					if strings.Contains(stderrStr, "not a bot") || strings.Contains(stderrStr, "Sign in to confirm") || strings.Contains(stderrStr, "reloaded") {
						atomic.StoreInt64(&youtubeBotBlockedUntil, time.Now().Add(15*time.Minute).Unix())
						log.Printf("[Stream] YouTube анти-бот подтверждён на IP сервера (cookies не помогли) — пауза 15м, переходим на прокси/зеркала/SoundCloud. Проверьте актуальность YOUTUBE_COOKIES.")
					}
				}
			}
		}

		// Этап 2: Если cookies не справились (или их нет) — запускаем гонку прокси
		if !probeOK && len(candidates) > 0 && ytdlpParentCtx.Err() == nil {
			attemptFn := func(actx context.Context, proxy string) (string, bool, error) {
				started := time.Now()
				url, stderrStr, err := runYTDLPExtract(actx, proxy, "")
				if err == nil && url != "" {
					if probeDirectAudioURLFn(url) {
						reportProxySuccessWithLatency(proxy, time.Since(started))
						return url, true, nil
					}
					// googlevideo probe 403/unavailable — качаем через тот же прокси
					if ytLocal, ytDlErr := downloadAndCacheAudioWithOptions(videoID, videoURL, proxy, false); ytDlErr == nil {
						reportProxySuccessWithLatency(proxy, time.Since(started))
						return ytLocal, true, nil
					}
					reportProxyYouTubeLimited(proxy, "googlevideo 403")
					return "", false, nil
				}
				if actx.Err() != nil {
					return "", false, actx.Err()
				}
				log.Printf("[Stream] yt-dlp YouTube (прокси %s) для %s: err=%v, stderr=%s", maskProxyHost(proxy), videoID, err, stderrStr)
				switch {
				case isProxyConnectionError(stderrStr, err):
					reportProxyConnectionFailure(proxy, stderrStr, err)
				case isDeadProxyError(stderrStr, err):
					reportProxySlow(proxy, "таймаут извлечения (>3с)")
				case strings.Contains(stderrStr, "not a bot"),
					strings.Contains(stderrStr, "Sign in to confirm"),
					strings.Contains(stderrStr, "429"),
					strings.Contains(stderrStr, "reloaded"):
					reportProxyYouTubeLimited(proxy, "ограничение YouTube")
				}
				return "", false, err
			}

			raceCtx, raceCancel := context.WithTimeout(ytdlpParentCtx, raceTotalTO)
			winnerURL, winnerProxy, _ := raceProxies(raceCtx, candidates, raceHedge, raceLimit, attemptFn)
			raceCancel()
			if winnerURL != "" {
				directURL = winnerURL
				probeOK = true
				log.Printf("[Stream] гонка прокси выиграна %s для %s", maskProxyHost(winnerProxy), videoID)
			}
		}

		// Этап 3: Если нет ни прокси, ни куков — пробуем прямой запрос
		if !probeOK && len(candidates) == 0 && cookiesFile == "" && ytdlpParentCtx.Err() == nil {
			var stderrStr string
			directURL, stderrStr, runErr = runYTDLPExtract(ytdlpParentCtx, "", "")
			if ytdlpParentCtx.Err() == nil {
				if runErr == nil && directURL != "" {
					probeOK = probeDirectAudioURLFn(directURL)
				} else {
					log.Printf("[Stream] yt-dlp YouTube (direct) для %s: err=%v, stderr=%s", videoID, runErr, stderrStr)
					if strings.Contains(stderrStr, "not a bot") || strings.Contains(stderrStr, "Sign in to confirm") || strings.Contains(stderrStr, "reloaded") {
						atomic.StoreInt64(&youtubeBotBlockedUntil, time.Now().Add(30*time.Minute).Unix())
					}
				}
			}
		}

		if probeOK && directURL != "" {
			exp := time.Now().Add(5 * time.Hour)
			streamCacheMu.Lock()
			streamCache[videoID] = streamCacheItem{url: directURL, expiresAt: exp}
			streamCacheMu.Unlock()
			db.SetCachedStreamURL(videoID, directURL, exp.Unix())
			ytdlpDoneCh <- raceResult{url: directURL}
			return
		}
		if runErr == nil && directURL != "" && ytdlpParentCtx.Err() == nil {
			if ytLocal, ytDlErr := downloadAndCacheAudio(videoID, videoURL); ytDlErr == nil {
				ytdlpDoneCh <- raceResult{url: ytLocal}
				return
			}
		}
		ytdlpDoneCh <- raceResult{err: runErr}
	}()

	var ytdlpErr error
	var ytdlpFinished bool
	var mirrorFinished bool
	if mirrorAttempted {
		mirrorFinished = true
	}

	// Для exact=1 (прямые ссылки Discord/TG-ботов) SoundCloud fallback отключён —
	// честно ждём только YouTube (прокси/yt-dlp) и зеркала.
	// Для обычной ленты сайта (exact=0) запускаем СТРОГИЙ SoundCloud fallback
	// (защищённый isStrictSoundCloudMatch) через 2.5с, чтобы новые треки стартовали за 3-5с.
	if !allowSoundCloudFallback {
		for !ytdlpFinished || !mirrorFinished {
			select {
			case res := <-ytdlpDoneCh:
				ytdlpFinished = true
				ytdlpErr = res.err
				if res.url != "" {
					mirrorCancel()
					c.val = res.url
					return res.url, nil
				}
			case res := <-mirrorReadyCh:
				mirrorFinished = true
				if res.url != "" {
					ytdlpCancel()
					c.val = res.url
					return res.url, nil
				}
				if res.err != nil {
					log.Printf("[Stream] YouTube mirror fallback для %s не удался: %v", videoID, res.err)
				}
			}
		}
	} else {
		scDoneCh := make(chan raceResult, 1)
		scStarted := false
		scFinished := false
		startStrictSoundCloud := func() {
			if scStarted {
				return
			}
			scStarted = true
			go func() {
				scRes, scErr := fallbackYouTubeToSoundCloud(videoID, titleHint, artistHint)
				scDoneCh <- raceResult{url: scRes, err: scErr}
			}()
		}
		scHedgeTimer := time.NewTimer(2500 * time.Millisecond)
		defer scHedgeTimer.Stop()

		for !ytdlpFinished || !mirrorFinished || (scStarted && !scFinished) {
			if ytdlpFinished && mirrorFinished && !scStarted {
				startStrictSoundCloud()
			}
			select {
			case res := <-ytdlpDoneCh:
				ytdlpFinished = true
				ytdlpErr = res.err
				if res.url != "" {
					mirrorCancel()
					c.val = res.url
					return res.url, nil
				}
			case res := <-mirrorReadyCh:
				mirrorFinished = true
				if res.url != "" {
					ytdlpCancel()
					c.val = res.url
					return res.url, nil
				}
				if res.err != nil {
					log.Printf("[Stream] YouTube mirror fallback для %s не удался: %v", videoID, res.err)
				}
			case <-scHedgeTimer.C:
				startStrictSoundCloud()
			case res := <-scDoneCh:
				scFinished = true
				if res.url != "" {
					ytdlpCancel()
					mirrorCancel()
					c.val = res.url
					return res.url, nil
				}
				if res.err != nil {
					log.Printf("[Stream] SoundCloud fallback для %s не удался: %v", videoID, res.err)
				}
			}
		}
	}

	if ytdlpErr != nil {
		c.err = fmt.Errorf("ошибка yt-dlp: %w", ytdlpErr)
	} else {
		c.err = fmt.Errorf("источник аудио недоступен (403)")
	}
	return "", c.err
}

func probeDirectAudioURL(directURL string) bool {
	if directURL == "" {
		return false
	}
	if strings.HasPrefix(directURL, "local:") {
		return true
	}
	if strings.Contains(directURL, "mime=video") {
		return false
	}
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()

	// Важно: тестируем именно обычный GET без Range (как при проксировании без Range и скачивании для Telegram),
	// потому что ряд googlevideo-ссылок отдаёт 206 по bytes=0-1023, но падает с 403 при полном GET/HEAD.
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, directURL, nil)
	if err != nil {
		return false
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36")

	resp, err := audioProxyClient.Do(req)
	if err != nil {
		return false
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return false
	}
	ct := strings.ToLower(resp.Header.Get("Content-Type"))
	if strings.HasPrefix(ct, "video/") || strings.Contains(ct, "text/html") {
		return false
	}
	var peek [16]byte
	n, _ := io.ReadAtLeast(resp.Body, peek[:], 1)
	return n > 0
}

func fetchYouTubeOEmbedInfo(videoID string) (title string, author string) {
	oembedURL := "https://www.youtube.com/oembed?url=" + url.QueryEscape("https://www.youtube.com/watch?v="+videoID) + "&format=json"
	client := &http.Client{Timeout: 5 * time.Second}
	resp, err := client.Get(oembedURL)
	if err != nil {
		return "", ""
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return "", ""
	}
	var data struct {
		Title      string `json:"title"`
		AuthorName string `json:"author_name"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 64*1024)).Decode(&data); err != nil {
		return "", ""
	}
	return strings.TrimSpace(data.Title), strings.TrimSpace(data.AuthorName)
}

func buildSoundCloudFallbackQueries(titleHint, artistHint, oembedTitle, oembedAuthor string) []string {
	seen := make(map[string]struct{})
	var queries []string
	add := func(q string) {
		clean := strings.TrimSpace(q)
		if clean == "" {
			return
		}
		key := strings.ToLower(clean)
		if _, exists := seen[key]; exists {
			return
		}
		seen[key] = struct{}{}
		queries = append(queries, clean)
	}

	cleanTitle := cleanTitleForAudioSearch(titleHint)

	if artistHint != "" && cleanTitle != "" {
		add(artistHint + " " + cleanTitle)
		// Если в артисте перечислено несколько имён через запятую или " и ", пробуем первого артиста
		primaryArtist := artistHint
		for _, sep := range []string{",", " и ", " & ", " feat", " ft.", " × ", " x "} {
			if idx := strings.Index(strings.ToLower(primaryArtist), sep); idx > 0 {
				primaryArtist = primaryArtist[:idx]
				break
			}
		}
		primaryArtist = strings.TrimSpace(primaryArtist)
		if primaryArtist != "" && primaryArtist != artistHint {
			add(primaryArtist + " " + cleanTitle)
		}
	}
	if oembedTitle != "" {
		cleanAuthor := strings.TrimSpace(oembedAuthor)
		if idx := strings.Index(strings.ToLower(cleanAuthor), " - topic"); idx > 0 {
			cleanAuthor = strings.TrimSpace(cleanAuthor[:idx])
		}
		if cleanAuthor != "" && !strings.Contains(strings.ToLower(oembedTitle), strings.ToLower(cleanAuthor)) {
			add(cleanAuthor + " " + oembedTitle)
		}
		add(oembedTitle)
	}
	if cleanTitle != "" {
		add(cleanTitle)
	}
	if titleHint != "" && titleHint != cleanTitle {
		add(strings.ReplaceAll(titleHint, " • ", " "))
	}
	return queries
}

var scVariantKeywords = []string{
	"slowed", "reverb", "sped", "speed up", "nightcore",
	"remix", "cover", "live", "instrumental", "karaoke", "8d",
}

func extractAlphaNumTokens(s string) []string {
	var tokens []string
	var cur strings.Builder
	flush := func() {
		if cur.Len() > 0 {
			tok := cur.String()
			cur.Reset()
			switch tok {
			case "the", "a", "an", "and", "of", "in", "on", "to", "for", "feat", "ft", "topic", "official", "audio", "video", "music", "lyrics", "lyric", "mv", "hd", "hq":
				return
			}
			if len([]rune(tok)) >= 2 {
				tokens = append(tokens, tok)
			}
		}
	}
	for _, r := range strings.ToLower(s) {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') || (r >= 'а' && r <= 'я') || r == 'ё' {
			cur.WriteRune(r)
		} else {
			flush()
		}
	}
	flush()
	return tokens
}

// isStrictSoundCloudMatch отклоняет чужие треки и несовпадающие версии (например,
// обычную версию вместо "Slowed + Reverb" или фонк вместо летсплея).
func isStrictSoundCloudMatch(candTitle, candArtist, targetTitle, targetArtist string) bool {
	if strings.TrimSpace(targetTitle) == "" || strings.TrimSpace(candTitle) == "" {
		return false
	}

	targetFull := strings.ToLower(targetTitle + " " + targetArtist)
	candFull := strings.ToLower(candTitle + " " + candArtist)

	// Строгое совпадение модификаторов версии
	for _, kw := range scVariantKeywords {
		inTarget := strings.Contains(targetFull, kw)
		inCand := strings.Contains(candFull, kw)
		if inTarget != inCand {
			return false
		}
	}

	titleTokens := extractAlphaNumTokens(targetTitle)
	if len(titleTokens) == 0 {
		return false
	}
	matchedTitle := 0
	for _, tok := range titleTokens {
		if strings.Contains(candFull, tok) {
			matchedTitle++
		}
	}
	// Все значимые слова короткого названия (или >=70% длинного) должны присутствовать
	if len(titleTokens) <= 3 {
		if matchedTitle < len(titleTokens) {
			return false
		}
	} else if float64(matchedTitle)/float64(len(titleTokens)) < 0.7 {
		return false
	}

	// Если артист известен, проверяем хотя бы одно значимое слово артиста
	cleanArtist := targetArtist
	if idx := strings.Index(strings.ToLower(cleanArtist), " - topic"); idx > 0 {
		cleanArtist = cleanArtist[:idx]
	}
	artistTokens := extractAlphaNumTokens(cleanArtist)
	if len(artistTokens) > 0 {
		matchedArtist := false
		for _, tok := range artistTokens {
			if strings.Contains(candFull, tok) {
				matchedArtist = true
				break
			}
		}
		if !matchedArtist {
			return false
		}
	}
	return true
}

func fallbackYouTubeToSoundCloud(videoID, titleHint, artistHint string) (string, error) {
	var oTitle, oAuthor string
	if titleHint == "" || artistHint == "" {
		oTitle, oAuthor = fetchYouTubeOEmbedInfo(videoID)
	}
	targetTitle := titleHint
	if targetTitle == "" {
		targetTitle = oTitle
	}
	targetArtist := artistHint
	if targetArtist == "" {
		targetArtist = oAuthor
	}
	queries := buildSoundCloudFallbackQueries(titleHint, artistHint, oTitle, oAuthor)
	if len(queries) == 0 {
		return "", fmt.Errorf("не удалось определить название трека для SoundCloud fallback")
	}

	var lastErr error
	for i, q := range queries {
		if i >= 2 {
			break
		}
		candidates, sErr := searchSoundCloud(q, 6)
		if sErr != nil || len(candidates) == 0 {
			if sErr != nil {
				lastErr = sErr
			}
			continue
		}

		matched := candidates[:0]
		for _, cand := range candidates {
			if cand.DurationSeconds > 0 && (cand.DurationSeconds < 35 || cand.DurationSeconds > 600) {
				continue
			}
			if !isStrictSoundCloudMatch(cand.Title, cand.Artist, targetTitle, targetArtist) {
				continue
			}
			matched = append(matched, cand)
		}
		if len(matched) == 0 {
			lastErr = fmt.Errorf("нет точного совпадения в SoundCloud для %q", targetTitle)
			continue
		}

		// 0. Самый быстрый путь: прямой progressive HTTP-поток для строго совпавшего трека
		triedDirect := 0
		for _, cand := range matched {
			rawID := strings.TrimPrefix(cand.ID, "sc_")
			if rawID == "" {
				continue
			}
			triedDirect++
			if triedDirect > 3 {
				break
			}
			if directSC, dErr := extractSoundCloudDirectFn(rawID); dErr == nil && directSC != "" {
				// Не отравляем общий кэш YouTube videoID чужим SoundCloud-потоком!
				log.Printf("[Stream] Временный SoundCloud fallback для %s (%s) по запросу %q (кэш YouTube не перезаписан)", videoID, cand.ID, q)
				return directSC, nil
			} else if dErr != nil {
				lastErr = dErr
			}
		}

		// 1. Запасной путь: скачивание проверенных кандидатов (без слепого scsearch1:)
		tried := 0
		for _, cand := range matched {
			rawID := strings.TrimPrefix(cand.ID, "sc_")
			if rawID == "" {
				continue
			}
			tried++
			if tried > 3 {
				break
			}
			target := fmt.Sprintf("https://api.soundcloud.com/tracks/%s", rawID)
			// Пишем fallback-файл под отдельным ключом scfb_<rawID>, чтобы не подменять <videoID>.m4a оригинала
			fbCacheID := "scfb_" + rawID
			if scRes, err := downloadAndCacheAudio(fbCacheID, target); err == nil {
				log.Printf("[Stream] Временный SoundCloud fallback (файл) для %s (%s) по запросу %q (оригинальный кэш %s не затронут)", videoID, cand.ID, q, videoID)
				return scRes, nil
			} else {
				lastErr = err
			}
		}
	}
	if lastErr == nil {
		lastErr = fmt.Errorf("трек не найден в SoundCloud")
	}
	return "", lastErr
}

func isMP4OrMP3Header(head []byte) bool {
	if len(head) >= 8 && string(head[4:8]) == "ftyp" {
		return true
	}
	if len(head) >= 3 && string(head[:3]) == "ID3" {
		return true
	}
	if len(head) >= 2 && head[0] == 0xFF && (head[1]&0xE0) == 0xE0 {
		return true
	}
	return false
}

func removeTempArtifacts(baseTmp string) {
	_ = os.Remove(baseTmp)
	_ = os.Remove(baseTmp + ".part")
	_ = os.Remove(baseTmp + ".ytdl")
	if matches, err := filepath.Glob(baseTmp + "*"); err == nil {
		for _, m := range matches {
			_ = os.Remove(m)
		}
	}
}

var (
	probeMirrorsFn            = probeYouTubeViaMirrors
	downloadStreamFn          = downloadStreamToFile
	searchYTMusicFn           = searchYouTubeMusic
	searchYTFallFn            = searchYouTubeFallback
	searchSCFn                = searchSoundCloud
	fetchSCMetaFn             = fetchSoundCloudTrackMeta
	downloadAudioFn           = downloadAndCacheAudio
	probeDirectAudioURLFn     = probeDirectAudioURL
	extractSoundCloudDirectFn = extractSoundCloudDirectURL
)

// extractSoundCloudDirectURL пытается быстро (<=7s) получить прямую progressive HTTP-ссылку
// на аудиопоток SoundCloud (MP3/M4A, без HLS .m3u8), чтобы плеер стартовал сразу без ожидания
// скачивания всего файла и перекодирования ffmpeg.
func extractSoundCloudDirectURL(rawID string) (string, error) {
	rawID = strings.TrimSpace(rawID)
	if rawID == "" {
		return "", fmt.Errorf("пустой rawID")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 7*time.Second)
	defer cancel()

	select {
	case ytdlpSem <- struct{}{}:
	case <-ctx.Done():
		return "", fmt.Errorf("ytdlp queue timeout")
	}
	defer func() { <-ytdlpSem }()

	target := fmt.Sprintf("https://api.soundcloud.com/tracks/%s", rawID)
	cmd := exec.CommandContext(ctx, ytdlpPath,
		"--no-playlist",
		"--no-warnings",
		"-f", "bestaudio[ext=mp3][protocol=https]/bestaudio[ext=m4a][protocol=https]/bestaudio[protocol=https]/bestaudio[protocol=http]",
		"-g", target,
	)
	var out bytes.Buffer
	cmd.Stdout = &out
	if err := cmd.Run(); err != nil {
		return "", err
	}
	lines := strings.Split(strings.TrimSpace(out.String()), "\n")
	if len(lines) == 0 {
		return "", fmt.Errorf("пустой ответ yt-dlp")
	}
	directURL := strings.TrimSpace(lines[0])
	if directURL == "" || strings.Contains(strings.ToLower(directURL), ".m3u8") {
		return "", fmt.Errorf("не progressive ссылка")
	}
	if !probeDirectAudioURLFn(directURL) {
		return "", fmt.Errorf("прямая ссылка SoundCloud не прошла проверку")
	}
	return directURL, nil
}

// cacheMirrorCandidateAsync в фоне сохраняет рабочий аудиопоток зеркала на диск,
// чтобы все последующие запуски этого трека отдавались за 0 мс.
func cacheMirrorCandidateAsync(cacheID, candURL, userAgent string) {
	if cacheID == "" || candURL == "" {
		return
	}
	cacheDir := getAudioCacheDir()
	localPath := filepath.Join(cacheDir, cacheID+".m4a")
	if fi, err := os.Stat(localPath); err == nil && fi.Size() > 10000 {
		return
	}
	if err := os.MkdirAll(cacheDir, 0755); err != nil {
		return
	}
	tmpPath := filepath.Join(cacheDir, fmt.Sprintf("tmp_bg_mirror_%s_%d.raw", cacheID, time.Now().UnixNano()))
	dlCtx, dlCancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer dlCancel()
	if _, err := downloadStreamFn(dlCtx, candURL, userAgent, tmpPath, maxSingleAudioBytes); err != nil {
		removeTempArtifacts(tmpPath)
		return
	}
	if _, err := finalizeCachedAudioFile(cacheID, tmpPath); err != nil {
		removeTempArtifacts(tmpPath)
	}
}

// resolveYouTubeMirrorDirectURL находит первый рабочий прямой аудиопоток через пул зеркал Invidious/Piped
// (параллельно проверяя до 4 кандидатов) и немедленно возвращает URL для мгновенного стриминга,
// параллельно прогревая локальный дисковый кэш в фоне. Если прямые ссылки не прошли probe — откатывается
// на полное скачивание downloadYouTubeAudioViaMirrors.
func resolveYouTubeMirrorDirectURL(ytVideoID, cacheID string, preProbe *ytMirrorProbeResult) (string, error) {
	ytVideoID = strings.TrimSpace(ytVideoID)
	cacheID = strings.TrimSpace(cacheID)
	if ytVideoID == "" || cacheID == "" {
		return "", fmt.Errorf("пустой идентификатор видео")
	}

	probe := preProbe
	if probe == nil {
		probeCtx, probeCancel := context.WithTimeout(context.Background(), 10*time.Second)
		p, err := probeMirrorsFn(probeCtx, ytVideoID)
		probeCancel()
		if err != nil {
			return "", fmt.Errorf("mirror probe %s: %w", ytVideoID, err)
		}
		probe = p
	}
	if probe == nil {
		return "", fmt.Errorf("зеркала не вернули ответ для %s", ytVideoID)
	}

	var candidateURLs []string
	if u := strings.TrimSpace(probe.AudioURL); u != "" {
		candidateURLs = append(candidateURLs, u)
	}
	for _, u := range probe.AltAudioURLs {
		u = strings.TrimSpace(u)
		if u != "" && u != probe.AudioURL {
			candidateURLs = append(candidateURLs, u)
		}
	}
	if len(candidateURLs) == 0 {
		return "", fmt.Errorf("зеркала не вернули аудиопоток для %s", ytVideoID)
	}
	if len(candidateURLs) > 4 {
		candidateURLs = candidateURLs[:4]
	}

	// Параллельно проверяем кандидатов и берём первого откликнувшегося
	winnerCh := make(chan string, len(candidateURLs))
	var wg sync.WaitGroup
	for _, candURL := range candidateURLs {
		wg.Add(1)
		go func(u string) {
			defer wg.Done()
			if probeDirectAudioURLFn(u) {
				select {
				case winnerCh <- u:
				default:
				}
			}
		}(candURL)
	}
	doneCh := make(chan struct{})
	go func() {
		wg.Wait()
		close(doneCh)
	}()

	var winner string
	select {
	case winner = <-winnerCh:
	case <-doneCh:
		select {
		case winner = <-winnerCh:
		default:
		}
	}

	if winner != "" {
		exp := time.Now().Add(2 * time.Hour)
		streamCacheMu.Lock()
		streamCache[cacheID] = streamCacheItem{url: winner, expiresAt: exp}
		streamCacheMu.Unlock()
		db.SetCachedStreamURL(cacheID, winner, exp.Unix())
		go cacheMirrorCandidateAsync(cacheID, winner, probe.AudioUserAgent)
		log.Printf("[Stream] Мгновенный mirror stream для %s (yt=%s, source=%s)", cacheID, ytVideoID, probe.Source)
		return winner, nil
	}

	// Если прямые ссылки требуют особых заголовков/UA — откатываемся на полное скачивание
	return downloadYouTubeAudioViaMirrors(ytVideoID, cacheID)
}

// finalizeCachedAudioFile проверяет скачанный временный аудиофайл, при необходимости
// конвертирует webm/opus в AAC .m4a, перемещает в /app/data/audio_cache/<cacheID>.m4a
// и сохраняет запись в RAM + SQLite кеш.
func finalizeCachedAudioFile(cacheID, tmpPath string) (string, error) {
	cacheDir := getAudioCacheDir()
	localPath := filepath.Join(cacheDir, cacheID+".m4a")

	if fi, err := os.Stat(tmpPath); err != nil || fi.Size() < 5000 {
		removeTempArtifacts(tmpPath)
		return "", fmt.Errorf("не удалось сохранить аудиопоток")
	}

	// Проверяем заголовок: если скачан webm/opus (или иной контейнер), перекодируем в AAC .m4a
	// для полной совместимости с Telegram/iOS/Safari/Discord. Файлы, которые не являются аудио
	// (HTML-страницы ошибок, обрезанный мусор), в кэш не попадают.
	finalTmp := tmpPath
	head := make([]byte, 16)
	f, openErr := os.Open(tmpPath)
	if openErr != nil {
		removeTempArtifacts(tmpPath)
		return "", fmt.Errorf("не удалось открыть скачанный аудиофайл")
	}
	n, _ := f.Read(head)
	_ = f.Close()
	if n == 0 {
		removeTempArtifacts(tmpPath)
		return "", fmt.Errorf("скачанный аудиофайл пуст")
	}
	if !isMP4OrMP3Header(head[:n]) {
		aacTmp := filepath.Join(cacheDir, fmt.Sprintf("aac_%s_%d.m4a", cacheID, time.Now().UnixNano()))
		ffCtx, ffCancel := context.WithTimeout(context.Background(), 35*time.Second)
		ffCmd := exec.CommandContext(ffCtx, "ffmpeg",
			"-y", "-v", "error",
			"-i", tmpPath,
			"-vn", "-c:a", "aac", "-b:a", "128k",
			"-movflags", "+faststart",
			aacTmp,
		)
		ffErr := ffCmd.Run()
		ffCancel()
		converted := false
		if ffErr == nil {
			if fi, err := os.Stat(aacTmp); err == nil && fi.Size() > 5000 {
				if hf, hErr := os.Open(aacTmp); hErr == nil {
					h := make([]byte, 16)
					hn, _ := hf.Read(h)
					_ = hf.Close()
					converted = hn > 0 && isMP4OrMP3Header(h[:hn])
				}
			}
		}
		if !converted {
			_ = os.Remove(aacTmp)
			removeTempArtifacts(tmpPath)
			return "", fmt.Errorf("скачанный файл не распознан как аудио")
		}
		_ = os.Remove(tmpPath)
		finalTmp = aacTmp
	}

	_ = os.Remove(localPath)
	if err := os.Rename(finalTmp, localPath); err != nil {
		removeTempArtifacts(finalTmp)
		if finalTmp != tmpPath {
			removeTempArtifacts(tmpPath)
		}
		return "", fmt.Errorf("не удалось сохранить аудиофайл: %w", err)
	}

	resURL := "local:" + localPath
	exp := time.Now().Add(336 * time.Hour)
	streamCacheMu.Lock()
	streamCache[cacheID] = streamCacheItem{url: resURL, expiresAt: exp}
	streamCacheMu.Unlock()
	db.SetCachedStreamURL(cacheID, resURL, exp.Unix())
	db.MarkTrackLocalCached(cacheID, true)
	if !strings.HasPrefix(cacheID, "scfb_") { uploadAudioToS3Async(cacheID, localPath) }
	go cleanupOldAudioCache()
	return resURL, nil
}

// downloadYouTubeAudioViaMirrors скачивает точное аудио YouTube-ролика ytVideoID через пул зеркал
// Invidious/Piped и сохраняет его в локальный кэш под ключом cacheID.
func downloadYouTubeAudioViaMirrors(ytVideoID, cacheID string) (string, error) {
	ytVideoID = strings.TrimSpace(ytVideoID)
	cacheID = strings.TrimSpace(cacheID)
	if ytVideoID == "" || cacheID == "" {
		return "", fmt.Errorf("пустой идентификатор видео")
	}

	cacheDir := getAudioCacheDir()
	if err := os.MkdirAll(cacheDir, 0755); err != nil {
		return "", err
	}

	probeCtx, probeCancel := context.WithTimeout(context.Background(), 12*time.Second)
	defer probeCancel()
	probe, err := probeMirrorsFn(probeCtx, ytVideoID)
	if err != nil {
		return "", fmt.Errorf("mirror probe %s: %w", ytVideoID, err)
	}
	if probe == nil {
		return "", fmt.Errorf("зеркала не вернули ответ для %s", ytVideoID)
	}
	var candidateURLs []string
	if u := strings.TrimSpace(probe.AudioURL); u != "" {
		candidateURLs = append(candidateURLs, u)
	}
	for _, u := range probe.AltAudioURLs {
		u = strings.TrimSpace(u)
		if u != "" && u != probe.AudioURL {
			candidateURLs = append(candidateURLs, u)
		}
	}
	if len(candidateURLs) == 0 {
		return "", fmt.Errorf("зеркала не вернули аудиопоток для %s", ytVideoID)
	}

	var lastErr error
	for idx, candURL := range candidateURLs {
		if idx >= 6 {
			break
		}
		tmpPath := filepath.Join(cacheDir, fmt.Sprintf("tmp_mirror_%s_%d_%d.raw", cacheID, idx, time.Now().UnixNano()))
		dlCtx, dlCancel := context.WithTimeout(context.Background(), 15*time.Second)
		_, dlErr := downloadStreamFn(dlCtx, candURL, probe.AudioUserAgent, tmpPath, maxSingleAudioBytes)
		dlCancel()
		if dlErr != nil {
			removeTempArtifacts(tmpPath)
			lastErr = fmt.Errorf("mirror[%d] %s (%s): %w", idx, ytVideoID, probe.Source, dlErr)
			log.Printf("[Stream] Попытка %d/%d mirror download для %s не удалась: %v", idx+1, len(candidateURLs), ytVideoID, dlErr)
			continue
		}

		resURL, finErr := finalizeCachedAudioFile(cacheID, tmpPath)
		if finErr != nil {
			removeTempArtifacts(tmpPath)
			lastErr = finErr
			continue
		}
		log.Printf("[Stream] YouTube mirror audio загружено для %s (yt=%s, source=%s, attempt=%d)", cacheID, ytVideoID, probe.Source, idx+1)
		return resURL, nil
	}
	return "", lastErr
}

// fetchSoundCloudTrackMeta извлекает title и artist трека SoundCloud даже при наличии DRM-защиты (Go+),
// чтобы можно было подобрать полную не-DRM версию на YouTube или альтернативную загрузку.
func fetchSoundCloudTrackMeta(rawID string) (string, string) {
	rawID = strings.TrimSpace(rawID)
	if rawID == "" {
		return "", ""
	}
	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
	defer cancel()
	target := fmt.Sprintf("https://api.soundcloud.com/tracks/%s", rawID)
	cmd := exec.CommandContext(ctx, ytdlpPath,
		"--dump-single-json",
		"--no-download",
		"--ignore-no-formats-error",
		"--no-warnings",
		target,
	)
	var out bytes.Buffer
	cmd.Stdout = &out
	_ = cmd.Run()
	raw := bytes.TrimSpace(out.Bytes())
	if len(raw) == 0 {
		return "", ""
	}
	var meta struct {
		Title    string `json:"title"`
		Artist   string `json:"artist"`
		Uploader string `json:"uploader"`
	}
	if err := json.Unmarshal(raw, &meta); err != nil {
		return "", ""
	}
	artist := strings.TrimSpace(meta.Artist)
	if artist == "" {
		artist = strings.TrimSpace(meta.Uploader)
	}
	return strings.TrimSpace(meta.Title), artist
}

// fallbackSoundCloudTrack подбирает полную воспроизводимую версию трека SoundCloud (например, при Go+ DRM):
// 1. Ищет оригинальный трек в YouTube Music / YouTube и скачивает аудио через зеркала Invidious/Piped.
// 2. Если YouTube не сработал — ищет альтернативные не-DRM загрузки на SoundCloud (пропуская failed rawID и 30с превью).
func fallbackSoundCloudTrack(videoID, failedRawID, titleHint, artistHint string) (string, error) {
	if titleHint == "" || artistHint == "" {
		scTitle, scArtist := fetchSCMetaFn(failedRawID)
		if titleHint == "" {
			titleHint = scTitle
		}
		if artistHint == "" {
			artistHint = scArtist
		}
	}

	queries := buildSoundCloudFallbackQueries(titleHint, artistHint, "", "")
	if len(queries) == 0 {
		return "", fmt.Errorf("не удалось определить название SoundCloud трека %s для fallback", videoID)
	}

	var lastErr error

	// Шаг 1: YouTube Music / YouTube -> зеркала Invidious/Piped (для официальных Go+ DRM треков почти всегда есть оригинал на YouTube)
	for i, q := range queries {
		if i >= 2 {
			break
		}
		ytTracks, err := searchYTMusicFn(q, 5)
		if err != nil || len(ytTracks) == 0 {
			ytTracks, _ = searchYTFallFn(q, 5)
		}
		tried := 0
		for _, cand := range ytTracks {
			candID := strings.TrimSpace(cand.VideoID)
			if candID == "" {
				candID = strings.TrimSpace(cand.ID)
			}
			if candID == "" || strings.HasPrefix(candID, "sc_") || strings.HasPrefix(candID, "vk_") {
				continue
			}
			if cand.DurationSeconds > 0 && (cand.DurationSeconds < 35 || cand.DurationSeconds > 660) {
				continue
			}
			tried++
			if tried > 3 {
				break
			}
			if !isStrictSoundCloudMatch(cand.Title, cand.Artist, titleHint, artistHint) {
				continue
			}
			if resURL, mErr := downloadYouTubeAudioViaMirrors(candID, candID); mErr == nil {
				log.Printf("[Stream] SoundCloud->YouTube fallback успешен для %s (yt=%s, q=%q)", videoID, candID, q)
				return resURL, nil
			} else {
				lastErr = mErr
			}
		}
	}

	// Шаг 2: Альтернативные не-DRM загрузки в SoundCloud (пропуская упавший failedRawID и превью)
	for i, q := range queries {
		if i >= 2 {
			break
		}
		candidates, sErr := searchSCFn(q, 6)
		if sErr != nil {
			lastErr = sErr
			continue
		}
		tried := 0
		for _, cand := range candidates {
			if cand.IsPreview {
				continue
			}
			if cand.DurationSeconds > 0 && (cand.DurationSeconds < 35 || cand.DurationSeconds > 600) {
				continue
			}
			candRawID := strings.TrimPrefix(strings.TrimSpace(cand.ID), "sc_")
			if candRawID == "" || candRawID == failedRawID {
				continue
			}
			tried++
			if tried > 4 {
				break
			}
			target := fmt.Sprintf("https://api.soundcloud.com/tracks/%s", candRawID)
			if !isStrictSoundCloudMatch(cand.Title, cand.Artist, titleHint, artistHint) {
				continue
			}
			if scRes, dErr := downloadAudioFn("sc_" + candRawID, target); dErr == nil {
				log.Printf("[Stream] SoundCloud alt-upload fallback успешен для %s (alt=sc_%s, q=%q)", videoID, candRawID, q)
				return scRes, nil
			} else {
				lastErr = dErr
			}
		}
	}

	if lastErr == nil {
		lastErr = fmt.Errorf("альтернативный источник для %s не найден", videoID)
	}
	return "", lastErr
}

func downloadAndCacheAudio(videoID, ytdlpTarget string) (string, error) {
	return downloadAndCacheAudioWithOptions(videoID, ytdlpTarget, "", true)
}

func downloadAndCacheAudioWithOptions(videoID, ytdlpTarget, forcedProxy string, allowCookies bool) (string, error) {
	cacheDir := getAudioCacheDir()
	if err := os.MkdirAll(cacheDir, 0755); err != nil {
		return "", err
	}
	localPath := filepath.Join(cacheDir, videoID+".m4a")
	if fi, err := os.Stat(localPath); err == nil && fi.Size() > 10000 && fi.Size() <= maxSingleAudioBytes {
		resURL := "local:" + localPath
		exp := time.Now().Add(336 * time.Hour)
		streamCacheMu.Lock()
		streamCache[videoID] = streamCacheItem{url: resURL, expiresAt: exp}
		streamCacheMu.Unlock()
		db.SetCachedStreamURL(videoID, resURL, exp.Unix())
		db.MarkTrackLocalCached(videoID, true)
		return resURL, nil
	}

	// Список прокси-кандидатов: при явно заданном прокси (forcedProxy) — только он.
	// Для SoundCloud не используем бесплатные публичные прокси из ProxyHarvester — они
	// ломают SSL/таймауты, тогда как api.soundcloud.com доступен с сервера напрямую.
	isSoundCloudTarget := strings.Contains(strings.ToLower(ytdlpTarget), "soundcloud.com") ||
		strings.HasPrefix(strings.ToLower(ytdlpTarget), "scsearch")
	var candidates []string
	if forcedProxy != "" {
		candidates = []string{forcedProxy}
	} else if isSoundCloudTarget || allowCookies {
		// При cookies+bgutil-pot качаем сначала напрямую с IP сервера (без мёртвых публичных прокси!)
		candidates = []string{""}
	} else {
		candidates = rotateProxies(getStreamProxyList())
		if len(candidates) > proxyRaceMax {
			candidates = candidates[:proxyRaceMax]
		}
	}
	if len(candidates) == 0 {
		candidates = []string{""} // прямой путь без прокси
	}

	// runOne выполняет одну попытку скачивания через указанный прокси в отдельный tmp-файл.
	// Возвращает результат, stderr и ошибку.
	runOne := func(parent context.Context, proxyURL string) (string, string, error) {
		ctx, cancel := context.WithTimeout(parent, 28*time.Second)
		defer cancel()
		tmpPath := filepath.Join(cacheDir, fmt.Sprintf("tmp_%s_%d.raw", videoID, time.Now().UnixNano()))
		defer removeTempArtifacts(tmpPath)
		args := []string{
			"--no-playlist",
			"--no-warnings",
			"--no-part",
			"--max-filesize", "18M",
			"-f", "140/bestaudio[ext=m4a]/bestaudio[ext=mp3]/bestaudio/best",
			"-o", tmpPath,
		}
		if strings.Contains(strings.ToLower(ytdlpTarget), "youtube.com") {
			args = appendYTDLPPluginAndRuntimeArgs(args)
			args = append(args, "--extractor-args", "youtube:fetch_pot=always")
		}
		if proxyURL != "" {
			args = append(args, "--proxy", proxyURL)
		}
		if allowCookies && strings.HasPrefix(ytdlpTarget, "http") && !isHarvestedProxy(proxyURL) {
			if cookiesFile := getYouTubeCookiesFile(); cookiesFile != "" {
				args = append(args, "--cookies", cookiesFile)
			}
		}
		if strings.HasPrefix(ytdlpTarget, "scsearch") {
			args = append(args, "--match-filter", "duration > 35 & duration < 600")
		}
		args = append(args, ytdlpTarget)
		cmd := exec.CommandContext(ctx, ytdlpPath, args...)
		var errBuf bytes.Buffer
		cmd.Stderr = &errBuf
		if err := cmd.Run(); err != nil {
			stderrStr := strings.TrimSpace(errBuf.String())
			return "", stderrStr, fmt.Errorf("ошибка загрузки аудио (%s): %w (%s)", ytdlpTarget, err, stderrStr)
		}
		res, ferr := finalizeCachedAudioFile(videoID, tmpPath)
		return res, "", ferr
	}

	// Один кандидат — прежний последовательный путь с обработкой нехватки диска.
	if len(candidates) == 1 {
		res, stderrStr, err := runOne(context.Background(), candidates[0])
		if err != nil && (strings.Contains(stderrStr, "No space left on device") || strings.Contains(stderrStr, "Errno 28")) {
			log.Printf("[Music Cache] Диск заполнен (Errno 28), экстренно освобождаем 70 MB и повторяем для %s", videoID)
			purgeAllTempAudioFiles()
			forceEvictAudioCache(70 * 1024 * 1024)
			res, stderrStr, err = runOne(context.Background(), candidates[0])
		}
		if err != nil {
			reportProxyFailureFromErr(candidates[0], stderrStr, err)
			return "", err
		}
		return res, nil
	}

	// Несколько кандидатов — hedged-гонка скачивания: побеждает первый, кто скачал файл целиком.
	raceAttempt := func(actx context.Context, proxy string) (string, bool, error) {
		res, stderrStr, err := runOne(actx, proxy)
		if err == nil && res != "" {
			reportProxySuccess(proxy)
			return res, true, nil
		}
		reportProxyFailureFromErr(proxy, stderrStr, err)
		return "", false, err
	}

	raceCtx, raceCancel := context.WithCancel(context.Background())
	defer raceCancel()
	res, winnerProxy, rerr := raceProxies(raceCtx, candidates, proxyHedgeDelay, proxyRaceMax, raceAttempt)
	if rerr != nil {
		return "", rerr
	}
	log.Printf("[Music Cache] скачивание %s выиграно прокси %s", videoID, maskProxyHost(winnerProxy))
	return res, nil
}

// GET /music/stream-url?video_id=...
func MusicStreamURLHandler(w http.ResponseWriter, r *http.Request) {
	atomic.AddInt32(&activeUserStreams, 1)
	defer atomic.AddInt32(&activeUserStreams, -1)

	videoID := r.URL.Query().Get("video_id")
	if videoID == "" {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusBadRequest)
		json.NewEncoder(w).Encode(map[string]string{"detail": "video_id обязателен"})
		return
	}

	titleHint := strings.TrimSpace(r.URL.Query().Get("title"))
	artistHint := strings.TrimSpace(r.URL.Query().Get("artist"))
	exactParam := r.URL.Query().Get("exact")
	exact := exactParam != "0" && !strings.EqualFold(exactParam, "false")
	audioURL, err := extractAudioURLWithOptions(videoID, titleHint, artistHint, !exact)
	if err != nil {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusInternalServerError)
		json.NewEncoder(w).Encode(map[string]string{"detail": err.Error()})
		return
	}

	if strings.HasPrefix(audioURL, "local:") {
		audioURL = fmt.Sprintf("/music/stream/%s", videoID)
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]string{
		"url": audioURL,
	})
}

// prewarmDownloadTarget возвращает цель для downloadAndCacheAudio по videoID трека.
func prewarmDownloadTarget(videoID string) string {
	if strings.HasPrefix(videoID, "sc_") {
		return "https://api.soundcloud.com/tracks/" + strings.TrimPrefix(videoID, "sc_")
	}
	return fmt.Sprintf("https://www.youtube.com/watch?v=%s", videoID)
}

// isTrackLocalCached проверяет, что трек уже лежит на диске (или в RAM как local:) и готов к старту за 0 мс.
func isTrackLocalCached(videoID string) bool {
	diskPath := filepath.Join(getAudioCacheDir(), videoID+".m4a")
	if fi, err := os.Stat(diskPath); err == nil && fi.Size() > 10000 {
		return true
	}
	streamCacheMu.RLock()
	item, ok := streamCache[videoID]
	streamCacheMu.RUnlock()
	return ok && time.Now().Before(item.expiresAt) && strings.HasPrefix(item.url, "local:")
}

// queueTrackPrewarm ставит трек в фоновый низкоприоритетный прогрев:
// не блокирует обработчик, оставляет 3 слота ytdlpSem свободными под живые клики
// и после извлечения ссылки сохраняет трек на диск как local: для мгновенного старта.
func queueTrackPrewarm(videoID, titleHint, artistHint string) bool {
	videoID = strings.TrimSpace(videoID)
	if videoID == "" || !validVideoIDRegex.MatchString(videoID) {
		return false
	}
	if isTrackLocalCached(videoID) {
		return false
	}
	// Под нагрузкой (100+ онлайн) не забиваем слоты yt-dlp фоновым прогревом —
	// оставляем минимум 3 слота свободными для живых кликов пользователей.
	if len(ytdlpSem) >= cap(ytdlpSem)-3 {
		return false
	}
	go func(id, title, artist string) {
		if len(ytdlpSem) >= cap(ytdlpSem)-3 {
			return
		}
		// Строгий exact-режим при предзагрузке, чтобы никогда не закэшировать подменённый трек под чужим ID
		audioURL, err := extractAudioURLWithOptions(id, title, artist, false)
		if err != nil || audioURL == "" {
			return
		}
		if strings.HasPrefix(audioURL, "local:") || isTrackLocalCached(id) {
			return
		}
		if strings.HasPrefix(id, "sc_") {
			// Для SoundCloud extractAudioURLWithOptions уже запустил фоновое сохранение файла
			return
		}
		if _, dlErr := downloadAndCacheAudio(id, prewarmDownloadTarget(id)); dlErr != nil {
			log.Printf("[Prewarm] Не удалось сохранить %s на диск: %v", id, dlErr)
		}
	}(videoID, titleHint, artistHint)
	return true
}

// GET /music/prewarm?video_id=...&title=...&artist=...
func MusicPrewarmHandler(w http.ResponseWriter, r *http.Request) {
	videoID := strings.TrimSpace(r.URL.Query().Get("video_id"))
	titleHint := strings.TrimSpace(r.URL.Query().Get("title"))
	artistHint := strings.TrimSpace(r.URL.Query().Get("artist"))
	queued := queueTrackPrewarm(videoID, titleHint, artistHint)
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusOK)
	json.NewEncoder(w).Encode(map[string]bool{"queued": queued})
}

const maxPrewarmBatchSize = 6

type prewarmBatchTrack struct {
	VideoID string `json:"video_id"`
	ID      string `json:"id"`
	Title   string `json:"title"`
	Artist  string `json:"artist"`
}

type prewarmBatchRequest struct {
	VideoIDs []string            `json:"video_ids"`
	IDs      []string            `json:"ids"`
	Tracks   []prewarmBatchTrack `json:"tracks"`
}

type prewarmBatchEntry struct {
	videoID string
	title   string
	artist  string
}

// POST /music/prewarm-batch — принимает до 6 треков за раз (video_ids и/или tracks).
func MusicPrewarmBatchHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusMethodNotAllowed)
		json.NewEncoder(w).Encode(map[string]string{"detail": "используйте POST"})
		return
	}

	var req prewarmBatchRequest
	body, err := io.ReadAll(io.LimitReader(r.Body, 64*1024))
	if err != nil {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusBadRequest)
		json.NewEncoder(w).Encode(map[string]string{"detail": "не удалось прочитать тело запроса"})
		return
	}
	if len(bytes.TrimSpace(body)) > 0 {
		if err := json.Unmarshal(body, &req); err != nil {
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusBadRequest)
			json.NewEncoder(w).Encode(map[string]string{"detail": "некорректный JSON"})
			return
		}
	}

	var entries []prewarmBatchEntry
	seen := make(map[string]struct{})
	addEntry := func(id, title, artist string) {
		id = strings.TrimSpace(id)
		if id == "" || !validVideoIDRegex.MatchString(id) {
			return
		}
		if _, dup := seen[id]; dup {
			return
		}
		seen[id] = struct{}{}
		entries = append(entries, prewarmBatchEntry{videoID: id, title: strings.TrimSpace(title), artist: strings.TrimSpace(artist)})
	}
	for _, t := range req.Tracks {
		id := t.VideoID
		if strings.TrimSpace(id) == "" {
			id = t.ID
		}
		addEntry(id, t.Title, t.Artist)
	}
	for _, id := range req.VideoIDs {
		addEntry(id, "", "")
	}
	for _, id := range req.IDs {
		addEntry(id, "", "")
	}
	if len(entries) > maxPrewarmBatchSize {
		entries = entries[:maxPrewarmBatchSize]
	}

	queuedIDs := make([]string, 0, len(entries))
	for _, e := range entries {
		if queueTrackPrewarm(e.videoID, e.title, e.artist) {
			queuedIDs = append(queuedIDs, e.videoID)
		}
	}

	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusOK)
	json.NewEncoder(w).Encode(map[string]interface{}{
		"queued": len(queuedIDs),
		"ids":    queuedIDs,
	})
}

// GET /music/cache-status?ids=a,b,c — map[videoID]bool: трек уже есть на диске или в S3.
func MusicCacheStatusHandler(w http.ResponseWriter, r *http.Request) {
	var ids []string
	for _, raw := range r.URL.Query()["ids"] {
		for _, part := range strings.Split(raw, ",") {
			id := strings.TrimSpace(part)
			if id != "" {
				ids = append(ids, id)
			}
		}
	}
	if len(ids) > 50 {
		ids = ids[:50]
	}

	status := make(map[string]bool, len(ids))
	s3Enabled := isS3CacheEnabled()
	for _, id := range ids {
		if _, done := status[id]; done {
			continue
		}
		if !validVideoIDRegex.MatchString(id) {
			status[id] = false
			continue
		}
		if isTrackLocalCached(id) {
			status[id] = true
			continue
		}
		if s3Enabled {
			if _, ok := lookupS3AudioURL(id); ok {
				status[id] = true
				continue
			}
		}
		status[id] = false
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(status)
}

// GET /music/stream/{video_id}
func serveLocalAudioFile(w http.ResponseWriter, r *http.Request, videoID, localPath string) {
	if w.Header().Get("Access-Control-Allow-Origin") == "" {
		w.Header().Set("Access-Control-Allow-Origin", "*")
	}
	w.Header().Set("Cross-Origin-Resource-Policy", "cross-origin")
	w.Header().Set("Access-Control-Allow-Methods", "GET, HEAD, OPTIONS")
	w.Header().Set("Access-Control-Allow-Headers", "Range, Origin, Accept")
	w.Header().Set("Access-Control-Expose-Headers", "Content-Length, Content-Range, Accept-Ranges, Content-Disposition")
	w.Header().Set("Accept-Ranges", "bytes")
	w.Header().Set("Cache-Control", "public, max-age=3600")
	w.Header().Set("Content-Type", "audio/mp4")
	if r.URL.Query().Get("download") == "1" || strings.HasPrefix(r.URL.Path, "/music/download/") {
		fname := sanitizeDownloadFilename(r.URL.Query().Get("title"))
		if fname == "file" {
			fname = videoID
		}
		if !strings.HasSuffix(strings.ToLower(fname), ".m4a") {
			fname += ".m4a"
		}
		w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, fname))
	}
	http.ServeFile(w, r, localPath)
}

func MusicStreamProxyHandler(w http.ResponseWriter, r *http.Request) {
	atomic.AddInt32(&activeUserStreams, 1)
	defer atomic.AddInt32(&activeUserStreams, -1)

	parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
	if len(parts) < 3 || parts[2] == "" {
		http.Error(w, "video_id не указан", http.StatusBadRequest)
		return
	}
	videoID := parts[2]
	if !validVideoIDRegex.MatchString(videoID) {
		http.Error(w, "Некорректный ID трека", http.StatusBadRequest)
		return
	}
	titleHint := strings.TrimSpace(r.URL.Query().Get("title"))
	artistHint := strings.TrimSpace(r.URL.Query().Get("artist"))
	exactParam := r.URL.Query().Get("exact")
	exact := exactParam != "0" && !strings.EqualFold(exactParam, "false")
	if r.URL.Query().Get("refresh") == "1" {
		isAdmin := isValidAdminAccessKey(strings.TrimSpace(r.Header.Get("X-Admin-Key")))
		if !isAdmin {
			if ok, _ := isCallerAdminByIdentity(extractBearerUserID(r)); ok {
				isAdmin = true
			}
		}
		if isAdmin {
			_ = os.Remove(filepath.Join(getAudioCacheDir(), videoID+".m4a"))
			deleteAudioFromS3(videoID)
			streamCacheMu.Lock()
			delete(streamCache, videoID)
			streamCacheMu.Unlock()
			db.DeleteCachedStreamURL(videoID)
			db.MarkTrackLocalCached(videoID, false)
		}
	}

	isDownload := r.URL.Query().Get("download") == "1" || strings.HasPrefix(r.URL.Path, "/music/download/")
if isS3CacheEnabled() {
if pubURL, ok := lookupS3AudioURL(videoID); ok {
s3Req, s3Err := http.NewRequestWithContext(r.Context(), r.Method, pubURL, nil)
if s3Err == nil {
if rangeHeader := r.Header.Get("Range"); rangeHeader != "" {
s3Req.Header.Set("Range", rangeHeader)
}
s3Resp, doErr := s3HTTPClient.Do(s3Req); if doErr != nil { log.Printf("[S3 Cache] ERROR GET %s: %v", videoID, doErr) } else if s3Resp.StatusCode != http.StatusOK && s3Resp.StatusCode != http.StatusPartialContent { log.Printf("[S3 Cache] WARN GET %s status=%d", videoID, s3Resp.StatusCode) }; if doErr == nil {
defer s3Resp.Body.Close()
if s3Resp.StatusCode == http.StatusOK || s3Resp.StatusCode == http.StatusPartialContent {
if w.Header().Get("Access-Control-Allow-Origin") == "" {
w.Header().Set("Access-Control-Allow-Origin", "*")
}
w.Header().Set("Cross-Origin-Resource-Policy", "cross-origin")
w.Header().Set("Access-Control-Allow-Methods", "GET, HEAD, OPTIONS")
w.Header().Set("Access-Control-Allow-Headers", "Range, Origin, Accept")
w.Header().Set("Access-Control-Expose-Headers", "Content-Length, Content-Range, Accept-Ranges, Content-Disposition")
w.Header().Set("Accept-Ranges", "bytes")
w.Header().Set("Cache-Control", "public, max-age=3600")
if ct := s3Resp.Header.Get("Content-Type"); ct != "" {
w.Header().Set("Content-Type", ct)
} else {
w.Header().Set("Content-Type", "audio/mp4")
}
if cr := s3Resp.Header.Get("Content-Range"); cr != "" {
w.Header().Set("Content-Range", cr)
}
if cl := s3Resp.Header.Get("Content-Length"); cl != "" {
w.Header().Set("Content-Length", cl)
}
if isDownload {
fname := sanitizeDownloadFilename(r.URL.Query().Get("title"))
if fname == "file" {
fname = videoID
}
if !strings.HasSuffix(strings.ToLower(fname), ".m4a") {
fname += ".m4a"
}
w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, fname))
}
w.WriteHeader(s3Resp.StatusCode)
if flusher, ok := w.(http.Flusher); ok {
flusher.Flush()
}
if r.Method != http.MethodHead {
buf := make([]byte, 64*1024)
_, _ = io.CopyBuffer(w, s3Resp.Body, buf)
}
return
}
}
}
}
}

	audioURL, err := extractAudioURLWithOptions(videoID, titleHint, artistHint, !exact)
	if err != nil {
		http.Error(w, fmt.Sprintf("Ошибка получения аудио: %v", err), http.StatusInternalServerError)
		return
	}

	if strings.HasPrefix(audioURL, "local:") {
		localName := filepath.Base(strings.TrimPrefix(audioURL, "local:"))
		localPath := filepath.Join(getAudioCacheDir(), localName)
		now := time.Now()
		_ = os.Chtimes(localPath, now, now)
		// Загружаем в B2 только точный файл оригинала (<videoID>.m4a), чтобы fallback scfb_*
		// никогда не перезаписал оригинальный трек в облачном кэше.
		if isS3CacheEnabled() && localName == videoID+".m4a" {
			uploadAudioToS3Async(videoID, localPath)
		}
		serveLocalAudioFile(w, r, videoID, localPath)
		return
	}

	req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, audioURL, nil)
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}

	if rangeHeader := r.Header.Get("Range"); rangeHeader != "" {
		req.Header.Set("Range", rangeHeader)
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36")

	resp, err := audioProxyClient.Do(req)
	if err != nil {
		log.Printf("[Stream] ERROR proxy %s: %v", videoID, err); http.Error(w, fmt.Sprintf("Ошибка прокси: %v", err), http.StatusBadGateway)
		return
	}

	// Если прямая ссылка googlevideo протухла (403/410), сбрасываем кэш и переизвлекаем (включая SoundCloud fallback)
	if resp.StatusCode == http.StatusForbidden || resp.StatusCode == http.StatusGone { log.Printf("[Stream] WARN googlevideo %d for %s — refreshing stream URL", resp.StatusCode, videoID)
		resp.Body.Close()
		streamCacheMu.Lock()
		delete(streamCache, videoID)
		streamCacheMu.Unlock()
		db.DeleteCachedStreamURL(videoID)

		if refreshedURL, refreshErr := extractAudioURLWithOptions(videoID, titleHint, artistHint, !exact); refreshErr == nil && refreshedURL != "" {
			if strings.HasPrefix(refreshedURL, "local:") {
				localPath := filepath.Join(getAudioCacheDir(), filepath.Base(strings.TrimPrefix(refreshedURL, "local:")))
				serveLocalAudioFile(w, r, videoID, localPath)
				return
			}
			if retryReq, reqErr := http.NewRequestWithContext(r.Context(), http.MethodGet, refreshedURL, nil); reqErr == nil {
				if rangeHeader := r.Header.Get("Range"); rangeHeader != "" {
					retryReq.Header.Set("Range", rangeHeader)
				}
				retryReq.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36")
				if retryResp, retryErr := audioProxyClient.Do(retryReq); retryErr == nil {
					resp = retryResp
				}
			}
		}

		if resp.StatusCode == http.StatusForbidden || resp.StatusCode == http.StatusGone { log.Printf("[Stream] WARN googlevideo %d for %s — refreshing stream URL", resp.StatusCode, videoID)
			resp.Body.Close()
			if !exact {
				if scRes, scErr := fallbackYouTubeToSoundCloud(videoID, titleHint, artistHint); scErr == nil && strings.HasPrefix(scRes, "local:") {
					localPath := filepath.Join(getAudioCacheDir(), filepath.Base(strings.TrimPrefix(scRes, "local:")))
					serveLocalAudioFile(w, r, videoID, localPath)
					return
				}
			}
			http.Error(w, "Аудиопоток временно недоступен от источника", http.StatusBadGateway)
			return
		}
	}
	defer resp.Body.Close()

	if w.Header().Get("Access-Control-Allow-Origin") == "" {
		w.Header().Set("Access-Control-Allow-Origin", "*")
	}
	w.Header().Set("Cross-Origin-Resource-Policy", "cross-origin")
	w.Header().Set("Access-Control-Allow-Methods", "GET, OPTIONS")
	w.Header().Set("Access-Control-Allow-Headers", "Range, Origin, Accept")
	w.Header().Set("Access-Control-Expose-Headers", "Content-Length, Content-Range, Accept-Ranges, Content-Disposition")
	w.Header().Set("Accept-Ranges", "bytes")
	w.Header().Set("Cache-Control", "public, max-age=3600")

	if r.URL.Query().Get("download") == "1" || strings.HasPrefix(r.URL.Path, "/music/download/") {
		fname := sanitizeDownloadFilename(r.URL.Query().Get("title"))
		if fname == "file" {
			fname = videoID
		}
		if !strings.HasSuffix(strings.ToLower(fname), ".m4a") {
			fname += ".m4a"
		}
		w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, fname))
	}

	if ct := resp.Header.Get("Content-Type"); ct != "" {
		w.Header().Set("Content-Type", ct)
	} else {
		w.Header().Set("Content-Type", "audio/mp4")
	}

	if cr := resp.Header.Get("Content-Range"); cr != "" {
		w.Header().Set("Content-Range", cr)
	}
	if cl := resp.Header.Get("Content-Length"); cl != "" {
		w.Header().Set("Content-Length", cl)
	}

	w.WriteHeader(resp.StatusCode)

	// Немедленный сброс заголовков в сокет, чтобы плеер мгновенно начал декодирование
	if flusher, ok := w.(http.Flusher); ok {
		flusher.Flush()
	}

	// Потоковая передача данных с эффективным буфером 64 КБ
	buf := make([]byte, 64*1024)
	io.CopyBuffer(w, resp.Body, buf)
}
