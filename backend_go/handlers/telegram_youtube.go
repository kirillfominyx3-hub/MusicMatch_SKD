package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"html"
	"io"
	"log"
	"mime/multipart"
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
	"time"
)

const (
	tgDefaultUploadLimitBytes int64 = 49 << 20   // 49 МБ (лимит api.telegram.org — 50 МБ)
	tgLocalAPIUploadLimit     int64 = 1950 << 20 // ~1.95 ГБ для Local Telegram Bot API
	tgYTSessionTTL                  = 30 * time.Minute
)

var (
	tgYTSessionsMu sync.Mutex
	tgYTSessions   = make(map[string]*tgYouTubeSession)
	tgYTDlSem      = make(chan struct{}, 2)

	ytURLRegex = regexp.MustCompile(`(?i)https?://(?:www\.|m\.|music\.)?(?:youtube\.com/(?:watch\?[^\s]+|shorts/[A-Za-z0-9_-]{11}[^\s]*|embed/[A-Za-z0-9_-]{11}[^\s]*)|youtu\.be/[A-Za-z0-9_-]{11}[^\s]*)`)
	ytIDRegex  = regexp.MustCompile(`^[A-Za-z0-9_-]{11}$`)
)

type tgYTQualityOption struct {
	Height         int    // отображаемое качество (360/480/720/1080 — по короткой стороне для Shorts)
	MaxHeight      int    // реальная высота потока для фильтра yt-dlp
	EstBytes       int64
	DirectVideoURL string // прямой/подписанный URL видео (из yt-dlp+POT или зеркала Piped/Invidious)
	DirectAudioURL string // прямой/подписанный URL аудио (если видео без звука)
	UserAgent      string // точный User-Agent, которым подписан DirectVideoURL
	AudioUserAgent string // точный User-Agent для DirectAudioURL
	CombinedStream bool   // true, если видео уже содержит аудиодорожку
}

type tgYouTubeSession struct {
	ID             string
	ChatID         int64
	MessageID      int64
	VideoID        string
	URL            string
	Title          string
	Uploader       string
	Duration       int
	ThumbnailURL   string
	DirectAudioURL string
	AudioUserAgent string
	AudioEstBytes  int64
	Qualities      []tgYTQualityOption
	AsDocument     bool
	Busy           bool
	CreatedAt      time.Time
}

type ytCachedProbeEntry struct {
	res       *ytMirrorProbeResult
	expiresAt time.Time
}

var (
	ytProbeCacheMu sync.RWMutex
	ytProbeCache   = make(map[string]ytCachedProbeEntry)
)

func maxTelegramUploadBytes() int64 {
	tgMu.RLock()
	base := strings.ToLower(strings.TrimSpace(tgAPIBaseURL))
	tgMu.RUnlock()
	if base != "" && !strings.Contains(base, "api.telegram.org") {
		return tgLocalAPIUploadLimit
	}
	return tgDefaultUploadLimitBytes
}

// extractYouTubeURLFromText находит ссылку на YouTube/Shorts/youtu.be в сообщении пользователя
// и возвращает (videoID, canonicalURL, true).
func extractYouTubeURLFromText(text string) (string, string, bool) {
	raw := strings.TrimSpace(ytURLRegex.FindString(text))
	if raw == "" {
		return "", "", false
	}
	// Срезаем случайную пунктуацию в конце ссылки
	raw = strings.TrimRight(raw, ".,!?;:)>]\"'")

	u, err := url.Parse(raw)
	if err != nil {
		return "", "", false
	}
	host := strings.ToLower(strings.TrimPrefix(u.Hostname(), "www."))
	var videoID string
	switch host {
	case "youtu.be":
		videoID = strings.Trim(strings.Split(strings.TrimPrefix(u.Path, "/"), "/")[0], "/")
	case "youtube.com", "m.youtube.com", "music.youtube.com":
		p := strings.TrimPrefix(u.Path, "/")
		switch {
		case p == "watch" || strings.HasPrefix(p, "watch/"):
			videoID = strings.TrimSpace(u.Query().Get("v"))
		case strings.HasPrefix(p, "shorts/"):
			rest := strings.TrimPrefix(p, "shorts/")
			videoID = strings.Split(rest, "/")[0]
		case strings.HasPrefix(p, "embed/"):
			rest := strings.TrimPrefix(p, "embed/")
			videoID = strings.Split(rest, "/")[0]
		}
	}
	if !ytIDRegex.MatchString(videoID) {
		return "", "", false
	}
	return videoID, "https://www.youtube.com/watch?v=" + videoID, true
}

func formatBytesHuman(b int64) string {
	if b <= 0 {
		return ""
	}
	const (
		kb = 1024.0
		mb = 1024.0 * 1024.0
		gb = 1024.0 * 1024.0 * 1024.0
	)
	fb := float64(b)
	switch {
	case fb >= gb:
		return fmt.Sprintf("%.1f ГБ", fb/gb)
	case fb >= mb:
		if fb >= 10*mb {
			return fmt.Sprintf("%.0f МБ", fb/mb)
		}
		return fmt.Sprintf("%.1f МБ", fb/mb)
	default:
		return fmt.Sprintf("%.0f КБ", fb/kb)
	}
}

func formatDurationMMSS(sec int) string {
	if sec <= 0 {
		return ""
	}
	h := sec / 3600
	m := (sec % 3600) / 60
	s := sec % 60
	if h > 0 {
		return fmt.Sprintf("%d:%02d:%02d", h, m, s)
	}
	return fmt.Sprintf("%d:%02d", m, s)
}

func getYouTubeDownloadProxy() string {
	if p := strings.TrimSpace(os.Getenv("YT_DLP_PROXY")); p != "" {
		return p
	}
	if p := pickYouTubeProxy(nil); p != "" {
		return p
	}
	return getStreamProxyURL()
}

type ytDLPFormatInfo struct {
	FormatID       string            `json:"format_id"`
	URL            string            `json:"url"`
	Protocol       string            `json:"protocol"`
	Ext            string            `json:"ext"`
	VCodec         string            `json:"vcodec"`
	ACodec         string            `json:"acodec"`
	Width          int               `json:"width"`
	Height         int               `json:"height"`
	Filesize       float64           `json:"filesize"`
	FilesizeApprox float64           `json:"filesize_approx"`
	TBR            float64           `json:"tbr"`
	VBR            float64           `json:"vbr"`
	ABR            float64           `json:"abr"`
	HTTPHeaders    map[string]string `json:"http_headers"`
}

