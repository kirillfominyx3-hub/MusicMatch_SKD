package db

import (
	"database/sql"
	"strings"
	"time"
)

type AIUsageMetric struct {
	Task            string
	Provider        string
	Model           string
	PromptTokens    int
	CompletionTokens int
	CachedTokens    int
	AudioSeconds    float64
	CacheHit        bool
	SchemaOK        bool
	RepairCount     int
	FallbackCount   int
	Timeouts        int
}

// EnsureAIUsageMetricsTable создаёт таблицу счётчиков ИИ без хранения текстов и ключей.
func EnsureAIUsageMetricsTable(exec *sql.DB) error {
	if exec == nil {
		return nil
	}
	_, err := exec.Exec(`
		CREATE TABLE IF NOT EXISTS ai_usage_metrics (
			id INTEGER PRIMARY KEY AUTOINCREMENT,
			created_at INTEGER NOT NULL,
			task TEXT NOT NULL,
			provider TEXT NOT NULL,
			model TEXT NOT NULL,
			prompt_tokens INTEGER NOT NULL DEFAULT 0,
			completion_tokens INTEGER NOT NULL DEFAULT 0,
			cached_tokens INTEGER NOT NULL DEFAULT 0,
			audio_seconds REAL NOT NULL DEFAULT 0,
			cache_hit INTEGER NOT NULL DEFAULT 0,
			schema_ok INTEGER NOT NULL DEFAULT 1,
			repair_count INTEGER NOT NULL DEFAULT 0,
			fallback_count INTEGER NOT NULL DEFAULT 0,
			timeouts INTEGER NOT NULL DEFAULT 0
		);
		CREATE INDEX IF NOT EXISTS idx_ai_usage_metrics_created ON ai_usage_metrics(created_at);
	`)
	return err
}

// RecordAIUsageMetric пишет агрегированные счётчики использования ИИ.
func RecordAIUsageMetric(exec *sql.DB, m AIUsageMetric) {
	if exec == nil {
		return
	}
	boolToInt := func(v bool) int {
		if v {
			return 1
		}
		return 0
	}
	_, _ = exec.Exec(`
		INSERT INTO ai_usage_metrics (
			created_at, task, provider, model,
			prompt_tokens, completion_tokens, cached_tokens, audio_seconds,
			cache_hit, schema_ok, repair_count, fallback_count, timeouts
		) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
	`,
		time.Now().UTC().Unix(),
		strings.TrimSpace(m.Task),
		strings.TrimSpace(m.Provider),
		strings.TrimSpace(m.Model),
		m.PromptTokens,
		m.CompletionTokens,
		m.CachedTokens,
		m.AudioSeconds,
		boolToInt(m.CacheHit),
		boolToInt(m.SchemaOK),
		m.RepairCount,
		m.FallbackCount,
		m.Timeouts,
	)
}