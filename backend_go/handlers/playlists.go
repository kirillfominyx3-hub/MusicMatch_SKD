package handlers

import (
	"encoding/json"
	"net/http"
	"regexp"
	"strings"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/models"

	"github.com/google/uuid"
)

var hexColorRegex = regexp.MustCompile(`^#[0-9A-Fa-f]{6}$`)

type playlistDTO struct {
	ID          string         `json:"id"`
	Name        string         `json:"name"`
	Description string         `json:"description"`
	CoverColor  string         `json:"cover_color"`
	TrackCount  int            `json:"track_count"`
	Tracks      []models.Track `json:"tracks"`
	CreatedAt   string         `json:"created_at"`
	UpdatedAt   string         `json:"updated_at"`
}

func sanitizeCoverColor(raw string) string {
	c := strings.TrimSpace(raw)
	if hexColorRegex.MatchString(c) {
		return strings.ToUpper(c)
	}
	return "#7C4DFF"
}

func loadPlaylistTracks(playlistID string) []models.Track {
	tracks := make([]models.Track, 0)
	if db.DB == nil {
		return tracks
	}
	rows, err := db.DB.Query(
		`SELECT track_json FROM playlist_tracks WHERE playlist_id = ? ORDER BY position ASC, added_at DESC`,
		playlistID,
	)
	if err != nil {
		return tracks
	}
	defer rows.Close()

	for rows.Next() {
		var raw string
		if err := rows.Scan(&raw); err != nil {
			continue
		}
		var t models.Track
		if err := json.Unmarshal([]byte(raw), &t); err == nil && t.ID != "" {
			tracks = append(tracks, t)
		}
	}
	return tracks
}

func loadOwnedPlaylist(playlistID, ownerID string) (*playlistDTO, bool) {
	if db.DB == nil {
		return nil, false
	}
	var p playlistDTO
	var uid string
	err := db.DB.QueryRow(
		`SELECT id, user_id, name, COALESCE(description, ''), COALESCE(cover_color, '#7C4DFF'),
		        COALESCE(created_at, ''), COALESCE(updated_at, '')
		 FROM playlists WHERE id = ?`,
		playlistID,
	).Scan(&p.ID, &uid, &p.Name, &p.Description, &p.CoverColor, &p.CreatedAt, &p.UpdatedAt)
	if err != nil || uid != ownerID {
		return nil, false
	}
	p.Tracks = loadPlaylistTracks(p.ID)
	p.TrackCount = len(p.Tracks)
	return &p, true
}

// GET /playlists, POST /playlists
func PlaylistsHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	callerID := extractBearerUserID(r)
	if callerID == "" {
		sendJSONError(w, "Требуется авторизация", http.StatusUnauthorized)
		return
	}
	if db.DB == nil {
		sendJSONError(w, "База данных недоступна", http.StatusInternalServerError)
		return
	}

	switch r.Method {
	case http.MethodGet:
		rows, err := db.DB.Query(
			`SELECT id, name, COALESCE(description, ''), COALESCE(cover_color, '#7C4DFF'),
			        COALESCE(created_at, ''), COALESCE(updated_at, '')
			 FROM playlists
			 WHERE user_id = ?
			 ORDER BY updated_at DESC
			 LIMIT 100`,
			callerID,
		)
		if err != nil {
			sendJSONError(w, "Ошибка загрузки плейлистов", http.StatusInternalServerError)
			return
		}

		list := make([]playlistDTO, 0)
		for rows.Next() {
			var p playlistDTO
			if err := rows.Scan(&p.ID, &p.Name, &p.Description, &p.CoverColor, &p.CreatedAt, &p.UpdatedAt); err != nil {
				continue
			}
			list = append(list, p)
		}
		rows.Close()

		for i := range list {
			list[i].Tracks = loadPlaylistTracks(list[i].ID)
			list[i].TrackCount = len(list[i].Tracks)
		}
		json.NewEncoder(w).Encode(map[string]interface{}{
			"playlists": list,
		})

	case http.MethodPost:
		var req struct {
			Name        string `json:"name"`
			Description string `json:"description"`
			CoverColor  string `json:"cover_color"`
		}
		if err := decodeJSONLimited(w, r, &req, 16*1024); err != nil {
			sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
			return
		}
		name := sanitizeServerPayload(req.Name)
		if len(name) == 0 {
			sendJSONError(w, "Название плейлиста обязательно", http.StatusBadRequest)
			return
		}
		if len(name) > 100 {
			name = name[:100]
		}
		desc := sanitizeServerPayload(req.Description)
		if len(desc) > 300 {
			desc = desc[:300]
		}
		color := sanitizeCoverColor(req.CoverColor)
		now := time.Now().UTC().Format(time.RFC3339)
		id := uuid.New().String()

		_, err := db.DB.Exec(
			`INSERT INTO playlists (id, user_id, name, description, cover_color, created_at, updated_at)
			 VALUES (?, ?, ?, ?, ?, ?, ?)`,
			id, callerID, name, desc, color, now, now,
		)
		if err != nil {
			sendJSONError(w, "Ошибка создания плейлиста", http.StatusInternalServerError)
			return
		}

		w.WriteHeader(http.StatusCreated)
		json.NewEncoder(w).Encode(playlistDTO{
			ID:          id,
			Name:        name,
			Description: desc,
			CoverColor:  color,
			TrackCount:  0,
			Tracks:      []models.Track{},
			CreatedAt:   now,
			UpdatedAt:   now,
		})

	default:
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
	}
}

