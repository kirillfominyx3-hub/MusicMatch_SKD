package handlers

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

type s3Config struct {
	endpoint  string
	bucket    string
	region    string
	accessKey string
	secretKey string
	publicURL string
}

var (
	s3HTTPClient = &http.Client{
		Timeout: 45 * time.Second,
		Transport: &http.Transport{
			MaxIdleConns:        32,
			MaxIdleConnsPerHost: 16,
			IdleConnTimeout:     10 * time.Second,
			DisableKeepAlives:   true,
		},
	}
	s3HeadClient = &http.Client{
		Timeout: 2500 * time.Millisecond,
		Transport: &http.Transport{
			IdleConnTimeout:   10 * time.Second,
			DisableKeepAlives: true,
		},
	}

	s3KnownMu  sync.RWMutex
	s3Known    = make(map[string]bool) // videoID -> known present in S3/B2
	s3Inflight = make(map[string]bool) // videoID -> upload currently in progress
)

func loadS3Config() (s3Config, bool) {
	endpoint := strings.TrimRight(strings.TrimSpace(os.Getenv("S3_ENDPOINT")), "/")
	bucket := strings.TrimSpace(os.Getenv("S3_BUCKET"))
	accessKey := strings.TrimSpace(os.Getenv("S3_ACCESS_KEY_ID"))
	secretKey := strings.TrimSpace(os.Getenv("S3_SECRET_ACCESS_KEY"))
	publicURL := strings.TrimRight(strings.TrimSpace(os.Getenv("S3_PUBLIC_URL")), "/")
	region := strings.TrimSpace(os.Getenv("S3_REGION"))

	if endpoint == "" || bucket == "" || accessKey == "" || secretKey == "" {
		return s3Config{}, false
	}
	if !strings.HasPrefix(endpoint, "http://") && !strings.HasPrefix(endpoint, "https://") {
		endpoint = "https://" + endpoint
	}
	if region == "" {
		region = inferS3Region(endpoint)
	}
	if publicURL == "" {
		// Автоподстановка публичного URL для Backblaze B2 (s3.us-east-005.backblazeb2.com -> https://f005.backblazeb2.com/file/<bucket>)
		if u, err := url.Parse(endpoint); err == nil {
			host := strings.ToLower(u.Host)
			if strings.HasPrefix(host, "s3.") && strings.Contains(host, ".backblazeb2.com") {
				parts := strings.Split(host, ".")
				if len(parts) >= 2 {
					seg := strings.Split(parts[1], "-")
					num := seg[len(seg)-1]
					if num != "" {
						publicURL = fmt.Sprintf("https://f%s.backblazeb2.com/file/%s", num, bucket)
					}
				}
			}
		}
	}
	if publicURL == "" {
		publicURL = fmt.Sprintf("%s/%s", endpoint, bucket)
	}

	return s3Config{
		endpoint:  endpoint,
		bucket:    bucket,
		region:    region,
		accessKey: accessKey,
		secretKey: secretKey,
		publicURL: publicURL,
	}, true
}

func inferS3Region(endpoint string) string {
	u, err := url.Parse(endpoint)
	if err != nil {
		return "us-east-1"
	}
	host := strings.ToLower(u.Host)
	// s3.eu-central-003.backblazeb2.com -> eu-central-003
	if strings.HasPrefix(host, "s3.") {
		rest := strings.TrimPrefix(host, "s3.")
		if idx := strings.IndexByte(rest, '.'); idx > 0 {
			return rest[:idx]
		}
	}
	return "us-east-1"
}

func s3ObjectKey(videoID string) string {
	return "audio/" + videoID + ".m4a"
}

func s3PublicAudioURL(cfg s3Config, videoID string) string {
	return cfg.publicURL + "/" + s3ObjectKey(videoID)
}

