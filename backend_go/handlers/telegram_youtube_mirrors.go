package handlers

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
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

var (
	ytMirrorListMu     sync.Mutex
	ytPipedInstances   []string
	ytInvidiousNodes   []string
	ytMirrorsFetchedAt time.Time

	ytMirrorHTTPClient = &http.Client{Timeout: 15 * time.Second}
	ytStreamDLClient   = &http.Client{Timeout: 3 * time.Minute}
)

var defaultPipedInstances = []string{
	"https://api.piped.private.coffee",
	"https://pipedapi.kavin.rocks",
	"https://pipedapi-libre.kavin.rocks",
	"https://pipedapi.adminforge.de",
	"https://pipedapi.leptons.xyz",
}

var defaultInvidiousInstances = []string{
	"https://yt.chocolatemoo53.com",
	"https://inv.nadeko.net",
	"https://invidious.nerdvpn.de",
	"https://invidious.tiekoetter.com",
	"https://yewtu.be",
}

var mdHTTPSURLRegex = regexp.MustCompile(`https://[A-Za-z0-9.-]+\.[A-Za-z]{2,}`)

type ytMirrorProbeResult struct {
	Source         string
	Title          string
	Uploader       string
	Duration       int
	ThumbnailURL   string
	AudioURL       string
	AltAudioURLs   []string
	AudioUserAgent string
	AudioEstBytes  int64
	Qualities      []tgYTQualityOption
}

func getLiveYouTubeMirrors(ctx context.Context) (piped []string, invidious []string) {
	ytMirrorListMu.Lock()
	if time.Since(ytMirrorsFetchedAt) < 15*time.Minute && (len(ytPipedInstances) > 0 || len(ytInvidiousNodes) > 0) {
		p := append([]string(nil), ytPipedInstances...)
		i := append([]string(nil), ytInvidiousNodes...)
		ytMirrorListMu.Unlock()
		return p, i
	}
	ytMirrorListMu.Unlock()

	var wg sync.WaitGroup
	var fetchedPiped, fetchedInv []string

	wg.Add(2)
	go func() {
		defer wg.Done()
		fetchedPiped = fetchPipedInstanceDirectory(ctx)
	}()
	go func() {
		defer wg.Done()
		fetchedInv = fetchInvidiousInstanceDirectory(ctx)
	}()
	wg.Wait()

	piped = mergeUniqueURLs(defaultPipedInstances, fetchedPiped)
	invidious = mergeUniqueURLs(defaultInvidiousInstances, fetchedInv)

	ytMirrorListMu.Lock()
	ytPipedInstances = piped
	ytInvidiousNodes = invidious
	ytMirrorsFetchedAt = time.Now()
	ytMirrorListMu.Unlock()

	return piped, invidious
}

func mergeUniqueURLs(primary, fallback []string) []string {
	seen := make(map[string]bool)
	var out []string
	for _, list := range [][]string{primary, fallback} {
		for _, raw := range list {
			u := strings.TrimRight(strings.TrimSpace(raw), "/")
			if u == "" || !strings.HasPrefix(u, "https://") || seen[u] {
				continue
			}
			seen[u] = true
			out = append(out, u)
		}
	}
	return out
}

const mirrorBrowserUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

