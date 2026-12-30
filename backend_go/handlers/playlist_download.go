package handlers

import (
	"archive/zip"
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
	"musicmatch-backend/models"
)

func extractTokenUserID(r *http.Request) string {
	if uid := extractBearerUserID(r); uid != "" {
		return uid
	}
	tokenStr := strings.TrimSpace(r.URL.Query().Get("token"))
	if tokenStr == "" {
		return ""
	}
	claims, err := VerifyToken(tokenStr)
	if err != nil {
		return ""
	}
	sub, rejectReason := validateActiveTokenClaims(claims)
	if rejectReason != "" {
		return ""
	}
	return sub
}

func loadUserLikedTracksForZip(userID string) []models.Track {
	tracks := make([]models.Track, 0)
	if db.DB == nil {
		return tracks
	}
	rows, err := db.DB.Query(
		`SELECT track_json FROM liked_tracks WHERE user_id = ? ORDER BY created_at DESC`,
		userID,
	)
	if err != nil {
		return tracks
	}
	defer rows.Close()
	for rows.Next() {
		var raw string
		if err := rows.Scan(&raw); err != nil {
			continue
		}
		var tr models.Track
		if err := json.Unmarshal([]byte(raw), &tr); err == nil {
			tracks = append(tracks, tr)
		}
	}
	return tracks
}

