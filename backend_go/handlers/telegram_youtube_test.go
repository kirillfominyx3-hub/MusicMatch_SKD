package handlers

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestExtractYouTubeURLFromText(t *testing.T) {
	cases := []struct {
		name      string
		input     string
		wantID    string
		wantMatch bool
	}{
		{"standard watch", "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s", "dQw4w9WgXcQ", true},
		{"short link", "https://youtu.be/dQw4w9WgXcQ?si=abc123", "dQw4w9WgXcQ", true},
		{"shorts", "https://youtube.com/shorts/AbCdEf12345?feature=share", "AbCdEf12345", true},
		{"mobile watch", "https://m.youtube.com/watch?v=XyZ_12-3456", "XyZ_12-3456", true},
		{"music youtube", "https://music.youtube.com/watch?v=1234567890a", "1234567890a", true},
		{"embedded in sentence", "скачай это пожалуйста https://youtu.be/dQw4w9WgXcQ!", "dQw4w9WgXcQ", true},
		{"plain search query", "The Weeknd Blinding Lights", "", false},
		{"non youtube url", "https://soundcloud.com/artist/track", "", false},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			gotID, gotURL, ok := extractYouTubeURLFromText(tc.input)
			if ok != tc.wantMatch {
				t.Fatalf("ok=%v, want %v (id=%q url=%q)", ok, tc.wantMatch, gotID, gotURL)
			}
			if ok {
				if gotID != tc.wantID {
					t.Fatalf("videoID=%q, want %q", gotID, tc.wantID)
				}
				wantURL := "https://www.youtube.com/watch?v=" + tc.wantID
				if gotURL != wantURL {
					t.Fatalf("canonicalURL=%q, want %q", gotURL, wantURL)
				}
			}
		})
	}
}

func TestParseYouTubeQualitiesAndMarkup(t *testing.T) {
	info := &ytDLPProbeJSON{
		ID:       "dQw4w9WgXcQ",
		Title:    "Test Clip",
		Uploader: "Test Channel",
		Duration: 200,
		Formats: []ytDLPFormatInfo{
			{FormatID: "140", Ext: "m4a", VCodec: "none", ACodec: "mp4a", Filesize: 4 * 1024 * 1024},
			{FormatID: "18", Ext: "mp4", VCodec: "avc1", ACodec: "mp4a", Height: 360, Filesize: 12 * 1024 * 1024},
			{FormatID: "136", Ext: "mp4", VCodec: "avc1", ACodec: "none", Height: 720, Filesize: 30 * 1024 * 1024},
			{FormatID: "137", Ext: "mp4", VCodec: "avc1", ACodec: "none", Height: 1080, Filesize: 60 * 1024 * 1024},
		},
	}

	audioEst, qualities := parseYouTubeQualities(info)
	if audioEst != 4*1024*1024 {
		t.Fatalf("expected audioEst 4MB, got %d", audioEst)
	}
	if len(qualities) != 3 {
		t.Fatalf("expected 3 qualities (360/720/1080), got %+v", qualities)
	}
	// 720p video-only (30MB) + best audio (4MB) = 34MB
	if qualities[1].Height != 720 || qualities[1].EstBytes != 34*1024*1024 {
		t.Fatalf("unexpected 720p estimate: %+v", qualities[1])
	}
	// 1080p video-only (60MB) + best audio (4MB) = 64MB (> 49MB default limit)
	if qualities[2].Height != 1080 || qualities[2].EstBytes != 64*1024*1024 {
		t.Fatalf("unexpected 1080p estimate: %+v", qualities[2])
	}

	sess := &tgYouTubeSession{
		ID:            "abc123",
		Title:         "Test Clip",
		Uploader:      "Test Channel",
		Duration:      200,
		AudioEstBytes: audioEst,
		Qualities:     qualities,
		AsDocument:    false,
		CreatedAt:     time.Now(),
	}

	markup := buildYouTubePickerMarkup(sess)
	raw, _ := json.Marshal(markup)
	s := string(raw)
	if !strings.Contains(s, "ytdl:abc123:audio") || !strings.Contains(s, "ytdl:abc123:720") || !strings.Contains(s, "ytmode:abc123") {
		t.Fatalf("missing expected callback buttons in markup: %s", s)
	}
	if strings.Contains(s, "ytdl:abc123:1080") {
		t.Fatalf("expected >49MB 1080p button to be hidden from markup, got: %s", s)
	}

	// Вертикальный Shorts (720x1280) должен определяться как 720p с MaxHeight=1280
	shortsInfo := &ytDLPProbeJSON{
		ID:       "O8E5CeoNbTs",
		Title:    "Vertical Short",
		Duration: 22,
		Formats: []ytDLPFormatInfo{
			{FormatID: "140", Ext: "m4a", VCodec: "none", ACodec: "mp4a", Filesize: 400 * 1024},
			{FormatID: "298", Ext: "mp4", VCodec: "avc1", ACodec: "none", Width: 720, Height: 1280, Filesize: 2 * 1024 * 1024},
		},
	}
	_, sQualities := parseYouTubeQualities(shortsInfo)
	if len(sQualities) != 1 || sQualities[0].Height != 720 || sQualities[0].MaxHeight != 1280 {
		t.Fatalf("expected vertical Shorts 720p with MaxHeight=1280, got %+v", sQualities)
	}
}