type ytDLPProbeJSON struct {
	ID        string            `json:"id"`
	Title     string            `json:"title"`
	Uploader  string            `json:"uploader"`
	Channel   string            `json:"channel"`
	Duration  float64           `json:"duration"`
	Thumbnail string            `json:"thumbnail"`
	Formats   []ytDLPFormatInfo `json:"formats"`
}

func estimateFormatBytes(f ytDLPFormatInfo, durationSec int) int64 {
	if f.Filesize > 0 {
		return int64(f.Filesize)
	}
	if f.FilesizeApprox > 0 {
		return int64(f.FilesizeApprox)
	}
	bitrate := f.TBR
	if bitrate <= 0 {
		bitrate = f.VBR + f.ABR
	}
	if bitrate > 0 && durationSec > 0 {
		return int64(bitrate * 1000 / 8 * float64(durationSec))
	}
	return 0
}

func isDirectDownloadableProtocol(proto, rawURL string) bool {
	if rawURL == "" || !strings.HasPrefix(rawURL, "http") {
		return false
	}
	p := strings.ToLower(strings.TrimSpace(proto))
	if strings.Contains(p, "dash") || strings.Contains(p, "ism") {
		return false
	}
	return p == "" || p == "https" || p == "http" || strings.HasPrefix(p, "m3u8")
}

func formatUserAgent(f ytDLPFormatInfo) string {
	for k, v := range f.HTTPHeaders {
		if strings.EqualFold(k, "User-Agent") && strings.TrimSpace(v) != "" {
			return strings.TrimSpace(v)
		}
	}
	return ""
}

func parseYouTubeQualitiesWithAudio(info *ytDLPProbeJSON) (audioEst int64, audioURL, audioUA string, qualities []tgYTQualityOption) {
	dur := int(info.Duration)
	var bestAudio int64
	var bestAudioScore int
	for _, f := range info.Formats {
		isAudioOnly := (f.VCodec == "" || f.VCodec == "none") && f.ACodec != "" && f.ACodec != "none"
		if !isAudioOnly {
			continue
		}
		sz := estimateFormatBytes(f, dur)
		score := int(f.ABR * 1000)
		if score <= 0 {
			score = int(sz / 1024)
		}
		if strings.EqualFold(f.Ext, "m4a") {
			score += 500000
		}
		if isDirectDownloadableProtocol(f.Protocol, f.URL) {
			score += 100000
		}
		if score > bestAudioScore {
			bestAudioScore = score
			if sz > 0 {
				bestAudio = sz
			}
			if isDirectDownloadableProtocol(f.Protocol, f.URL) {
				audioURL = f.URL
				audioUA = formatUserAgent(f)
			}
		}
	}
	if bestAudio == 0 && dur > 0 {
		bestAudio = int64(dur) * 20 * 1024
	}
	audioEst = bestAudio

	targetHeights := []int{360, 480, 720, 1080}
	type bucketInfo struct {
		maxHeight      int
		estBytes       int64
		prio           int
		directVideoURL string
		directAudioURL string
		videoUA        string
		audioUA        string
		combined       bool
	}
	bestByHeight := make(map[int]bucketInfo)

	for _, f := range info.Formats {
		if f.VCodec == "" || f.VCodec == "none" || f.VCodec == "images" || f.Height <= 0 {
			continue
		}
		// Для вертикальных видео (Shorts, например 720x1280) стандартное качество определяется по короткой стороне
		effectiveRes := f.Height
		if f.Width > 0 && f.Width < f.Height {
			effectiveRes = f.Width
		}
		bucket := 0
		for _, th := range targetHeights {
			if effectiveRes <= th+40 {
				bucket = th
				break
			}
		}
		if bucket == 0 {
			bucket = 1080
		}
		sz := estimateFormatBytes(f, dur)
		hasAudio := f.ACodec != "" && f.ACodec != "none"
		totalEst := sz
		if !hasAudio && sz > 0 {
			totalEst += bestAudio
		}

		prio := 1
		if strings.EqualFold(f.Ext, "mp4") {
			prio += 20
		}
		if strings.HasPrefix(strings.ToLower(f.VCodec), "avc1") || strings.HasPrefix(strings.ToLower(f.VCodec), "h264") {
			prio += 15
		}
		canDirect := isDirectDownloadableProtocol(f.Protocol, f.URL) && (hasAudio || audioURL != "")
		if canDirect {
			prio += 30
		}
		if hasAudio {
			prio += 5
		}

		prev, exists := bestByHeight[bucket]
		if !exists || prio > prev.prio {
			mh := f.Height
			if exists && prev.maxHeight > mh {
				mh = prev.maxHeight
			}
			bi := bucketInfo{
				maxHeight: mh,
				estBytes:  totalEst,
				prio:      prio,
			}
			if canDirect {
				bi.directVideoURL = f.URL
				bi.videoUA = formatUserAgent(f)
				bi.combined = hasAudio
				if !hasAudio {
					bi.directAudioURL = audioURL
					bi.audioUA = audioUA
				}
			}
			bestByHeight[bucket] = bi
		} else if f.Height > prev.maxHeight {
			prev.maxHeight = f.Height
			bestByHeight[bucket] = prev
		}
	}

	if len(bestByHeight) == 0 {
		bestByHeight[360] = bucketInfo{maxHeight: 640}
		bestByHeight[720] = bucketInfo{maxHeight: 1280}
	}

	heights := make([]int, 0, len(bestByHeight))
	for h := range bestByHeight {
		heights = append(heights, h)
	}
	sort.Ints(heights)
	for _, h := range heights {
		bi := bestByHeight[h]
		mh := bi.maxHeight
		if mh < h {
			mh = h
		}
		qualities = append(qualities, tgYTQualityOption{
			Height:         h,
			MaxHeight:      mh,
			EstBytes:       bi.estBytes,
			DirectVideoURL: bi.directVideoURL,
			DirectAudioURL: bi.directAudioURL,
			UserAgent:      bi.videoUA,
			AudioUserAgent: bi.audioUA,
			CombinedStream: bi.combined,
		})
	}
	if audioURL == "" {
		for _, q := range qualities {
			if q.CombinedStream && q.DirectVideoURL != "" {
				audioURL = q.DirectVideoURL
				audioUA = q.UserAgent
				break
			}
		}
	}
	return audioEst, audioURL, audioUA, qualities
}

