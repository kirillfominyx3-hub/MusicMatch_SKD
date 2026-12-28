package middleware

import (
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"
)

type clientLimit struct {
	tokens     float64
	lastUpdate time.Time
}

// IPRateLimiter реализует алгоритм Token Bucket для ограничения запросов по IP
type IPRateLimiter struct {
	mu         sync.Mutex
	clients    map[string]*clientLimit
	rate       float64 // скорость пополнения токенов в секунду
	capacity   float64 // максимальный всплеск (burst)
	maxClients int     // верхний предел записей для защиты от DoS по памяти
}

func NewIPRateLimiter(rate float64, capacity float64) *IPRateLimiter {
	limiter := &IPRateLimiter{
		clients:    make(map[string]*clientLimit),
		rate:       rate,
		capacity:   capacity,
		maxClients: 10000,
	}

	// Периодическая очистка неактивных IP раз в минуту для экономии оперативной памяти
	go func() {
		for {
			time.Sleep(1 * time.Minute)
			limiter.mu.Lock()
			now := time.Now()
			for ip, client := range limiter.clients {
				if now.Sub(client.lastUpdate) > 3*time.Minute {
					delete(limiter.clients, ip)
				}
			}
			limiter.mu.Unlock()
		}
	}()

	return limiter
}

func isTrustedProxy(remoteAddr string) bool {
	if os.Getenv("TRUST_PROXY") == "true" || os.Getenv("TRUST_PROXY") == "1" {
		return true
	}
	host, _, err := net.SplitHostPort(remoteAddr)
	if err != nil {
		host = remoteAddr
	}
	ip := net.ParseIP(host)
	if ip != nil {
		return ip.IsLoopback() || ip.IsPrivate()
	}
	return host == "localhost" || host == "127.0.0.1" || host == "::1"
}

func getIP(r *http.Request) string {
	remoteHost, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		remoteHost = r.RemoteAddr
	}

	// Доверяем заголовкам проксирования ТОЛЬКО если запрос пришел от доверенного прокси.
	// CF-Connecting-IP доверяем только при явном TRUST_CF_HEADER=true (иначе его можно подделать мимо Cloudflare).
	if isTrustedProxy(r.RemoteAddr) {
		if strings.EqualFold(strings.TrimSpace(os.Getenv("TRUST_CF_HEADER")), "true") {
			cfIP := strings.TrimSpace(r.Header.Get("CF-Connecting-IP"))
			if cfIP != "" {
				return cfIP
			}
		}
		realIP := strings.TrimSpace(r.Header.Get("X-Real-IP"))
		if realIP != "" {
			return realIP
		}
		forwarded := r.Header.Get("X-Forwarded-For")
		if forwarded != "" {
			parts := strings.Split(forwarded, ",")
			clientIP := strings.TrimSpace(parts[0])
			if clientIP != "" {
				return clientIP
			}
		}
	}

	return remoteHost
}

// GetIP экспортирует безопасное извлечение IP для тестов и внешних обработчиков
func GetIP(r *http.Request) string {
	return getIP(r)
}

// SetMaxClients устанавливает максимальный лимит отслеживаемых IP (для тестов и тюнинга)
func (limiter *IPRateLimiter) SetMaxClients(max int) {
	limiter.mu.Lock()
	defer limiter.mu.Unlock()
	limiter.maxClients = max
}

// ClientCount возвращает количество активных IP в памяти (для тестов и мониторинга)
func (limiter *IPRateLimiter) ClientCount() int {
	limiter.mu.Lock()
	defer limiter.mu.Unlock()
	return len(limiter.clients)
}

func (limiter *IPRateLimiter) Allow(ip string) bool {
	limiter.mu.Lock()
	defer limiter.mu.Unlock()

	now := time.Now()
	client, exists := limiter.clients[ip]
	if !exists {
		// Ограничение памяти: при превышении maxClients удаляем устаревшие IP
		if limiter.maxClients > 0 && len(limiter.clients) >= limiter.maxClients {
			for k, v := range limiter.clients {
				if now.Sub(v.lastUpdate) > 1*time.Minute {
					delete(limiter.clients, k)
				}
			}
			// Если память все еще заполнена, вытесняем случайный элемент
			if len(limiter.clients) >= limiter.maxClients {
				for k := range limiter.clients {
					delete(limiter.clients, k)
					break
				}
			}
		}

		limiter.clients[ip] = &clientLimit{
			tokens:     limiter.capacity - 1,
			lastUpdate: now,
		}
		return true
	}

	// Пополняем токены за прошедшее время
	elapsed := now.Sub(client.lastUpdate).Seconds()
	client.tokens += elapsed * limiter.rate
	if client.tokens > limiter.capacity {
		client.tokens = limiter.capacity
	}
	client.lastUpdate = now

	if client.tokens >= 1.0 {
		client.tokens -= 1.0
		return true
	}

	return false
}

// Limit возвращает HTTP HandlerFunc с проверкой лимита
func (limiter *IPRateLimiter) Limit(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		ip := getIP(r)
		if !limiter.Allow(ip) {
			w.Header().Set("Content-Type", "application/json")
			w.Header().Set("Retry-After", "5")
			w.WriteHeader(http.StatusTooManyRequests)
			w.Write([]byte(`{"detail":"Слишком много запросов. Пожалуйста, подождите 5 секунд."}`))
			return
		}
		next(w, r)
	}
}

// CustomLimit возвращает HTTP HandlerFunc с настраиваемым сообщением и таймаутом
func (limiter *IPRateLimiter) CustomLimit(message string, retryAfterSeconds int, next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		ip := getIP(r)
		if !limiter.Allow(ip) {
			w.Header().Set("Content-Type", "application/json")
			w.Header().Set("Retry-After", fmt.Sprintf("%d", retryAfterSeconds))
			w.WriteHeader(http.StatusTooManyRequests)
			json.NewEncoder(w).Encode(map[string]string{
				"detail": message,
			})
			return
		}
		next(w, r)
	}
}
