package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"musicmatch-backend/db"
)

const (
	ytIOSUserAgent     = "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
	ytIOSClientVersion = "20.10.4"
)

type ytIOSPlayerResponse struct {
	PlayabilityStatus struct {
		Status string `json:"status"`
		Reason string `json:"reason"`
	} `json:"playabilityStatus"`
	VideoDetails struct {
		Title         string `json:"title"`
		LengthSeconds string `json:"lengthSeconds"`
	} `json:"videoDetails"`
	StreamingData struct {
		AdaptiveFormats []struct {
			Itag          int    `json:"itag"`
			URL           string `json:"url"`
			MimeType      string `json:"mimeType"`
			Bitrate       int    `json:"bitrate"`
			ContentLength string `json:"contentLength"`
		} `json:"adaptiveFormats"`
	} `json:"streamingData"`
}

func fetchLocalPOToken(ctx context.Context, videoID string) (string, error) {
	baseURL := strings.TrimRight(strings.TrimSpace(os.Getenv("BGUTIL_POT_URL")), "/")
	if baseURL == "" {
		baseURL = "http://127.0.0.1:4416"
	}
	reqBody, _ := json.Marshal(map[string]any{
		"content_binding": videoID,
	})
	pctx, pcancel := context.WithTimeout(ctx, 4*time.Second)
	defer pcancel()
	req, err := http.NewRequestWithContext(pctx, http.MethodPost, baseURL+"/get_pot", bytes.NewReader(reqBody))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json")
	client := &http.Client{Timeout: 4 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("pot HTTP %d", resp.StatusCode)
	}
	var out struct {
		PoToken string `json:"poToken"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 64*1024)).Decode(&out); err != nil {
		return "", err
	}
	if strings.TrimSpace(out.PoToken) == "" {
		return "", fmt.Errorf("empty poToken")
	}
	return strings.TrimSpace(out.PoToken), nil
}

// resolveYouTubeIOSDirectAudio запрашивает прямой оригинальный аудиопоток (itag 140 / audio/mp4)
// напрямую через YouTube InnerTube IOS-клиент (с PO-Token из локального bgutil-pot при наличии).
// При успехе скачивает точный m4a в audio_cache и возвращает "local:<path>".
func resolveYouTubeIOSDirectAudio(videoID string) (string, error) {
	videoID = strings.TrimSpace(videoID)
	if videoID == "" || strings.HasPrefix(videoID, "sc_") || strings.HasPrefix(videoID, "vk_") {
		return "", fmt.Errorf("not a youtube video id")
	}

	ctx, cancel := context.WithTimeout(context.Background(), 28*time.Second)
	defer cancel()

	poToken, potErr := fetchLocalPOToken(ctx, videoID)
	if potErr != nil {
		log.Printf("[Stream] bgutil-pot для %s недоступен: %v", videoID, potErr)
	}

	payload := map[string]any{
		"videoId": videoID,
		"context": map[string]any{
			"client": map[string]any{
				"clientName":    "IOS",
				"clientVersion": ytIOSClientVersion,
				"deviceModel":   "iPhone16,2",
				"hl":            "en",
				"gl":            "US",
			},
		},
	}
	if poToken != "" {
		payload["serviceIntegrityDimensions"] = map[string]any{
			"poToken": poToken,
		}
	}
	bodyBytes, err := json.Marshal(payload)
	if err != nil {
		return "", err
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, "https://www.youtube.com/youtubei/v1/player", bytes.NewReader(bodyBytes))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("User-Agent", ytIOSUserAgent)

	client := &http.Client{Timeout: 8 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return "", fmt.Errorf("ios innertube player request: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("ios innertube HTTP %d", resp.StatusCode)
	}

	raw, err := io.ReadAll(io.LimitReader(resp.Body, 4*1024*1024))
	if err != nil {
		return "", err
	}

	var parsed ytIOSPlayerResponse
	if err := json.Unmarshal(raw, &parsed); err != nil {
		return "", fmt.Errorf("ios innertube parse: %w", err)
	}
	if parsed.PlayabilityStatus.Status != "OK" {
		return "", fmt.Errorf("ios innertube status=%s reason=%s", parsed.PlayabilityStatus.Status, parsed.PlayabilityStatus.Reason)
	}

	// Пробуем сначала audio/mp4 (itag 140), затем progressive itag 18 (часто проходит без 403)
	var candidateURLs []struct {
		url        string
		itag       int
		contentLen string
	}
	for _, f := range parsed.StreamingData.AdaptiveFormats {
		if f.URL == "" || !strings.HasPrefix(f.MimeType, "audio/") {
			continue
		}
		candidateURLs = append(candidateURLs, struct {
			url        string
			itag       int
			contentLen string
		}{url: f.URL, itag: f.Itag, contentLen: f.ContentLength})
	}
	// Сортируем: itag 140 первым, потом остальные audio/*
	bestIdx := -1
	for i, c := range candidateURLs {
		if c.itag == 140 {
			bestIdx = i
			break
		}
	}
	if bestIdx > 0 {
		candidateURLs[0], candidateURLs[bestIdx] = candidateURLs[bestIdx], candidateURLs[0]
	}
	if len(candidateURLs) == 0 {
		return "", fmt.Errorf("ios innertube: no direct audio format")
	}

	dlClient := &http.Client{Timeout: 20 * time.Second}
	var lastStatus int
	var lastErr error
	for _, cand := range candidateURLs {
		dlURL := cand.url
		if poToken != "" && !strings.Contains(dlURL, "&pot=") {
			dlURL = dlURL + "&pot=" + poToken
		}
		dlReq, err := http.NewRequestWithContext(ctx, http.MethodGet, dlURL, nil)
		if err != nil {
			lastErr = err
			continue
		}
		dlReq.Header.Set("User-Agent", ytIOSUserAgent)
		dlReq.Header.Set("Accept", "*/*")
		dlReq.Header.Set("Range", "bytes=0-")

		dlResp, err := dlClient.Do(dlReq)
		if err != nil {
			lastErr = fmt.Errorf("ios audio download: %w", err)
			continue
		}
		if dlResp.StatusCode != http.StatusOK && dlResp.StatusCode != http.StatusPartialContent {
			lastStatus = dlResp.StatusCode
			dlResp.Body.Close()
			continue
		}

		cacheDir := getAudioCacheDir()
		if err := os.MkdirAll(cacheDir, 0755); err != nil {
			dlResp.Body.Close()
			return "", err
		}
		localPath := filepath.Join(cacheDir, videoID+".m4a")
		tmpPath := filepath.Join(cacheDir, fmt.Sprintf("tmp_ios_%s_%d.raw", videoID, time.Now().UnixNano()))
		outFile, err := os.Create(tmpPath)
		if err != nil {
			dlResp.Body.Close()
			return "", err
		}
		written, copyErr := io.Copy(outFile, io.LimitReader(dlResp.Body, maxSingleAudioBytes+1))
		closeErr := outFile.Close()
		dlResp.Body.Close()
		if copyErr != nil || closeErr != nil || written < 10000 || written > maxSingleAudioBytes {
			_ = os.Remove(tmpPath)
			lastErr = fmt.Errorf("ios audio invalid size=%d err=%v", written, copyErr)
			continue
		}
		if err := os.Rename(tmpPath, localPath); err != nil {
			_ = os.Remove(tmpPath)
			return "", err
		}

		resURL := "local:" + localPath
		exp := time.Now().Add(72 * time.Hour)
		streamCacheMu.Lock()
		streamCache[videoID] = streamCacheItem{url: resURL, expiresAt: exp}
		streamCacheMu.Unlock()
		db.SetCachedStreamURL(videoID, resURL, exp.Unix())
		db.MarkTrackLocalCached(videoID, true)
		go cleanupOldAudioCache()

		log.Printf("[Stream] IOS InnerTube оригинал загружен для %s (itag=%d, bytes=%d, title=%q)", videoID, cand.itag, written, parsed.VideoDetails.Title)
		return resURL, nil
	}
	if lastStatus != 0 {
		return "", fmt.Errorf("ios audio HTTP %d", lastStatus)
	}
	if lastErr != nil {
		return "", lastErr
	}
	return "", fmt.Errorf("ios audio failed")
}
