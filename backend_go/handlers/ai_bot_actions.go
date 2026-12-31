package handlers

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"sort"
	"strings"
	"time"

	"musicmatch-backend/db"
	"musicmatch-backend/models"
)

func findUserPlaylistForBot(userID, playlistName string) (plID, plName string, err error) {
	if db.DB == nil || strings.TrimSpace(userID) == "" {
		return "", "", fmt.Errorf("база данных недоступна")
	}
	nameQ := strings.ToLower(strings.TrimSpace(playlistName))
	if nameQ == "" || nameQ == "последний" || nameQ == "last" {
		err = db.DB.QueryRow(
			`SELECT id, name FROM playlists WHERE user_id = ? ORDER BY updated_at DESC LIMIT 1`,
			userID,
		).Scan(&plID, &plName)
		if err != nil {
			return "", "", fmt.Errorf("плейлист не найден")
		}
		return plID, plName, nil
	}

	rows, err := db.DB.Query(
		`SELECT id, name FROM playlists WHERE user_id = ? ORDER BY updated_at DESC LIMIT 50`,
		userID,
	)
	if err != nil {
		return "", "", err
	}
	defer rows.Close()

	for rows.Next() {
		var id, nm string
		if rows.Scan(&id, &nm) == nil {
			if strings.Contains(strings.ToLower(nm), nameQ) {
				return id, nm, nil
			}
		}
	}
	return "", "", fmt.Errorf("плейлист «%s» не найден", playlistName)
}

type botPlaylistRowItem struct {
	trackID string
	rawJSON string
	track   models.Track
}

