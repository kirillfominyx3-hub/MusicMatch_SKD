package handlers

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"musicmatch-backend/models"
)

func makeFakeM4ABytes(size int) []byte {
	if size < 16 {
		size = 16
	}
	b := make([]byte, size)
	copy(b[4:8], "ftyp")
	copy(b[8:12], "M4A ")
	return b
}

func TestDownloadYouTubeAudioViaMirrors_CachesLocalM4A(t *testing.T) {
	tmpDir := t.TempDir()
	origWD, _ := os.Getwd()
	if err := os.Chdir(tmpDir); err != nil {
		t.Fatalf("chdir failed: %v", err)
	}
	defer func() { _ = os.Chdir(origWD) }()

	origProbe := probeMirrorsFn
	origDL := downloadStreamFn
	defer func() {
		probeMirrorsFn = origProbe
		downloadStreamFn = origDL
		streamCacheMu.Lock()
		delete(streamCache, "aFY74NjPQ44")
		streamCacheMu.Unlock()
	}()

	probeMirrorsFn = func(ctx context.Context, videoID string) (*ytMirrorProbeResult, error) {
		if videoID != "aFY74NjPQ44" {
			t.Fatalf("unexpected videoID: %s", videoID)
		}
		return &ytMirrorProbeResult{
			Source:         "invidious:https://example.invalid",
			Title:          "Oshi no Ko - Copines x Maneater",
			AudioURL:       "https://example.invalid/audio.m4a",
			AudioUserAgent: "TestUA/1.0",
		}, nil
	}
	downloadStreamFn = func(ctx context.Context, streamURL, userAgent, destPath string, maxBytes int64) (int64, error) {
		data := makeFakeM4ABytes(12000)
		if err := os.WriteFile(destPath, data, 0644); err != nil {
			return 0, err
		}
		return int64(len(data)), nil
	}

	resURL, err := downloadYouTubeAudioViaMirrors("aFY74NjPQ44", "aFY74NjPQ44")
	if err != nil {
		t.Fatalf("expected mirror audio download to succeed, got err: %v", err)
	}
	expectedPath := filepath.Join(getAudioCacheDir(), "aFY74NjPQ44.m4a")
	if resURL != "local:"+expectedPath {
		t.Fatalf("unexpected resURL: got %q, want %q", resURL, "local:"+expectedPath)
	}
	if fi, err := os.Stat(expectedPath); err != nil || fi.Size() != 12000 {
		t.Fatalf("expected cached file of 12000 bytes, err=%v fi=%v", err, fi)
	}
}

func TestFallbackSoundCloudTrack_DRMToYouTubeMirror(t *testing.T) {
	tmpDir := t.TempDir()
	origWD, _ := os.Getwd()
	if err := os.Chdir(tmpDir); err != nil {
		t.Fatalf("chdir failed: %v", err)
	}
	defer func() { _ = os.Chdir(origWD) }()

	origProbe := probeMirrorsFn
	origDL := downloadStreamFn
	origSearchYT := searchYTMusicFn
	origSearchYTFall := searchYTFallFn
	origFetchSC := fetchSCMetaFn
	defer func() {
		probeMirrorsFn = origProbe
		downloadStreamFn = origDL
		searchYTMusicFn = origSearchYT
		searchYTFallFn = origSearchYTFall
		fetchSCMetaFn = origFetchSC
		streamCacheMu.Lock()
		delete(streamCache, "sc_1284547024")
		streamCacheMu.Unlock()
	}()

	fetchSCMetaFn = func(rawID string) (string, string) {
		if rawID != "1284547024" {
			t.Fatalf("unexpected rawID: %s", rawID)
		}
		return "Night Dancer", "imase"
	}
	searchYTMusicFn = func(query string, limit int) ([]models.Track, error) {
		if !strings.Contains(strings.ToLower(query), "night dancer") {
			t.Fatalf("unexpected yt query: %q", query)
		}
		return []models.Track{
			{ID: "kagoEGKHblU", VideoID: "kagoEGKHblU", Title: "NIGHT DANCER", Artist: "imase", DurationSeconds: 210},
		}, nil
	}
	searchYTFallFn = func(query string, limit int) ([]models.Track, error) {
		return nil, fmt.Errorf("should not be called when YTMusic succeeds")
	}
	probeMirrorsFn = func(ctx context.Context, videoID string) (*ytMirrorProbeResult, error) {
		if videoID != "kagoEGKHblU" {
			t.Fatalf("unexpected mirror videoID: %s", videoID)
		}
		return &ytMirrorProbeResult{
			Source:   "invidious:https://example.invalid",
			AudioURL: "https://example.invalid/night-dancer.m4a",
		}, nil
	}
	downloadStreamFn = func(ctx context.Context, streamURL, userAgent, destPath string, maxBytes int64) (int64, error) {
		data := makeFakeM4ABytes(15000)
		if err := os.WriteFile(destPath, data, 0644); err != nil {
			return 0, err
		}
		return int64(len(data)), nil
	}

	resURL, err := fallbackSoundCloudTrack("sc_1284547024", "1284547024", "", "")
	if err != nil {
		t.Fatalf("expected SoundCloud->YouTube fallback to succeed, got err: %v", err)
	}
	expectedPath := filepath.Join(getAudioCacheDir(), "sc_1284547024.m4a")
	if resURL != "local:"+expectedPath {
		t.Fatalf("unexpected resURL: got %q, want %q", resURL, "local:"+expectedPath)
	}
}