func parseYouTubeQualities(info *ytDLPProbeJSON) (audioEst int64, qualities []tgYTQualityOption) {
	est, _, _, q := parseYouTubeQualitiesWithAudio(info)
	return est, q
}

// ytDLPClientProfiles — упорядоченный список профилей клиентов YouTube с принудительной генерацией PO-Token через bgutil-pot.
var ytDLPClientProfiles = []string{
	"youtube:fetch_pot=always",
	"youtube:player_client=mweb,web_safari;fetch_pot=always",
	"youtube:player_client=tv,web_embedded;fetch_pot=always",
	"youtube:player_client=android_vr",
}

func appendYTDLPPluginAndRuntimeArgs(args []string) []string {
	potURL := strings.TrimRight(strings.TrimSpace(os.Getenv("BGUTIL_POT_URL")), "/")
	potArg := "youtubepot-bgutilhttp:disable_innertube=1"
	if potURL != "" {
		potArg = fmt.Sprintf("youtubepot-bgutilhttp:base_url=%s;disable_innertube=1", potURL)
	}
	args = append(args,
		"--js-runtimes", "node",
		"--extractor-args", potArg,
	)
	if fi, err := os.Stat("/etc/yt-dlp/plugins"); err == nil && fi.IsDir() {
		args = append(args, "--plugin-dirs", "/etc/yt-dlp/plugins")
	}
	return args
}

// tgProbeCandidate — кандидат гонки для TelegramYT probe (профиль клиента + прокси/куки).
type tgProbeCandidate struct {
	profile string
	proxy   string
	cookies string
	imp     bool
}

func runYTDLPProbe(ctx context.Context, videoURL string) (*ytDLPProbeJSON, error) {
	runOnce := func(parent context.Context, proxyURL, clientArgs, cookiesFile string, impersonate bool) (*ytDLPProbeJSON, string, error) {
		pCtx, cancel := context.WithTimeout(parent, 22*time.Second)
		defer cancel()

		args := appendYTDLPPluginAndRuntimeArgs([]string{
			"--dump-single-json",
			"--no-playlist",
			"--no-warnings",
			"--force-ipv4",
			"--socket-timeout", "10",
		})
		if impersonate {
			args = append(args, "--impersonate", "chrome")
		}
		if clientArgs != "" {
			args = append(args, "--extractor-args", clientArgs)
		}
		if cookiesFile != "" {
			args = append(args, "--cookies", cookiesFile)
		}
		if proxyURL != "" {
			args = append(args, "--proxy", proxyURL)
		}
		args = append(args, videoURL)

		cmd := exec.CommandContext(pCtx, "yt-dlp", args...)
		var stdout, stderr bytes.Buffer
		cmd.Stdout = &stdout
		cmd.Stderr = &stderr
		if err := cmd.Run(); err != nil {
			return nil, strings.TrimSpace(stderr.String()), err
		}
		var parsed ytDLPProbeJSON
		if err := json.Unmarshal(stdout.Bytes(), &parsed); err != nil {
			return nil, strings.TrimSpace(stderr.String()), err
		}
		return &parsed, "", nil
	}

	proxy := getYouTubeDownloadProxy()
	cookies := getYouTubeCookiesFile()

	// Кандидаты для hedged-гонки: комбинации профилей клиентов и (прокси|direct|куки).
	// Гонка стартует параллельные попытки и возвращает первый успешный результат.
	var cands []tgProbeCandidate
	for idx, profile := range ytDLPClientProfiles {
		if idx >= 2 {
			break
		}
		useImp := idx < 2
		if proxy != "" {
			cands = append(cands, tgProbeCandidate{profile: profile, proxy: proxy, imp: useImp})
		}
		cands = append(cands, tgProbeCandidate{profile: profile, imp: useImp})
		if useImp {
			// На случай, если --impersonate chrome не поддерживается сборкой yt-dlp.
			cands = append(cands, tgProbeCandidate{profile: profile})
		}
	}
	if cookies != "" {
		cands = append(cands, tgProbeCandidate{profile: "youtube:player_client=tv,web_safari;fetch_pot=always", cookies: cookies})
	}
	if len(cands) == 0 {
		return nil, fmt.Errorf("yt-dlp probe: нет кандидатов")
	}

	attempt := func(actx context.Context, c tgProbeCandidate) (*ytDLPProbeJSON, bool, error) {
		info, stderrStr, err := runOnce(actx, c.proxy, c.profile, c.cookies, c.imp)
		if err == nil && info != nil {
			if c.proxy != "" {
				reportProxySuccess(c.proxy)
			}
			return info, true, nil
		}
		if c.proxy != "" {
			switch {
			case isProxyConnectionError(stderrStr, err):
				reportProxyConnectionFailure(c.proxy, stderrStr, err)
			case isDeadProxyError(stderrStr, err):
				reportProxySlow(c.proxy, "таймаут probe")
			case strings.Contains(strings.ToLower(stderrStr), "not a bot"),
				strings.Contains(strings.ToLower(stderrStr), "sign in to confirm"):
				reportProxyYouTubeLimited(c.proxy, "ограничение YouTube")
			}
		}
		log.Printf("[TelegramYT] probe failed (profile=%s, proxy=%v): err=%v stderr=%s", c.profile, c.proxy != "", err, stderrStr)
		return nil, false, err
	}

	raceCtx, raceCancel := context.WithTimeout(ctx, 30*time.Second)
	defer raceCancel()
	info, _, rerr := raceCandidates[tgProbeCandidate, *ytDLPProbeJSON](raceCtx, cands, proxyHedgeDelay, proxyRaceMax, attempt)
	if rerr != nil || info == nil {
		return nil, fmt.Errorf("yt-dlp probe: %w", rerr)
	}
	return info, nil
}

func formatYouTubePickerHTML(sess *tgYouTubeSession, statusLine string) string {
	title := html.EscapeString(strings.TrimSpace(sess.Title))
	if title == "" {
		title = "YouTube видео"
	}
	uploader := html.EscapeString(strings.TrimSpace(sess.Uploader))
	durStr := formatDurationMMSS(sess.Duration)

	var metaParts []string
	if uploader != "" {
		metaParts = append(metaParts, "👤 "+uploader)
	}
	if durStr != "" {
		metaParts = append(metaParts, "⏱ "+durStr)
	}

	modeDesc := "🎬 <b>Видео-плеер</b> (с предпросмотром в чате)"
	if sess.AsDocument {
		modeDesc = "📄 <b>Файл-документ</b> (без сжатия Telegram)"
	}

	limitMB := maxTelegramUploadBytes() / (1024 * 1024)

	var sb strings.Builder
	sb.WriteString("📺 <b>" + title + "</b>\n")
	if len(metaParts) > 0 {
		sb.WriteString(strings.Join(metaParts, " • ") + "\n")
	}
	sb.WriteString("\n")
	sb.WriteString("Режим отправки: " + modeDesc + "\n")
	sb.WriteString(fmt.Sprintf("<i>Лимит Telegram: до %d МБ на файл</i>\n", limitMB))
	if statusLine != "" {
		sb.WriteString("\n" + statusLine)
	} else {
		sb.WriteString("\nВыберите <b>аудио</b> или <b>качество видео</b> ниже:")
	}
	return sb.String()
}

