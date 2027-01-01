package handlers

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestNormalizeSemver(t *testing.T) {
	if got := normalizeSemver("v1.2.3+45"); got != "1.2.3" {
		t.Fatalf("got %q, want 1.2.3", got)
	}
	if got := normalizeSemver("V2.0.1-beta"); got != "2.0.1" {
		t.Fatalf("got %q, want 2.0.1", got)
	}
}

func TestPickAndroidAPKAsset(t *testing.T) {
	assets := []githubReleaseAsset{
		{Name: "MusicMatch-windows.zip", BrowserDownloadURL: "https://example.com/win.zip"},
		{Name: "app-armeabi.apk", BrowserDownloadURL: "https://example.com/arm.apk"},
		{Name: "MusicMatch-universal-release.apk", BrowserDownloadURL: "https://example.com/universal.apk"},
	}
	if got := pickAndroidAPKAsset(assets); got != "https://example.com/universal.apk" {
		t.Fatalf("got %q, want universal.apk", got)
	}
}

func TestPickAndroidAPKAssetInfo(t *testing.T) {
	assets := []githubReleaseAsset{
		{Name: "app-armeabi.apk", BrowserDownloadURL: "https://example.com/arm.apk", Size: 10},
		{Name: "MusicMatch-universal-release.apk", BrowserDownloadURL: "https://example.com/universal.apk", Size: 999},
	}
	got := pickAndroidAPKAssetInfo(assets)
	if got.BrowserDownloadURL != "https://example.com/universal.apk" || got.Size != 999 {
		t.Fatalf("unexpected asset: %+v", got)
	}
	if empty := pickAndroidAPKAssetInfo(nil); empty.BrowserDownloadURL != "" || empty.Size != 0 {
		t.Fatalf("unexpected empty asset: %+v", empty)
	}
}

func TestAppVersionHandlerEnvOverride(t *testing.T) {
	t.Setenv("APP_LATEST_VERSION", "v1.4.0")
	t.Setenv("APP_DOWNLOAD_URL", "https://cdn.example.com/MusicMatch-1.4.0.apk")
	t.Setenv("APP_CHANGELOG", "Добавлен Центр обновлений")
	t.Setenv("APP_MIN_VERSION", "1.0.0")

	req := httptest.NewRequest(http.MethodGet, "/app/version", nil)
	rec := httptest.NewRecorder()
	AppVersionHandler(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d", rec.Code)
	}
	var info AppVersionInfo
	if err := json.NewDecoder(rec.Body).Decode(&info); err != nil {
		t.Fatalf("decode failed: %v", err)
	}
	if info.LatestVersion != "1.4.0" || info.DownloadURL != "https://cdn.example.com/MusicMatch-1.4.0.apk" {
		t.Fatalf("unexpected version info: %+v", info)
	}

	// Проверяем редирект /app/download/latest
	dlReq := httptest.NewRequest(http.MethodGet, "/app/download/latest", nil)
	dlRec := httptest.NewRecorder()
	AppDownloadLatestHandler(dlRec, dlReq)
	if dlRec.Code != http.StatusFound || dlRec.Header().Get("Location") != "https://cdn.example.com/MusicMatch-1.4.0.apk" {
		t.Fatalf("unexpected redirect: code=%d loc=%q", dlRec.Code, dlRec.Header().Get("Location"))
	}
}
