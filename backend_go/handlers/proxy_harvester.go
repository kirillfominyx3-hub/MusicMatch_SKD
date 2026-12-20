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
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"
)

const (
	proxyHarvesterInterval    = 20 * time.Minute
	proxyHarvesterMaxCands    = 45
	proxyHarvesterMaxKept     = 8
	proxyHarvesterConcurrency = 10
	proxyHarvesterCheckTO     = 4 * time.Second
	proxyHarvesterWatchTO     = 6 * time.Second
)

var (
	proxyScrapeURLs = []string{
		"https://api.proxyscrape.com/v2/?request=displayproxies&protocol=http&timeout=3000&country=all&ssl=yes&anonymity=all",
		"https://api.proxyscrape.com/v4/free-proxy-list/get?request=displayproxies&protocol=http&proxy_format=ipport&format=text&timeout=3000",
	}

	proxyHostPortRegex = regexp.MustCompile(`^(\d{1,3}\.){3}\d{1,3}:\d{2,5}$`)

	harvestedProxiesMu   sync.RWMutex
	harvestedProxies     []string
	harvestedProxySet    = make(map[string]bool)
	harvesterTestTarget  = "https://www.youtube.com/oembed?url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3DdQw4w9WgXcQ&format=json"
	harvesterWatchTarget = "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
)

// parseProxyScrapeLines извлекает уникальные http://ip:port из текстового ответа ProxyScrape.
func parseProxyScrapeLines(body string, limit int) []string {
	if limit <= 0 {
		limit = proxyHarvesterMaxCands
	}
	seen := make(map[string]bool)
	var out []string
	for _, rawLine := range strings.Split(body, "\n") {
		line := strings.TrimSpace(rawLine)
		if line == "" {
			continue
		}
		line = strings.TrimPrefix(line, "http://")
		line = strings.TrimPrefix(line, "https://")
		if !proxyHostPortRegex.MatchString(line) {
			continue
		}
		full := "http://" + line
		if seen[full] {
			continue
		}
		seen[full] = true
		out = append(out, full)
		if len(out) >= limit {
			break
		}
	}
	return out
}

func setHarvestedProxies(proxies []string) {
	harvestedProxiesMu.Lock()
	harvestedProxies = append([]string(nil), proxies...)
	newSet := make(map[string]bool, len(proxies))
	for _, p := range proxies {
		newSet[p] = true
	}
	harvestedProxySet = newSet
	harvestedProxiesMu.Unlock()
}

func getHarvestedYouTubeProxies() []string {
	harvestedProxiesMu.RLock()
	defer harvestedProxiesMu.RUnlock()
	if len(harvestedProxies) == 0 {
		return nil
	}
	out := make([]string, len(harvestedProxies))
	copy(out, harvestedProxies)
	return out
}

func isHarvestedProxy(proxyURL string) bool {
	if proxyURL == "" {
		return false
	}
	harvestedProxiesMu.RLock()
	ok := harvestedProxySet[proxyURL]
	harvestedProxiesMu.RUnlock()
	return ok
}

func removeHarvestedProxy(proxyURL string) {
	if proxyURL == "" {
		return
	}
	harvestedProxiesMu.Lock()
	defer harvestedProxiesMu.Unlock()
	if !harvestedProxySet[proxyURL] {
		return
	}
	delete(harvestedProxySet, proxyURL)
	kept := harvestedProxies[:0]
	for _, p := range harvestedProxies {
		if p != proxyURL {
			kept = append(kept, p)
		}
	}
	harvestedProxies = kept
}

func fetchProxyScrapeCandidates(ctx context.Context) []string {
	client := &http.Client{Timeout: 8 * time.Second}
	for _, srcURL := range proxyScrapeURLs {
		reqCtx, cancel := context.WithTimeout(ctx, 8*time.Second)
		req, err := http.NewRequestWithContext(reqCtx, http.MethodGet, srcURL, nil)
		if err != nil {
			cancel()
			continue
		}
		req.Header.Set("User-Agent", mirrorBrowserUA)
		resp, err := client.Do(req)
		if err != nil {
			cancel()
			continue
		}
		bodyBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 512*1024))
		resp.Body.Close()
		cancel()
		if resp.StatusCode != http.StatusOK || len(bodyBytes) == 0 {
			continue
		}
		cands := parseProxyScrapeLines(string(bodyBytes), proxyHarvesterMaxCands)
		if len(cands) > 0 {
			return cands
		}
	}
	return nil
}