func buildYouTubePickerMarkup(sess *tgYouTubeSession) map[string]interface{} {
	limit := maxTelegramUploadBytes()
	rows := make([][]map[string]interface{}, 0, 5)

	// 1. Кнопка аудио
	audioLabel := "🎵 Аудио (MP3)"
	if sz := formatBytesHuman(sess.AudioEstBytes); sz != "" {
		audioLabel = fmt.Sprintf("🎵 Аудио (MP3 · ~%s)", sz)
	}
	rows = append(rows, []map[string]interface{}{
		{"text": audioLabel, "callback_data": "ytdl:" + sess.ID + ":audio"},
	})

	// 2. Кнопки качеств видео (по 2 в ряд): показываем только те, что реально влезают в лимит Telegram
	var currentRow []map[string]interface{}
	shownVideoCount := 0
	hiddenOverLimit := false
	for _, q := range sess.Qualities {
		if q.EstBytes > 0 && q.EstBytes > limit {
			hiddenOverLimit = true
			continue
		}
		label := fmt.Sprintf("🎬 %dp", q.Height)
		if sz := formatBytesHuman(q.EstBytes); sz != "" {
			label = fmt.Sprintf("🎬 %dp (~%s)", q.Height, sz)
		}
		currentRow = append(currentRow, map[string]interface{}{
			"text":          label,
			"callback_data": fmt.Sprintf("ytdl:%s:%d", sess.ID, q.Height),
		})
		shownVideoCount++
		if len(currentRow) == 2 {
			rows = append(rows, currentRow)
			currentRow = nil
		}
	}
	if len(currentRow) > 0 {
		rows = append(rows, currentRow)
	}
	if shownVideoCount == 0 && hiddenOverLimit {
		rows = append(rows, []map[string]interface{}{
			{"text": "ℹ️ Видео превышает лимит — доступно только аудио", "callback_data": "ytdl:" + sess.ID + ":audio"},
		})
	}

	// 3. Переключатель Видео-плеер / Файл-документ
	toggleLabel := "📄 Переключить на отправку файлом"
	if sess.AsDocument {
		toggleLabel = "🎬 Переключить на видео-плеер"
	}
	rows = append(rows, []map[string]interface{}{
		{"text": toggleLabel, "callback_data": "ytmode:" + sess.ID},
	})

	return map[string]interface{}{"inline_keyboard": rows}
}

func cleanupOldYouTubeSessionsLocked(now time.Time) {
	for id, s := range tgYTSessions {
		if now.Sub(s.CreatedAt) > tgYTSessionTTL {
			delete(tgYTSessions, id)
		}
	}
}

func resolveBestYouTubeProbe(ctx context.Context, videoID, canonicalURL string) (*ytMirrorProbeResult, error) {
	ytProbeCacheMu.RLock()
	if cached, ok := ytProbeCache[videoID]; ok && time.Now().Before(cached.expiresAt) && cached.res != nil {
		cp := *cached.res
		cp.Qualities = append([]tgYTQualityOption(nil), cached.res.Qualities...)
		ytProbeCacheMu.RUnlock()
		return &cp, nil
	}
	ytProbeCacheMu.RUnlock()

	// 1. Быстрый опрос мульти-серверного пула Invidious / Piped (~1 сек):
	// если зеркала уже вернули полный набор качеств (360p-1080p) и аудио, мгновенно отдаём меню без ожидания yt-dlp!
	mRes, mErr := probeYouTubeViaMirrors(ctx, videoID)
	if mErr == nil && mRes != nil && len(mRes.Qualities) >= 3 && mRes.AudioURL != "" {
		ytProbeCacheMu.Lock()
		cp := *mRes
		cp.Qualities = append([]tgYTQualityOption(nil), mRes.Qualities...)
		ytProbeCache[videoID] = ytCachedProbeEntry{
			res:       &cp,
			expiresAt: time.Now().Add(20 * time.Minute),
		}
		ytProbeCacheMu.Unlock()
		return mRes, nil
	}

	// 2. Если зеркала вернули неполный список (<3 качеств) или недоступны — допрашиваем yt-dlp + bgutil-pot
	var ytRes *ytMirrorProbeResult
	info, ytErr := runYTDLPProbe(ctx, canonicalURL)
	if ytErr == nil && info != nil {
		audioEst, audioURL, audioUA, quals := parseYouTubeQualitiesWithAudio(info)
		up := strings.TrimSpace(info.Uploader)
		if up == "" {
			up = strings.TrimSpace(info.Channel)
		}
		ytRes = &ytMirrorProbeResult{
			Source:         "yt-dlp",
			Title:          strings.TrimSpace(info.Title),
			Uploader:       up,
			Duration:       int(info.Duration),
			ThumbnailURL:   strings.TrimSpace(info.Thumbnail),
			AudioURL:       audioURL,
			AudioUserAgent: audioUA,
			AudioEstBytes:  audioEst,
			Qualities:      quals,
		}
	}

	if ytRes == nil && mRes == nil {
		if ytErr != nil {
			return nil, ytErr
		}
		return nil, mErr
	}

	var combined *ytMirrorProbeResult
	if ytRes != nil && mRes != nil {
		combined = mergeMirrorProbeResults(ytRes, mRes)
		mirByH := make(map[int]tgYTQualityOption)
		for _, mq := range mRes.Qualities {
			mirByH[mq.Height] = mq
		}
		for i := range combined.Qualities {
			h := combined.Qualities[i].Height
			if mq, ok := mirByH[h]; ok && combined.Qualities[i].DirectVideoURL == "" {
				combined.Qualities[i].DirectVideoURL = mq.DirectVideoURL
				combined.Qualities[i].DirectAudioURL = mq.DirectAudioURL
				combined.Qualities[i].CombinedStream = mq.CombinedStream
			}
		}
		combined.Source = ytRes.Source + "+" + mRes.Source
	} else if ytRes != nil {
		combined = ytRes
	} else {
		combined = mRes
	}

	if combined != nil && len(combined.Qualities) >= 2 {
		ytProbeCacheMu.Lock()
		cp := *combined
		cp.Qualities = append([]tgYTQualityOption(nil), combined.Qualities...)
		ytProbeCache[videoID] = ytCachedProbeEntry{
			res:       &cp,
			expiresAt: time.Now().Add(20 * time.Minute),
		}
		ytProbeCacheMu.Unlock()
	}

	return combined, nil
}