func TestFallbackSoundCloudTrack_SkipsFailedRawIDAndPreviews(t *testing.T) {
	origSearchYT := searchYTMusicFn
	origSearchYTFall := searchYTFallFn
	origSearchSC := searchSCFn
	origDownloadAudio := downloadAudioFn
	defer func() {
		searchYTMusicFn = origSearchYT
		searchYTFallFn = origSearchYTFall
		searchSCFn = origSearchSC
		downloadAudioFn = origDownloadAudio
	}()

	searchYTMusicFn = func(query string, limit int) ([]models.Track, error) {
		return nil, fmt.Errorf("yt unavailable")
	}
	searchYTFallFn = func(query string, limit int) ([]models.Track, error) {
		return nil, fmt.Errorf("yt unavailable")
	}
	searchSCFn = func(query string, limit int) ([]models.Track, error) {
		return []models.Track{
			{ID: "sc_1284547024", DurationSeconds: 180, IsPreview: false}, // same failed ID -> must skip
			{ID: "sc_222222", DurationSeconds: 30, IsPreview: true},       // Go+ preview -> must skip
			{ID: "sc_333333", DurationSeconds: 195, IsPreview: false},     // valid alternative
		}, nil
	}
	var attempted []string
	downloadAudioFn = func(videoID, ytdlpTarget string) (string, error) {
		attempted = append(attempted, ytdlpTarget)
		return "local:/tmp/" + videoID + ".m4a", nil
	}

	res, err := fallbackSoundCloudTrack("sc_1284547024", "1284547024", "Some Song", "Some Artist")
	if err != nil {
		t.Fatalf("expected alt-upload fallback to succeed, got err: %v", err)
	}
	if res != "local:/tmp/sc_1284547024.m4a" {
		t.Fatalf("unexpected result: %q", res)
	}
	if len(attempted) != 1 || attempted[0] != "https://api.soundcloud.com/tracks/333333" {
		t.Fatalf("unexpected attempted targets: %v", attempted)
	}
}

func TestResolveYouTubeMirrorDirectURL_StreamsFirstValidCandidateImmediately(t *testing.T) {
	tmpDir := t.TempDir()
	origWD, _ := os.Getwd()
	if err := os.Chdir(tmpDir); err != nil {
		t.Fatalf("chdir failed: %v", err)
	}
	defer func() { _ = os.Chdir(origWD) }()

	origProbe := probeMirrorsFn
	origDirectProbe := probeDirectAudioURLFn
	origDL := downloadStreamFn
	defer func() {
		probeMirrorsFn = origProbe
		probeDirectAudioURLFn = origDirectProbe
		downloadStreamFn = origDL
		streamCacheMu.Lock()
		delete(streamCache, "fastMirr001")
		streamCacheMu.Unlock()
	}()

	probeMirrorsFn = func(ctx context.Context, videoID string) (*ytMirrorProbeResult, error) {
		return &ytMirrorProbeResult{
			Source:   "invidious:https://mirror.test",
			AudioURL: "https://mirror.test/dead.m4a",
			AltAudioURLs: []string{
				"https://mirror.test/fast-ok.m4a",
			},
		}, nil
	}
	probeDirectAudioURLFn = func(u string) bool {
		return u == "https://mirror.test/fast-ok.m4a"
	}
	bgDownloadStarted := make(chan struct{}, 1)
	downloadStreamFn = func(ctx context.Context, streamURL, userAgent, destPath string, maxBytes int64) (int64, error) {
		select {
		case bgDownloadStarted <- struct{}{}:
		default:
		}
		data := makeFakeM4ABytes(12000)
		if err := os.WriteFile(destPath, data, 0644); err != nil {
			return 0, err
		}
		return int64(len(data)), nil
	}

	got, err := resolveYouTubeMirrorDirectURL("fastMirr001", "fastMirr001", nil)
	if err != nil {
		t.Fatalf("expected instant direct mirror URL, got err: %v", err)
	}
	if got != "https://mirror.test/fast-ok.m4a" {
		t.Fatalf("expected fast-ok.m4a direct stream URL, got %q", got)
	}
}

func TestExtractAudioURLWithHint_SoundCloudFastDirectStream(t *testing.T) {
	tmpDir := t.TempDir()
	origWD, _ := os.Getwd()
	if err := os.Chdir(tmpDir); err != nil {
		t.Fatalf("chdir failed: %v", err)
	}
	defer func() { _ = os.Chdir(origWD) }()

	origSCDirect := extractSoundCloudDirectFn
	defer func() {
		extractSoundCloudDirectFn = origSCDirect
		streamCacheMu.Lock()
		delete(streamCache, "sc_999888777")
		streamCacheMu.Unlock()
	}()

	extractSoundCloudDirectFn = func(rawID string) (string, error) {
		if rawID != "999888777" {
			t.Fatalf("unexpected rawID: %s", rawID)
		}
		return "https://cf-media.sndcdn.com/fast.mp3", nil
	}

	got, err := extractAudioURLWithHint("sc_999888777", "Fast Track", "Artist")
	if err != nil {
		t.Fatalf("expected fast SoundCloud direct URL, got err: %v", err)
	}
	if got != "https://cf-media.sndcdn.com/fast.mp3" {
		t.Fatalf("expected direct SoundCloud URL, got %q", got)
	}
}

func TestIsDeadProxyError_Timeouts(t *testing.T) {
	if !isDeadProxyError("", fmt.Errorf("signal: killed")) {
		t.Fatalf("expected signal: killed to be treated as dead/slow proxy error")
	}
	if !isDeadProxyError("context deadline exceeded", nil) {
		t.Fatalf("expected context deadline exceeded to be treated as dead/slow proxy error")
	}
}
