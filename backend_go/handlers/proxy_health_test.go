package handlers

import (
	"fmt"
	"net/http"
	"testing"

	"musicmatch-backend/db"
)

// resetProxyHealth очищает состояние здоровья прокси между тестами.
func resetProxyHealth() {
	proxyHealthMu.Lock()
	proxyHealthMap = make(map[string]*proxyHealthState)
	proxyHealthMu.Unlock()
	setHarvestedProxies(nil)
}

// TestEvictDeadProxy_RefreshesTransportForEnvConfig проверяет, что при конфигурации прокси
// через ENV (без записи в admin_settings) мёртвый прокси всё равно вытесняется из транспорта
// audioProxyClient, а не продолжает использоваться для скачивания.
func TestEvictDeadProxy_RefreshesTransportForEnvConfig(t *testing.T) {
	const proxy = "http://198.51.100.20:8080"

	resetProxyHealth()
	defer func() {
		resetProxyHealth()
		applyStreamProxyTransport("")
	}()

	// Конфигурируем прокси через ENV, БД-настройка пуста.
	t.Setenv("STREAM_PROXY_URL", proxy)
	_ = db.SetAdminSetting("STREAM_PROXY_URL", "")

	// Применяем прокси в транспорт (как при старте/обновлении).
	applyStreamProxyTransport(proxy)

	if list := getStreamProxyList(); len(list) != 1 || list[0] != proxy {
		t.Fatalf("expected env proxy in active list, got %v", list)
	}

	tr, ok := audioProxyClient.Transport.(*http.Transport)
	if !ok {
		t.Fatalf("audioProxyClient transport is not *http.Transport")
	}
	if u, _ := tr.Proxy(mustReq(t, "https://www.youtube.com/watch?v=dQw4w9WgXcQ")); u == nil || u.Host != "198.51.100.20:8080" {
		t.Fatalf("expected transport to route through env proxy before eviction, got %v", u)
	}

	// Вытесняем мёртвый прокси.
	evictDeadProxy(proxy, "test failure")

	if list := getStreamProxyList(); len(list) != 0 {
		t.Fatalf("expected dead env proxy filtered from active list, got %v", list)
	}
	// Главное: транспорт пересобран и больше НЕ использует мёртвый прокси.
	if u, _ := tr.Proxy(mustReq(t, "https://www.youtube.com/watch?v=dQw4w9WgXcQ")); u != nil {
		t.Fatalf("expected transport to drop dead env proxy after eviction, got %v", u)
	}
}

// TestIsProxyConnectionError_ClassifiesMarkers проверяет разделение сетевых сбоев прокси
// (требуют вытеснения) и обычных таймаутов (достаточно паузы).
func TestIsProxyConnectionError_ClassifiesMarkers(t *testing.T) {
	cases := []struct {
		stderr string
		err    error
		want   bool
	}{
		{"Unable to connect to proxy", nil, true},
		{"407 Proxy Authentication Required", nil, true},
		{"connection refused", nil, true},
		{"no such host", nil, true},
		{"", fmt.Errorf("signal: killed"), false},
		{"context deadline exceeded", nil, false},
		{"timed out", nil, false},
		{"some other error", nil, false},
	}
	for _, c := range cases {
		if got := isProxyConnectionError(c.stderr, c.err); got != c.want {
			t.Fatalf("isProxyConnectionError(%q, %v) = %v, want %v", c.stderr, c.err, got, c.want)
		}
	}
}

// TestReportProxySlow_SetsCooldownNotEviction проверяет, что reportProxySlow ставит прокси
// на паузу, но не удаляет его из активного пула навсегда.
func TestReportProxySlow_SetsCooldownNotEviction(t *testing.T) {
	const proxy = "http://198.51.100.30:3128"

	resetProxyHealth()
	defer resetProxyHealth()

	setHarvestedProxies([]string{proxy})

	if avail := getAvailableYouTubeProxies(); len(avail) != 1 {
		t.Fatalf("expected proxy available before cooldown, got %v", avail)
	}

	reportProxySlow(proxy, "test timeout")

	if avail := getAvailableYouTubeProxies(); len(avail) != 0 {
		t.Fatalf("expected proxy excluded from available during cooldown, got %v", avail)
	}
	// Не помечен мёртвым — остаётся в общем списке.
	if list := getStreamProxyList(); len(list) != 1 {
		t.Fatalf("expected proxy still in active list (not dead), got %v", list)
	}
}

// TestReportProxyConnectionFailure_EvictsAfterTwoFails проверяет, что после двух подряд
// сетевых сбоев прокси вытесняется.
func TestReportProxyConnectionFailure_EvictsAfterTwoFails(t *testing.T) {
	const proxy = "http://198.51.100.40:8080"

	resetProxyHealth()
	defer resetProxyHealth()

	setHarvestedProxies([]string{proxy})

	reportProxyConnectionFailure(proxy, "transient network error", nil)
	if list := getStreamProxyList(); len(list) != 1 {
		t.Fatalf("expected proxy still present after 1 failure, got %v", list)
	}

	reportProxyConnectionFailure(proxy, "transient network error", nil)
	if list := getStreamProxyList(); len(list) != 0 {
		t.Fatalf("expected proxy evicted after 2 failures, got %v", list)
	}
}

func mustReq(t *testing.T, url string) *http.Request {
	t.Helper()
	req, err := http.NewRequest(http.MethodGet, url, nil)
	if err != nil {
		t.Fatalf("failed to build request: %v", err)
	}
	return req
}
