package handlers

import (
"context"
"fmt"
)

type AICompleteFunc func(ctx context.Context, systemPrompt, userPrompt string, jsonMode bool) (string, error)

type EnvelopeRunResult struct {
Envelope      AIActionEnvelope
UsedRepair    bool
UsedFallback  bool
SchemaValidOK bool
}

func ExecuteEnvelopeWithRepair(
ctx context.Context,
rawResponse string,
complete AICompleteFunc,
legacyParse func(text string) string,
) EnvelopeRunResult {
if env, err := ParseAndValidateEnvelope(rawResponse); err == nil {
return EnvelopeRunResult{
Envelope:      env,
SchemaValidOK: true,
}
} else if complete != nil {
repairPrompt := BuildEnvelopeRepairPrompt(err.Error(), rawResponse)
repairedRaw, repErr := complete(ctx, "Ты строгий JSON-валидатор. Отвечай только JSON.", repairPrompt, true)
if repErr == nil {
if env2, err2 := ParseAndValidateEnvelope(repairedRaw); err2 == nil {
return EnvelopeRunResult{
Envelope:      env2,
UsedRepair:    true,
SchemaValidOK: true,
}
}
}
}

reply := SanitizeModelOutput(aiClipRunes(rawResponse, 4000))
if legacyParse != nil {
if parsed := SanitizeModelOutput(aiClipRunes(legacyParse(rawResponse), 4000)); parsed != "" {
reply = parsed
}
}
if reply == "" {
reply = fmt.Sprintf("Не удалось разобрать ответ ассистента.")
}

return EnvelopeRunResult{
Envelope: AIActionEnvelope{
Reply:   reply,
Intent:  "chat",
Actions: nil,
},
UsedFallback:  true,
SchemaValidOK: false,
}
}