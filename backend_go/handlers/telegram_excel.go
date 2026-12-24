package handlers

import (
	"context"
	"encoding/json"
	"fmt"
	"html"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/xuri/excelize/v2"
)

const (
	maxExcelFileSizeBytes = 10 << 20 // 10 МБ лимит на входящий Excel
	maxExcelTracksCount   = 100      // защита от слишком больших списков
)

type telegramDocumentInfo struct {
	FileID   string `json:"file_id"`
	FileName string `json:"file_name"`
	FileSize int64  `json:"file_size"`
	MimeType string `json:"mime_type"`
}

func isExcelDocument(doc *telegramDocumentInfo) bool {
	if doc == nil {
		return false
	}
	name := strings.ToLower(strings.TrimSpace(doc.FileName))
	return strings.HasSuffix(name, ".xlsx") || strings.HasSuffix(name, ".xlsm")
}

// downloadTelegramFileByID получает file_path через getFile и скачивает документ во временный файл.
func downloadTelegramFileByID(ctx context.Context, botToken, fileID, ext string) (string, error) {
	reqCtx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()

	getFileURL := fmt.Sprintf("%s?file_id=%s", telegramBotURL(botToken, "getFile"), fileID)
	req, err := http.NewRequestWithContext(reqCtx, http.MethodGet, getFileURL, nil)
	if err != nil {
		return "", err
	}
	resp, err := (&http.Client{Timeout: 20 * time.Second}).Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()

	var tgFile struct {
		OK     bool `json:"ok"`
		Result struct {
			FilePath string `json:"file_path"`
		} `json:"result"`
		Description string `json:"description"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 8192)).Decode(&tgFile); err != nil {
		return "", err
	}
	if !tgFile.OK || tgFile.Result.FilePath == "" {
		return "", fmt.Errorf("getFile failed: %s", tgFile.Description)
	}

	tgMu.RLock()
	base := strings.TrimRight(tgAPIBaseURL, "/")
	tgMu.RUnlock()

	dlURL := fmt.Sprintf("%s/file/bot%s/%s", base, botToken, strings.TrimLeft(tgFile.Result.FilePath, "/"))
	dlReq, err := http.NewRequestWithContext(ctx, http.MethodGet, dlURL, nil)
	if err != nil {
		return "", err
	}
	dlResp, err := (&http.Client{Timeout: 60 * time.Second}).Do(dlReq)
	if err != nil {
		return "", err
	}
	defer dlResp.Body.Close()

	if dlResp.StatusCode >= 400 {
		return "", fmt.Errorf("file download HTTP %d", dlResp.StatusCode)
	}

	tmp, err := os.CreateTemp("", "mm_excel_*"+ext)
	if err != nil {
		return "", err
	}
	defer tmp.Close()

	if _, err := io.Copy(tmp, io.LimitReader(dlResp.Body, maxExcelFileSizeBytes+1)); err != nil {
		_ = os.Remove(tmp.Name())
		return "", err
	}
	return tmp.Name(), nil
}

// parseSongQueriesFromExcel извлекает список поисковых запросов из первого листа Excel.
// Поддерживает:
//   - таблицу с заголовками (Artist/Исполнитель + Title/Название/Трек/Песня)
//   - таблицу без заголовков (2 колонки: исполнитель | название, или 1 колонка: полный запрос)
func parseSongQueriesFromExcel(filePath string) ([]string, error) {
	f, err := excelize.OpenFile(filePath)
	if err != nil {
		return nil, err
	}
	defer f.Close()

	sheets := f.GetSheetList()
	if len(sheets) == 0 {
		return nil, fmt.Errorf("файл Excel пуст")
	}

	rows, err := f.GetRows(sheets[0])
	if err != nil {
		return nil, err
	}
	if len(rows) == 0 {
		return nil, fmt.Errorf("на первом листе нет данных")
	}

	artistCol, titleCol, singleCol := -1, -1, -1
	startRow := 0

	firstRow := rows[0]
	for idx, cell := range firstRow {
		h := strings.ToLower(strings.TrimSpace(cell))
		switch {
		case h == "artist" || h == "исполнитель" || h == "автор" || h == "певец" || h == "группа":
			artistCol = idx
		case h == "title" || h == "track" || h == "song" || h == "название" || h == "трек" || h == "песня" || h == "композиция":
			titleCol = idx
		case h == "query" || h == "запрос" || h == "песни" || h == "список":
			singleCol = idx
		}
	}
	if artistCol != -1 || titleCol != -1 || singleCol != -1 {
		startRow = 1
	}

	seen := make(map[string]bool)
	var queries []string

	for i := startRow; i < len(rows); i++ {
		row := rows[i]
		if len(row) == 0 {
			continue
		}

		var q string
		switch {
		case artistCol != -1 && titleCol != -1:
			a := cellAt(row, artistCol)
			t := cellAt(row, titleCol)
			q = strings.TrimSpace(strings.Trim(a+" "+t, " "))
		case titleCol != -1:
			q = cellAt(row, titleCol)
		case singleCol != -1:
			q = cellAt(row, singleCol)
		default:
			var parts []string
			for _, c := range row {
				val := strings.TrimSpace(c)
				if val == "" || isPureNumber(val) {
					continue
				}
				parts = append(parts, val)
				if len(parts) == 2 {
					break
				}
			}
			q = strings.Join(parts, " ")
		}

		q = strings.TrimSpace(q)
		if len([]rune(q)) < 2 {
			continue
		}
		key := strings.ToLower(q)
		if seen[key] {
			continue
		}
		seen[key] = true
		queries = append(queries, q)
		if len(queries) >= maxExcelTracksCount {
			break
		}
	}

	return queries, nil
}

func cellAt(row []string, idx int) string {
	if idx < 0 || idx >= len(row) {
		return ""
	}
	return strings.TrimSpace(row[idx])
}

func isPureNumber(s string) bool {
	for _, r := range s {
		if (r < '0' || r > '9') && r != '.' && r != ',' && r != ' ' {
			return false
		}
	}
	return true
}

func handleTelegramExcelDocument(ctx context.Context, token string, chatID int64, doc *telegramDocumentInfo) {
	if doc.FileSize > maxExcelFileSizeBytes {
		sendTelegramHTMLMessage(token, chatID, "⚠️ Файл слишком большой (максимум <b>10 МБ</b>).", nil)
		return
	}

	ext := strings.ToLower(filepath.Ext(doc.FileName))
	if ext == "" {
		ext = ".xlsx"
	}

	statusMsgID := sendTelegramHTMLMessageWithID(
		token, chatID,
		fmt.Sprintf("📊 <b>Читаю таблицу</b> <code>%s</code>...", html.EscapeString(doc.FileName)),
		nil,
	)

	tmpPath, err := downloadTelegramFileByID(ctx, token, doc.FileID, ext)
	if err != nil {
		log.Printf("[TelegramExcel] download failed: %v", err)
		editTelegramHTMLMessage(token, chatID, statusMsgID, "❌ Не удалось скачать файл из Telegram.", nil)
		return
	}
	defer os.Remove(tmpPath)

	queries, err := parseSongQueriesFromExcel(tmpPath)
	if err != nil || len(queries) == 0 {
		msg := "⚠️ Не удалось найти список песен в первом листе Excel.\n<i>Убедитесь, что файл в формате .xlsx и содержит названия треков.</i>"
		editTelegramHTMLMessage(token, chatID, statusMsgID, msg, nil)
		return
	}

	editTelegramHTMLMessage(
		token, chatID, statusMsgID,
		fmt.Sprintf("🔎 Найдено строк: <b>%d</b>\nИщу треки в каталоге (0 / %d)...", len(queries), len(queries)),
		nil,
	)

	var found []telegramTrackPayload
	var notFound []string

	for i, q := range queries {
		tracks, sErr := searchMusicWithSource(q, "all", 1)
		if sErr == nil && len(tracks) > 0 {
			t := tracks[0]
			vid := strings.TrimSpace(t.VideoID)
			if vid == "" {
				vid = strings.TrimSpace(t.ID)
			}
			if vid != "" {
				found = append(found, telegramTrackPayload{
					VideoID:         vid,
					Title:           t.Title,
					Artist:          t.Artist,
					ThumbnailURL:    t.ThumbnailURL,
					DurationSeconds: t.DurationSeconds,
				})
			} else {
				notFound = append(notFound, q)
			}
		} else {
			notFound = append(notFound, q)
		}

		if (i+1)%3 == 0 || i == len(queries)-1 {
			editTelegramHTMLMessage(
				token, chatID, statusMsgID,
				fmt.Sprintf("🔎 Поиск треков: <b>%d / %d</b>\n✅ Найдено: <b>%d</b> | ❌ Не найдено: <b>%d</b>",
					i+1, len(queries), len(found), len(notFound)),
				nil,
			)
		}
	}

	if len(found) == 0 {
		editTelegramHTMLMessage(
			token, chatID, statusMsgID,
			"😔 По списку из таблицы не удалось найти ни одного трека.",
			nil,
		)
		return
	}

	summary := fmt.Sprintf("✅ Поиск завершён: найдено <b>%d</b> из <b>%d</b> треков.", len(found), len(queries))
	if len(notFound) > 0 {
		preview := notFound
		if len(preview) > 10 {
			preview = preview[:10]
		}
		summary += "\n\n<b>Не найдены:</b>\n• " + html.EscapeString(strings.Join(preview, "\n• "))
		if len(notFound) > 10 {
			summary += fmt.Sprintf("\n<i>…и ещё %d</i>", len(notFound)-10)
		}
	}
	editTelegramHTMLMessage(token, chatID, statusMsgID, summary, nil)

	playlistName := strings.TrimSuffix(filepath.Base(doc.FileName), filepath.Ext(doc.FileName))
	if playlistName == "" {
		playlistName = "Excel_Playlist"
	}

	sessID := createTelegramPlaylistPrompt(token, chatID, playlistName, found)
	go runTelegramPlaylistSession(ctx, token, sessID, "zip")
}
