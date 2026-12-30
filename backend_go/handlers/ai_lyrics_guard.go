package handlers

import (
"regexp"
"strings"
"unicode"
)

type LyricsModerationDecision struct {
Status     string // "approve" | "pending" | "reject"
ReasonCode string
}

var whisperHallucinationPatterns = []*regexp.Regexp{
regexp.MustCompile(`(?i)(субтитры|редактор субтитров|продолжение следует|подписывайтесь на канал|спасибо за просмотр)`),
regexp.MustCompile(`(?i)\b(subtitles by|amara\.org|thanks for watching|subscribe)\b`),
regexp.MustCompile(`(?i)^[\s♪♫•·\-—_.,!?…]+$`),
}

var urlLikeRe = regexp.MustCompile(`(?i)(https?://|t\.me/|discord\.gg/|www\.)`)

func FilterWhisperTranscript(raw string) (cleaned string, isInstrumental bool) {
lines := strings.Split(raw, "\n")
kept := make([]string, 0, len(lines))
prevNorm := ""
repeatRun := 0

for _, line := range lines {
trim := strings.TrimSpace(line)
if trim == "" {
continue
}
matchedNoise := false
for _, re := range whisperHallucinationPatterns {
if re.MatchString(trim) {
matchedNoise = true
break
}
}
if matchedNoise {
continue
}

norm := strings.ToLower(strings.Join(strings.Fields(trim), " "))
if norm == prevNorm {
repeatRun++
if repeatRun >= 2 {
continue
}
} else {
prevNorm = norm
repeatRun = 0
}

kept = append(kept, aiClipRunes(trim, 240))
}

if len(kept) == 0 {
return "", true
}
return strings.Join(kept, "\n"), false
}

func GuardLyricsSubmissionStage1(lyrics string) LyricsModerationDecision {
trim := strings.TrimSpace(lyrics)
if len([]rune(trim)) < 12 {
return LyricsModerationDecision{Status: "reject", ReasonCode: "too_short"}
}
if len([]rune(trim)) > 16000 {
return LyricsModerationDecision{Status: "pending", ReasonCode: "too_long"}
}
if urlLikeRe.MatchString(trim) {
return LyricsModerationDecision{Status: "pending", ReasonCode: "contains_link"}
}

controlCount := 0
for _, r := range trim {
if unicode.IsControl(r) && r != '\n' && r != '\r' && r != '\t' {
controlCount++
}
}
if controlCount > 0 {
return LyricsModerationDecision{Status: "pending", ReasonCode: "control_chars"}
}

return LyricsModerationDecision{Status: "approve", ReasonCode: "stage1_ok"}
}