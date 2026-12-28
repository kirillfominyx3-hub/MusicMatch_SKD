package handlers

import (
	"context"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

func TestParseProxyScrapeLines(t *testing.T) {
	raw := "1.2.3.4:8080\nhttp://1.2.3.4:8080\ninvalid-line\n5.6.7.8:3128\n9.10.11.12:80\n"
	got := parseProxyScrapeLines(raw, 2)
	if len(got) != 2 {
		t.Fatalf("expected 2 deduplicated proxies capped by limit, got %d: %v", len(got), got)
	}
	if got[0] != "http://1.2.3.4:8080" || got[1] != "http://5.6.7.8:3128" {
		t.Fatalf("unexpected parsed proxies: %v", got)
	}
}

func TestHarvestedProxyPoolIntegrationAndEviction(t *testing.T) {
	cleanup := setupTelegramTestDB(t)
	defer cleanup()

	t.Setenv("STREAM_PROXY_URL", "")
	setHarvestedProxies(nil)
	proxyHealthMu.Lock()
	proxyHealthMap = make(map[string]*proxyHealthState)
	proxyHealthMu.Unlock()

	setHarvestedProxies([]string{"http://198.51.100.10:8080", "http://198.51.100.11:3128"})
	if !isHarvestedProxy("http://198.51.100.10:8080") {
		t.Fatalf("expected isHarvestedProxy to return true")
	}

	avail := getAvailableYouTubeProxies()
	if len(avail) != 2 {
		t.Fatalf("expected 2 harvested proxies available, got %d: %v", len(avail), avail)
	}

	evictDeadProxy("http://198.51.100.10:8080", "test failure")
	if isHarvestedProxy("http://198.51.100.10:8080") {
		t.Fatalf("expected evicted proxy removed from harvested set")
	}
	availAfter := getAvailableYouTubeProxies()
	if len(availAfter) != 1 || availAfter[0] != "http://198.51.100.11:3128" {
		t.Fatalf("expected only remaining healthy proxy, got %v", availAfter)
	}
}

func TestProbeYouTubeThroughProxy(t *testing.T) {
	// Эмулируем HTTP-прокси, который проксирует ответ oEmbed YouTube
	fakeProxy := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"title":"Rick Astley - Never Gonna Give You Up"}`))
	}))
	defer fakeProxy.Close()

	parsed, _ := url.Parse(fakeProxy.URL)
	lat, err := probeYouTubeThroughProxy(context.Background(), "http://"+parsed.Host, "http://youtube.test/oembed")
	if err != nil {
		t.Fatalf("expected proxy probe to succeed, got %v", err)
	}
	if lat < 0 {
		t.Fatalf("unexpected negative latency: %v", lat)
	}
}

func TestProbeYouTubeWatchPageThroughProxy_LargeHTMLAndBotCheck(t *testing.T) {
	origTarget := harvesterWatchTarget
	harvesterWatchTarget = "http://youtube.test/watch?v=dQw4w9WgXcQ"
	defer func() { harvesterWatchTarget = origTarget }()

	// 1. Маркер ytInitialPlayerResponse находится после первых 300 КБ — раньше обрезался LimitReader(256KB).
	largeOK := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(strings.Repeat("x", 300*1024) + " var ytInitialPlayerResponse = {};"))
	}))
	defer largeOK.Close()

	p1, _ := url.Parse(largeOK.URL)
	if _, err := probeYouTubeWatchPageThroughProxy(context.Background(), "http://"+p1.Host); err != nil {
		t.Fatalf("expected large valid watch page to pass, got %v", err)
	}

	// 2. Страница с anti-bot проверкой должна отклоняться.
	botPage := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("Sign in to confirm you're not a bot ytInitialPlayerResponse"))
	}))
	defer botPage.Close()

	p2, _ := url.Parse(botPage.URL)
	if _, err := probeYouTubeWatchPageThroughProxy(context.Background(), "http://"+p2.Host); err == nil {
		t.Fatalf("expected bot-check watch page to be rejected")
	}
}
