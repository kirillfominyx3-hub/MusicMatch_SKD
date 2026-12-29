package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"math/rand"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"musicmatch-backend/db"
)

const (
	proxyHarvesterInterval     = 10 * time.Minute
	proxyHarvesterFastInterval = 2 * time.Minute
	proxyHarvesterMinPoolGoal  = 10
	proxyHarvesterDBKey        = "HARVESTED_YOUTUBE_PROXIES"
	// Первый (быстрый) тест: лёгкий oEmbed YouTube. 2.5с отсекает медленные прокси уже на входе.
	proxyHarvesterCheckTO = 2500 * time.Millisecond
	// Второй (строгий) тест: страница просмотра. Только для финалистов, прошедших oEmbed.
	proxyHarvesterWatchTO = 4500 * time.Millisecond
)

var (
	proxyHarvesterMaxCands       = envInt("PROXY_HARVEST_CANDIDATES", 720)
	proxyHarvesterMaxKept        = envInt("PROXY_HARVEST_KEEP", 40)
	proxyHarvesterConcurrency    = envInt("PROXY_HARVEST_CONCURRENCY", 96)
	proxyHarvesterWatchFinalists = envInt("PROXY_HARVEST_WATCH_FINALISTS", 50)
)

func envInt(key string, def int) int {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		if n, err := strconv.Atoi(v); err == nil && n > 0 {
			return n
		}
	}
	return def
}

var (
	// proxyScrapeURLs — источники бесплатных HTTP/HTTPS-прокси. Чем больше независимых источников,
	// тем больше пул кандидатов и выше шанс найти рабочие YouTube-прокси.
	proxyScrapeURLs = []string{
		// ProxyScrape (агрегатор, отдаёт текст ip:port) — только ssl=yes (поддержка HTTPS CONNECT для YouTube) и быстрый timeout
		"https://api.proxyscrape.com/v2/?request=displayproxies&protocol=http&timeout=2500&country=all&ssl=yes&anonymity=all",
		"https://api.proxyscrape.com/v4/free-proxy-list/get?request=displayproxies&protocol=http&proxy_format=ipport&format=text&timeout=2500",
		// FreeProxyList
		"https://free-proxy-list.net/",
		"https://www.freeproxylists.net/?pr=http",
		// GeoNode
		"https://proxy.geonode.com/proxy-list/http?countryCode=all&anonymityLevel=all",
		// TheSpeedX
		"https://raw.githubusercontent.com/TheSpeedX/PROXY-List/master/http.txt",
		// monosans / proxifly сборные списки
		"https://raw.githubusercontent.com/monosans/proxy-list/main/proxies_anonymous/http.txt",
		"https://raw.githubusercontent.com/proxifly/free-proxy-list/main/proxies/protocols/http/data.txt",
		// Multiproxy
		"https://multiproxy.org/txt_all/proxy.txt",
		// ProxyNova (HTML, парсится регуляркой по ip:port)
		"https://www.proxy-list.download/HTTP",
	}

	proxyHostPortRegex = regexp.MustCompile(`^(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}):(\d{2,5})$`)

	// ipv4PrivateOrReserved отбраковывает приватные/служебные адреса, которыми завалены
	// «сырые» GitHub-списки (они почти никогда не работают как публичные прокси).
	// ВНИМАНИЕ: диапазоны TEST-NET (192.0.2.0/24, 198.51.100.0/24, 203.0.113.0/24) здесь НЕ
	// исключаются — они активно используются в тестах как канареечные адреса прокси.
	ipv4PrivateOrReserved = regexp.MustCompile(`^(10\.|127\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|0\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.|169\.254\.|192\.0\.0\.|198\.1[89]\.|22[4-9]\.|2[3-5]\d\.)`)

	harvestedProxiesMu   sync.RWMutex
	harvestedProxies     []string
	harvestedProxySet    = make(map[string]bool)
	harvesterTestTarget  = "https://www.youtube.com/oembed?url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3DdQw4w9WgXcQ&format=json"
	harvesterWatchTarget = "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
)

