package handlers

import (
	"testing"

	"musicmatch-backend/models"
)

func TestDetectPlaylistPlatform(t *testing.T) {
	cases := []struct {
		url      string
		want     string
		wantFail bool
	}{
		{"https://www.youtube.com/playlist?list=PL123456", "youtube", false},
		{"https://music.youtube.com/playlist?list=PL123456", "youtube", false},
		{"https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M", "spotify", false},
		{"https://vk.com/music/playlist/-123_456", "vk", false},
		{"https://soundcloud.com/user/sets/my-set", "soundcloud", false},
		{"https://evil.example/playlist?list=123", "", true},
		{"javascript:alert(1)", "", true},
		{"https://user:pass@open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M", "", true},
	}
	for _, tc := range cases {
		got, _, err := detectPlaylistPlatform(tc.url)
		if tc.wantFail {
			if err == nil {
				t.Errorf("detectPlaylistPlatform(%q) expected error, got %q", tc.url, got)
			}
			continue
		}
		if err != nil || got != tc.want {
			t.Errorf("detectPlaylistPlatform(%q) = (%q, %v), want (%q, nil)", tc.url, got, err, tc.want)
		}
	}
}

func TestPickBestTrackMatchPrefersOriginalOverSlowed(t *testing.T) {
	want := spotifyEmbedTrack{
		Title:    "KICK BACK",
		Artist:   "Kenshi Yonezu",
		Duration: 193,
	}
	hits := []models.Track{
		{ID: "bad1", Title: "KICK BACK (Slowed + Reverb)", Artist: "Random Channel", DurationSeconds: 245},
		{ID: "good", Title: "Kenshi Yonezu - KICK BACK", Artist: "Kenshi Yonezu", DurationSeconds: 194},
		{ID: "bad2", Title: "KICK BACK 1 hour loop", Artist: "Loops", DurationSeconds: 3600},
	}
	got := pickBestTrackMatch(want, hits)
	if got == nil || got.ID != "good" {
		t.Fatalf("expected 'good', got %+v", got)
	}
}

func TestCleanSearchTitle(t *testing.T) {
	got := cleanSearchTitle("Song Name (feat. Someone) - Radio Edit")
	if got != "Song Name" {
		t.Fatalf("expected 'Song Name', got %q", got)
	}
}
