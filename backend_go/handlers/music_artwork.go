package handlers

import (
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
)

const (
	artworkMaxBytes = 2 * 1024 * 1024
	artworkCacheMax = 400
	artworkCacheTTL = 6 * time.Hour
)

type cachedArtwork struct {
	data        []byte
	contentType string
	expiresAt   time.Time
}

var (
	artworkCacheMu sync.RWMutex
	artworkCache   = make(map[string]cachedArtwork)
	artworkClient = &http.Client{
		Timeout: 8 * time.Second,
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			if len(via) >= 5 {
				return fmt.Errorf("too many redirects")
			}
			if _, ok := isAllowedArtworkURL(req.URL.String()); !ok {
				return fmt.Errorf("disallowed artwork redirect")
			}
			return nil
		},
	}
)

var allowedArtworkHosts = map[string]bool{
	"i1.sndcdn.com":             true,
	"i2.sndcdn.com":             true,
	"i3.sndcdn.com":             true,
	"i4.sndcdn.com":             true,
	"a1.sndcdn.com":             true,
	"i.ytimg.com":               true,
	"yt3.googleusercontent.com": true,
	"lh3.googleusercontent.com": true,
	"i.scdn.co":                 true,
}

func isAllowedArtworkURL(raw string) (*url.URL, bool) {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || u.Scheme != "https" || u.Host == "" {
		return nil, false
	}
	host := strings.ToLower(u.Hostname())
	return u, allowedArtworkHosts[host]
}

// MusicArtworkHandler проксирует обложки треков с CDN (например SoundCloud i1.sndcdn.com)
// с корректными CORS-заголовками для Flutter Web и обходом сетевых блокировок у клиента.
func MusicArtworkHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}

	rawURL := strings.TrimSpace(r.URL.Query().Get("url"))
	parsed, ok := isAllowedArtworkURL(rawURL)
	if !ok {
		http.Error(w, "Invalid or disallowed artwork url", http.StatusBadRequest)
		return
	}
	target := parsed.String()

	now := time.Now()
	artworkCacheMu.RLock()
	cached, found := artworkCache[target]
	artworkCacheMu.RUnlock()
	if found && now.Before(cached.expiresAt) {
		w.Header().Set("Content-Type", cached.contentType)
		w.Header().Set("Cache-Control", "public, max-age=86400")
		w.Header().Set("Access-Control-Allow-Origin", "*")
		if r.Method == http.MethodHead {
			w.WriteHeader(http.StatusOK)
			return
		}
		_, _ = w.Write(cached.data)
		return
	}

	req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, target, nil)
	if err != nil {
		http.Error(w, "Bad request", http.StatusBadRequest)
		return
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (compatible; MusicMatch/1.0)")

	resp, err := artworkClient.Do(req)
	if err != nil {
		http.Error(w, "Upstream artwork fetch failed", http.StatusBadGateway)
		return
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		http.Error(w, "Upstream artwork error", http.StatusBadGateway)
		return
	}

	body, err := io.ReadAll(io.LimitReader(resp.Body, artworkMaxBytes+1))
	if err != nil || len(body) == 0 || len(body) > artworkMaxBytes {
		http.Error(w, "Invalid artwork body", http.StatusBadGateway)
		return
	}

	ct := resp.Header.Get("Content-Type")
	if !strings.HasPrefix(strings.ToLower(ct), "image/") {
		ct = http.DetectContentType(body)
	}
	if !strings.HasPrefix(strings.ToLower(ct), "image/") {
		ct = "image/jpeg"
	}

	artworkCacheMu.Lock()
	if len(artworkCache) >= artworkCacheMax {
		for k, v := range artworkCache {
			if now.After(v.expiresAt) {
				delete(artworkCache, k)
			}
		}
		if len(artworkCache) >= artworkCacheMax {
			for k := range artworkCache {
				delete(artworkCache, k)
				break
			}
		}
	}
	artworkCache[target] = cachedArtwork{
		data:        body,
		contentType: ct,
		expiresAt:   now.Add(artworkCacheTTL),
	}
	artworkCacheMu.Unlock()

	w.Header().Set("Content-Type", ct)
	w.Header().Set("Cache-Control", "public, max-age=86400")
	w.Header().Set("Access-Control-Allow-Origin", "*")
	if r.Method == http.MethodHead {
		w.WriteHeader(http.StatusOK)
		return
	}
	_, _ = w.Write(body)
}
