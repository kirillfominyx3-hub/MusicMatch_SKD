package handlers

import (
	"regexp"
	"strings"
)

type PlaylistCandidate struct {
	ID              string
	Title           string
	Artist          string
	Source          string
	DurationSeconds int
	IsPreview       bool
	Reason          string
}

var noiseTitleRe = regexp.MustCompile(`(?i)\b(official\s*(video|audio|lyric\s*video)|lyrics?|prod\.\s*by\s+[^)\]]+|remastered|hd|hq)\b`)
var nonWordRe = regexp.MustCompile(`[^\p{L}\p{N}\s]+`)

func aiNormKey(artist, title string) string {
	a := strings.ToLower(strings.TrimSpace(artist))
	t := noiseTitleRe.ReplaceAllString(strings.ToLower(strings.TrimSpace(title)), " ")
	a = strings.Join(strings.Fields(nonWordRe.ReplaceAllString(a, " ")), " ")
	t = strings.Join(strings.Fields(nonWordRe.ReplaceAllString(t, " ")), " ")
	return a + "|" + t
}

func isLikelyPreview(c PlaylistCandidate) bool {
	if c.IsPreview {
		return true
	}
	if strings.EqualFold(strings.TrimSpace(c.Source), "soundcloud") && c.DurationSeconds >= 28 && c.DurationSeconds <= 31 {
		return true
	}
	return false
}

// CuratePlaylistCandidates убирает дубли, 30-сек превью и ограничивает перекос в одного артиста.
func CuratePlaylistCandidates(items []PlaylistCandidate, targetCount int, maxPerArtist int) []PlaylistCandidate {
	if targetCount <= 0 {
		targetCount = 15
	}
	if maxPerArtist <= 0 {
		maxPerArtist = 2
	}

	seenKeys := make(map[string]bool, len(items))
	seenIDs := make(map[string]bool, len(items))
	artistCount := make(map[string]int)
	out := make([]PlaylistCandidate, 0, targetCount)

	for _, item := range items {
		if len(out) >= targetCount {
			break
		}
		if isLikelyPreview(item) {
			continue
		}
		id := strings.TrimSpace(item.ID)
		if id != "" && seenIDs[id] {
			continue
		}
		key := aiNormKey(item.Artist, item.Title)
		if key == "|" || seenKeys[key] {
			continue
		}
		artistKey := strings.ToLower(strings.TrimSpace(item.Artist))
		if artistKey != "" && artistCount[artistKey] >= maxPerArtist {
			continue
		}

		if id != "" {
			seenIDs[id] = true
		}
		seenKeys[key] = true
		if artistKey != "" {
			artistCount[artistKey]++
		}
		item.Reason = aiClipRunes(strings.TrimSpace(item.Reason), 140)
		out = append(out, item)
	}
	return out
}