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

// resolveYouTubeIOSDirectAudio запрашивает прямой оригинальный аудиопоток (itag 140 / audio/mp4)
// напрямую через YouTube InnerTube IOS-клиент (работает без cookies и без подмены).
// При успехе скачивает точный m4a в audio_cache и возвращает "local:<path>".
func resolveYouTubeIOSDirectAudio(videoID string) (string, error) {
	videoID = strings.TrimSpace(videoID)
	if videoID == "" || strings.HasPrefix(videoID, "sc_") || strings.HasPrefix(videoID, "vk_") {
		return "", fmt.Errorf("not a youtube video id")
	}

	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()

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

	bestURL := ""
	bestContentLen := ""
	bestBitrate := -1
	bestIsMP4 := false
	bestIs140 := false
	bestItag := 0
	for _, f := range parsed.StreamingData.AdaptiveFormats {
		if f.URL == "" || !strings.HasPrefix(f.MimeType, "audio/") {
			continue
		}
		isMP4 := strings.HasPrefix(f.MimeType, "audio/mp4")
		is140 := f.Itag == 140
		better := false
		switch {
		case bestURL == "":
			better = true
		case is140 && !bestIs140:
			better = true
		case is140 == bestIs140 && isMP4 && !bestIsMP4:
			better = true
		case is140 == bestIs140 && isMP4 == bestIsMP4 && f.Bitrate > bestBitrate:
			better = true
		}
		if better {
			bestURL = f.URL
			bestContentLen = f.ContentLength
			bestBitrate = f.Bitrate
			bestIsMP4 = isMP4
			bestIs140 = is140
			bestItag = f.Itag
		}
	}
	if bestURL == "" {
		return "", fmt.Errorf("ios innertube: no direct audio format")
	}

	dlURL := bestURL
	if cl := strings.TrimSpace(bestContentLen); cl != "" && !strings.Contains(dlURL, "&range=") {
		dlURL = dlURL + "&range=0-" + cl
	}
	dlReq, err := http.NewRequestWithContext(ctx, http.MethodGet, dlURL, nil)
	if err != nil {
		return "", err
	}
	dlReq.Header.Set("User-Agent", ytIOSUserAgent)
	dlReq.Header.Set("Origin", "https://www.youtube.com")
	dlReq.Header.Set("Referer", "https://www.youtube.com/")
	dlReq.Header.Set("Range", "bytes=0-")

	dlClient := &http.Client{Timeout: 20 * time.Second}
	dlResp, err := dlClient.Do(dlReq)
	if err != nil {
		return "", fmt.Errorf("ios audio download: %w", err)
	}
	defer dlResp.Body.Close()
	if dlResp.StatusCode != http.StatusOK && dlResp.StatusCode != http.StatusPartialContent {
		return "", fmt.Errorf("ios audio HTTP %d", dlResp.StatusCode)
	}

	cacheDir := getAudioCacheDir()
	if err := os.MkdirAll(cacheDir, 0755); err != nil {
		return "", err
	}
	localPath := filepath.Join(cacheDir, videoID+".m4a")
	tmpPath := filepath.Join(cacheDir, fmt.Sprintf("tmp_ios_%s_%d.raw", videoID, time.Now().UnixNano()))
	outFile, err := os.Create(tmpPath)
	if err != nil {
		return "", err
	}
	written, copyErr := io.Copy(outFile, io.LimitReader(dlResp.Body, maxSingleAudioBytes+1))
	closeErr := outFile.Close()
	if copyErr != nil || closeErr != nil || written < 10000 || written > maxSingleAudioBytes {
		_ = os.Remove(tmpPath)
		return "", fmt.Errorf("ios audio invalid size=%d err=%v", written, copyErr)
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

	log.Printf("[Stream] IOS InnerTube оригинал загружен для %s (itag=%d, bytes=%d, title=%q)", videoID, bestItag, written, parsed.VideoDetails.Title)
	return resURL, nil
}