func loadPlaylistItemsForBot(plID string) ([]botPlaylistRowItem, error) {
	rows, err := db.DB.Query(
		`SELECT track_id, track_json FROM playlist_tracks WHERE playlist_id = ? ORDER BY position ASC`,
		plID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var items []botPlaylistRowItem
	for rows.Next() {
		var tid, raw string
		if rows.Scan(&tid, &raw) == nil {
			var tr models.Track
			_ = json.Unmarshal([]byte(raw), &tr)
			items = append(items, botPlaylistRowItem{trackID: tid, rawJSON: raw, track: tr})
		}
	}
	return items, nil
}

func replacePlaylistItemsInDB(plID string, items []botPlaylistRowItem) error {
	tx, err := db.DB.Begin()
	if err != nil {
		return err
	}
	if _, err := tx.Exec(`DELETE FROM playlist_tracks WHERE playlist_id = ?`, plID); err != nil {
		_ = tx.Rollback()
		return err
	}
	now := time.Now().UTC().Format(time.RFC3339)
	for i, it := range items {
		if _, err := tx.Exec(
			`INSERT INTO playlist_tracks (playlist_id, track_id, track_json, position, added_at) VALUES (?, ?, ?, ?, ?)`,
			plID, it.trackID, it.rawJSON, i+1, now,
		); err != nil {
			_ = tx.Rollback()
			return err
		}
	}
	_, _ = tx.Exec(`UPDATE playlists SET updated_at = ? WHERE id = ?`, now, plID)
	return tx.Commit()
}

func dedupePlaylistInDB(userID, playlistName string) (string, int, error) {
	plID, plName, err := findUserPlaylistForBot(userID, playlistName)
	if err != nil {
		return "", 0, err
	}
	items, err := loadPlaylistItemsForBot(plID)
	if err != nil {
		return plName, 0, err
	}

	seen := make(map[string]bool, len(items))
	var keep []botPlaylistRowItem
	removed := 0
	for _, it := range items {
		key := strings.ToLower(strings.TrimSpace(it.trackID))
		artist := strings.ToLower(strings.Join(strings.Fields(it.track.Artist), " "))
		title := strings.ToLower(strings.Join(strings.Fields(it.track.Title), " "))
		if artist != "" || title != "" {
			key = artist + "|" + title
		}
		if seen[key] {
			removed++
			continue
		}
		seen[key] = true
		keep = append(keep, it)
	}
	if removed == 0 {
		return plName, 0, nil
	}
	if err := replacePlaylistItemsInDB(plID, keep); err != nil {
		return plName, 0, err
	}
	return plName, removed, nil
}

func renamePlaylistInDB(userID, oldName, newName string) (string, string, error) {
	newName = strings.TrimSpace(newName)
	if newName == "" {
		return "", "", fmt.Errorf("новое название плейлиста пустое")
	}
	if len([]rune(newName)) > 80 {
		newName = string([]rune(newName)[:80])
	}
	plID, currentName, err := findUserPlaylistForBot(userID, oldName)
	if err != nil {
		return "", "", err
	}
	now := time.Now().UTC().Format(time.RFC3339)
	if _, err := db.DB.Exec(`UPDATE playlists SET name = ?, updated_at = ? WHERE id = ? AND user_id = ?`, newName, now, plID, userID); err != nil {
		return currentName, "", err
	}
	return currentName, newName, nil
}

func deleteTrackFromPlaylistInDB(userID, playlistName, trackQuery string) (string, string, int, error) {
	plID, plName, err := findUserPlaylistForBot(userID, playlistName)
	if err != nil {
		return "", "", 0, err
	}
	q := strings.ToLower(strings.TrimSpace(trackQuery))
	if q == "" {
		return plName, "", 0, fmt.Errorf("не указан трек для удаления")
	}
	items, err := loadPlaylistItemsForBot(plID)
	if err != nil {
		return plName, "", 0, err
	}
	var keep []botPlaylistRowItem
	removed := 0
	var lastRemoved string
	for _, it := range items {
		haystack := strings.ToLower(it.track.Artist + " " + it.track.Title + " " + it.trackID)
		if strings.Contains(haystack, q) {
			removed++
			lastRemoved = strings.TrimSpace(it.track.Artist + " — " + it.track.Title)
			continue
		}
		keep = append(keep, it)
	}
	if removed == 0 {
		return plName, "", 0, nil
	}
	if err := replacePlaylistItemsInDB(plID, keep); err != nil {
		return plName, "", 0, err
	}
	return plName, lastRemoved, removed, nil
}

func reorderPlaylistInDB(userID, playlistName, mode string) (string, int, error) {
	plID, plName, err := findUserPlaylistForBot(userID, playlistName)
	if err != nil {
		return "", 0, err
	}
	items, err := loadPlaylistItemsForBot(plID)
	if err != nil {
		return plName, 0, err
	}
	if len(items) < 2 {
		return plName, len(items), nil
	}
	m := strings.ToLower(strings.TrimSpace(mode))
	switch {
	case strings.Contains(m, "short") || strings.Contains(m, "коротк") || strings.Contains(m, "dur_asc"):
		sort.SliceStable(items, func(i, j int) bool {
			return items[i].track.DurationSeconds < items[j].track.DurationSeconds
		})
	case strings.Contains(m, "long") || strings.Contains(m, "длин") || strings.Contains(m, "dur_desc"):
		sort.SliceStable(items, func(i, j int) bool {
			return items[i].track.DurationSeconds > items[j].track.DurationSeconds
		})
	case strings.Contains(m, "artist") || strings.Contains(m, "исполн"):
		sort.SliceStable(items, func(i, j int) bool {
			return strings.ToLower(items[i].track.Artist) < strings.ToLower(items[j].track.Artist)
		})
	case strings.Contains(m, "title") || strings.Contains(m, "назв"):
		sort.SliceStable(items, func(i, j int) bool {
			return strings.ToLower(items[i].track.Title) < strings.ToLower(items[j].track.Title)
		})
	default:
		// Обратный порядок по умолчанию (свежие треки наверх)
		for i, j := 0, len(items)-1; i < j; i, j = i+1, j-1 {
			items[i], items[j] = items[j], items[i]
		}
	}
	if err := replacePlaylistItemsInDB(plID, items); err != nil {
		return plName, 0, err
	}
	return plName, len(items), nil
}

// mergePlaylistsInDB объединяет два плейлиста (query = "Источник 1 | Источник 2") в новый playlistName.
func mergePlaylistsInDB(userID, targetName, sourcesSpec string) (string, error) {
	parts := strings.Split(sourcesSpec, "|")
	if len(parts) < 2 {
		parts = strings.Split(sourcesSpec, ",")
	}
	if len(parts) < 2 {
		return "", fmt.Errorf("укажи два плейлиста через «|»")
	}
	seen := make(map[string]bool)
	var merged []models.Track
	var sourceNames []string
	for _, rawSrc := range parts {
		src := strings.TrimSpace(rawSrc)
		if src == "" {
			continue
		}
		plID, plName, err := findUserPlaylistForBot(userID, src)
		if err != nil {
			continue
		}
		sourceNames = append(sourceNames, plName)
		items, err := loadPlaylistItemsForBot(plID)
		if err != nil {
			continue
		}
		for _, it := range items {
			key := strings.ToLower(strings.TrimSpace(it.track.Artist + "|" + it.track.Title))
			if key == "|" {
				key = it.trackID
			}
			if seen[key] {
				continue
			}
			seen[key] = true
			if it.track.ID != "" {
				merged = append(merged, it.track)
			}
		}
	}
	if len(merged) == 0 {
		return "", fmt.Errorf("не удалось найти треки в указанных плейлистах")
	}
	if strings.TrimSpace(targetName) == "" {
		targetName = "Микс: " + strings.Join(sourceNames, " + ")
	}
	desc := "Объединён из: " + strings.Join(sourceNames, ", ")
	return saveTracksAsPlaylistInDB(userID, targetName, desc, merged)
}

func buildTasteSummaryForBot(userID string) (string, error) {
	if db.DB == nil || strings.TrimSpace(userID) == "" {
		return "", fmt.Errorf("база данных недоступна")
	}
	var totalLikes, totalPlaylists int
	_ = db.DB.QueryRow(`SELECT COUNT(*) FROM liked_tracks WHERE user_id = ?`, userID).Scan(&totalLikes)
	_ = db.DB.QueryRow(`SELECT COUNT(*) FROM playlists WHERE user_id = ?`, userID).Scan(&totalPlaylists)

	rows, err := db.DB.Query(`SELECT track_json FROM liked_tracks WHERE user_id = ? ORDER BY created_at DESC LIMIT 200`, userID)
	if err != nil {
		return "", err
	}
	defer rows.Close()

	artistCounts := make(map[string]int)
	var totalDur int
	var durCount int
	for rows.Next() {
		var raw string
		if rows.Scan(&raw) == nil {
			var tr models.Track
			if json.Unmarshal([]byte(raw), &tr) == nil {
				a := strings.TrimSpace(tr.Artist)
				if a != "" {
					artistCounts[a]++
				}
				if tr.DurationSeconds > 0 {
					totalDur += tr.DurationSeconds
					durCount++
				}
			}
		}
	}

	type kv struct {
		name  string
		count int
	}
	list := make([]kv, 0, len(artistCounts))
	for k, v := range artistCounts {
		list = append(list, kv{name: k, count: v})
	}
	sort.Slice(list, func(i, j int) bool {
		if list[i].count != list[j].count {
			return list[i].count > list[j].count
		}
		return list[i].name < list[j].name
	})
	if len(list) > 5 {
		list = list[:5]
	}

	var sb strings.Builder
	fmt.Fprintf(&sb, "Твоя медиатека: %d лайк(ов), %d плейлист(ов).", totalLikes, totalPlaylists)
	if durCount > 0 {
		avg := totalDur / durCount
		fmt.Fprintf(&sb, " Средняя длина трека: %d:%02d.", avg/60, avg%60)
	}
	if len(list) > 0 {
		sb.WriteString("\nТоп исполнителей:")
		for i, it := range list {
			fmt.Fprintf(&sb, "\n%d. %s — %d", i+1, it.name, it.count)
		}
	}
	return sb.String(), nil
}

func buildSmartRadioTracksForBot(userID, query string, count int) []models.Track {
	if count <= 0 || count > 50 {
		count = 15
	}
	raw := resolveBatchTracksForBot(query, count*2)
	if len(raw) == 0 {
		return nil
	}
	liked := getUserLikedTracksForBot(userID, 200)
	likedSet := make(map[string]bool, len(liked))
	for _, lt := range liked {
		likedSet[strings.ToLower(strings.TrimSpace(lt.Artist+"|"+lt.Title))] = true
	}
	lowQ := strings.ToLower(query)
	noRemix := strings.Contains(lowQ, "без ремикс") || strings.Contains(lowQ, "no remix")

	var out []models.Track
	for _, tr := range raw {
		if noRemix && (strings.Contains(strings.ToLower(tr.Title), "remix") || strings.Contains(strings.ToLower(tr.Title), "ремикс")) {
			continue
		}
		key := strings.ToLower(strings.TrimSpace(tr.Artist + "|" + tr.Title))
		if likedSet[key] {
			continue
		}
		out = append(out, tr)
		if len(out) >= count {
			break
		}
	}
	if len(out) == 0 {
		if len(raw) > count {
			return raw[:count]
		}
		return raw
	}
	return out
}

func executeEnvelopeActions(ctx context.Context, senderID string, actions []AIAction) {
	for _, act := range actions {
		switch act.Type {
		case "dedupe_playlist":
			plName, removed, err := dedupePlaylistInDB(senderID, act.PlaylistName)
			if err != nil {
				log.Printf("[AI Bot] dedupe_playlist error for %s: %v", senderID, err)
				sendBotChatPayload(senderID, "bot_err", "Не удалось очистить плейлист: "+err.Error())
				continue
			}
			label := fmt.Sprintf("«%s»: дублей не найдено", plName)
			if removed > 0 {
				label = fmt.Sprintf("«%s»: удалено дублей — %d", plName, removed)
			}
			sendBotChatPayload(senderID, "bot_act", buildActionCardPayload(map[string]interface{}{
				"type":  "open_tab",
				"route": "/playlists",
				"label": label,
			}))

		case "rename_playlist":
			oldName, newName, err := renamePlaylistInDB(senderID, act.PlaylistName, act.Query)
			if err != nil {
				log.Printf("[AI Bot] rename_playlist error for %s: %v", senderID, err)
				sendBotChatPayload(senderID, "bot_err", "Не удалось переименовать плейлист: "+err.Error())
				continue
			}
			sendBotChatPayload(senderID, "bot_act", buildActionCardPayload(map[string]interface{}{
				"type":  "open_tab",
				"route": "/playlists",
				"label": fmt.Sprintf("Плейлист «%s» переименован в «%s»", oldName, newName),
			}))

		case "delete_playlist_track":
			plName, removedName, count, err := deleteTrackFromPlaylistInDB(senderID, act.PlaylistName, act.Query)
			if err != nil {
				sendBotChatPayload(senderID, "bot_err", "Не удалось удалить трек: "+err.Error())
				continue
			}
			label := fmt.Sprintf("В «%s» трек по запросу «%s» не найден", plName, act.Query)
			if count > 0 {
				label = fmt.Sprintf("Из «%s» удалено (%d): %s", plName, count, removedName)
			}
			sendBotChatPayload(senderID, "bot_act", buildActionCardPayload(map[string]interface{}{
				"type":  "open_tab",
				"route": "/playlists",
				"label": label,
			}))

		case "reorder_playlist":
			plName, total, err := reorderPlaylistInDB(senderID, act.PlaylistName, act.Query)
			if err != nil {
				sendBotChatPayload(senderID, "bot_err", "Не удалось пересортировать плейлист: "+err.Error())
				continue
			}
			sendBotChatPayload(senderID, "bot_act", buildActionCardPayload(map[string]interface{}{
				"type":  "open_tab",
				"route": "/playlists",
				"label": fmt.Sprintf("«%s» пересортирован (%d треков)", plName, total),
			}))

		case "merge_playlists":
			plPayload, err := mergePlaylistsInDB(senderID, act.PlaylistName, act.Query)
			if err != nil {
				sendBotChatPayload(senderID, "bot_err", "Не удалось объединить плейлисты: "+err.Error())
				continue
			}
			sendBotChatPayload(senderID, "bot_pl", plPayload)

		case "taste_summary":
			summary, err := buildTasteSummaryForBot(senderID)
			if err == nil && summary != "" {
				sendBotChatPayload(senderID, "bot", summary)
			}

		case "smart_radio", "start_radio", "queue":
			tracks := buildSmartRadioTracksForBot(senderID, act.Query, act.Count)
			if len(tracks) > 0 {
				cardMaps := make([]map[string]interface{}, 0, len(tracks))
				for _, qt := range tracks {
					cardMaps = append(cardMaps, trackToCardMap(qt))
				}
				sendBotChatPayload(senderID, "bot_queue", buildActionCardPayload(map[string]interface{}{
					"type":   "play_queue",
					"label":  fmt.Sprintf("Умный поток: %s (%d треков)", act.Query, len(cardMaps)),
					"tracks": cardMaps,
				}))
			}

		case "play":
			if strings.TrimSpace(act.Query) != "" {
				if tr, ok := resolveTrackForBot(act.Query); ok {
					sendBotChatPayload(senderID, "bot_play", buildActionCardPayload(map[string]interface{}{
						"type":  "play_track",
						"label": fmt.Sprintf("Включаю: %s — %s", tr.Artist, tr.Title),
						"track": trackToCardMap(tr),
					}))
				}
			}

		case "like":
			if strings.TrimSpace(act.Query) != "" {
				if tr, ok := likeTrackForBotInDB(senderID, act.Query); ok {
					sendBotChatPayload(senderID, "bot_like", buildActionCardPayload(map[string]interface{}{
						"type":  "play_track",
						"label": fmt.Sprintf("❤️ В любимые: %s — %s", tr.Artist, tr.Title),
						"track": trackToCardMap(tr),
					}))
				}
			}

		case "create_playlist":
			count := act.Count
			if count <= 0 {
				count = 15
			}
			spec := &aiBulkPlaylistSpec{
				Name:      act.PlaylistName,
				SourceOrQ: act.Query,
				Count:     count,
			}
			if plPayload, plErr := createBulkPlaylistInDB(senderID, spec); plErr == nil {
				sendBotChatPayload(senderID, "bot_pl", plPayload)
			}

		case "add_tracks":
			if strings.TrimSpace(act.Query) != "" {
				rawQueries := strings.Split(act.Query, "|")
				spec := &aiAddToPlaylistSpec{
					PlaylistName: act.PlaylistName,
					TrackQueries: rawQueries,
				}
				if plName, added, addErr := addTracksToExistingPlaylistInDB(senderID, spec); addErr == nil && added > 0 {
					sendBotChatPayload(senderID, "bot_act", buildActionCardPayload(map[string]interface{}{
						"type":  "open_tab",
						"route": "/playlists",
						"label": fmt.Sprintf("Добавлено %d трек(ов) в «%s»", added, plName),
					}))
				}
			}

		case "set_prefs":
			if strings.TrimSpace(act.Query) != "" {
				parts := strings.Split(act.Query, ",")
				var genres []string
				for _, p := range parts {
					if g := strings.TrimSpace(p); g != "" {
						genres = append(genres, g)
					}
				}
				if len(genres) > 0 {
					if err := updateUserMusicPrefsForBotInDB(senderID, &aiSetPrefsSpec{Genres: genres}); err == nil {
						sendBotChatPayload(senderID, "bot_prefs", buildActionCardPayload(map[string]interface{}{
							"type":  "open_tab",
							"route": "/home",
							"label": "Вкусы обновлены • Открыть «Для вас»",
						}))
					}
				}
			}

		case "telegram_send":
			if strings.TrimSpace(act.Query) != "" {
				executeBotTelegramAction(ctx, senderID, act.Query)
			}

		case "discord_play":
			if strings.TrimSpace(act.Query) != "" {
				executeBotDiscordAction(ctx, senderID, act.Query)
			}
		}
	}
}
