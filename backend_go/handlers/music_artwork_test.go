package handlers

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestIsAllowedArtworkURL(t *testing.T) {
	if _, ok := isAllowedArtworkURL("https://i1.sndcdn.com/artworks-abc-t500x500.jpg"); !ok {
		t.Fatalf("expected i1.sndcdn.com to be allowed")
	}
	if _, ok := isAllowedArtworkURL("http://i1.sndcdn.com/artworks-abc.jpg"); ok {
		t.Fatalf("expected plain http to be rejected")
	}
	if _, ok := isAllowedArtworkURL("https://169.254.169.254/latest/meta-data/"); ok {
		t.Fatalf("expected metadata IP to be rejected")
	}
}

func TestMusicArtworkHandler_RejectsDisallowedHost(t *testing.T) {
	req := httptest.NewRequest(http.MethodGet, "/music/artwork?url=https://evil.example.com/a.jpg", nil)
	rec := httptest.NewRecorder()
	MusicArtworkHandler(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for disallowed host, got %d", rec.Code)
	}
}
