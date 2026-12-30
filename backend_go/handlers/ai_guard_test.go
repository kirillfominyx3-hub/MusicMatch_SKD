package handlers

import (
"context"
"errors"
"testing"
)

func TestExecuteEnvelopeWithRepair_RepairsBrokenJSON(t *testing.T) {
res := ExecuteEnvelopeWithRepair(
context.Background(),
"not json at all",
func(ctx context.Context, sys, prompt string, jsonMode bool) (string, error) {
return `{"reply":"Готово","intent":"chat","actions":[]}`, nil
},
nil,
)
if !res.SchemaValidOK || !res.UsedRepair || res.Envelope.Reply != "Готово" {
t.Fatalf("unexpected repair result: %+v", res)
}
}

func TestExecuteEnvelopeWithRepair_FallsBackToLegacy(t *testing.T) {
res := ExecuteEnvelopeWithRepair(
context.Background(),
"raw text",
func(ctx context.Context, sys, prompt string, jsonMode bool) (string, error) {
return "", errors.New("timeout")
},
func(text string) string { return "fallback:" + text },
)
if res.SchemaValidOK || !res.UsedFallback || res.Envelope.Reply != "fallback:raw text" {
t.Fatalf("unexpected fallback result: %+v", res)
}
}

func TestFilterWhisperTranscript_DropsHallucinations(t *testing.T) {
text, instr := FilterWhisperTranscript("Редактор субтитров А. Сидоров\nThanks for watching\n")
if !instr || text != "" {
t.Fatalf("expected instrumental, got text=%q instr=%v", text, instr)
}
}

func TestGuardLyricsSubmissionStage1_QuarantinesLinks(t *testing.T) {
dec := GuardLyricsSubmissionStage1("Куплет 1\nСмотри ссылку https://example.com/spam")
if dec.Status != "pending" || dec.ReasonCode != "contains_link" {
t.Fatalf("unexpected moderation decision: %+v", dec)
}
}