func handleTelegramYouTubeURL(ctx context.Context, token string, chatID int64, videoID, canonicalURL string) {
	sendTelegramChatAction(token, chatID, "typing")
	statusMsgID := sendTelegramHTMLMessageWithID(token, chatID,
		"🔎 <b>Получаю информацию о видео с YouTube...</b>\n<i>Проверяю доступные серверы и качества</i>",
		nil,
	)

	probeRes, err := resolveBestYouTubeProbe(ctx, videoID, canonicalURL)
	if err != nil || probeRes == nil {
		log.Printf("[TelegramYT] probe failed for %s: %v", videoID, err)
		errText := "❌ Не удалось получить данные с YouTube.\n<i>Возможно, видео приватное, недоступно или YouTube временно ограничил запросы.</i>"
		if statusMsgID > 0 {
			editTelegramHTMLMessage(token, chatID, statusMsgID, errText, nil)
		} else {
			sendTelegramHTMLMessage(token, chatID, errText, nil)
		}
		return
	}

	sessID := generateRandomTokenHex(6)
	sess := &tgYouTubeSession{
		ID:             sessID,
		ChatID:         chatID,
		MessageID:      statusMsgID,
		VideoID:        videoID,
		URL:            canonicalURL,
		Title:          probeRes.Title,
		Uploader:       probeRes.Uploader,
		Duration:       probeRes.Duration,
		ThumbnailURL:   probeRes.ThumbnailURL,
		DirectAudioURL: probeRes.AudioURL,
		AudioUserAgent: probeRes.AudioUserAgent,
		AudioEstBytes:  probeRes.AudioEstBytes,
		Qualities:      probeRes.Qualities,
		AsDocument:     false,
		CreatedAt:      time.Now(),
	}

	tgYTSessionsMu.Lock()
	cleanupOldYouTubeSessionsLocked(time.Now())
	tgYTSessions[sessID] = sess
	tgYTSessionsMu.Unlock()

	htmlText := formatYouTubePickerHTML(sess, "")
	markup := buildYouTubePickerMarkup(sess)
	if statusMsgID > 0 {
		editTelegramHTMLMessage(token, chatID, statusMsgID, htmlText, markup)
	} else {
		msgID := sendTelegramHTMLMessageWithID(token, chatID, htmlText, markup)
		tgYTSessionsMu.Lock()
		sess.MessageID = msgID
		tgYTSessionsMu.Unlock()
	}
}

func toggleTelegramYouTubeMode(token string, chatID, messageID int64, sessID string) string {
	tgYTSessionsMu.Lock()
	sess, ok := tgYTSessions[sessID]
	if !ok {
		tgYTSessionsMu.Unlock()
		return "⏳ Сессия устарела — отправьте ссылку заново"
	}
	if sess.Busy {
		tgYTSessionsMu.Unlock()
		return "⏳ Дождитесь завершения текущей загрузки"
	}
	sess.AsDocument = !sess.AsDocument
	if messageID > 0 {
		sess.MessageID = messageID
	}
	targetMsgID := sess.MessageID
	asDoc := sess.AsDocument
	htmlText := formatYouTubePickerHTML(sess, "")
	markup := buildYouTubePickerMarkup(sess)
	tgYTSessionsMu.Unlock()

	if targetMsgID > 0 {
		editTelegramHTMLMessage(token, chatID, targetMsgID, htmlText, markup)
	}
	if asDoc {
		return "📄 Режим: отправка файлом"
	}
	return "🎬 Режим: видео-плеер"
}