// GET /playlists/{id}/download — стримит весь плейлист одним .zip архивом (strict exact=1).
func handlePlaylistZipDownload(w http.ResponseWriter, r *http.Request, playlistID string) {
	if r.Method != http.MethodGet {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	callerID := extractTokenUserID(r)
	if callerID == "" {
		sendJSONError(w, "Требуется авторизация", http.StatusUnauthorized)
		return
	}
	if db.DB == nil {
		sendJSONError(w, "База данных недоступна", http.StatusInternalServerError)
		return
	}

	var (
		archiveName string
		tracks      []models.Track
	)
	if playlistID == "liked" {
		archiveName = "Любимые треки"
		tracks = loadUserLikedTracksForZip(callerID)
	} else {
		owned, ok := loadOwnedPlaylist(playlistID, callerID)
		if !ok {
			sendJSONError(w, "Плейлист не найден или доступ запрещён", http.StatusNotFound)
			return
		}
		archiveName = owned.Name
		tracks = owned.Tracks
	}

	if len(tracks) == 0 {
		sendJSONError(w, "Плейлист пуст", http.StatusNotFound)
		return
	}

	// Безопасное имя архива
	safeZipName := sanitizeDownloadFilename(archiveName)
	if safeZipName == "file" || safeZipName == "" {
		safeZipName = "playlist"
	}
	if !strings.HasSuffix(strings.ToLower(safeZipName), ".zip") {
		safeZipName += ".zip"
	}

	// Пишем ZIP сначала во временный файл, чтобы:
	// 1) гарантированно записать Central Directory до отправки клиенту (иначе при таймауте телефон получает «повреждённый zip»);
	// 2) отдать точный Content-Length для корректного скачивания на Android;
	// 3) при 0 скачанных треков вернуть честную ошибку 502 вместо пустого архива.
	tmpFile, terr := os.CreateTemp("", "mm_playlist_*.zip")
	if terr != nil {
		sendJSONError(w, "Не удалось подготовить архив", http.StatusInternalServerError)
		return
	}
	tmpPath := tmpFile.Name()
	defer os.Remove(tmpPath)

	zw := zip.NewWriter(tmpFile)

	usedNames := make(map[string]int, len(tracks))
	var missing []string
	added := 0

	for idx, tr := range tracks {
		if r.Context().Err() != nil {
			break
		}
		videoID := strings.TrimSpace(tr.VideoID)
		if videoID == "" {
			videoID = strings.TrimSpace(tr.ID)
		}
		if videoID == "" || !validVideoIDRegex.MatchString(videoID) {
			missing = append(missing, fmt.Sprintf("%d. %s - %s (некорректный ID)", idx+1, tr.Artist, tr.Title))
			continue
		}

		// Сначала проверяем готовый файл в Backblaze B2 / S3 (мгновенно, без yt-dlp)
		var audioURL string
		var err error
		if isS3CacheEnabled() {
			if s3URL, ok := lookupS3AudioURL(videoID); ok {
				audioURL = s3URL
			}
		}
		if audioURL == "" {
			// Строгий exact=1 режим: никогда не подменяем треки из плейлиста
			audioURL, err = extractAudioURLWithOptions(videoID, tr.Title, tr.Artist, false)
			if err != nil || audioURL == "" {
				missing = append(missing, fmt.Sprintf("%d. %s - %s (недоступен)", idx+1, tr.Artist, tr.Title))
				continue
			}
		}

		baseLabel := strings.TrimSpace(tr.Artist + " - " + tr.Title)
		if baseLabel == "-" || baseLabel == "" {
			baseLabel = videoID
		}
		entryBase := fmt.Sprintf("%02d - %s", idx+1, sanitizeDownloadFilename(baseLabel))
		entryName := entryBase + ".m4a"
		if cnt := usedNames[entryName]; cnt > 0 {
			entryName = fmt.Sprintf("%s (%d).m4a", entryBase, cnt+1)
		}
		usedNames[entryName]++

		hdr := &zip.FileHeader{
			Name:     entryName,
			Method:   zip.Store, // M4A уже сжат — стримим мгновенно без нагрузки на CPU
			Modified: time.Now(),
		}

		if strings.HasPrefix(audioURL, "local:") {
			localPath := filepath.Join(getAudioCacheDir(), filepath.Base(strings.TrimPrefix(audioURL, "local:")))
			f, ferr := os.Open(localPath)
			if ferr != nil {
				missing = append(missing, fmt.Sprintf("%d. %s - %s (ошибка чтения кэша)", idx+1, tr.Artist, tr.Title))
				continue
			}
			entryWriter, zerr := zw.CreateHeader(hdr)
			if zerr != nil {
				f.Close()
				break
			}
			_, cerr := io.Copy(entryWriter, f)
			f.Close()
			if cerr != nil {
				break
			}
			added++
			continue
		}

		reqCtx, cancel := context.WithTimeout(r.Context(), 90*time.Second)
		req, rerr := http.NewRequestWithContext(reqCtx, http.MethodGet, audioURL, nil)
		if rerr != nil {
			cancel()
			missing = append(missing, fmt.Sprintf("%d. %s - %s (ошибка запроса)", idx+1, tr.Artist, tr.Title))
			continue
		}
		req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36")
		resp, derr := audioProxyClient.Do(req)
		if derr != nil || resp.StatusCode < 200 || resp.StatusCode >= 300 {
			if resp != nil {
				resp.Body.Close()
			}
			cancel()
			missing = append(missing, fmt.Sprintf("%d. %s - %s (поток недоступен)", idx+1, tr.Artist, tr.Title))
			continue
		}

		entryWriter, zerr := zw.CreateHeader(hdr)
		if zerr != nil {
			resp.Body.Close()
			cancel()
			break
		}
		_, cerr := io.Copy(entryWriter, resp.Body)
		resp.Body.Close()
		cancel()
		if cerr != nil {
			break
		}
		added++
	}

	if len(missing) > 0 {
		if mw, zerr := zw.Create("missing_tracks.txt"); zerr == nil {
			_, _ = io.WriteString(mw, "Не удалось добавить в архив:\n"+strings.Join(missing, "\n")+"\n")
		}
	}

	if err := zw.Close(); err != nil {
		_ = tmpFile.Close()
		sendJSONError(w, "Ошибка финализации ZIP-архива", http.StatusInternalServerError)
		return
	}
	if added == 0 {
		_ = tmpFile.Close()
		sendJSONError(w, "Не удалось скачать ни одного трека из плейлиста (YouTube временно недоступен)", http.StatusBadGateway)
		return
	}
	fi, serr := tmpFile.Stat()
	if serr != nil || fi.Size() <= 0 {
		_ = tmpFile.Close()
		sendJSONError(w, "Ошибка чтения готового ZIP-архива", http.StatusInternalServerError)
		return
	}
	if _, serr := tmpFile.Seek(0, io.SeekStart); serr != nil {
		_ = tmpFile.Close()
		sendJSONError(w, "Ошибка чтения готового ZIP-архива", http.StatusInternalServerError)
		return
	}
	defer tmpFile.Close()

	w.Header().Set("Content-Type", "application/zip")
	w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, safeZipName))
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	if w.Header().Get("Access-Control-Allow-Origin") == "" {
		w.Header().Set("Access-Control-Allow-Origin", "*")
	}
	http.ServeContent(w, r, safeZipName, time.Now(), tmpFile)

	log.Printf("[PlaylistZip] user=%s id=%s added=%d missing=%d size=%d", callerID, playlistID, added, len(missing), fi.Size())
}