// parseProxyScrapeLines извлекает уникальные http://ip:port из текста/JSON/HTML ответа источника.
// Поддерживает форматы: "ip:port", "http://ip:port", JSON GeoNode ({"proxy_list":[{"host","port"}]}),
// плоский JSON-массив объектов {host,port} и произвольный HTML (FreeProxyList и т.п.).
func parseProxyScrapeLines(body string, limit int) []string {
	if limit <= 0 {
		limit = proxyHarvesterMaxCands
	}
	seen := make(map[string]bool)
	var out []string
	add := func(host, port string) bool {
		if len(out) >= limit {
			return false
		}
		p, err := strconv.Atoi(port)
		if err != nil || p < 1 || p > 65535 {
			return true
		}
		if !validPublicIPv4(host) {
			return true
		}
		full := "http://" + host + ":" + port
		if seen[full] {
			return true
		}
		seen[full] = true
		out = append(out, full)
		return true
	}

	trimmed := strings.TrimSpace(body)

	// 1) JSON-источники (GeoNode, агрегаторы вида [{"proxy_list":[{"host","port"}]}] или [{host,port}]).
	// Сначала пробуем распарсить тело как JSON; если это не он — переходим к текстовому режиму.
	looksLikeJSON := strings.HasPrefix(trimmed, "{") || strings.HasPrefix(trimmed, "[")
	if looksLikeJSON {
		var gn struct {
			ProxyList []struct {
				Host string `json:"host"`
				Port string `json:"port"`
			} `json:"proxy_list"`
		}
		if err := json.Unmarshal([]byte(trimmed), &gn); err == nil && len(gn.ProxyList) > 0 {
			for _, p := range gn.ProxyList {
				if !add(p.Host, p.Port) {
					return out
				}
			}
			return out
		}
		var arr []struct {
			Host      string `json:"host"`
			Port      string `json:"port"`
			ProxyIP   string `json:"proxy_ip"`
			ProxyPort string `json:"proxy_port"`
		}
		if err := json.Unmarshal([]byte(trimmed), &arr); err == nil && len(arr) > 0 {
			for _, p := range arr {
				host, port := p.Host, p.Port
				if host == "" {
					host, port = p.ProxyIP, p.ProxyPort
				}
				if !add(host, port) {
					return out
				}
			}
			if len(out) > 0 {
				return out
			}
		}
	}

	// 2) Текстовые строки вида ip:port (в т.ч. с префиксом http://).
	for _, rawLine := range strings.Split(body, "\n") {
		line := strings.TrimSpace(rawLine)
		if line == "" {
			continue
		}
		line = strings.TrimPrefix(line, "http://")
		line = strings.TrimPrefix(line, "https://")
		if m := proxyHostPortRegex.FindStringSubmatch(line); m != nil {
			if !add(m[1], m[2]) {
				return out
			}
		}
	}

	// 3) Fallback для HTML-страниц и смешанных форматов: ищем все вхождения ip:port регекспом
	// по всему тексту. Для JSON-ответов этот шаг пропускаем (внутри JSON не должно «голых» ip:port).
	if len(out) == 0 && !looksLikeJSON {
		re := regexp.MustCompile(`\b(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}):(\d{2,5})\b`)
		for _, m := range re.FindAllStringSubmatch(body, -1) {
			if !add(m[1], m[2]) {
				break
			}
		}
	}
	return out
}

func validPublicIPv4(host string) bool {
	if ipv4PrivateOrReserved.MatchString(host) {
		return false
	}
	for _, part := range strings.Split(host, ".") {
		n, err := strconv.Atoi(part)
		if err != nil || n < 0 || n > 255 {
			return false
		}
	}
	return true
}

func saveHarvestedProxiesToDB(proxies []string) {
	if data, err := json.Marshal(proxies); err == nil {
		_ = db.SetAdminSetting(proxyHarvesterDBKey, string(data))
	}
}