func runTelegramYouTubeDownload(ctx context.Context, token string, chatID, messageID int64, sessID, choice string) {
	tgYTSessionsMu.Lock()
	sess, ok := tgYTSessions[sessID]
	if !ok {
		tgYTSessionsMu.Unlock()
		sendTelegramHTMLMessage(token, chatID, "⏳ Ссылка устарела — отправьте её ещё раз.", nil)
		return
	}
	if sess.Busy {
		tgYTSessionsMu.Unlock()
		return
	}
	sess.Busy = true
	if messageID > 0 {
		sess.MessageID = messageID
	}
	// Копируем поля сессии для безопасной работы вне мьютекса
	videoID := sess.VideoID
	videoURL := sess.URL
	title := sess.Title
	uploader := sess.Uploader
	duration := sess.Duration
	thumbURL := sess.ThumbnailURL
	directAudioURL := sess.DirectAudioURL
	audioUA := sess.AudioUserAgent
	asDoc := sess.AsDocument
	targetMsgID := sess.MessageID
	tgYTSessionsMu.Unlock()

	defer func() {
		tgYTSessionsMu.Lock()
		sess.Busy = false
		tgYTSessionsMu.Unlock()
	}()

	updateStatus := func(line string, keepButtons bool) {
		var markup interface{}
		if keepButtons {
			tgYTSessionsMu.Lock()
			markup = buildYouTubePickerMarkup(sess)
			htmlText := formatYouTubePickerHTML(sess, line)
			tgYTSessionsMu.Unlock()
			if targetMsgID > 0 {
				editTelegramHTMLMessage(token, chatID, targetMsgID, htmlText, markup)
			}
			return
		}
		tgYTSessionsMu.Lock()
		htmlText := formatYouTubePickerHTML(sess, line)
		tgYTSessionsMu.Unlock()
		if targetMsgID > 0 {
			editTelegramHTMLMessage(token, chatID, targetMsgID, htmlText, nil)
		}
	}

	isAudio := choice == "audio"
	height := 0
	maxHeight := 0
	var selectedOpt *tgYTQualityOption
	if !isAudio {
		height, _ = strconv.Atoi(choice)
		if height <= 0 {
			height = 720
		}
		maxHeight = height
		tgYTSessionsMu.Lock()
		for i := range sess.Qualities {
			q := sess.Qualities[i]
			if q.Height == height {
				qCopy := q
				selectedOpt = &qCopy
				if q.MaxHeight > maxHeight {
					maxHeight = q.MaxHeight
				}
				break
			}
		}
		tgYTSessionsMu.Unlock()
	}

	if isAudio {
		updateStatus("⏳ <b>Скачиваю аудио...</b>", false)
		sendTelegramChatAction(token, chatID, "upload_voice")
	} else {
		updateStatus(fmt.Sprintf("⏳ <b>Скачиваю видео %dp...</b>", height), false)
		sendTelegramChatAction(token, chatID, "upload_video")
	}

	// Ограничиваем параллельные тяжёлые загрузки (защита RAM/CPU)
	select {
	case tgYTDlSem <- struct{}{}:
		defer func() { <-tgYTDlSem }()
	case <-ctx.Done():
		return
	}

	tmpDir, err := os.MkdirTemp("", "mm-tg-yt-*")
	if err != nil {
		updateStatus("❌ Внутренняя ошибка временного хранилища.", true)
		return
	}
	defer os.RemoveAll(tmpDir)

	limitBytes := maxTelegramUploadBytes()
	outTemplate := filepath.Join(tmpDir, "media.%(ext)s")

	var dlErr error
	// 1. Сначала пробуем прямую загрузку по подписанному URL (из yt-dlp+POT или зеркала Piped/Invidious)
	if (isAudio && directAudioURL != "") || (!isAudio && selectedOpt != nil && selectedOpt.DirectVideoURL != "") {
		dlErr = downloadFromMirrorOption(ctx, tmpDir, isAudio, directAudioURL, audioUA, selectedOpt, limitBytes)
		if dlErr != nil {
			log.Printf("[TelegramYT] direct stream download failed (%s, %s): %v", videoID, choice, dlErr)
		}
	} else {
		dlErr = fmt.Errorf("no direct url")
	}

	// 2. Если зеркало не смогло (не из-за превышения лимита размера) — фоллбэк на yt-dlp
	if dlErr != nil && !strings.Contains(strings.ToLower(dlErr.Error()), "max-filesize") {
		ytErr := downloadYouTubeMedia(ctx, videoURL, tmpDir, outTemplate, isAudio, maxHeight, limitBytes)
		if ytErr == nil {
			dlErr = nil
		} else {
			dlErr = ytErr
		}
	}
	if dlErr != nil {
		log.Printf("[TelegramYT] download failed (%s, %s): %v", sess.VideoID, choice, dlErr)
		if strings.Contains(strings.ToLower(dlErr.Error()), "max-filesize") || strings.Contains(strings.ToLower(dlErr.Error()), "too large") {
			updateStatus(fmt.Sprintf("⚠️ Файл превышает лимит Telegram (<b>%d МБ</b>). Выберите качество пониже или аудио.", limitBytes/(1024*1024)), true)
		} else {
			updateStatus("❌ Не удалось скачать выбранный формат. Попробуйте другое качество или повторите позже.", true)
		}
		return
	}

	// Находим скачанный файл
	downloadedPath, downloadedSize, err := findDownloadedMediaFile(tmpDir)
	if err != nil || downloadedPath == "" {
		updateStatus("❌ Файл не найден после загрузки. Попробуйте другое качество.", true)
		return
	}
	if downloadedSize > limitBytes {
		updateStatus(fmt.Sprintf("⚠️ Размер файла <b>%s</b> превышает лимит Telegram (<b>%d МБ</b>). Выберите качество пониже или аудио.",
			formatBytesHuman(downloadedSize), limitBytes/(1024*1024)), true)
		return
	}

	if isAudio {
		updateStatus(fmt.Sprintf("📤 <b>Отправляю аудио (%s)...</b>", formatBytesHuman(downloadedSize)), false)
		sendTelegramChatAction(token, chatID, "upload_document")
	} else {
		updateStatus(fmt.Sprintf("📤 <b>Отправляю видео %dp (%s)...</b>", height, formatBytesHuman(downloadedSize)), false)
		if asDoc {
			sendTelegramChatAction(token, chatID, "upload_document")
		} else {
			sendTelegramChatAction(token, chatID, "upload_video")
		}
	}

	safeName := sanitizeArchiveEntryName(title)
	if safeName == "" {
		safeName = sess.VideoID
	}
	ext := strings.ToLower(filepath.Ext(downloadedPath))
	if ext == "" {
		if isAudio {
			ext = ".mp3"
		} else {
			ext = ".mp4"
		}
	}
	filename := safeName + ext

	thumbBytes := prepareTelegramThumbnail(ctx, thumbURL)
	caption := fmt.Sprintf("🎧 <b>%s</b>", html.EscapeString(title))
	if !isAudio {
		caption = fmt.Sprintf("🎬 <b>%s</b> (%dp)", html.EscapeString(title), height)
	}
	if uploader != "" {
		caption += "\n👤 " + html.EscapeString(uploader)
	}
	caption += "\n\n🛡 MusicMatch"

	var sendErr error
	switch {
	case isAudio && !asDoc:
		plainCaption := fmt.Sprintf("🎧 %s\n🛡 MusicMatch", title)
		_, _, rawErr, err := sendTelegramAudioFile(token, chatID, downloadedPath, filename, title, uploader, duration, plainCaption, thumbBytes)
		if err != nil {
			sendErr = fmt.Errorf("%w: %s", err, rawErr)
		}
	case asDoc:
		sendErr = sendTelegramDocumentFileStreaming(ctx, token, chatID, downloadedPath, filename, caption, thumbBytes)
	default:
		sendErr = sendTelegramVideoFileStreaming(ctx, token, chatID, downloadedPath, filename, duration, caption, thumbBytes)
	}

	if sendErr != nil {
		log.Printf("[TelegramYT] upload failed (%s): %v", sess.VideoID, sendErr)
		updateStatus("❌ Ошибка отправки файла в Telegram. Попробуйте качество пониже.", true)
		return
	}

	if isAudio {
		updateStatus(fmt.Sprintf("✅ <b>Аудио отправлено</b> (%s)", formatBytesHuman(downloadedSize)), true)
	} else {
		modeTag := "видео"
		if asDoc {
			modeTag = "файл"
		}
		updateStatus(fmt.Sprintf("✅ <b>Отправлено (%dp, %s, %s)</b>", height, modeTag, formatBytesHuman(downloadedSize)), true)
	}
}

