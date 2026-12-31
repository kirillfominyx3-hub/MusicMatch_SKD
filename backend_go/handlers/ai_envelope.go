package handlers

import (
	"encoding/json"
	"errors"
	"regexp"
	"strings"
	"unicode"
)

type AIAction struct {
	Type         string `json:"type"`
	Query        string `json:"query,omitempty"`
	PlaylistName string `json:"playlist_name,omitempty"`
	Count        int    `json:"count,omitempty"`
	Reason       string `json:"reason,omitempty"`
}

type AIActionEnvelope struct {
	Reply   string     `json:"reply"`
	Intent  string     `json:"intent"`
	Actions []AIAction `json:"actions"`
}

var allowedIntents = map[string]bool{
	"chat":                  true,
	"play_track":            true,
	"create_playlist":       true,
	"add_to_playlist":       true,
	"like_track":            true,
	"update_prefs":          true,
	"send_telegram":         true,
	"play_discord":          true,
	"radio":                 true,
	"lyrics_explain":        true,
	"smart_radio":           true,
	"merge_playlists":       true,
	"delete_playlist_track": true,
	"reorder_playlist":      true,
	"dedupe_playlist":       true,
	"rename_playlist":       true,
	"taste_summary":         true,
}

var allowedActionTypes = map[string]bool{
	"play":                  true,
	"queue":                 true,
	"create_playlist":       true,
	"add_tracks":            true,
	"like":                  true,
	"set_prefs":             true,
	"telegram_send":         true,
	"discord_play":          true,
	"start_radio":           true,
	"smart_radio":           true,
	"merge_playlists":       true,
	"delete_playlist_track": true,
	"reorder_playlist":      true,
	"dedupe_playlist":       true,
	"rename_playlist":       true,
	"taste_summary":         true,
}

var markdownImgRe = regexp.MustCompile(`!\[[^\]]*\]\([^)]*\)`)

func aiClipRunes(s string, max int) string {
	if max <= 0 {
		return ""
	}
	runes := []rune(s)
	if len(runes) <= max {
		return s
	}
	return string(runes[:max])
}

// WrapUntrusted оборачивает внешние метаданные/тексты в разделители против инъекций.
func WrapUntrusted(tag, raw string, maxRunes int) string {
	safeTag := strings.TrimSpace(tag)
	if safeTag == "" {
		safeTag = "untrusted_data"
	}
	cleaned := strings.Map(func(r rune) rune {
		if unicode.IsControl(r) && r != '\n' && r != '\t' {
			return -1
		}
		return r
	}, raw)
	cleaned = aiClipRunes(strings.TrimSpace(cleaned), maxRunes)
	return "<" + safeTag + ">\n" + cleaned + "\n</" + safeTag + ">"
}

// SanitizeModelOutput убирает неожиданные markdown-изображения из ответа модели.
func SanitizeModelOutput(text string) string {
	out := markdownImgRe.ReplaceAllString(text, "")
	return strings.TrimSpace(out)
}

// BuildEnvelopeRepairPrompt формирует один короткий запрос на ремонт битого JSON.
func BuildEnvelopeRepairPrompt(validationErr, rawOutput string) string {
	return "Верни строго валидный JSON по схеме AIActionEnvelope " +
		"{\"reply\":\"...\",\"intent\":\"chat\",\"actions\":[]}. " +
		"Не добавляй markdown-блоки и пояснения.\n" +
		WrapUntrusted("validation_error", validationErr, 200) + "\n" +
		WrapUntrusted("model_output", rawOutput, 1200)
}

// ParseAndValidateEnvelope проверяет JSON, белый список намерений/действий и лимиты.
func ParseAndValidateEnvelope(raw string) (AIActionEnvelope, error) {
	trimmed := strings.TrimSpace(raw)
	trimmed = strings.TrimPrefix(trimmed, "```json")
	trimmed = strings.TrimPrefix(trimmed, "```")
	trimmed = strings.TrimSuffix(trimmed, "```")
	trimmed = strings.TrimSpace(trimmed)

	var env AIActionEnvelope
	if err := json.Unmarshal([]byte(trimmed), &env); err != nil {
		return AIActionEnvelope{}, err
	}

	env.Reply = SanitizeModelOutput(aiClipRunes(env.Reply, 4000))
	if env.Reply == "" {
		return AIActionEnvelope{}, errors.New("empty reply")
	}

	if !allowedIntents[env.Intent] {
		return AIActionEnvelope{}, errors.New("invalid intent")
	}

	if len(env.Actions) > 8 {
		env.Actions = env.Actions[:8]
	}

	validActions := make([]AIAction, 0, len(env.Actions))
	for _, act := range env.Actions {
		if !allowedActionTypes[act.Type] {
			continue
		}
		act.Query = aiClipRunes(strings.TrimSpace(act.Query), 200)
		act.PlaylistName = aiClipRunes(strings.TrimSpace(act.PlaylistName), 120)
		act.Reason = aiClipRunes(strings.TrimSpace(act.Reason), 240)
		if act.Count < 0 {
			act.Count = 0
		}
		if act.Count > 50 {
			act.Count = 50
		}
		validActions = append(validActions, act)
	}
	env.Actions = validActions
	return env, nil
}