func s3SHA256Hex(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

func s3HMACSHA256(key []byte, data string) []byte {
	mac := hmac.New(sha256.New, key)
	mac.Write([]byte(data))
	return mac.Sum(nil)
}

func signS3Request(req *http.Request, cfg s3Config, payloadHash string, now time.Time) {
	amzDate := now.UTC().Format("20060102T150405Z")
	dateStamp := now.UTC().Format("20060102")

	req.Header.Set("Host", req.URL.Host)
	req.Header.Set("X-Amz-Date", amzDate)
	req.Header.Set("X-Amz-Content-Sha256", payloadHash)

	canonicalURI := req.URL.EscapedPath()
	if canonicalURI == "" {
		canonicalURI = "/"
	}
	canonicalHeaders := fmt.Sprintf(
		"host:%s\nx-amz-content-sha256:%s\nx-amz-date:%s\n",
		req.URL.Host, payloadHash, amzDate,
	)
	signedHeaders := "host;x-amz-content-sha256;x-amz-date"

	canonicalRequest := strings.Join([]string{
		req.Method,
		canonicalURI,
		req.URL.RawQuery,
		canonicalHeaders,
		signedHeaders,
		payloadHash,
	}, "\n")

	credentialScope := fmt.Sprintf("%s/%s/s3/aws4_request", dateStamp, cfg.region)
	stringToSign := strings.Join([]string{
		"AWS4-HMAC-SHA256",
		amzDate,
		credentialScope,
		s3SHA256Hex([]byte(canonicalRequest)),
	}, "\n")

	kDate := s3HMACSHA256([]byte("AWS4"+cfg.secretKey), dateStamp)
	kRegion := s3HMACSHA256(kDate, cfg.region)
	kService := s3HMACSHA256(kRegion, "s3")
	kSigning := s3HMACSHA256(kService, "aws4_request")
	signature := hex.EncodeToString(s3HMACSHA256(kSigning, stringToSign))

	auth := fmt.Sprintf(
		"AWS4-HMAC-SHA256 Credential=%s/%s, SignedHeaders=%s, Signature=%s",
		cfg.accessKey, credentialScope, signedHeaders, signature,
	)
	req.Header.Set("Authorization", auth)
}

func isS3CacheEnabled() bool {
	_, ok := loadS3Config()
	return ok
}

// s3PresignGetURL генерирует временную подписанную AWS SigV4 ссылку (подходит и для Private-бакетов Backblaze B2 / S3).
// Клиент получает 302 Redirect и стримит аудио напрямую с B2/S3 (0 исходящего трафика на Railway!).
func s3PresignGetURL(cfg s3Config, videoID string, ttl time.Duration) (string, error) {
	now := time.Now().UTC()
	amzDate := now.Format("20060102T150405Z")
	dateStamp := now.Format("20060102")
	expiresSec := int64(ttl.Seconds())
	if expiresSec < 60 {
		expiresSec = 60
	}
	if expiresSec > 86400 {
		expiresSec = 86400
	}

	rawObjURL := fmt.Sprintf("%s/%s/%s", cfg.endpoint, cfg.bucket, s3ObjectKey(videoID))
	u, err := url.Parse(rawObjURL)
	if err != nil {
		return "", err
	}
	credentialScope := fmt.Sprintf("%s/%s/s3/aws4_request", dateStamp, cfg.region)

	q := url.Values{}
	q.Set("X-Amz-Algorithm", "AWS4-HMAC-SHA256")
	q.Set("X-Amz-Credential", cfg.accessKey+"/"+credentialScope)
	q.Set("X-Amz-Date", amzDate)
	q.Set("X-Amz-Expires", fmt.Sprintf("%d", expiresSec))
	q.Set("X-Amz-SignedHeaders", "host")
	canonicalQuery := q.Encode()

	canonicalURI := u.EscapedPath()
	if canonicalURI == "" {
		canonicalURI = "/"
	}
	canonicalHeaders := fmt.Sprintf("host:%s\n", u.Host)
	canonicalRequest := strings.Join([]string{
		http.MethodGet,
		canonicalURI,
		canonicalQuery,
		canonicalHeaders,
		"host",
		"UNSIGNED-PAYLOAD",
	}, "\n")

	stringToSign := strings.Join([]string{
		"AWS4-HMAC-SHA256",
		amzDate,
		credentialScope,
		s3SHA256Hex([]byte(canonicalRequest)),
	}, "\n")

	kDate := s3HMACSHA256([]byte("AWS4"+cfg.secretKey), dateStamp)
	kRegion := s3HMACSHA256(kDate, cfg.region)
	kService := s3HMACSHA256(kRegion, "s3")
	kSigning := s3HMACSHA256(kService, "aws4_request")
	signature := hex.EncodeToString(s3HMACSHA256(kSigning, stringToSign))

	u.RawQuery = canonicalQuery + "&X-Amz-Signature=" + signature
	return u.String(), nil
}

// lookupS3AudioURL проверяет наличие аудиофайла в Backblaze B2 / S3 и возвращает URL для 302 Redirect
// (публичный URL, если задан S3_PUBLIC_URL, иначе временный подписанный presigned GET для Private-бакетов).
func lookupS3AudioURL(videoID string) (string, bool) {
	cfg, ok := loadS3Config()
	if !ok || videoID == "" {
		return "", false
	}
	usePublic := strings.TrimSpace(os.Getenv("S3_PUBLIC_URL")) != ""
	streamURLFor := func() (string, bool) {
		if usePublic {
			return s3PublicAudioURL(cfg, videoID), true
		}
		signed, err := s3PresignGetURL(cfg, videoID, 2*time.Hour)
		if err != nil {
			return "", false
		}
		return signed, true
	}

	s3KnownMu.RLock()
	known, has := s3Known[videoID]
	s3KnownMu.RUnlock()
	if has && known {
		return streamURLFor()
	}
	if has && !known {
		return "", false
	}

	objURL := fmt.Sprintf("%s/%s/%s", cfg.endpoint, cfg.bucket, s3ObjectKey(videoID))
	req, err := http.NewRequest(http.MethodHead, objURL, nil)
	if err != nil {
		return "", false
	}
	signS3Request(req, cfg, s3SHA256Hex(nil), time.Now())
	resp, err := s3HeadClient.Do(req)
	if err != nil {
		return "", false
	}
	_ = resp.Body.Close()

	exists := resp.StatusCode == http.StatusOK
	s3KnownMu.Lock()
	s3Known[videoID] = exists
	s3KnownMu.Unlock()
	if exists {
		return streamURLFor()
	}
	return "", false
}

// uploadAudioToS3Async в фоне загружает закэшированный локальный .m4a файл в Backblaze B2 / S3.
func uploadAudioToS3Async(videoID, localPath string) {
	cfg, ok := loadS3Config()
	if !ok || videoID == "" || localPath == "" {
		return
	}
	go func() {
		s3KnownMu.Lock()
		if s3Known[videoID] || s3Inflight[videoID] {
			s3KnownMu.Unlock()
			return
		}
		s3Inflight[videoID] = true
		s3KnownMu.Unlock()
		defer func() {
			s3KnownMu.Lock()
			delete(s3Inflight, videoID)
			s3KnownMu.Unlock()
		}()

		data, err := os.ReadFile(localPath)
		if err != nil || len(data) < 10000 || int64(len(data)) > maxSingleAudioBytes {
			return
		}

		objURL := fmt.Sprintf("%s/%s/%s", cfg.endpoint, cfg.bucket, s3ObjectKey(videoID))
		ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
		defer cancel()

		req, err := http.NewRequestWithContext(ctx, http.MethodPut, objURL, bytes.NewReader(data))
		if err != nil {
			return
		}
		req.Header.Set("Content-Type", "audio/mp4")
		req.Header.Set("Cache-Control", "public, max-age=3600")
		req.ContentLength = int64(len(data))
		signS3Request(req, cfg, s3SHA256Hex(data), time.Now())

		resp, err := s3HTTPClient.Do(req)
		if err != nil {
			log.Printf("[S3 Cache] Ошибка загрузки %s: %v", videoID, err)
			return
		}
		defer resp.Body.Close()
		_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))

		if resp.StatusCode >= 200 && resp.StatusCode < 300 {
			s3KnownMu.Lock()
			s3Known[videoID] = true
			s3KnownMu.Unlock()
			log.Printf("[S3 Cache] Загружен %s (%d байт) -> %s", videoID, len(data), s3PublicAudioURL(cfg, videoID))
		} else {
			log.Printf("[S3 Cache] PUT %s вернул HTTP %d", videoID, resp.StatusCode)
		}
	}()
}