// probeYouTubeThroughProxy проверяет, что прокси быстро и без капчи отдаёт YouTube oEmbed JSON.
func probeYouTubeThroughProxy(ctx context.Context, proxyURL string, targetURL string) (time.Duration, error) {
	parsedProxy, err := url.Parse(proxyURL)
	if err != nil {
		return 0, err
	}
	transport := &http.Transport{
		Proxy:               http.ProxyURL(parsedProxy),
		TLSHandshakeTimeout: proxyHarvesterCheckTO,
		DisableKeepAlives:   true,
	}
	defer transport.CloseIdleConnections()

	client := &http.Client{
		Transport: transport,
		Timeout:   proxyHarvesterCheckTO,
	}

	reqCtx, cancel := context.WithTimeout(ctx, proxyHarvesterCheckTO)
	defer cancel()

	req, err := http.NewRequestWithContext(reqCtx, http.MethodGet, targetURL, nil)
	if err != nil {
		return 0, err
	}
	req.Header.Set("User-Agent", mirrorBrowserUA)

	started := time.Now()
	resp, err := client.Do(req)
	if err != nil {
		return 0, err
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return 0, fmt.Errorf("status %d", resp.StatusCode)
	}
	var payload struct {
		Title string `json:"title"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 32*1024)).Decode(&payload); err != nil {
		return 0, err
	}
	if strings.TrimSpace(payload.Title) == "" {
		return 0, fmt.Errorf("empty oembed title")
	}
	return time.Since(started), nil
}

// probeYouTubeWatchPageThroughProxy — второй, более строгий тест прокси: реальная HTML-страница
// просмотра YouTube с проверкой маркера ytInitialPlayerResponse. Отсеивает прокси, которые
// отдают только лёгкий oEmbed, но не способны получить реальный контент/поток.
func probeYouTubeWatchPageThroughProxy(ctx context.Context, proxyURL string) error {
	parsedProxy, err := url.Parse(proxyURL)
	if err != nil {
		return err
	}
	transport := &http.Transport{
		Proxy:               http.ProxyURL(parsedProxy),
		TLSHandshakeTimeout: proxyHarvesterWatchTO,
		DisableKeepAlives:   true,
	}
	defer transport.CloseIdleConnections()

	client := &http.Client{
		Transport: transport,
		Timeout:   proxyHarvesterWatchTO,
	}

	reqCtx, cancel := context.WithTimeout(ctx, proxyHarvesterWatchTO)
	defer cancel()

	req, err := http.NewRequestWithContext(reqCtx, http.MethodGet, harvesterWatchTarget, nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", mirrorBrowserUA)

	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("status %d", resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, 256*1024))
	if err != nil {
		return err
	}
	if !bytes.Contains(body, []byte("ytInitialPlayerResponse")) && !bytes.Contains(body, []byte("videoDetails")) {
		return fmt.Errorf("watch page marker missing")
	}
	return nil
}

type checkedProxyCandidate struct {
	proxyURL string
	latency  time.Duration
}

// harvestAndValidateProxies скачивает кандидатов с ProxyScrape, проверяет их в 10 потоков
// на реальный доступ к YouTube и сохраняет до 8 самых быстрых прокси.
func harvestAndValidateProxies(ctx context.Context) int {
	cands := fetchProxyScrapeCandidates(ctx)
	if len(cands) == 0 {
		return 0
	}

	results := make(chan checkedProxyCandidate, len(cands))
	sem := make(chan struct{}, proxyHarvesterConcurrency)
	var wg sync.WaitGroup

	for _, p := range cands {
		if ctx.Err() != nil {
			break
		}
		// Пропускаем уже помеченные как dead в этой сессии
		proxyHealthMu.RLock()
		isDead := proxyHealthMap[p] != nil && proxyHealthMap[p].dead
		proxyHealthMu.RUnlock()
		if isDead {
			continue
		}

		wg.Add(1)
		go func(proxyAddr string) {
			defer wg.Done()
			select {
			case sem <- struct{}{}:
			case <-ctx.Done():
				return
			}
			defer func() { <-sem }()

			lat, err := probeYouTubeThroughProxy(ctx, proxyAddr, harvesterTestTarget)
			if err != nil {
				return
			}
			// Второй, более строгий тест: реальная страница просмотра YouTube (HTML).
			// Отсеивает прокси, которые отдают только лёгкий oEmbed, но не реальный контент.
			if wpErr := probeYouTubeWatchPageThroughProxy(ctx, proxyAddr); wpErr != nil {
				return
			}
			results <- checkedProxyCandidate{proxyURL: proxyAddr, latency: lat}
		}(p)
	}

	wg.Wait()
	close(results)

	var alive []checkedProxyCandidate
	for r := range results {
		alive = append(alive, r)
	}
	sort.Slice(alive, func(i, j int) bool {
		return alive[i].latency < alive[j].latency
	})
	if len(alive) > proxyHarvesterMaxKept {
		alive = alive[:proxyHarvesterMaxKept]
	}

	kept := make([]string, 0, len(alive))
	for _, a := range alive {
		kept = append(kept, a.proxyURL)
	}
	setHarvestedProxies(kept)

	if len(kept) > 0 {
		log.Printf("[ProxyHarvester] Проверено %d прокси -> в пул добавлено %d рабочих (лучший: %s, %s)",
			len(cands), len(kept), maskProxyHost(kept[0]), alive[0].latency.Round(time.Millisecond))
	} else {
		log.Printf("[ProxyHarvester] Проверено %d прокси -> рабочих YouTube-прокси не найдено", len(cands))
	}
	return len(kept)
}

// StartProxyHarvester периодически в фоне обновляет пул проверенных публичных прокси.
func StartProxyHarvester(ctx context.Context) {
	if strings.EqualFold(strings.TrimSpace(os.Getenv("PROXY_HARVESTER_ENABLED")), "false") {
		return
	}
	go func() {
		select {
		case <-time.After(12 * time.Second):
		case <-ctx.Done():
			return
		}
		harvestAndValidateProxies(ctx)

		ticker := time.NewTicker(proxyHarvesterInterval)
		defer ticker.Stop()
		for {
			select {
			case <-ticker.C:
				harvestAndValidateProxies(ctx)
			case <-ctx.Done():
				return
			}
		}
	}()
}