// /playlists/{id}, /playlists/{id}/download, /playlists/{id}/tracks, /playlists/{id}/tracks/{track_id}, /playlists/{id}/reorder
func PlaylistItemHandler(w http.ResponseWriter, r *http.Request) {
	parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
	if len(parts) == 3 && parts[2] == "download" && parts[1] != "" {
		handlePlaylistZipDownload(w, r, parts[1])
		return
	}

	w.Header().Set("Content-Type", "application/json")
	callerID := extractBearerUserID(r)
	if callerID == "" {
		sendJSONError(w, "Требуется авторизация", http.StatusUnauthorized)
		return
	}
	if db.DB == nil {
		sendJSONError(w, "База данных недоступна", http.StatusInternalServerError)
		return
	}

	if len(parts) < 2 || parts[1] == "" {
		sendJSONError(w, "ID плейлиста не указан", http.StatusBadRequest)
		return
	}
	playlistID := parts[1]

	// Строгая проверка владения плейлистом (защита от IDOR)
	owned, ok := loadOwnedPlaylist(playlistID, callerID)
	if !ok {
		sendJSONError(w, "Плейлист не найден или доступ запрещён", http.StatusNotFound)
		return
	}

	// Подмаршрут /playlists/{id}/reorder
	if len(parts) == 3 && parts[2] == "reorder" {
		if r.Method != http.MethodPut && r.Method != http.MethodPost {
			sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
			return
		}
		var req struct {
			TrackIDs []string `json:"track_ids"`
		}
		if err := decodeJSONLimited(w, r, &req, 32*1024); err != nil {
			sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
			return
		}
		now := time.Now().UTC().Format(time.RFC3339)
		for idx, tid := range req.TrackIDs {
			tid = strings.TrimSpace(tid)
			if tid == "" {
				continue
			}
			_, _ = db.DB.Exec(
				`UPDATE playlist_tracks SET position = ? WHERE playlist_id = ? AND track_id = ?`,
				idx, playlistID, tid,
			)
		}
		_, _ = db.DB.Exec(`UPDATE playlists SET updated_at = ? WHERE id = ? AND user_id = ?`, now, playlistID, callerID)
		updated, _ := loadOwnedPlaylist(playlistID, callerID)
		json.NewEncoder(w).Encode(updated)
		return
	}

	// Подмаршруты /playlists/{id}/tracks и /playlists/{id}/tracks/{track_id}
	if len(parts) >= 3 && parts[2] == "tracks" {
		switch r.Method {
		case http.MethodPost:
			var req struct {
				Track models.Track `json:"track"`
			}
			if err := decodeJSONLimited(w, r, &req, 32*1024); err != nil {
				sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
				return
			}
			track := req.Track
			tid := strings.TrimSpace(track.ID)
			if tid == "" {
				tid = strings.TrimSpace(track.VideoID)
			}
			if tid == "" || len(tid) > 128 {
				sendJSONError(w, "Некорректный ID трека", http.StatusBadRequest)
				return
			}
			track.ID = tid
			if strings.TrimSpace(track.VideoID) == "" {
				track.VideoID = tid
			}
			track.Title = sanitizeServerPayload(track.Title)
			if len(track.Title) > 200 {
				track.Title = track.Title[:200]
			}
			if track.Title == "" {
				track.Title = "Unknown Track"
			}
			track.Artist = sanitizeServerPayload(track.Artist)
			if len(track.Artist) > 200 {
				track.Artist = track.Artist[:200]
			}
			if track.Artist == "" {
				track.Artist = "Unknown Artist"
			}
			if track.Source == "" {
				if strings.HasPrefix(tid, "sc_") {
					track.Source = "soundcloud"
				} else {
					track.Source = "youtube"
				}
			}

			rawBytes, err := json.Marshal(track)
			if err != nil {
				sendJSONError(w, "Ошибка сериализации трека", http.StatusInternalServerError)
				return
			}
			var maxPos int
			_ = db.DB.QueryRow(`SELECT COALESCE(MAX(position), -1) FROM playlist_tracks WHERE playlist_id = ?`, playlistID).Scan(&maxPos)
			now := time.Now().UTC().Format(time.RFC3339)

			_, err = db.DB.Exec(
				`INSERT INTO playlist_tracks (playlist_id, track_id, track_json, position, added_at)
				 VALUES (?, ?, ?, ?, ?)
				 ON CONFLICT(playlist_id, track_id) DO UPDATE SET track_json = excluded.track_json`,
				playlistID, tid, string(rawBytes), maxPos+1, now,
			)
			if err != nil {
				sendJSONError(w, "Ошибка добавления трека", http.StatusInternalServerError)
				return
			}
			_, _ = db.DB.Exec(`UPDATE playlists SET updated_at = ? WHERE id = ? AND user_id = ?`, now, playlistID, callerID)
			updated, _ := loadOwnedPlaylist(playlistID, callerID)
			json.NewEncoder(w).Encode(updated)

		case http.MethodDelete:
			tid := ""
			if len(parts) >= 4 {
				tid = strings.TrimSpace(parts[3])
			}
			if tid == "" {
				tid = strings.TrimSpace(r.URL.Query().Get("track_id"))
			}
			if tid == "" {
				sendJSONError(w, "track_id обязателен", http.StatusBadRequest)
				return
			}
			now := time.Now().UTC().Format(time.RFC3339)
			_, _ = db.DB.Exec(`DELETE FROM playlist_tracks WHERE playlist_id = ? AND track_id = ?`, playlistID, tid)
			_, _ = db.DB.Exec(`UPDATE playlists SET updated_at = ? WHERE id = ? AND user_id = ?`, now, playlistID, callerID)
			updated, _ := loadOwnedPlaylist(playlistID, callerID)
			json.NewEncoder(w).Encode(updated)

		default:
			sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		}
		return
	}

	// Основные операции над /playlists/{id}
	switch r.Method {
	case http.MethodGet:
		json.NewEncoder(w).Encode(owned)

	case http.MethodPut, http.MethodPatch:
		var req struct {
			Name        *string `json:"name,omitempty"`
			Description *string `json:"description,omitempty"`
			CoverColor  *string `json:"cover_color,omitempty"`
		}
		if err := decodeJSONLimited(w, r, &req, 16*1024); err != nil {
			sendJSONError(w, "Неверный JSON", http.StatusBadRequest)
			return
		}
		name := owned.Name
		if req.Name != nil {
			cleaned := sanitizeServerPayload(*req.Name)
			if cleaned == "" {
				sendJSONError(w, "Название не может быть пустым", http.StatusBadRequest)
				return
			}
			if len(cleaned) > 100 {
				cleaned = cleaned[:100]
			}
			name = cleaned
		}
		desc := owned.Description
		if req.Description != nil {
			cleaned := sanitizeServerPayload(*req.Description)
			if len(cleaned) > 300 {
				cleaned = cleaned[:300]
			}
			desc = cleaned
		}
		color := owned.CoverColor
		if req.CoverColor != nil {
			color = sanitizeCoverColor(*req.CoverColor)
		}
		now := time.Now().UTC().Format(time.RFC3339)

		_, err := db.DB.Exec(
			`UPDATE playlists SET name = ?, description = ?, cover_color = ?, updated_at = ? WHERE id = ? AND user_id = ?`,
			name, desc, color, now, playlistID, callerID,
		)
		if err != nil {
			sendJSONError(w, "Ошибка обновления плейлиста", http.StatusInternalServerError)
			return
		}
		updated, _ := loadOwnedPlaylist(playlistID, callerID)
		json.NewEncoder(w).Encode(updated)

	case http.MethodDelete:
		_, _ = db.DB.Exec(`DELETE FROM playlist_tracks WHERE playlist_id = ?`, playlistID)
		_, _ = db.DB.Exec(`DELETE FROM playlists WHERE id = ? AND user_id = ?`, playlistID, callerID)
		json.NewEncoder(w).Encode(map[string]interface{}{
			"status": "deleted",
			"id":     playlistID,
		})

	default:
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
	}
}
