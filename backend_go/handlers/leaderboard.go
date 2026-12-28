package handlers

import (
	"encoding/json"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"musicmatch-backend/db"
)

type leaderboardEntry struct {
	Rank             int    `json:"rank"`
	UserID           string `json:"user_id"`
	Username         string `json:"username"`
	DisplayName      string `json:"display_name"`
	AvatarURL        string `json:"avatar_url"`
	BannerGrad       int    `json:"banner_grad"`
	ListeningSeconds int64  `json:"listening_seconds"`
	TopGenre         string `json:"top_genre"`
	IsMe             bool   `json:"is_me"`
}

var (
	listeningReportMu   sync.Mutex
	listeningLastReport = make(map[string]time.Time)
)

func extractLeaderboardUserID(r *http.Request) string {
	return extractBearerUserID(r)
}

// MusicListeningTimeHandler принимает инкремент активного прослушивания (POST /music/listening-time).
func MusicListeningTimeHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	userID := extractLeaderboardUserID(r)
	if userID == "" {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusUnauthorized)
		_ = json.NewEncoder(w).Encode(map[string]string{"detail": "Требуется авторизация"})
		return
	}

	var req struct {
		Seconds int64 `json:"seconds"`
	}
	if err := decodeJSONLimited(w, r, &req, 4096); err != nil {
		return
	}
	if req.Seconds <= 0 {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]interface{}{"ok": true, "credited": 0})
		return
	}
	if req.Seconds > 120 {
		req.Seconds = 120
	}

	// Защита от накрутки: ограничиваем начисление реальным прошедшим временем между пингами
	now := time.Now()
	listeningReportMu.Lock()
	if prev, ok := listeningLastReport[userID]; ok {
		elapsed := int64(now.Sub(prev).Seconds())
		if elapsed < 10 {
			listeningReportMu.Unlock()
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"ok": true, "credited": 0})
			return
		}
		maxAllowed := elapsed + 5
		if req.Seconds > maxAllowed {
			req.Seconds = maxAllowed
		}
	}
	listeningLastReport[userID] = now
	listeningReportMu.Unlock()

	dayKey := now.UTC().Format("2006-01-02")
	_, _ = db.DB.Exec(
		"UPDATE users SET listening_seconds = COALESCE(listening_seconds, 0) + ? WHERE id = ?",
		req.Seconds, userID,
	)
	_, _ = db.DB.Exec(`
		INSERT INTO user_listening_daily (user_id, day, seconds)
		VALUES (?, ?, ?)
		ON CONFLICT(user_id, day) DO UPDATE SET seconds = seconds + excluded.seconds
	`, userID, dayKey, req.Seconds)

	var totalSec int64
	_ = db.DB.QueryRow("SELECT COALESCE(listening_seconds, 0) FROM users WHERE id = ?", userID).Scan(&totalSec)

	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"ok":            true,
		"credited":      req.Seconds,
		"total_seconds": totalSec,
	})
}

func extractFirstGenre(genresJSON string) string {
	genresJSON = strings.TrimSpace(genresJSON)
	if genresJSON == "" || genresJSON == "[]" {
		return ""
	}
	var list []string
	if err := json.Unmarshal([]byte(genresJSON), &list); err != nil || len(list) == 0 {
		return ""
	}
	return strings.TrimSpace(list[0])
}

