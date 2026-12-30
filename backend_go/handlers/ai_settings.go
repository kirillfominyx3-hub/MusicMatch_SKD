package handlers

import (
	"os"
	"strings"

	"musicmatch-backend/db"
)

// GetAISetting читает ключ сначала из admin_settings (БД), затем из окружения.
func GetAISetting(key string) string {
	key = strings.TrimSpace(key)
	if key == "" {
		return ""
	}
	if v := strings.TrimSpace(db.GetAdminSetting(key)); v != "" {
		return v
	}
	return strings.TrimSpace(os.Getenv(key))
}

// MaskSecret безопасно маскирует секреты для логов.
func MaskSecret(val string) string {
	v := strings.TrimSpace(val)
	if v == "" {
		return "<empty>"
	}
	if len(v) <= 8 {
		return "***"
	}
	return v[:4] + "***" + v[len(v)-3:]
}