package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"
)

// ============================================================
// ДОПОЛНИТЕЛЬНЫЕ БАЗЫ ДАННЫХ ТЕКСТОВ ПЕСЕН:
// 1. NetEase Cloud Music (синхронизированные LRC — аниме, поп, электроника, мировые хиты)
// 2. Genius Public Search API + парсер страниц (№1 для русского рэпа, инди, SoundCloud, хип-хопа)
// 3. Lyrist API (быстрый бесплатный агрегатор Genius/Musixmatch)
// ============================================================

// queryNetEaseLyrics ищет синхронизированный LRC-текст в базе NetEase Cloud Music.
func queryNetEaseLyrics(ctx context.Context, client *http.Client, title, artist string, durationSec int) (LyricsResponse, bool) {
	neCtx, cancel := context.WithTimeout(ctx, 4500*time.Millisecond)
	defer cancel()

	q := strings.TrimSpace(title)
	if !isGenericArtist(artist) {
		q = strings.TrimSpace(artist + " " + title)
	}
	if q == "" {
		return LyricsResponse{}, false
	}

	params := url.Values{}
	params.Set("s", q)
	params.Set("type", "1")
	params.Set("limit", "6")
	searchEndpoint := "https://music.163.com/api/search/get?" + params.Encode()

	req, err := http.NewRequestWithContext(neCtx, http.MethodGet, searchEndpoint, nil)
	if err != nil {
		return LyricsResponse{}, false
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/126.0.0.0 Safari/537.36")
	req.Header.Set("Referer", "https://music.163.com/")

	resp, err := client.Do(req)
	if err != nil {
		return LyricsResponse{}, false
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return LyricsResponse{}, false
	}

	var searchRes struct {
		Result struct {
			Songs []struct {
				ID       int64  `json:"id"`
				Name     string `json:"name"`
				Duration int    `json:"duration"` // в миллисекундах
				Artists  []struct {
					Name string `json:"name"`
				} `json:"artists"`
			} `json:"songs"`
		} `json:"result"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 256*1024)).Decode(&searchRes); err != nil {
		return LyricsResponse{}, false
	}

	for _, song := range searchRes.Result.Songs {
		var artistNames []string
		for _, a := range song.Artists {
			if strings.TrimSpace(a.Name) != "" {
				artistNames = append(artistNames, a.Name)
			}
		}
		joinedArtist := strings.Join(artistNames, ", ")
		pseudoRec := lrcLibRecord{
			TrackName:  song.Name,
			ArtistName: joinedArtist,
			Duration:   float64(song.Duration) / 1000.0,
		}
		if !lyricsRecordMatches(pseudoRec, title, artist, durationSec) {
			continue
		}

		lyricEndpoint := fmt.Sprintf("https://music.163.com/api/song/lyric?id=%d&lv=1&tv=-1", song.ID)
		lReq, err := http.NewRequestWithContext(neCtx, http.MethodGet, lyricEndpoint, nil)
		if err != nil {
			continue
		}
		lReq.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/126.0.0.0 Safari/537.36")
		lReq.Header.Set("Referer", "https://music.163.com/")

		lResp, err := client.Do(lReq)
		if err != nil {
			continue
		}
		var lData struct {
			Lrc struct {
				Lyric string `json:"lyric"`
			} `json:"lrc"`
		}
		decodeErr := json.NewDecoder(io.LimitReader(lResp.Body, 256*1024)).Decode(&lData)
		lResp.Body.Close()
		if decodeErr != nil || lResp.StatusCode != http.StatusOK {
			continue
		}

		rawLRC := strings.TrimSpace(lData.Lrc.Lyric)
		if rawLRC == "" {
			continue
		}
		if lines := parseSyncedLRC(rawLRC); len(lines) >= 4 {
			return LyricsResponse{
				Found:         true,
				Synced:        true,
				Lines:         lines,
				Source:        "netease",
				MatchedTitle:  song.Name,
				MatchedArtist: joinedArtist,
			}, true
		}
	}
	return LyricsResponse{}, false
}

// queryGeniusLyrics ищет трек через публичный JSON API Genius и вытягивает чистый текст со страницы.
func queryGeniusLyrics(ctx context.Context, client *http.Client, artist, title string) (LyricsResponse, bool) {
	gCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()

	q := strings.TrimSpace(title)
	if !isGenericArtist(artist) {
		q = strings.TrimSpace(artist + " " + title)
	}
	if q == "" {
		return LyricsResponse{}, false
	}

	endpoint := "https://genius.com/api/search/multi?per_page=5&q=" + url.QueryEscape(q)
	req, err := http.NewRequestWithContext(gCtx, http.MethodGet, endpoint, nil)
	if err != nil {
		return LyricsResponse{}, false
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:128.0) Gecko/20100101 Firefox/128.0")
	req.Header.Set("Accept", "application/json")

	resp, err := client.Do(req)
	if err != nil {
		return LyricsResponse{}, false
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return LyricsResponse{}, false
	}

	var searchPayload struct {
		Response struct {
			Sections []struct {
				Type string `json:"type"`
				Hits []struct {
					Type   string `json:"type"`
					Result struct {
						Title         string `json:"title"`
						URL           string `json:"url"`
						PrimaryArtist struct {
							Name string `json:"name"`
						} `json:"primary_artist"`
					} `json:"result"`
				} `json:"hits"`
			} `json:"sections"`
		} `json:"response"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 256*1024)).Decode(&searchPayload); err != nil {
		return LyricsResponse{}, false
	}

	for _, sec := range searchPayload.Response.Sections {
		if sec.Type != "song" && sec.Type != "top_hit" {
			continue
		}
		for _, hit := range sec.Hits {
			if hit.Type != "song" {
				continue
			}
			r := hit.Result
			if !strings.HasPrefix(r.URL, "https://genius.com/") {
				continue
			}
			pseudoRec := lrcLibRecord{
				TrackName:  r.Title,
				ArtistName: r.PrimaryArtist.Name,
			}
			if !lyricsRecordMatches(pseudoRec, title, artist, 0) {
				continue
			}

			pReq, err := http.NewRequestWithContext(gCtx, http.MethodGet, r.URL, nil)
			if err != nil {
				continue
			}
			pReq.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:128.0) Gecko/20100101 Firefox/128.0")
			pResp, err := client.Do(pReq)
			if err != nil {
				continue
			}
			bodyBytes, readErr := io.ReadAll(io.LimitReader(pResp.Body, 512*1024))
			pResp.Body.Close()
			if readErr != nil || pResp.StatusCode != http.StatusOK {
				continue
			}
			if lyrics := extractLyricsFromHTML(string(bodyBytes)); lyrics != "" {
				return LyricsResponse{
					Found:         true,
					Synced:        false,
					Plain:         lyrics,
					Source:        "genius",
					MatchedTitle:  r.Title,
					MatchedArtist: r.PrimaryArtist.Name,
					SearchURL:     r.URL,
				}, true
			}
		}
	}

	return LyricsResponse{}, false
}

