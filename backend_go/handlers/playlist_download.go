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
	"sync"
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

	// Общий дедлайн сборки архива (75с), чтобы всегда успевать закрыть и отдать валидный ZIP
	// до таймаута Cloudflare/Railway (~100с) без ошибки 502.
	zipCtx, zipCancel := context.WithTimeout(r.Context(), 75*time.Second)
	defer zipCancel()

	type fetchedTrack struct {
		idx       int
		entryName string
		localPath string
		isTemp    bool
		errReason string
	}

	results := make([]fetchedTrack, len(tracks))
	usedNames := make(map[string]int, len(tracks))
	for idx, tr := range tracks {
		videoID := strings.TrimSpace(tr.VideoID)
		if videoID == "" {
			videoID = strings.TrimSpace(tr.ID)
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
		results[idx] = fetchedTrack{idx: idx, entryName: entryName}
	}

	// Параллельно готовим до 4 треков одновременно (в 3–4 раза быстрее, чем по одному)
	sem := make(chan struct{}, 4)
	var wg sync.WaitGroup
	for idx, tr := range tracks {
		wg.Add(1)
		go func(i int, tr models.Track) {
			defer wg.Done()
			select {
			case sem <- struct{}{}:
				defer func() { <-sem }()
			case <-zipCtx.Done():
				results[i].errReason = "таймаут сборки архива"
				return
			}

			videoID := strings.TrimSpace(tr.VideoID)
			if videoID == "" {
				videoID = strings.TrimSpace(tr.ID)
			}
			if videoID == "" || !validVideoIDRegex.MatchString(videoID) {
				results[i].errReason = "некорректный ID"
				return
			}

			// 1. Локальный кэш на диске (0 мс)
			diskPath := filepath.Join(getAudioCacheDir(), videoID+".m4a")
			if fi, err := os.Stat(diskPath); err == nil && fi.Size() > 10000 {
				results[i].localPath = diskPath
				return
			}

			// 2. Backblaze B2 / S3 (НАПРЯМУЮ через s3HTTPClient, НЕ через прокси!)
			var remoteURL string
			if isS3CacheEnabled() {
				if s3URL, ok := lookupS3AudioURL(videoID); ok {
					remoteURL = s3URL
				}
			}

			// 3. Строгий exact=1 yt-dlp / cache
			isB2 := remoteURL != ""
			if remoteURL == "" {
				audioURL, err := extractAudioURLWithOptions(videoID, tr.Title, tr.Artist, false)
				if err != nil || audioURL == "" {
					results[i].errReason = fmt.Sprintf("недоступен (%v)", err)
					return
				}
				if strings.HasPrefix(audioURL, "local:") {
					results[i].localPath = filepath.Join(getAudioCacheDir(), filepath.Base(strings.TrimPrefix(audioURL, "local:")))
					return
				}
				remoteURL = audioURL
			}

			reqCtx, cancel := context.WithTimeout(zipCtx, 30*time.Second)
			defer cancel()
			req, rerr := http.NewRequestWithContext(reqCtx, http.MethodGet, remoteURL, nil)
			if rerr != nil {
				results[i].errReason = "ошибка запроса"
				return
			}
			req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36")
			client := audioProxyClient
			if isB2 || strings.Contains(remoteURL, "backblazeb2.com") {
				client = s3HTTPClient
			}
			resp, derr := client.Do(req)
			if derr != nil || resp.StatusCode < 200 || resp.StatusCode >= 300 {
				if resp != nil {
					resp.Body.Close()
				}
				results[i].errReason = "поток недоступен"
				return
			}
			partFile, perr := os.CreateTemp("", "mm_zip_tr_*.m4a")
			if perr != nil {
				resp.Body.Close()
				results[i].errReason = "ошибка tmp"
				return
			}
			n, cerr := io.Copy(partFile, resp.Body)
			resp.Body.Close()
			_ = partFile.Close()
			if cerr != nil || n < 10000 {
				_ = os.Remove(partFile.Name())
				results[i].errReason = "обрыв загрузки"
				return
			}
			results[i].localPath = partFile.Name()
			results[i].isTemp = true
		}(idx, tr)
	}
	wg.Wait()

	var missing []string
	added := 0
	for i, res := range results {
		tr := tracks[i]
		if res.localPath == "" {
			reason := res.errReason
			if reason == "" {
				reason = "недоступен"
			}
			missing = append(missing, fmt.Sprintf("%d. %s - %s (%s)", i+1, tr.Artist, tr.Title, reason))
			continue
		}
		f, ferr := os.Open(res.localPath)
		if ferr != nil {
			if res.isTemp {
				_ = os.Remove(res.localPath)
			}
			missing = append(missing, fmt.Sprintf("%d. %s - %s (ошибка чтения)", i+1, tr.Artist, tr.Title))
			continue
		}
		hdr := &zip.FileHeader{
			Name:     res.entryName,
			Method:   zip.Store,
			Modified: time.Now(),
			NonUTF8:  false,
			Flags:    0x800, // Явный UTF-8 флаг (Bit 11) для корректной распаковки кириллицы/японского на Android
		}
		entryWriter, zerr := zw.CreateHeader(hdr)
		if zerr == nil {
			if _, cerr := io.Copy(entryWriter, f); cerr == nil {
				added++
			}
		}
		_ = f.Close()
		if res.isTemp {
			_ = os.Remove(res.localPath)
		}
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