func fetchPipedInstanceDirectory(ctx context.Context) []string {
	reqCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(reqCtx, http.MethodGet, "https://piped-instances.kavin.rocks/", nil)
	if err != nil {
		return nil
	}
	req.Header.Set("User-Agent", mirrorBrowserUA)
	req.Header.Set("Accept", "application/json")
	resp, err := ytMirrorHTTPClient.Do(req)
	if err != nil {
		return nil
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil
	}
	var items []struct {
		APIURL string `json:"api_url"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 512*1024)).Decode(&items); err != nil {
		return nil
	}
	var out []string
	for _, it := range items {
		if strings.HasPrefix(it.APIURL, "https://") {
			out = append(out, strings.TrimRight(it.APIURL, "/"))
			if len(out) >= 8 {
				break
			}
		}
	}
	return out
}

func fetchInvidiousInstanceDirectory(ctx context.Context) []string {
	var out []string
	// 1. Сначала пробуем официальный markdown-список Invidious на GitHub (всегда актуален и без блокировок)
	mdCtx, mdCancel := context.WithTimeout(ctx, 4*time.Second)
	if req, err := http.NewRequestWithContext(mdCtx, http.MethodGet, "https://raw.githubusercontent.com/iv-org/documentation/master/docs/instances.md", nil); err == nil {
		req.Header.Set("User-Agent", mirrorBrowserUA)
		if resp, err := ytMirrorHTTPClient.Do(req); err == nil {
			if resp.StatusCode == http.StatusOK {
				rawBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 256*1024))
				for _, m := range mdHTTPSURLRegex.FindAllString(string(rawBytes), -1) {
					low := strings.ToLower(m)
					if strings.Contains(low, "github.com") || strings.Contains(low, "invidious.io") ||
						strings.Contains(low, "updown.io") || strings.Contains(low, "git.") {
						continue
					}
					out = append(out, m)
					if len(out) >= 8 {
						break
					}
				}
			}
			resp.Body.Close()
		}
	}
	mdCancel()

	// 2. Дополняем из api.invidious.io
	reqCtx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(reqCtx, http.MethodGet, "https://api.invidious.io/instances.json?sort_by=api,health", nil)
	if err != nil {
		return out
	}
	req.Header.Set("User-Agent", mirrorBrowserUA)
	req.Header.Set("Accept", "application/json")
	resp, err := ytMirrorHTTPClient.Do(req)
	if err != nil {
		return out
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return out
	}
	var raw [][]json.RawMessage
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1024*1024)).Decode(&raw); err != nil {
		return out
	}
	for _, entry := range raw {
		if len(entry) < 2 {
			continue
		}
		var meta struct {
			Type string `json:"type"`
			URI  string `json:"uri"`
			API  bool   `json:"api"`
		}
		if err := json.Unmarshal(entry[1], &meta); err != nil {
			continue
		}
		if meta.API && meta.Type == "https" && strings.HasPrefix(meta.URI, "https://") {
			out = append(out, strings.TrimRight(meta.URI, "/"))
			if len(out) >= 12 {
				break
			}
		}
	}
	return out
}

// probeYouTubeViaMirrors опрашивает пул серверов Piped и Invidious (параллельными батчами)
// и объединяет результаты, чтобы получить полный набор качеств (360p–1080p) и прямые URL.
func probeYouTubeViaMirrors(ctx context.Context, videoID string) (*ytMirrorProbeResult, error) {
	piped, invidious := getLiveYouTubeMirrors(ctx)

	type probeTask struct {
		kind string
		base string
	}
	var tasks []probeTask
	maxLen := len(piped)
	if len(invidious) > maxLen {
		maxLen = len(invidious)
	}
	for i := 0; i < maxLen; i++ {
		if i < len(invidious) {
			tasks = append(tasks, probeTask{kind: "invidious", base: invidious[i]})
		}
		if i < len(piped) {
			tasks = append(tasks, probeTask{kind: "piped", base: piped[i]})
		}
	}
	if len(tasks) > 12 {
		tasks = tasks[:12]
	}

	var merged *ytMirrorProbeResult
	const batchSize = 6
	for start := 0; start < len(tasks); start += batchSize {
		end := start + batchSize
		if end > len(tasks) {
			end = len(tasks)
		}
		batch := tasks[start:end]

		batchCtx, cancel := context.WithTimeout(ctx, 12*time.Second)
		resCh := make(chan *ytMirrorProbeResult, len(batch))
		var wg sync.WaitGroup
		for _, t := range batch {
			wg.Add(1)
			go func(task probeTask) {
				defer wg.Done()
				var res *ytMirrorProbeResult
				var err error
				if task.kind == "piped" {
					res, err = probePipedInstance(batchCtx, task.base, videoID)
				} else {
					res, err = probeInvidiousInstance(batchCtx, task.base, videoID)
				}
				if err == nil && res != nil && (len(res.Qualities) > 0 || res.AudioURL != "") {
					resCh <- res
				}
			}(t)
		}

		go func() {
			wg.Wait()
			close(resCh)
		}()

		for res := range resCh {
			if res == nil {
				continue
			}
			merged = mergeMirrorProbeResults(merged, res)
			if len(merged.Qualities) >= 3 && merged.AudioURL != "" {
				cancel()
				log.Printf("[TelegramYT] mirror probe OK via %s (%d qualities)", merged.Source, len(merged.Qualities))
				return merged, nil
			}
		}
		cancel()

		if merged != nil && len(merged.Qualities) >= 3 {
			log.Printf("[TelegramYT] mirror probe OK via %s (%d qualities)", merged.Source, len(merged.Qualities))
			return merged, nil
		}
	}

	if merged != nil {
		log.Printf("[TelegramYT] mirror probe partial via %s (%d qualities)", merged.Source, len(merged.Qualities))
		return merged, nil
	}
	return nil, fmt.Errorf("all Piped/Invidious mirrors failed for %s", videoID)
}

func mergeMirrorProbeResults(a, b *ytMirrorProbeResult) *ytMirrorProbeResult {
	if a == nil {
		return b
	}
	if b == nil {
		return a
	}
	out := *a
	if len(b.Qualities) > len(a.Qualities) {
		out.Source = b.Source
	}
	if out.Title == "" {
		out.Title = b.Title
	}
	if out.Uploader == "" {
		out.Uploader = b.Uploader
	}
	if out.Duration <= 0 {
		out.Duration = b.Duration
	}
	if out.ThumbnailURL == "" {
		out.ThumbnailURL = b.ThumbnailURL
	}
	if out.AudioURL == "" && b.AudioURL != "" {
		out.AudioURL = b.AudioURL
		out.AudioUserAgent = b.AudioUserAgent
		out.AudioEstBytes = b.AudioEstBytes
	} else if out.AudioEstBytes <= 0 && b.AudioEstBytes > 0 {
		out.AudioEstBytes = b.AudioEstBytes
	}
	var altCombined []string
	altCombined = append(altCombined, a.AltAudioURLs...)
	if b.AudioURL != "" && b.AudioURL != out.AudioURL {
		altCombined = append(altCombined, b.AudioURL)
	}
	altCombined = append(altCombined, b.AltAudioURLs...)
	out.AltAudioURLs = mergeUniqueURLs(altCombined, nil)

	byH := make(map[int]tgYTQualityOption)
	for _, q := range a.Qualities {
		byH[q.Height] = q
	}
	for _, q := range b.Qualities {
		if prev, exists := byH[q.Height]; !exists || (prev.DirectVideoURL == "" && q.DirectVideoURL != "") || (prev.EstBytes <= 0 && q.EstBytes > 0) {
			byH[q.Height] = q
		}
	}
	out.Qualities = sortedQualityOptions(byH)
	return &out
}

type pipedStreamsResponse struct {
	Title        string `json:"title"`
	Uploader     string `json:"uploader"`
	Duration     int    `json:"duration"`
	ThumbnailURL string `json:"thumbnailUrl"`
	AudioStreams []struct {
		URL           string `json:"url"`
		Format        string `json:"format"`
		MimeType      string `json:"mimeType"`
		Bitrate       int    `json:"bitrate"`
		ContentLength int64  `json:"contentLength"`
	} `json:"audioStreams"`
	VideoStreams []struct {
		URL           string `json:"url"`
		Format        string `json:"format"`
		Quality       string `json:"quality"`
		MimeType      string `json:"mimeType"`
		Width         int    `json:"width"`
		Height        int    `json:"height"`
		Bitrate       int    `json:"bitrate"`
		ContentLength int64  `json:"contentLength"`
		VideoOnly     bool   `json:"videoOnly"`
	} `json:"videoStreams"`
}

func probePipedInstance(ctx context.Context, baseURL, videoID string) (*ytMirrorProbeResult, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, baseURL+"/streams/"+videoID, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", mirrorBrowserUA)
	req.Header.Set("Accept", "application/json")
	resp, err := ytMirrorHTTPClient.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("piped status %d", resp.StatusCode)
	}
	var data pipedStreamsResponse
	if err := json.NewDecoder(io.LimitReader(resp.Body, 4<<20)).Decode(&data); err != nil {
		return nil, err
	}
	return parsePipedResponse(baseURL, &data)
}

func parsePipedResponse(source string, data *pipedStreamsResponse) (*ytMirrorProbeResult, error) {
	if data == nil || (len(data.VideoStreams) == 0 && len(data.AudioStreams) == 0) {
		return nil, fmt.Errorf("empty piped response")
	}

	var bestAudioURL string
	var bestAudioBytes int64
	var bestAudioScore int
	for _, a := range data.AudioStreams {
		if a.URL == "" {
			continue
		}
		score := a.Bitrate
		if strings.Contains(strings.ToLower(a.MimeType), "mp4") || strings.EqualFold(a.Format, "M4A") {
			score += 500000 // предпочитаем M4A/AAC для бесшовного слияния в MP4
		}
		if score > bestAudioScore {
			bestAudioScore = score
			bestAudioURL = a.URL
			if a.ContentLength > 0 {
				bestAudioBytes = a.ContentLength
			} else if a.Bitrate > 0 && data.Duration > 0 {
				bestAudioBytes = int64(a.Bitrate/8) * int64(data.Duration)
			}
		}
	}

	targetHeights := []int{360, 480, 720, 1080}
	bestByBucket := make(map[int]tgYTQualityOption)
	bestPriority := make(map[int]int)

	for _, v := range data.VideoStreams {
		if v.URL == "" {
			continue
		}
		h := v.Height
		if h <= 0 {
			h = parseQualityLabelHeight(v.Quality)
		}
		if h <= 0 {
			continue
		}
		effective := h
		if v.Width > 0 && v.Width < h {
			effective = v.Width
		}
		bucket := matchQualityBucket(effective, targetHeights)

		sz := v.ContentLength
		if sz < 0 {
			sz = 0
		}
		if sz <= 0 && v.Bitrate > 0 && data.Duration > 0 {
			sz = int64(v.Bitrate/8) * int64(data.Duration)
		}
		if v.VideoOnly && sz > 0 {
			sz += bestAudioBytes
		}

		// Предпочитаем MP4, а среди MP4 — готовый muxed (или videoOnly с известным аудио)
		prio := 1
		isMP4 := strings.Contains(strings.ToLower(v.MimeType), "mp4") || strings.EqualFold(v.Format, "MPEG_4")
		if isMP4 {
			prio += 10
		}
		if !v.VideoOnly {
			prio += 5
		} else if bestAudioURL == "" {
			continue // нет аудиодорожки для склейки
		}

		if curPrio, ok := bestPriority[bucket]; !ok || prio > curPrio {
			bestPriority[bucket] = prio
			opt := tgYTQualityOption{
				Height:         bucket,
				MaxHeight:      h,
				EstBytes:       sz,
				DirectVideoURL: v.URL,
				CombinedStream: !v.VideoOnly,
			}
			if v.VideoOnly {
				opt.DirectAudioURL = bestAudioURL
			}
			bestByBucket[bucket] = opt
		}
	}

	qualities := sortedQualityOptions(bestByBucket)
	// Если зеркало вернуло только объединённый MP4 без отдельного audioStreams, используем его для извлечения MP3 через ffmpeg
	if bestAudioURL == "" {
		for _, q := range qualities {
			if q.CombinedStream && q.DirectVideoURL != "" {
				bestAudioURL = q.DirectVideoURL
				if data.Duration > 0 {
					bestAudioBytes = int64(data.Duration) * 24 * 1024
					if q.EstBytes > 0 && bestAudioBytes > (q.EstBytes*60)/100 {
						bestAudioBytes = (q.EstBytes * 35) / 100
					}
				}
				break
			}
		}
	}
	if bestAudioBytes <= 0 && data.Duration > 0 {
		bestAudioBytes = int64(data.Duration) * 20 * 1024
	}
	return &ytMirrorProbeResult{
		Source:        "piped:" + source,
		Title:         strings.TrimSpace(data.Title),
		Uploader:      strings.TrimSpace(data.Uploader),
		Duration:      data.Duration,
		ThumbnailURL:  strings.TrimSpace(data.ThumbnailURL),
		AudioURL:      bestAudioURL,
		AudioEstBytes: bestAudioBytes,
		Qualities:     qualities,
	}, nil
}

type invidiousVideoResponse struct {
	Title           string `json:"title"`
	Author          string `json:"author"`
	LengthSeconds   int    `json:"lengthSeconds"`
	VideoThumbnails []struct {
		Quality string `json:"quality"`
		URL     string `json:"url"`
	} `json:"videoThumbnails"`
	FormatStreams []struct {
		URL          string `json:"url"`
		Itag         string `json:"itag"`
		Type         string `json:"type"`
		QualityLabel string `json:"qualityLabel"`
		Container    string `json:"container"`
		Size         string `json:"size"`
	} `json:"formatStreams"`
	AdaptiveFormats []struct {
		URL          string `json:"url"`
		Itag         string `json:"itag"`
		Type         string `json:"type"`
		QualityLabel string `json:"qualityLabel"`
		Container    string `json:"container"`
		Bitrate      string `json:"bitrate"`
		CLen         string `json:"clen"`
		Size         string `json:"size"`
	} `json:"adaptiveFormats"`
}

func probeInvidiousInstance(ctx context.Context, baseURL, videoID string) (*ytMirrorProbeResult, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, baseURL+"/api/v1/videos/"+videoID, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", mirrorBrowserUA)
	req.Header.Set("Accept", "application/json")
	resp, err := ytMirrorHTTPClient.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("invidious status %d", resp.StatusCode)
	}
	ct := strings.ToLower(resp.Header.Get("Content-Type"))
	if strings.Contains(ct, "text/html") {
		return nil, fmt.Errorf("invidious returned html challenge")
	}
	var data invidiousVideoResponse
	if err := json.NewDecoder(io.LimitReader(resp.Body, 4<<20)).Decode(&data); err != nil {
		return nil, err
	}
	return parseInvidiousResponse(baseURL, videoID, &data)
}

func parseInvidiousResponse(baseURL, videoID string, data *invidiousVideoResponse) (*ytMirrorProbeResult, error) {
	if data == nil || (len(data.FormatStreams) == 0 && len(data.AdaptiveFormats) == 0) {
		return nil, fmt.Errorf("empty invidious response")
	}

	proxiedURL := func(rawURL, itag string) string {
		// Invidious умеет проксировать поток через свой сервер (/latest_version?id=...&itag=...&local=true),
		// что обходит блокировку IP дата-центра Railway на googlevideo.com!
		if itag != "" {
			return fmt.Sprintf("%s/latest_version?id=%s&itag=%s&local=true", baseURL, videoID, itag)
		}
		if strings.HasPrefix(rawURL, "/") {
			return baseURL + rawURL
		}
		return rawURL
	}

	type audioCand struct {
		proxied string
		direct  string
		score   int
		bytes   int64
	}
	var audioCands []audioCand
	for _, af := range data.AdaptiveFormats {
		if !strings.HasPrefix(strings.ToLower(af.Type), "audio/") {
			continue
		}
		br, _ := strconv.Atoi(af.Bitrate)
		score := br
		if strings.Contains(strings.ToLower(af.Type), "mp4") || strings.EqualFold(af.Container, "m4a") {
			score += 500000
		}
		var est int64
		if clen, _ := strconv.ParseInt(af.CLen, 10, 64); clen > 0 {
			est = clen
		} else if br > 0 && data.LengthSeconds > 0 {
			est = int64(br/8) * int64(data.LengthSeconds)
		}
		direct := strings.TrimSpace(af.URL)
		if strings.HasPrefix(direct, "/") {
			direct = baseURL + direct
		}
		audioCands = append(audioCands, audioCand{
			proxied: proxiedURL(af.URL, af.Itag),
			direct:  direct,
			score:   score,
			bytes:   est,
		})
	}
	sort.SliceStable(audioCands, func(i, j int) bool {
		return audioCands[i].score > audioCands[j].score
	})

	var bestAudioURL string
	var bestAudioBytes int64
	var altAudioURLs []string
	if len(audioCands) > 0 {
		bestAudioURL = audioCands[0].proxied
		bestAudioBytes = audioCands[0].bytes
		// Добавляем запасные варианты: прямой URL (если local=true подвис/затроттлен) и другие аудио-потоки (например opus/251)
		for idx, ac := range audioCands {
			if idx > 0 && ac.proxied != "" && ac.proxied != bestAudioURL {
				altAudioURLs = append(altAudioURLs, ac.proxied)
			}
			if ac.direct != "" && ac.direct != bestAudioURL && strings.HasPrefix(ac.direct, "https://") {
				altAudioURLs = append(altAudioURLs, ac.direct)
			}
			if len(altAudioURLs) >= 5 {
				break
			}
		}
	}

	targetHeights := []int{360, 480, 720, 1080}
	bestByBucket := make(map[int]tgYTQualityOption)
	bestPriority := make(map[int]int)

	// 1. Сначала готовые объединённые formatStreams (обычно 360p / 720p MP4)
	for _, fs := range data.FormatStreams {
		w, h := parseWxH(fs.Size)
		if h <= 0 {
			h = parseQualityLabelHeight(fs.QualityLabel)
		}
		if h <= 0 {
			continue
		}
		effective := h
		if w > 0 && w < h {
			effective = w
		}
		bucket := matchQualityBucket(effective, targetHeights)
		prio := 20
		if strings.EqualFold(fs.Container, "mp4") || strings.Contains(strings.ToLower(fs.Type), "mp4") {
			prio += 10
		}
		if cur, ok := bestPriority[bucket]; !ok || prio > cur {
			bestPriority[bucket] = prio
			bestByBucket[bucket] = tgYTQualityOption{
				Height:         bucket,
				MaxHeight:      h,
				DirectVideoURL: proxiedURL(fs.URL, fs.Itag),
				CombinedStream: true,
			}
		}
	}

	// 2. Адаптивные видеопотоки (480p / 720p / 1080p) + лучшая аудиодорожка
	if bestAudioURL != "" {
		for _, af := range data.AdaptiveFormats {
			if !strings.HasPrefix(strings.ToLower(af.Type), "video/") {
				continue
			}
			w, h := parseWxH(af.Size)
			if h <= 0 {
				h = parseQualityLabelHeight(af.QualityLabel)
			}
			if h <= 0 {
				continue
			}
			effective := h
			if w > 0 && w < h {
				effective = w
			}
			bucket := matchQualityBucket(effective, targetHeights)
			prio := 5
			lowType := strings.ToLower(af.Type)
			if strings.EqualFold(af.Container, "mp4") || strings.Contains(lowType, "mp4") {
				prio += 10
			}
			// Предпочитаем H.264 (avc1) вместо AV1/VP9 для 100% совместимости с Telegram на iOS/Android/Desktop
			if strings.Contains(lowType, "avc1") {
				prio += 25
			}
			var sz int64
			if clen, _ := strconv.ParseInt(af.CLen, 10, 64); clen > 0 {
				sz = clen + bestAudioBytes
			} else if br, _ := strconv.Atoi(af.Bitrate); br > 0 && data.LengthSeconds > 0 {
				sz = int64(br/8)*int64(data.LengthSeconds) + bestAudioBytes
			}

			if cur, ok := bestPriority[bucket]; !ok || prio > cur {
				bestPriority[bucket] = prio
				bestByBucket[bucket] = tgYTQualityOption{
					Height:         bucket,
					MaxHeight:      h,
					EstBytes:       sz,
					DirectVideoURL: proxiedURL(af.URL, af.Itag),
					DirectAudioURL: bestAudioURL,
					CombinedStream: false,
				}
			}
		}
	}

	thumb := ""
	for _, th := range data.VideoThumbnails {
		if th.Quality == "medium" || th.Quality == "high" || thumb == "" {
			if strings.HasPrefix(th.URL, "http") {
				thumb = th.URL
			} else if strings.HasPrefix(th.URL, "/") {
				thumb = baseURL + th.URL
			}
		}
	}

	qualities := sortedQualityOptions(bestByBucket)
	for _, q := range qualities {
		if q.CombinedStream && q.DirectVideoURL != "" {
			if bestAudioURL == "" {
				bestAudioURL = q.DirectVideoURL
			} else if q.DirectVideoURL != bestAudioURL {
				altAudioURLs = append(altAudioURLs, q.DirectVideoURL)
			}
			break
		}
	}
	if bestAudioBytes <= 0 && data.LengthSeconds > 0 {
		bestAudioBytes = int64(data.LengthSeconds) * 20 * 1024
	}
	return &ytMirrorProbeResult{
		Source:        "invidious:" + baseURL,
		Title:         strings.TrimSpace(data.Title),
		Uploader:      strings.TrimSpace(data.Author),
		Duration:      data.LengthSeconds,
		ThumbnailURL:  thumb,
		AudioURL:      bestAudioURL,
		AltAudioURLs:  mergeUniqueURLs(altAudioURLs, nil),
		AudioEstBytes: bestAudioBytes,
		Qualities:     qualities,
	}, nil
}

func parseQualityLabelHeight(label string) int {
	label = strings.ToLower(strings.TrimSpace(label))
	idx := strings.IndexByte(label, 'p')
	if idx > 0 {
		if n, err := strconv.Atoi(label[:idx]); err == nil && n > 0 {
			return n
		}
	}
	return 0
}

func parseWxH(size string) (int, int) {
	parts := strings.Split(strings.ToLower(strings.TrimSpace(size)), "x")
	if len(parts) != 2 {
		return 0, 0
	}
	w, _ := strconv.Atoi(parts[0])
	h, _ := strconv.Atoi(parts[1])
	return w, h
}

func matchQualityBucket(effectiveRes int, targets []int) int {
	for _, th := range targets {
		if effectiveRes <= th+40 {
			return th
		}
	}
	return targets[len(targets)-1]
}

func sortedQualityOptions(m map[int]tgYTQualityOption) []tgYTQualityOption {
	keys := make([]int, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Ints(keys)
	out := make([]tgYTQualityOption, 0, len(keys))
	for _, k := range keys {
		out = append(out, m[k])
	}
	return out
}

// downloadStreamToFile скачивает прямой HTTP-поток с ограничением размера и кастомным User-Agent.
func downloadStreamToFile(ctx context.Context, streamURL, userAgent, destPath string, maxBytes int64) (int64, error) {
	// Если поток HLS (.m3u8) — скачиваем и собираем через ffmpeg
	if strings.Contains(strings.ToLower(streamURL), ".m3u8") {
		ffCtx, cancel := context.WithTimeout(ctx, 3*time.Minute)
		defer cancel()
		args := []string{"-y"}
		if userAgent != "" {
			args = append(args, "-user_agent", userAgent)
		}
		args = append(args, "-i", streamURL, "-c", "copy", destPath)
		if err := exec.CommandContext(ffCtx, "ffmpeg", args...).Run(); err != nil {
			return 0, fmt.Errorf("ffmpeg hls download failed: %w", err)
		}
		fi, err := os.Stat(destPath)
		if err != nil || fi.Size() < 1024 {
			return 0, fmt.Errorf("hls output empty")
		}
		return fi.Size(), nil
	}

	reqCtx, cancel := context.WithTimeout(ctx, 3*time.Minute)
	defer cancel()

	req, err := http.NewRequestWithContext(reqCtx, http.MethodGet, streamURL, nil)
	if err != nil {
		return 0, err
	}
	if strings.TrimSpace(userAgent) != "" {
		req.Header.Set("User-Agent", userAgent)
	} else {
		req.Header.Set("User-Agent", mirrorBrowserUA)
	}

	resp, err := ytStreamDLClient.Do(req)
	if err != nil {
		return 0, err
	}
	defer resp.Body.Close()

	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return 0, fmt.Errorf("mirror HTTP %d", resp.StatusCode)
	}
	if maxBytes > 0 && resp.ContentLength > maxBytes+(maxBytes/20) {
		return 0, fmt.Errorf("max-filesize exceeded: %d bytes", resp.ContentLength)
	}

	f, err := os.Create(destPath)
	if err != nil {
		return 0, err
	}
	defer f.Close()

	limit := maxBytes + (maxBytes / 10) + 1
	if maxBytes <= 0 {
		limit = 2 << 30
	}
	written, err := io.Copy(f, io.LimitReader(resp.Body, limit))
	if err != nil {
		return 0, err
	}
	if written < 1024 {
		return 0, fmt.Errorf("downloaded file too small (%d bytes)", written)
	}
	if maxBytes > 0 && written > maxBytes+(maxBytes/20) {
		return 0, fmt.Errorf("max-filesize exceeded: %d bytes", written)
	}
	if resp.ContentLength > 0 && written != resp.ContentLength {
		return 0, fmt.Errorf("incomplete download: got %d of %d bytes", written, resp.ContentLength)
	}
	return written, nil
}

// downloadFromMirrorOption скачивает выбранное аудио или видео с зеркала (Piped/Invidious)
// и при необходимости склеивает видео+аудио через ffmpeg -c copy.
func downloadFromMirrorOption(
	ctx context.Context,
	tmpDir string,
	isAudio bool,
	audioURL, audioUA string,
	opt *tgYTQualityOption,
	maxBytes int64,
) error {
	clearTempMediaDir(tmpDir)

	if isAudio {
		if audioURL == "" {
			return fmt.Errorf("no mirror audio URL")
		}
		rawPath := filepath.Join(tmpDir, "audio_raw.m4a")
		if _, err := downloadStreamToFile(ctx, audioURL, audioUA, rawPath, maxBytes); err != nil {
			return err
		}
		mp3Path := filepath.Join(tmpDir, "media.mp3")
		ffCtx, cancel := context.WithTimeout(ctx, 2*time.Minute)
		defer cancel()
		cmd := exec.CommandContext(ffCtx, "ffmpeg", "-y", "-i", rawPath, "-vn", "-b:a", "192k", mp3Path)
		if err := cmd.Run(); err != nil {
			// Если ffmpeg не смог/отсутствует — отдаём исходный m4a
			_ = os.Rename(rawPath, filepath.Join(tmpDir, "media.m4a"))
			return nil
		}
		_ = os.Remove(rawPath)
		return nil
	}

	if opt == nil || opt.DirectVideoURL == "" {
		return fmt.Errorf("no mirror video URL")
	}

	if opt.CombinedStream || opt.DirectAudioURL == "" {
		outPath := filepath.Join(tmpDir, "media.mp4")
		_, err := downloadStreamToFile(ctx, opt.DirectVideoURL, opt.UserAgent, outPath, maxBytes)
		return err
	}

	// Раздельные потоки video + audio: качаем оба параллельно и мгновенно склеиваем без перекодирования
	vidPath := filepath.Join(tmpDir, "video_part.mp4")
	audPath := filepath.Join(tmpDir, "audio_part.m4a")
	audUA := opt.AudioUserAgent
	if audUA == "" {
		audUA = opt.UserAgent
	}

	dlCtx, dlCancel := context.WithCancel(ctx)
	var wg sync.WaitGroup
	var vidErr, audErr error
	wg.Add(2)
	go func() {
		defer wg.Done()
		if _, err := downloadStreamToFile(dlCtx, opt.DirectVideoURL, opt.UserAgent, vidPath, maxBytes); err != nil {
			vidErr = err
			dlCancel()
		}
	}()
	go func() {
		defer wg.Done()
		if _, err := downloadStreamToFile(dlCtx, opt.DirectAudioURL, audUA, audPath, maxBytes); err != nil {
			audErr = err
			dlCancel()
		}
	}()
	wg.Wait()
	dlCancel()
	if vidErr != nil {
		return vidErr
	}
	if audErr != nil {
		return audErr
	}

	outPath := filepath.Join(tmpDir, "media.mp4")
	ffCtx, cancel := context.WithTimeout(ctx, 2*time.Minute)
	defer cancel()
	cmd := exec.CommandContext(ffCtx, "ffmpeg",
		"-y",
		"-i", vidPath,
		"-i", audPath,
		"-c", "copy",
		"-movflags", "+faststart",
		outPath,
	)
	if err := cmd.Run(); err != nil {
		// Фоллбэк: если кодек WebM+Opus не влез в MP4 copy, перекодируем аудио в AAC
		cmd2 := exec.CommandContext(ffCtx, "ffmpeg",
			"-y",
			"-i", vidPath,
			"-i", audPath,
			"-c:v", "copy",
			"-c:a", "aac",
			"-movflags", "+faststart",
			outPath,
		)
		if err2 := cmd2.Run(); err2 != nil {
			return fmt.Errorf("ffmpeg mux failed: %v / %v", err, err2)
		}
	}
	_ = os.Remove(vidPath)
	_ = os.Remove(audPath)
	return nil
}