// MusicLeaderboardHandler возвращает рейтинг пользователей по времени прослушивания (GET /music/leaderboard?period=all|week&limit=50).
func MusicLeaderboardHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}

	period := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("period")))
	if period != "week" {
		period = "all"
	}
	limit := 50
	if rawLimit := strings.TrimSpace(r.URL.Query().Get("limit")); rawLimit != "" {
		if parsed, err := strconv.Atoi(rawLimit); err == nil && parsed > 0 {
			if parsed > 100 {
				parsed = 100
			}
			limit = parsed
		}
	}

	currentUserID := extractLeaderboardUserID(r)
	weekCutoff := time.Now().UTC().AddDate(0, 0, -6).Format("2006-01-02")

	var query string
	var args []interface{}
	if period == "week" {
		query = `
			SELECT
				u.id,
				u.username,
				COALESCE(NULLIF(u.display_name, ''), u.username) AS display_name,
				COALESCE(u.avatar_url, ''),
				COALESCE(u.banner_grad, 0),
				COALESCE(SUM(CASE WHEN d.day >= ? THEN d.seconds ELSE 0 END), 0) AS sec,
				COALESCE(p.genres_json, '[]')
			FROM users u
			LEFT JOIN user_listening_daily d ON d.user_id = u.id
			LEFT JOIN user_profiles p ON p.user_id = u.id
			WHERE COALESCE(u.is_banned, 0) = 0
			GROUP BY u.id
			ORDER BY sec DESC, u.created_at ASC
			LIMIT ?
		`
		args = []interface{}{weekCutoff, limit}
	} else {
		query = `
			SELECT
				u.id,
				u.username,
				COALESCE(NULLIF(u.display_name, ''), u.username) AS display_name,
				COALESCE(u.avatar_url, ''),
				COALESCE(u.banner_grad, 0),
				COALESCE(u.listening_seconds, 0) AS sec,
				COALESCE(p.genres_json, '[]')
			FROM users u
			LEFT JOIN user_profiles p ON p.user_id = u.id
			WHERE COALESCE(u.is_banned, 0) = 0
			ORDER BY sec DESC, u.created_at ASC
			LIMIT ?
		`
		args = []interface{}{limit}
	}

	rows, err := db.DB.Query(query, args...)
	if err != nil {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusInternalServerError)
		_ = json.NewEncoder(w).Encode(map[string]string{"detail": "Ошибка загрузки рейтинга"})
		return
	}
	defer rows.Close()

	entries := make([]leaderboardEntry, 0, 20)
	var meEntry *leaderboardEntry
	var nextRankGap int64

	rank := 0
	for rows.Next() {
		var e leaderboardEntry
		var genresJSON string
		if err := rows.Scan(
			&e.UserID,
			&e.Username,
			&e.DisplayName,
			&e.AvatarURL,
			&e.BannerGrad,
			&e.ListeningSeconds,
			&genresJSON,
		); err != nil {
			continue
		}
		rank++
		e.Rank = rank
		e.TopGenre = extractFirstGenre(genresJSON)
		e.IsMe = currentUserID != "" && e.UserID == currentUserID
		entries = append(entries, e)
		if e.IsMe {
			cp := e
			meEntry = &cp
			if len(entries) >= 2 {
				prev := entries[len(entries)-2]
				if prev.ListeningSeconds >= e.ListeningSeconds {
					nextRankGap = prev.ListeningSeconds - e.ListeningSeconds
				}
			}
		}
	}

	// Если текущий пользователь не попал в LIMIT — подтягиваем его отдельно
	if currentUserID != "" && meEntry == nil {
		var u leaderboardEntry
		var genresJSON string
		var qErr error
		if period == "week" {
			qErr = db.DB.QueryRow(`
				SELECT
					u.id,
					u.username,
					COALESCE(NULLIF(u.display_name, ''), u.username),
					COALESCE(u.avatar_url, ''),
					COALESCE(u.banner_grad, 0),
					COALESCE((SELECT SUM(seconds) FROM user_listening_daily WHERE user_id = u.id AND day >= ?), 0),
					COALESCE(p.genres_json, '[]')
				FROM users u
				LEFT JOIN user_profiles p ON p.user_id = u.id
				WHERE u.id = ?
			`, weekCutoff, currentUserID).Scan(
				&u.UserID, &u.Username, &u.DisplayName, &u.AvatarURL, &u.BannerGrad, &u.ListeningSeconds, &genresJSON,
			)
		} else {
			qErr = db.DB.QueryRow(`
				SELECT
					u.id,
					u.username,
					COALESCE(NULLIF(u.display_name, ''), u.username),
					COALESCE(u.avatar_url, ''),
					COALESCE(u.banner_grad, 0),
					COALESCE(u.listening_seconds, 0),
					COALESCE(p.genres_json, '[]')
				FROM users u
				LEFT JOIN user_profiles p ON p.user_id = u.id
				WHERE u.id = ?
			`, currentUserID).Scan(
				&u.UserID, &u.Username, &u.DisplayName, &u.AvatarURL, &u.BannerGrad, &u.ListeningSeconds, &genresJSON,
			)
		}
		if qErr == nil {
			var higherCount int
			if period == "week" {
				_ = db.DB.QueryRow(`
					SELECT COUNT(*) FROM (
						SELECT u.id, COALESCE(SUM(CASE WHEN d.day >= ? THEN d.seconds ELSE 0 END), 0) AS sec
						FROM users u
						LEFT JOIN user_listening_daily d ON d.user_id = u.id
						WHERE COALESCE(u.is_banned, 0) = 0
						GROUP BY u.id
						HAVING sec > ?
					)
				`, weekCutoff, u.ListeningSeconds).Scan(&higherCount)
			} else {
				_ = db.DB.QueryRow(
					"SELECT COUNT(*) FROM users WHERE COALESCE(is_banned, 0) = 0 AND COALESCE(listening_seconds, 0) > ?",
					u.ListeningSeconds,
				).Scan(&higherCount)
			}
			u.Rank = higherCount + 1
			u.TopGenre = extractFirstGenre(genresJSON)
			u.IsMe = true
			meEntry = &u
		}
	}

	var totalUsers int
	_ = db.DB.QueryRow("SELECT COUNT(*) FROM users WHERE COALESCE(is_banned, 0) = 0").Scan(&totalUsers)

	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"period":                period,
		"entries":               entries,
		"me":                    meEntry,
		"next_rank_gap_seconds": nextRankGap,
		"total_listeners":       totalUsers,
	})
}
