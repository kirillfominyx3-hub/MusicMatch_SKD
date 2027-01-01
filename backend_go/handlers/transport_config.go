package handlers

import (
	"database/sql"
	"encoding/json"
	"net/http"
	"strconv"
	"strings"
	"time"

	"musicmatch-backend/db"
)

type TransportServer struct {
	ID   string `json:"id"`
	Name string `json:"name"`
	Link string `json:"link"`
}

type TransportConfig struct {
	Version   int               `json:"version"`
	Enabled   bool              `json:"enabled"`
	UpdatedAt string            `json:"updated_at"`
	Servers   []TransportServer `json:"servers"`
}

func InitTransportConfig() {
	if db.DB == nil {
		return
	}
	_, _ = db.DB.Exec(`
CREATE TABLE IF NOT EXISTS app_transport_config (
id INTEGER PRIMARY KEY CHECK (id = 1),
version INTEGER NOT NULL DEFAULT 1,
enabled INTEGER NOT NULL DEFAULT 0,
updated_at TEXT NOT NULL DEFAULT '',
servers_json TEXT NOT NULL DEFAULT '[]'
)
`)
	_, _ = db.DB.Exec(`
INSERT OR IGNORE INTO app_transport_config (id, version, enabled, updated_at, servers_json)
VALUES (1, 1, 0, ?, '[]')
`, time.Now().UTC().Format(time.RFC3339))
}

func loadTransportConfig() (TransportConfig, error) {
	cfg := TransportConfig{Version: 1, Servers: []TransportServer{}}
	if db.DB == nil {
		return cfg, sql.ErrConnDone
	}
	var enabledInt int
	var serversJSON string
	err := db.DB.QueryRow(`
SELECT version, enabled, updated_at, servers_json
FROM app_transport_config
WHERE id = 1
`).Scan(&cfg.Version, &enabledInt, &cfg.UpdatedAt, &serversJSON)
	if err != nil {
		return cfg, err
	}
	cfg.Enabled = enabledInt != 0
	if strings.TrimSpace(serversJSON) != "" {
		_ = json.Unmarshal([]byte(serversJSON), &cfg.Servers)
	}
	if cfg.Servers == nil {
		cfg.Servers = []TransportServer{}
	}
	return cfg, nil
}

// GET /transport/config — единый конфиг серверов для всех клиентов
func TransportConfigHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	cfg, err := loadTransportConfig()
	if err != nil {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusInternalServerError)
		_ = json.NewEncoder(w).Encode(map[string]string{"error": err.Error()})
		return
	}
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(cfg)
}

// GET/PUT /admin/transport/config — управление из панели владельца
func AdminTransportConfigHandler(w http.ResponseWriter, r *http.Request) {
	if _, ok := requireAdmin(w, r); !ok {
		return
	}

	switch r.Method {
	case http.MethodGet:
		cfg, err := loadTransportConfig()
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(cfg)

	case http.MethodPut, http.MethodPost:
		var body struct {
			Enabled bool              `json:"enabled"`
			Servers []TransportServer `json:"servers"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			http.Error(w, "invalid json", http.StatusBadRequest)
			return
		}
		if body.Servers == nil {
			body.Servers = []TransportServer{}
		}
		if db.DB == nil {
			http.Error(w, "database unavailable", http.StatusServiceUnavailable)
			return
		}
		clean := make([]TransportServer, 0, len(body.Servers))
		for i, s := range body.Servers {
			link := strings.TrimSpace(s.Link)
			if link == "" {
				continue
			}
			id := strings.TrimSpace(s.ID)
			if id == "" {
				id = "srv-" + strconv.Itoa(i+1)
			}
			name := strings.TrimSpace(s.Name)
			if name == "" {
				name = id
			}
			clean = append(clean, TransportServer{ID: id, Name: name, Link: link})
		}
		serversBytes, err := json.Marshal(clean)
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		enabledInt := 0
		if body.Enabled {
			enabledInt = 1
		}
		now := time.Now().UTC().Format(time.RFC3339)
		_, err = db.DB.Exec(`
INSERT INTO app_transport_config (id, version, enabled, updated_at, servers_json)
VALUES (1, 1, ?, ?, ?)
ON CONFLICT(id) DO UPDATE SET
    version = app_transport_config.version + 1,
    enabled = excluded.enabled,
    updated_at = excluded.updated_at,
    servers_json = excluded.servers_json
`, enabledInt, now, string(serversBytes))
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		cfg, _ := loadTransportConfig()
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(cfg)

	default:
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
	}
}