func loadHarvestedProxiesFromDB() int {
	raw := strings.TrimSpace(db.GetAdminSetting(proxyHarvesterDBKey))
	if raw == "" {
		return 0
	}
	var saved []string
	if err := json.Unmarshal([]byte(raw), &saved); err != nil || len(saved) == 0 {
		return 0
	}
	clean := make([]string, 0, len(saved))
	seen := make(map[string]bool, len(saved))
	for _, p := range saved {
		p = strings.TrimSpace(p)
		if p == "" || seen[p] {
			continue
		}
		seen[p] = true
		clean = append(clean, p)
		if len(clean) >= proxyHarvesterMaxKept {
			break
		}
	}
	setHarvestedProxies(clean)
	return len(clean)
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

// mergeHarvestedProxies объединяет свежепроверенные прокси с уже имеющимися живыми
// (не помеченными как dead), чтобы пул накапливался до proxyHarvesterMaxKept,
// а не обнулялся каждые 10 минут.
func mergeHarvestedProxies(fresh []string) int {
	harvestedProxiesMu.Lock()
	seen := make(map[string]bool, len(fresh)+len(harvestedProxies))
	merged := make([]string, 0, proxyHarvesterMaxKept)

	// 1. Свежие проверенные прокси идут первыми (отсортированы по скорости).
	for _, p := range fresh {
		if p == "" || seen[p] {
			continue
		}
		seen[p] = true
		merged = append(merged, p)
		if len(merged) >= proxyHarvesterMaxKept {
			break
		}
	}
	// 2. Добиваем пул старыми живыми прокси, которые не ушли в dead.
	if len(merged) < proxyHarvesterMaxKept {
		proxyHealthMu.RLock()
		for _, p := range harvestedProxies {
			if p == "" || seen[p] {
				continue
			}
			if h := proxyHealthMap[p]; h != nil && h.dead {
				continue
			}
			seen[p] = true
			merged = append(merged, p)
			if len(merged) >= proxyHarvesterMaxKept {
				break
			}
		}
		proxyHealthMu.RUnlock()
	}

	harvestedProxies = merged
	newSet := make(map[string]bool, len(merged))
	for _, p := range merged {
		newSet[p] = true
	}
	harvestedProxySet = newSet
	harvestedProxiesMu.Unlock()

	saveHarvestedProxiesToDB(merged)
	return len(merged)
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
	if !harvestedProxySet[proxyURL] {
		harvestedProxiesMu.Unlock()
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
	snapshot := append([]string(nil), kept...)
	harvestedProxiesMu.Unlock()
	saveHarvestedProxiesToDB(snapshot)
}

// fetchProxyScrapeCandidates параллельно скачивает ВСЕ источники прокси и объединяет кандидатов
// (раньше использовался только первый успешный источник — поэтому их было «слишком мало»).
func fetchProxyScrapeCandidates(ctx context.Context) []string {
	client := &http.Client{Timeout: 6 * time.Second}

	type srcResult struct {
		cands []string
	}
	results := make(chan srcResult, len(proxyScrapeURLs))
	var wg sync.WaitGroup

	for _, srcURL := range proxyScrapeURLs {
		wg.Add(1)
		go func(u string) {
			defer wg.Done()
			reqCtx, cancel := context.WithTimeout(ctx, 6*time.Second)
			defer cancel()
			req, err := http.NewRequestWithContext(reqCtx, http.MethodGet, u, nil)
			if err != nil {
				return
			}
			req.Header.Set("User-Agent", mirrorBrowserUA)
			resp, err := client.Do(req)
			if err != nil {
				return
			}
			bodyBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 2*1024*1024))
			resp.Body.Close()
			if resp.StatusCode != http.StatusOK || len(bodyBytes) == 0 {
				return
			}
			// От каждого источника берём пропорционально с запасом, чтобы пул был разнообразным.
			perSourceLimit := proxyHarvesterMaxCands/len(proxyScrapeURLs) + 40
			results <- srcResult{cands: parseProxyScrapeLines(string(bodyBytes), perSourceLimit)}
		}(srcURL)
	}
	wg.Wait()
	close(results)

	seen := make(map[string]bool)
	var out []string
	for r := range results {
		for _, p := range r.cands {
			if seen[p] {
				continue
			}
			seen[p] = true
			out = append(out, p)
			if len(out) >= proxyHarvesterMaxCands {
				return out
			}
		}
	}
	return out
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
func probeYouTubeWatchPageThroughProxy(ctx context.Context, proxyURL string) (time.Duration, error) {
	parsedProxy, err := url.Parse(proxyURL)
	if err != nil {
		return 0, err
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
		return 0, err
	}
	req.Header.Set("User-Agent", mirrorBrowserUA)
	// Обходим EU cookie consent (consent.youtube.com), чтобы получать реальный HTML видео.
	req.Header.Set("Cookie", "CONSENT=YES+cb.20210328-17-p0.en+FX+999; SOCS=CAI")
	req.Header.Set("Accept-Language", "en-US,en;q=0.9")

	started := time.Now()
	resp, err := client.Do(req)
	if err != nil {
		return 0, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return 0, fmt.Errorf("status %d", resp.StatusCode)
	}
	// YouTube watch page весит ~700-1200 КБ; ytInitialPlayerResponse часто находится после первых 256 КБ.
	body, err := io.ReadAll(io.LimitReader(resp.Body, 1536*1024))
	if err != nil {
		return 0, err
	}
	if bytes.Contains(body, []byte("Sign in to confirm")) && bytes.Contains(body, []byte("not a bot")) {
		return 0, fmt.Errorf("youtube bot check")
	}
	if !bytes.Contains(body, []byte("ytInitialPlayerResponse")) && !bytes.Contains(body, []byte("videoDetails")) {
		return 0, fmt.Errorf("watch page marker missing")
	}
	return time.Since(started), nil
}

type checkedProxyCandidate struct {
	proxyURL     string
	latency      time.Duration
	watchLatency time.Duration
}

// harvestAndValidateProxies скачивает кандидатов со ВСЕХ источников, проверяет их в 64 потока
// на реальный доступ к YouTube (быстрый oEmbed-тест) и сохраняет до N самых быстрых.
// Дорогой watch-page тест выполняется только для небольшого числа финалистов — так проверка
// всей партии занимает секунды, а не минуты.
func harvestAndValidateProxies(ctx context.Context) int {
	started := time.Now()
	cands := fetchProxyScrapeCandidates(ctx)
	if len(cands) == 0 {
		return 0
	}

	// Перемешиваем, чтобы при большом числе кандидатов проверять случайную, а не всегда
	// одну и ту же верхнюю часть списков источников.
	rand.Shuffle(len(cands), func(i, j int) { cands[i], cands[j] = cands[j], cands[i] })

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

	// Строгий второй тест (реальная страница просмотра YouTube) — только для самых быстрых
	// финалистов. Остальные отсеиваются по одному лишь таймауту/ошибке без лишней нагрузки.
	finalists := alive
	if len(finalists) > proxyHarvesterWatchFinalists {
		finalists = finalists[:proxyHarvesterWatchFinalists]
	}
	verified := make([]checkedProxyCandidate, 0, len(finalists))
	var vwg sync.WaitGroup
	vmu := sync.Mutex{}
	var botBlocked, watchFailed int32
	for _, f := range finalists {
		vwg.Add(1)
		go func(c checkedProxyCandidate) {
			defer vwg.Done()
			wLat, wpErr := probeYouTubeWatchPageThroughProxy(ctx, c.proxyURL)
			if wpErr != nil {
				vmu.Lock()
				if strings.Contains(wpErr.Error(), "bot check") {
					botBlocked++
				} else {
					watchFailed++
				}
				vmu.Unlock()
				return
			}
			c.watchLatency = wLat
			vmu.Lock()
			verified = append(verified, c)
			vmu.Unlock()
		}(f)
	}
	vwg.Wait()

	// Сортируем по реальной суммарной задержке (oEmbed + watch page), чтобы самые быстрые прокси всегда были первыми.
	sort.Slice(verified, func(i, j int) bool {
		return (verified[i].latency + verified[i].watchLatency) < (verified[j].latency + verified[j].watchLatency)
	})
	if len(verified) > proxyHarvesterMaxKept {
		verified = verified[:proxyHarvesterMaxKept]
	}

	kept := make([]string, 0, len(verified))
	for _, a := range verified {
		kept = append(kept, a.proxyURL)
	}
	totalPool := mergeHarvestedProxies(kept)

	took := time.Since(started).Round(time.Millisecond)
	if len(kept) > 0 {
		log.Printf("[ProxyHarvester] Источников: %d, проверено %d за %s (oEmbed OK=%d, финалистов=%d, bot=%d, watchErr=%d) -> найдено %d новых, всего в пуле %d рабочих (лучший: %s, oEmbed=%s, watch=%s)",
			len(proxyScrapeURLs), len(cands), took, len(alive), len(finalists), botBlocked, watchFailed, len(kept), totalPool, maskProxyHost(kept[0]), verified[0].latency.Round(time.Millisecond), verified[0].watchLatency.Round(time.Millisecond))
	} else {
		log.Printf("[ProxyHarvester] Проверено %d прокси за %s (oEmbed OK=%d, финалистов=%d, bot=%d, watchErr=%d) -> новых не найдено, всего в пуле %d рабочих",
			len(cands), took, len(alive), len(finalists), botBlocked, watchFailed, totalPool)
	}
	return totalPool
}

var (
	harvesterRefreshCh = make(chan struct{}, 1)
	harvesterOnce      sync.Once
)

// TriggerProxyHarvest неблокируемо просит харверстер выполнить внеочередную проверку пула
// (например, из админ-панели, когда рабочих прокси стало мало).
func TriggerProxyHarvest() {
	select {
	case harvesterRefreshCh <- struct{}{}:
	default:
	}
}

// StartProxyHarvester периодически в фоне обновляет пул проверенных публичных прокси.
func StartProxyHarvester(ctx context.Context) {
	// Выключен по умолчанию, чтобы облачные хостинги (Railway/Render) не принимали
	// массовую проверку публичных прокси-списков за сканирование портов (network abuse).
	// Для ручного включения задайте PROXY_HARVESTER_ENABLED=true.
	if !strings.EqualFold(strings.TrimSpace(os.Getenv("PROXY_HARVESTER_ENABLED")), "true") {
		log.Printf("[ProxyHarvester] Отключён по умолчанию (включается через PROXY_HARVESTER_ENABLED=true)")
		return
	}
	harvesterOnce.Do(func() {
		go func() {
			if loaded := loadHarvestedProxiesFromDB(); loaded > 0 {
				log.Printf("[ProxyHarvester] Загружено %d сохранённых прокси из SQLite", loaded)
			}
			select {
			case <-time.After(5 * time.Second):
			case <-harvesterRefreshCh:
			case <-ctx.Done():
				return
			}

			nextDelay := func(poolSize int) time.Duration {
				if poolSize < proxyHarvesterMinPoolGoal {
					return proxyHarvesterFastInterval
				}
				return proxyHarvesterInterval
			}

			poolSize := harvestAndValidateProxies(ctx)
			timer := time.NewTimer(nextDelay(poolSize))
			defer timer.Stop()
			for {
				select {
				case <-timer.C:
					poolSize = harvestAndValidateProxies(ctx)
					timer.Reset(nextDelay(poolSize))
				case <-harvesterRefreshCh:
					// Внеочередная проверка по запросу админа.
					poolSize = harvestAndValidateProxies(ctx)
					timer.Reset(nextDelay(poolSize))
				case <-ctx.Done():
					return
				}
			}
		}()
	})
}