// deleteAudioFromS3 удаляет файл из S3/B2 (используется при admin refresh=1).
func deleteAudioFromS3(videoID string) {
	cfg, ok := loadS3Config()
	if !ok || videoID == "" {
		return
	}
	s3KnownMu.Lock()
	delete(s3Known, videoID)
	s3KnownMu.Unlock()

	go func() {
		objURL := fmt.Sprintf("%s/%s/%s", cfg.endpoint, cfg.bucket, s3ObjectKey(videoID))
		req, err := http.NewRequest(http.MethodDelete, objURL, nil)
		if err != nil {
			return
		}
		signS3Request(req, cfg, s3SHA256Hex(nil), time.Now())
		if resp, err := s3HTTPClient.Do(req); err == nil {
			_ = resp.Body.Close()
		}
	}()
}

var (
	s3PrewarmOnce sync.Once
	s3PrewarmedN  int64
)

const (
	// Безопасный лимит авто-прогрева под бесплатные 10 ГБ Backblaze B2 (~2 000 треков × ~3.5 МБ ≈ 7 ГБ).
	s3PrewarmMaxTracks = 2000
	s3PrewarmInterval  = 8 * time.Second
)

// startS3BackgroundPrewarmer мягко прогревает популярные треки из топов в Backblaze B2:
// - 1 трек каждые 8 секунд (без нагрузки и без бана YouTube)
// - мгновенно уступает, если сейчас слушают пользователи или занят yt-dlp
// - останавливается при достижении безопасного порога бесплатного тарифа B2.
func startS3BackgroundPrewarmer() {
	if !isS3CacheEnabled() || os.Getenv("S3_PREWARM_ENABLED") != "true" {
		return
	}
	s3PrewarmOnce.Do(func() {
		go func() {
			// Даём серверу спокойно прогреть ленты и обслужить первые запросы
			time.Sleep(90 * time.Second)
			log.Printf("[S3 Prewarm] Запущен мягкий фоновый прогрев топов в Backblaze B2 (интервал=%s, лимит=%d треков)", s3PrewarmInterval, s3PrewarmMaxTracks)

			for {
				if atomic.LoadInt64(&s3PrewarmedN) >= s3PrewarmMaxTracks {
					log.Printf("[S3 Prewarm] Достигнут безопасный лимит бесплатного B2 (%d треков) — прогрев остановлен", s3PrewarmMaxTracks)
					return
				}

				if atomic.LoadInt32(&activeUserStreams) > 0 || len(ytdlpSem) > 0 {
					time.Sleep(s3PrewarmInterval)
					continue
				}

				// Берём кандидатов из свежих топов (mixed -> spotify -> vk -> youtube -> soundcloud)
				var candidates []string
				seen := make(map[string]struct{})
				homeFeedCacheMu.RLock()
				for _, key := range []string{"mixed", "spotify", "vk", "youtube", "soundcloud", "anime"} {
					item, ok := homeFeedCache[key]
					if !ok {
						continue
					}
					for _, t := range item.tracks {
						id := strings.TrimSpace(t.VideoID)
						if id == "" {
							id = strings.TrimSpace(t.ID)
						}
						if id == "" || strings.HasPrefix(id, "sc_") || strings.HasPrefix(id, "vk_") || !validVideoIDRegex.MatchString(id) {
							continue
						}
						if _, dup := seen[id]; dup {
							continue
						}
						seen[id] = struct{}{}
						candidates = append(candidates, id)
					}
				}
				homeFeedCacheMu.RUnlock()

				nextID := ""
				for _, id := range candidates {
					s3KnownMu.RLock()
					already, checked := s3Known[id]
					s3KnownMu.RUnlock()
					if checked && already {
						continue
					}
					if _, ok := lookupS3AudioURL(id); ok {
						continue
					}
					nextID = id
					break
				}

				if nextID == "" {
					// Все текущие топы уже в B2 — спим 15 минут до следующего обновления лент
					time.Sleep(15 * time.Minute)
					continue
				}

				if atomic.LoadInt32(&activeUserStreams) == 0 && len(ytdlpSem) == 0 {
					if _, err := extractAudioURLWithOptions(nextID, "", "", false); err == nil {
						n := atomic.AddInt64(&s3PrewarmedN, 1)
						log.Printf("[S3 Prewarm] Прогрет трек %s (%d/%d)", nextID, n, s3PrewarmMaxTracks)
					} else {
						// Помечаем как проверенный, чтобы не долбить проблемный ID по кругу
						s3KnownMu.Lock()
						s3Known[nextID] = false
						s3KnownMu.Unlock()
					}
				}
				time.Sleep(s3PrewarmInterval)
			}
		}()
	})
}