func clearTempMediaDir(dir string) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	for _, e := range entries {
		_ = os.RemoveAll(filepath.Join(dir, e.Name()))
	}
}

func downloadYouTubeMedia(ctx context.Context, videoURL, tmpDir, outTemplate string, isAudio bool, maxHeight int, maxBytes int64) error {
	runOnce := func(proxyURL, clientArgs, cookiesFile string, preferHLS bool) (string, error) {
		clearTempMediaDir(tmpDir)
		dlCtx, cancel := context.WithTimeout(ctx, 3*time.Minute)
		defer cancel()

		args := appendYTDLPPluginAndRuntimeArgs([]string{
			"--no-playlist",
			"--no-warnings",
			"--no-part",
			"--socket-timeout", "15",
			"-o", outTemplate,
		})
		if clientArgs != "" {
			args = append(args, "--extractor-args", clientArgs)
		}
		if isAudio {
			args = append(args,
				"-f", "bestaudio[ext=m4a]/bestaudio/best",
				"-x", "--audio-format", "mp3", "--audio-quality", "192K",
			)
		} else {
			var formatExpr string
			if preferHLS {
				formatExpr = fmt.Sprintf(
					"bestvideo[height<=%d][protocol^=m3u8]+bestaudio[protocol^=m3u8]/best[height<=%d][protocol^=m3u8]/best[height<=%d]/best",
					maxHeight, maxHeight, maxHeight,
				)
			} else {
				formatExpr = fmt.Sprintf(
					"bestvideo[height<=%d][ext=mp4]+bestaudio[ext=m4a]/best[height<=%d][ext=mp4]/bestvideo[height<=%d]+bestaudio/best[height<=%d]/best",
					maxHeight, maxHeight, maxHeight, maxHeight,
				)
			}
			args = append(args,
				"-f", formatExpr,
				"--merge-output-format", "mp4",
			)
		}
		if maxBytes > 0 {
			// Даём небольшой запас (+5%) на контейнер при слиянии, точную проверку делаем после скачивания
			args = append(args, "--max-filesize", strconv.FormatInt(maxBytes+(maxBytes/20), 10))
		}
		if cookiesFile != "" {
			args = append(args, "--cookies", cookiesFile)
		}
		if proxyURL != "" {
			args = append(args, "--proxy", proxyURL)
		}
		args = append(args, videoURL)

		cmd := exec.CommandContext(dlCtx, "yt-dlp", args...)
		var stderr bytes.Buffer
		cmd.Stderr = &stderr
		err := cmd.Run()
		return strings.TrimSpace(stderr.String()), err
	}

	proxy := getYouTubeDownloadProxy()
	cookies := getYouTubeCookiesFile()
	var lastErr error
	var lastStderr string

	type dlAttempt struct {
		proxy     string
		profile   string
		cookies   string
		preferHLS bool
	}
	var attempts []dlAttempt
	for _, profile := range ytDLPClientProfiles {
		hls := !isAudio && strings.Contains(profile, "web_safari")
		if proxy != "" {
			if hls {
				attempts = append(attempts, dlAttempt{proxy: proxy, profile: profile, preferHLS: true})
			}
			attempts = append(attempts, dlAttempt{proxy: proxy, profile: profile, preferHLS: false})
		}
		if hls {
			attempts = append(attempts, dlAttempt{profile: profile, preferHLS: true})
		}
		attempts = append(attempts, dlAttempt{profile: profile, preferHLS: false})
	}
	if cookies != "" {
		attempts = append(attempts, dlAttempt{profile: "youtube:player_client=tv,web_safari", cookies: cookies, preferHLS: !isAudio})
		attempts = append(attempts, dlAttempt{profile: "youtube:player_client=tv,web_safari", cookies: cookies, preferHLS: false})
	}

	for _, a := range attempts {
		stderrStr, err := runOnce(a.proxy, a.profile, a.cookies, a.preferHLS)
		if err == nil {
			return nil
		}
		if strings.Contains(strings.ToLower(stderrStr), "larger than max-filesize") {
			return fmt.Errorf("max-filesize exceeded: %s", stderrStr)
		}
		lastErr, lastStderr = err, stderrStr
		log.Printf("[TelegramYT] download attempt(profile=%q hls=%v proxy=%v cookies=%v) failed: err=%v stderr=%s",
			a.profile, a.preferHLS, a.proxy != "", a.cookies != "", err, stderrStr)
	}
	return fmt.Errorf("yt-dlp download: %w (%s)", lastErr, lastStderr)
}

func findDownloadedMediaFile(dir string) (string, int64, error) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return "", 0, err
	}
	var bestPath string
	var bestSize int64
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		name := e.Name()
		if strings.HasSuffix(name, ".part") || strings.HasSuffix(name, ".ytdl") {
			continue
		}
		info, err := e.Info()
		if err != nil {
			continue
		}
		if info.Size() > bestSize {
			bestSize = info.Size()
			bestPath = filepath.Join(dir, name)
		}
	}
	if bestPath == "" {
		return "", 0, fmt.Errorf("no downloaded file in %s", dir)
	}
	return bestPath, bestSize, nil
}

// sendTelegramVideoFileStreaming отправляет видео через io.Pipe без буферизации всего файла в RAM.
func sendTelegramVideoFileStreaming(
	ctx context.Context,
	botToken string,
	chatID int64,
	filePath, filename string,
	durationSec int,
	captionHTML string,
	thumbBytes []byte,
) error {
	return sendTelegramMultipartStreaming(ctx, botToken, "sendVideo", "video", chatID, filePath, filename, durationSec, captionHTML, thumbBytes, true)
}

// sendTelegramDocumentFileStreaming отправляет файл-документ через io.Pipe без буферизации в RAM.
func sendTelegramDocumentFileStreaming(
	ctx context.Context,
	botToken string,
	chatID int64,
	filePath, filename, captionHTML string,
	thumbBytes []byte,
) error {
	return sendTelegramMultipartStreaming(ctx, botToken, "sendDocument", "document", chatID, filePath, filename, 0, captionHTML, thumbBytes, false)
}