func TestMaxTelegramUploadBytesCustomAPI(t *testing.T) {
	tgMu.Lock()
	orig := tgAPIBaseURL
	tgAPIBaseURL = "https://api.telegram.org"
	tgMu.Unlock()
	defer func() {
		tgMu.Lock()
		tgAPIBaseURL = orig
		tgMu.Unlock()
	}()

	if got := maxTelegramUploadBytes(); got != tgDefaultUploadLimitBytes {
		t.Fatalf("expected default 49MB limit, got %d", got)
	}

	tgMu.Lock()
	tgAPIBaseURL = "http://127.0.0.1:8081"
	tgMu.Unlock()

	if got := maxTelegramUploadBytes(); got != tgLocalAPIUploadLimit {
		t.Fatalf("expected local API 1950MB limit, got %d", got)
	}
}

func TestSendTelegramVideoAndDocumentStreaming(t *testing.T) {
	var lastMethod string
	var lastSupportsStreaming string
	var lastFileField string
	var lastFileData []byte

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		lastMethod = filepath.Base(r.URL.Path)
		if err := r.ParseMultipartForm(10 << 20); err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		lastSupportsStreaming = r.FormValue("supports_streaming")
		for _, field := range []string{"video", "document"} {
			if f, _, err := r.FormFile(field); err == nil {
				lastFileField = field
				lastFileData, _ = io.ReadAll(f)
				f.Close()
			}
		}
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"ok":true}`))
	}))
	defer srv.Close()

	tgMu.Lock()
	origBase := tgAPIBaseURL
	tgAPIBaseURL = srv.URL
	tgMu.Unlock()
	defer func() {
		tgMu.Lock()
		tgAPIBaseURL = origBase
		tgMu.Unlock()
	}()

	tmpFile := filepath.Join(t.TempDir(), "sample.mp4")
	payload := []byte("fake-mp4-binary-payload")
	if err := os.WriteFile(tmpFile, payload, 0644); err != nil {
		t.Fatalf("write temp file: %v", err)
	}

	if err := sendTelegramVideoFileStreaming(context.Background(), "tok", 12345, tmpFile, "clip.mp4", 95, "<b>Clip</b>", []byte("jpg")); err != nil {
		t.Fatalf("sendTelegramVideoFileStreaming failed: %v", err)
	}
	if lastMethod != "sendVideo" || lastFileField != "video" || lastSupportsStreaming != "true" || string(lastFileData) != string(payload) {
		t.Fatalf("unexpected sendVideo capture: method=%q field=%q streaming=%q data=%q", lastMethod, lastFileField, lastSupportsStreaming, string(lastFileData))
	}

	if err := sendTelegramDocumentFileStreaming(context.Background(), "tok", 12345, tmpFile, "clip.mp4", "<b>Clip</b>", nil); err != nil {
		t.Fatalf("sendTelegramDocumentFileStreaming failed: %v", err)
	}
	if lastMethod != "sendDocument" || lastFileField != "document" || lastSupportsStreaming != "" || string(lastFileData) != string(payload) {
		t.Fatalf("unexpected sendDocument capture: method=%q field=%q streaming=%q data=%q", lastMethod, lastFileField, lastSupportsStreaming, string(lastFileData))
	}
}

func TestParsePipedAndInvidiousMirrorResponses(t *testing.T) {
	pipedData := &pipedStreamsResponse{
		Title:        "Shorts Edit",
		Uploader:     "Duo Brando",
		Duration:     22,
		ThumbnailURL: "https://img.example/thumb.jpg",
	}
	pipedData.AudioStreams = append(pipedData.AudioStreams, struct {
		URL           string `json:"url"`
		Format        string `json:"format"`
		MimeType      string `json:"mimeType"`
		Bitrate       int    `json:"bitrate"`
		ContentLength int64  `json:"contentLength"`
	}{
		URL: "https://piped.example/audio.m4a", Format: "M4A", MimeType: "audio/mp4", Bitrate: 128000, ContentLength: 400000,
	})
	pipedData.VideoStreams = append(pipedData.VideoStreams,
		struct {
			URL           string `json:"url"`
			Format        string `json:"format"`
			Quality       string `json:"quality"`
			MimeType      string `json:"mimeType"`
			Width         int    `json:"width"`
			Height        int    `json:"height"`
			Bitrate       int    `json:"bitrate"`
			ContentLength int64  `json:"contentLength"`
			VideoOnly     bool   `json:"videoOnly"`
		}{
			URL: "https://piped.example/360.mp4", Format: "MPEG_4", Quality: "360p", MimeType: "video/mp4", Width: 360, Height: 640, ContentLength: 900000, VideoOnly: false,
		},
		struct {
			URL           string `json:"url"`
			Format        string `json:"format"`
			Quality       string `json:"quality"`
			MimeType      string `json:"mimeType"`
			Width         int    `json:"width"`
			Height        int    `json:"height"`
			Bitrate       int    `json:"bitrate"`
			ContentLength int64  `json:"contentLength"`
			VideoOnly     bool   `json:"videoOnly"`
		}{
			URL: "https://piped.example/1080.mp4", Format: "MPEG_4", Quality: "1080p", MimeType: "video/mp4", Width: 1080, Height: 1920, ContentLength: 4500000, VideoOnly: true,
		},
	)

	pRes, err := parsePipedResponse("https://piped.example", pipedData)
	if err != nil {
		t.Fatalf("parsePipedResponse failed: %v", err)
	}
	if len(pRes.Qualities) != 2 || pRes.Qualities[0].Height != 360 || !pRes.Qualities[0].CombinedStream || pRes.Qualities[1].Height != 1080 || pRes.Qualities[1].DirectAudioURL == "" {
		t.Fatalf("unexpected piped qualities: %+v", pRes.Qualities)
	}

	invData := &invidiousVideoResponse{
		Title:         "Invidious Clip",
		Author:        "Channel",
		LengthSeconds: 60,
	}
	invData.FormatStreams = append(invData.FormatStreams, struct {
		URL          string `json:"url"`
		Itag         string `json:"itag"`
		Type         string `json:"type"`
		QualityLabel string `json:"qualityLabel"`
		Container    string `json:"container"`
		Size         string `json:"size"`
	}{
		Itag: "18", Type: "video/mp4", QualityLabel: "360p", Container: "mp4", Size: "640x360",
	})
	invData.AdaptiveFormats = append(invData.AdaptiveFormats,
		struct {
			URL          string `json:"url"`
			Itag         string `json:"itag"`
			Type         string `json:"type"`
			QualityLabel string `json:"qualityLabel"`
			Container    string `json:"container"`
			Bitrate      string `json:"bitrate"`
			CLen         string `json:"clen"`
			Size         string `json:"size"`
		}{
			Itag: "140", Type: "audio/mp4", Container: "m4a", Bitrate: "128000", CLen: "960000",
		},
		struct {
			URL          string `json:"url"`
			Itag         string `json:"itag"`
			Type         string `json:"type"`
			QualityLabel string `json:"qualityLabel"`
			Container    string `json:"container"`
			Bitrate      string `json:"bitrate"`
			CLen         string `json:"clen"`
			Size         string `json:"size"`
		}{
			Itag: "136", Type: "video/mp4", QualityLabel: "720p", Container: "mp4", Bitrate: "1500000", CLen: "11000000", Size: "720x1280",
		},
	)

	iRes, err := parseInvidiousResponse("https://inv.example", "O8E5CeoNbTs", invData)
	if err != nil {
		t.Fatalf("parseInvidiousResponse failed: %v", err)
	}
	if len(iRes.Qualities) != 2 || iRes.Qualities[1].Height != 720 || !strings.Contains(iRes.Qualities[1].DirectVideoURL, "/latest_version?id=O8E5CeoNbTs&itag=136&local=true") {
		t.Fatalf("unexpected invidious qualities: %+v", iRes.Qualities)
	}

	// Проверяем слияние результатов зеркал и извлечение аудио из muxed MP4, если audioStreams пуст
	only360 := &pipedStreamsResponse{
		Title:    "Muxed Only",
		Uploader: "OkiDoki",
		Duration: 17,
	}
	only360.VideoStreams = append(only360.VideoStreams, struct {
		URL           string `json:"url"`
		Format        string `json:"format"`
		Quality       string `json:"quality"`
		MimeType      string `json:"mimeType"`
		Width         int    `json:"width"`
		Height        int    `json:"height"`
		Bitrate       int    `json:"bitrate"`
		ContentLength int64  `json:"contentLength"`
		VideoOnly     bool   `json:"videoOnly"`
	}{
		URL: "https://piped.example/muxed360.mp4", Format: "MPEG_4", Quality: "360p", MimeType: "video/mp4", ContentLength: 1441343, VideoOnly: false,
	})
	m360, err := parsePipedResponse("https://piped.example", only360)
	if err != nil {
		t.Fatalf("parsePipedResponse muxed failed: %v", err)
	}
	if m360.AudioURL == "" || m360.AudioEstBytes <= 0 {
		t.Fatalf("expected fallback AudioURL & AudioEstBytes from muxed MP4, got url=%q bytes=%d", m360.AudioURL, m360.AudioEstBytes)
	}
	merged := mergeMirrorProbeResults(m360, iRes)
	if len(merged.Qualities) != 2 {
		t.Fatalf("expected merged 360p+720p qualities, got %+v", merged.Qualities)
	}
}
