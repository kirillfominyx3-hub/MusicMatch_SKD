package handlers

import (
	"encoding/json"
	"strings"
	"testing"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/models"
)

func TestAIBotActions_FullPlaylistAndTasteSuite(t *testing.T) {
	setupTestDB(t)
	uid := "bot_actions_suite_user"
	now := time.Now().UTC().Format(time.RFC3339)
	pl1 := "pl_suite_1"
	pl2 := "pl_suite_2"

	if _, err := db.DB.Exec(
		`INSERT INTO playlists (id, user_id, name, created_at, updated_at) VALUES (?, ?, ?, ?, ?)`,
		pl1, uid, "Ночной вайб", now, now,
	); err != nil {
		t.Fatalf("insert pl1 failed: %v", err)
	}
	if _, err := db.DB.Exec(
		`INSERT INTO playlists (id, user_id, name, created_at, updated_at) VALUES (?, ?, ?, ?, ?)`,
		pl2, uid, "Утро", now, now,
	); err != nil {
		t.Fatalf("insert pl2 failed: %v", err)
	}

	t1, _ := json.Marshal(models.Track{ID: "s1", Title: "Midnight", Artist: "Beta", DurationSeconds: 240})
	t2, _ := json.Marshal(models.Track{ID: "s2", Title: "Midnight", Artist: "beta", DurationSeconds: 240})
	t3, _ := json.Marshal(models.Track{ID: "s3", Title: "Sunrise", Artist: "Alpha", DurationSeconds: 120})
	t4, _ := json.Marshal(models.Track{ID: "s4", Title: "Noon", Artist: "Gamma", DurationSeconds: 180})

	for i, it := range []struct {
		pl, id, raw string
	}{
		{pl1, "s1", string(t1)},
		{pl1, "s2", string(t2)},
		{pl1, "s3", string(t3)},
		{pl2, "s4", string(t4)},
		{pl2, "s3", string(t3)},
	} {
		if _, err := db.DB.Exec(
			`INSERT INTO playlist_tracks (playlist_id, track_id, track_json, position, added_at) VALUES (?, ?, ?, ?, ?)`,
			it.pl, it.id, it.raw, i+1, now,
		); err != nil {
			t.Fatalf("insert track %d failed: %v", i, err)
		}
	}

	// 1. dedupe_playlist
	plName, removed, err := dedupePlaylistInDB(uid, "ночной")
	if err != nil || removed != 1 || plName != "Ночной вайб" {
		t.Fatalf("dedupe unexpected: name=%q removed=%d err=%v", plName, removed, err)
	}

	// 2. reorder_playlist (artist asc: Alpha -> Beta)
	if _, total, err := reorderPlaylistInDB(uid, "ночной", "artist"); err != nil || total != 2 {
		t.Fatalf("reorder unexpected: total=%d err=%v", total, err)
	}
	items, _ := loadPlaylistItemsForBot(pl1)
	if len(items) != 2 || items[0].track.Artist != "Alpha" {
		t.Fatalf("reorder order mismatch: %+v", items)
	}

	// 3. merge_playlists
	if _, err := mergePlaylistsInDB(uid, "Общий микс", "Ночной вайб | Утро"); err != nil {
		t.Fatalf("merge_playlists failed: %v", err)
	}

	// 4. delete_playlist_track
	if _, lastRemoved, delCount, err := deleteTrackFromPlaylistInDB(uid, "ночной", "midnight"); err != nil || delCount != 1 || !strings.Contains(lastRemoved, "Midnight") {
		t.Fatalf("delete track unexpected: removed=%q count=%d err=%v", lastRemoved, delCount, err)
	}

	// 5. rename_playlist
	oldNm, newNm, err := renamePlaylistInDB(uid, "ночной", "Утренний драйв")
	if err != nil || oldNm != "Ночной вайб" || newNm != "Утренний драйв" {
		t.Fatalf("rename unexpected: old=%q new=%q err=%v", oldNm, newNm, err)
	}

	// 6. taste_summary
	_, _ = db.DB.Exec(`INSERT INTO liked_tracks (user_id, track_id, track_json, created_at) VALUES (?, ?, ?, ?)`, uid, "s1", string(t1), now)
	_, _ = db.DB.Exec(`INSERT INTO liked_tracks (user_id, track_id, track_json, created_at) VALUES (?, ?, ?, ?)`, uid, "s3", string(t3), now)
	summary, err := buildTasteSummaryForBot(uid)
	if err != nil || !strings.Contains(summary, "2 лайк") || !strings.Contains(summary, "Средняя длина трека") {
		t.Fatalf("taste summary unexpected: %q err=%v", summary, err)
	}
}