func sendTelegramMultipartStreaming(
	ctx context.Context,
	botToken, method, fileField string,
	chatID int64,
	filePath, filename string,
	durationSec int,
	captionHTML string,
	thumbBytes []byte,
	supportsStreaming bool,
) error {
	f, err := os.Open(filePath)
	if err != nil {
		return err
	}
	defer f.Close()

	pr, pw := io.Pipe()
	writer := multipart.NewWriter(pw)
	contentType := writer.FormDataContentType()

	go func() {
		defer pw.Close()
		_ = writer.WriteField("chat_id", strconv.FormatInt(chatID, 10))
		if captionHTML != "" {
			_ = writer.WriteField("caption", captionHTML)
			_ = writer.WriteField("parse_mode", "HTML")
		}
		if supportsStreaming {
			_ = writer.WriteField("supports_streaming", "true")
		}
		if durationSec > 0 {
			_ = writer.WriteField("duration", strconv.Itoa(durationSec))
		}
		if len(thumbBytes) > 0 {
			if tPart, tErr := writer.CreateFormFile("thumbnail", "thumb.jpg"); tErr == nil {
				_, _ = tPart.Write(thumbBytes)
			}
		}
		part, pErr := writer.CreateFormFile(fileField, filename)
		if pErr != nil {
			_ = pw.CloseWithError(pErr)
			return
		}
		if _, cErr := io.Copy(part, f); cErr != nil {
			_ = pw.CloseWithError(cErr)
			return
		}
		if wErr := writer.Close(); wErr != nil {
			_ = pw.CloseWithError(wErr)
			return
		}
	}()

	reqCtx, cancel := context.WithTimeout(ctx, 5*time.Minute)
	defer cancel()
	req, err := http.NewRequestWithContext(reqCtx, http.MethodPost, telegramBotURL(botToken, method), pr)
	if err != nil {
		_ = pr.Close()
		return err
	}
	req.Header.Set("Content-Type", contentType)

	resp, err := (&http.Client{Timeout: 5 * time.Minute}).Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	if resp.StatusCode >= 400 {
		errBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 2048))
		return fmt.Errorf("%s status %d: %s", method, resp.StatusCode, string(errBytes))
	}
	return nil
}

// MusicYouTubeProbeHandler проверяет доступные качества YouTube (и статус локального POT-сервера)
// и опционально выполняет тестовую загрузку (?v=VIDEO_ID&dl=720|audio) с немедленной очисткой временного файла.
func MusicYouTubeProbeHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	if _, ok := requireAdmin(w, r); !ok {
		return
	}
	rawV := strings.TrimSpace(r.URL.Query().Get("v"))
	var videoID, canonicalURL string
	if ytIDRegex.MatchString(rawV) {
		videoID = rawV
		canonicalURL = "https://www.youtube.com/watch?v=" + rawV
	} else if vid, u, ok := extractYouTubeURLFromText(rawV); ok {
		videoID, canonicalURL = vid, u
	} else {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusBadRequest)
		_ = json.NewEncoder(w).Encode(map[string]interface{}{"ok": false, "error": "invalid video id or url"})
		return
	}

	potOK := false
	if pingResp, err := (&http.Client{Timeout: 1500 * time.Millisecond}).Get("http://127.0.0.1:4416/ping"); err == nil {
		potOK = pingResp.StatusCode == http.StatusOK
		pingResp.Body.Close()
	}

	ctx, cancel := context.WithTimeout(r.Context(), 90*time.Second)
	defer cancel()

	res, err := resolveBestYouTubeProbe(ctx, videoID, canonicalURL)
	if err != nil || res == nil {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusBadGateway)
		errMsg := "probe failed"
		if err != nil {
			errMsg = err.Error()
		}
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"ok":       false,
			"pot_ok":   potOK,
			"video_id": videoID,
			"error":    errMsg,
		})
		return
	}

	type qItem struct {
		Height    int   `json:"height"`
		MaxHeight int   `json:"max_height"`
		EstBytes  int64 `json:"est_bytes"`
		HasMirror bool  `json:"has_mirror"`
		Combined  bool  `json:"combined"`
	}
	qList := make([]qItem, 0, len(res.Qualities))
	for _, q := range res.Qualities {
		qList = append(qList, qItem{
			Height:    q.Height,
			MaxHeight: q.MaxHeight,
			EstBytes:  q.EstBytes,
			HasMirror: q.DirectVideoURL != "",
			Combined:  q.CombinedStream,
		})
	}

	out := map[string]interface{}{
		"ok":              true,
		"pot_ok":          potOK,
		"video_id":        videoID,
		"source":          res.Source,
		"title":           res.Title,
		"uploader":        res.Uploader,
		"duration":        res.Duration,
		"audio_est_bytes": res.AudioEstBytes,
		"has_audio_url":   res.AudioURL != "",
		"qualities":       qList,
	}

	if dlChoice := strings.TrimSpace(r.URL.Query().Get("dl")); dlChoice != "" {
		select {
		case tgYTDlSem <- struct{}{}:
			defer func() { <-tgYTDlSem }()
		default:
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusTooManyRequests)
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"ok": false, "error": "too many concurrent downloads"})
			return
		}
		tmpDir, tErr := os.MkdirTemp("", "mm-yt-probe-*")
		if tErr == nil {
			defer os.RemoveAll(tmpDir)
			isAudio := dlChoice == "audio"
			height, _ := strconv.Atoi(dlChoice)
			if !isAudio && height <= 0 {
				height = 720
			}
			maxH := height
			var selOpt *tgYTQualityOption
			for i := range res.Qualities {
				if res.Qualities[i].Height == height {
					cp := res.Qualities[i]
					selOpt = &cp
					if cp.MaxHeight > maxH {
						maxH = cp.MaxHeight
					}
					break
				}
			}
			limit := maxTelegramUploadBytes()
			var dlErr error
			if (isAudio && res.AudioURL != "") || (!isAudio && selOpt != nil && selOpt.DirectVideoURL != "") {
				dlErr = downloadFromMirrorOption(ctx, tmpDir, isAudio, res.AudioURL, res.AudioUserAgent, selOpt, limit)
			} else {
				dlErr = fmt.Errorf("no mirror url")
			}
			if dlErr != nil {
				dlErr = downloadYouTubeMedia(ctx, canonicalURL, tmpDir, filepath.Join(tmpDir, "media.%(ext)s"), isAudio, maxH, limit)
			}
			if dlErr != nil {
				out["dl_ok"] = false
				out["dl_error"] = dlErr.Error()
			} else if p, sz, fErr := findDownloadedMediaFile(tmpDir); fErr == nil {
				out["dl_ok"] = true
				out["dl_bytes"] = sz
				out["dl_ext"] = filepath.Ext(p)
			} else {
				out["dl_ok"] = false
				out["dl_error"] = "file missing"
			}
		}
	}

	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(out)
}