// queryLyristLyrics — быстрый бесплатный JSON-агрегатор (Genius / Musixmatch).
func queryLyristLyrics(ctx context.Context, client *http.Client, ua, artist, title string) (LyricsResponse, bool) {
	if title == "" {
		return LyricsResponse{}, false
	}
	lCtx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()

	var endpoint string
	if !isGenericArtist(artist) {
		endpoint = fmt.Sprintf(
			"https://lyrist.vercel.app/api/%s/%s",
			url.PathEscape(title),
			url.PathEscape(artist),
		)
	} else {
		endpoint = fmt.Sprintf("https://lyrist.vercel.app/api/%s", url.PathEscape(title))
	}

	req, err := http.NewRequestWithContext(lCtx, http.MethodGet, endpoint, nil)
	if err != nil {
		return LyricsResponse{}, false
	}
	req.Header.Set("User-Agent", ua)
	resp, err := client.Do(req)
	if err != nil {
		return LyricsResponse{}, false
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return LyricsResponse{}, false
	}

	var payload struct {
		Lyrics string `json:"lyrics"`
		Title  string `json:"title"`
		Artist string `json:"artist"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 256*1024)).Decode(&payload); err != nil {
		return LyricsResponse{}, false
	}
	plain := strings.TrimSpace(payload.Lyrics)
	if !isPlausibleLyricsText(plain) {
		return LyricsResponse{}, false
	}
	// Проверяем, что вернулась действительно нужная песня
	if payload.Title != "" {
		pseudoRec := lrcLibRecord{
			TrackName:  payload.Title,
			ArtistName: payload.Artist,
		}
		if !lyricsRecordMatches(pseudoRec, title, artist, 0) {
			return LyricsResponse{}, false
		}
	}

	return LyricsResponse{
		Found:         true,
		Synced:        false,
		Plain:         plain,
		Source:        "lyrist",
		MatchedTitle:  payload.Title,
		MatchedArtist: payload.Artist,
	}, true
}

// extractAllArtists возвращает всех исполнителей из коллаба ("АКА, ШГШ" -> ["АКА", "ШГШ"]).
func extractAllArtists(artist string) []string {
	parts := multiArtistSplitRe.Split(strings.TrimSpace(artist), -1)
	seen := make(map[string]struct{})
	var out []string
	for _, p := range parts {
		trimmed := strings.TrimSpace(p)
		if trimmed == "" || isGenericArtist(trimmed) {
			continue
		}
		low := strings.ToLower(trimmed)
		if _, ok := seen[low]; ok {
			continue
		}
		seen[low] = struct{}{}
		out = append(out, trimmed)
	}
	return out
}

// pageTitleMatchesTrack проверяет <title> HTML-страницы из DuckDuckGo, чтобы не вернуть текст чужой песни.
func pageTitleMatchesTrack(htmlBody, wantTitle, wantArtist string) bool {
	start := strings.Index(strings.ToLower(htmlBody), "<title")
	if start < 0 {
		return true
	}
	gt := strings.IndexByte(htmlBody[start:], '>')
	if gt < 0 {
		return true
	}
	rest := htmlBody[start+gt+1:]
	end := strings.Index(strings.ToLower(rest), "</title>")
	if end < 0 {
		return true
	}
	pageTitle := strings.ToLower(strings.TrimSpace(rest[:end]))
	wantTokens := normalizeMatchTokens(wantTitle)
	if len(wantTokens) == 0 {
		return true
	}
	hits := 0
	for _, tok := range wantTokens {
		if strings.Contains(pageTitle, tok) {
			hits++
		}
	}
	if float64(hits)/float64(len(wantTokens)) < 0.5 {
		return false
	}
	if !isGenericArtist(wantArtist) {
		artistTokens := normalizeMatchTokens(wantArtist)
		if len(artistTokens) > 0 {
			for _, tok := range artistTokens {
				if strings.Contains(pageTitle, tok) {
					return true
				}
			}
			// Если в заголовке вообще нет артиста, принимаем только при 100% совпадении названия
			return hits == len(wantTokens)
		}
	}
	return true
}

// queryGeminiLyrics — ИИ-поиск текста песни через Gemini с Google Search Grounding,
// вызывается ТОЛЬКО если все бесплатные базы (LRCLIB, NetEase, Genius, Lyrics.ovh, Lyrist, DuckDuckGo) не нашли текст.
func queryGeminiLyrics(ctx context.Context, client *http.Client, artist, title string) (LyricsResponse, bool) {
	apiKey := strings.TrimSpace(GetAISetting("GEMINI_API_KEY"))
	if apiKey == "" || strings.TrimSpace(title) == "" {
		return LyricsResponse{}, false
	}

	gCtx, cancel := context.WithTimeout(ctx, 7*time.Second)
	defer cancel()

	songDesc := title
	if !isGenericArtist(artist) {
		songDesc = fmt.Sprintf("%s — %s", artist, title)
	}

	prompt := fmt.Sprintf(
		"Найди точный текст песни: %s.\n"+
			"Правила:\n"+
			"1. Используй поиск, чтобы найти реальный текст именно этой песни.\n"+
			"2. Верни ТОЛЬКО текст песни, без приветствий, вступлений, ссылок и пояснений.\n"+
			"3. Если трек инструментальный, текст не найден или ты не уверен в точности — верни ровно одно слово: NOT_FOUND.\n"+
			"4. НИКОГДА не выдумывай слова песни.",
		songDesc,
	)

	modelsToTry := []string{
		"gemini-2.5-flash",
		"gemini-3-flash-preview",
		"gemini-flash-lite-latest",
	}

	for _, modelName := range modelsToTry {
		payload := map[string]interface{}{
			"contents": []map[string]interface{}{
				{
					"role":  "user",
					"parts": []map[string]string{{"text": prompt}},
				},
			},
			"tools": []map[string]interface{}{
				{"google_search": map[string]interface{}{}},
			},
			"generationConfig": map[string]interface{}{
				"temperature":     0.1,
				"maxOutputTokens": 1200,
			},
		}
		rawJSON, _ := json.Marshal(payload)
		endpoint := fmt.Sprintf(
			"https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent?key=%s",
			modelName,
			apiKey,
		)
		req, err := http.NewRequestWithContext(gCtx, http.MethodPost, endpoint, bytes.NewReader(rawJSON))
		if err != nil {
			continue
		}
		req.Header.Set("Content-Type", "application/json; charset=utf-8")

		resp, err := client.Do(req)
		if err != nil {
			continue
		}
		bodyBytes, readErr := io.ReadAll(io.LimitReader(resp.Body, 256*1024))
		resp.Body.Close()
		if readErr != nil || resp.StatusCode != http.StatusOK {
			continue
		}

		var parsed struct {
			Candidates []struct {
				FinishReason string `json:"finishReason"`
				Content      struct {
					Parts []struct {
						Text string `json:"text"`
					} `json:"parts"`
				} `json:"content"`
			} `json:"candidates"`
		}
		if err := json.Unmarshal(bodyBytes, &parsed); err != nil || len(parsed.Candidates) == 0 {
			continue
		}
		cand := parsed.Candidates[0]
		if strings.EqualFold(cand.FinishReason, "RECITATION") || strings.EqualFold(cand.FinishReason, "SAFETY") {
			continue
		}
		var sb strings.Builder
		for _, p := range cand.Content.Parts {
			sb.WriteString(p.Text)
		}
		ans := strings.TrimSpace(sb.String())
		if ans == "" || strings.Contains(strings.ToUpper(ans), "NOT_FOUND") {
			return LyricsResponse{}, false
		}
		// Убираем возможные markdown-ограждения ```
		ans = strings.TrimPrefix(ans, "```")
		ans = strings.TrimSuffix(ans, "```")
		ans = strings.TrimSpace(ans)
		if !isPlausibleLyricsText(ans) {
			continue
		}

		return LyricsResponse{
			Found:         true,
			Synced:        false,
			Plain:         ans,
			Source:        "gemini",
			MatchedTitle:  title,
			MatchedArtist: artist,
		}, true
	}

	return LyricsResponse{}, false
}

// unused guard for strconv import if needed
var _ = strconv.Itoa
