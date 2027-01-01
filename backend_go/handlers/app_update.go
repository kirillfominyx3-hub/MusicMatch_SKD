package handlers

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"
)

const (
	defaultAppVersion     = "1.2.3"
	defaultReleaseRepo    = "kirillfominyx3-hub/MusicMatch_SKD"
	defaultReleasePageURL = "https://github.com/kirillfominyx3-hub/MusicMatch_SKD/releases/latest"
)

type AppVersionInfo struct {
	LatestVersion  string `json:"latest_version"`
	MinVersion     string `json:"min_version"`
	Changelog      string `json:"changelog"`
	DownloadURL    string `json:"download_url"`
	ReleasePageURL string `json:"release_page_url"`
	PublishedAt    string `json:"published_at,omitempty"`
	Source         string `json:"source"`
	// ApkSize — ожидаемый размер APK в байтах (0, если неизвестен).
	// Клиент сверяет его с размером скачанного файла и привязывает к имени кэша.
	ApkSize int64 `json:"apk_size"`
}

type githubReleaseAsset struct {
	Name               string `json:"name"`
	BrowserDownloadURL string `json:"browser_download_url"`
	Size               int64  `json:"size"`
}

type githubLatestRelease struct {
	TagName     string               `json:"tag_name"`
	Name        string               `json:"name"`
	Body        string               `json:"body"`
	HTMLURL     string               `json:"html_url"`
	PublishedAt string               `json:"published_at"`
	Assets      []githubReleaseAsset `json:"assets"`
}

var (
	appVersionCacheMu sync.RWMutex
	appVersionCache   *AppVersionInfo
	appVersionExpires time.Time
)

func normalizeSemver(raw string) string {
	s := strings.TrimSpace(raw)
	s = strings.TrimPrefix(s, "v")
	s = strings.TrimPrefix(s, "V")
	if idx := strings.IndexAny(s, "+-"); idx > 0 {
		s = s[:idx]
	}
	return strings.TrimSpace(s)
}

func pickAndroidAPKAssetInfo(assets []githubReleaseAsset) githubReleaseAsset {
	var fallback githubReleaseAsset
	for _, a := range assets {
		low := strings.ToLower(strings.TrimSpace(a.Name))
		if !strings.HasSuffix(low, ".apk") || strings.TrimSpace(a.BrowserDownloadURL) == "" {
			continue
		}
		// Предпочитаем универсальный или arm64 release APK
		if strings.Contains(low, "universal") || strings.Contains(low, "arm64") || strings.Contains(low, "release") {
			return a
		}
		if fallback.BrowserDownloadURL == "" {
			fallback = a
		}
	}
	return fallback
}

func pickAndroidAPKAsset(assets []githubReleaseAsset) string {
	return pickAndroidAPKAssetInfo(assets).BrowserDownloadURL
}

func fetchGitHubLatestRelease(ctx context.Context, repo string) (*AppVersionInfo, error) {
	endpoint := fmt.Sprintf("https://api.github.com/repos/%s/releases/latest", repo)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "MusicMatch-UpdateCenter/1.0")
	req.Header.Set("Accept", "application/vnd.github+json")
	if ghToken := strings.TrimSpace(os.Getenv("GITHUB_TOKEN")); ghToken != "" {
		req.Header.Set("Authorization", "Bearer "+ghToken)
	}

	client := &http.Client{Timeout: 6 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("github status %d", resp.StatusCode)
	}

	var rel githubLatestRelease
	if err := json.NewDecoder(resp.Body).Decode(&rel); err != nil {
		return nil, err
	}

	version := normalizeSemver(rel.TagName)
	if version == "" {
		version = defaultAppVersion
	}
	apkAsset := pickAndroidAPKAssetInfo(rel.Assets)
	apkURL := strings.TrimSpace(apkAsset.BrowserDownloadURL)
	var apkSize int64
	if apkURL != "" && apkAsset.Size > 0 {
		apkSize = apkAsset.Size
	}
	pageURL := strings.TrimSpace(rel.HTMLURL)
	if pageURL == "" {
		pageURL = fmt.Sprintf("https://github.com/%s/releases/latest", repo)
	}
	if apkURL == "" {
		apkURL = pageURL
		apkSize = 0
	}

	return &AppVersionInfo{
		LatestVersion:  version,
		MinVersion:     normalizeSemver(os.Getenv("APP_MIN_VERSION")),
		Changelog:      strings.TrimSpace(rel.Body),
		DownloadURL:    apkURL,
		ReleasePageURL: pageURL,
		PublishedAt:    strings.TrimSpace(rel.PublishedAt),
		Source:         "github_releases",
		ApkSize:        apkSize,
	}, nil
}

// fetchGitHubLatestByRedirect узнаёт последний тег через HTTP-редирект /releases/latest
// (не подвержен лимиту 60 req/h GitHub REST API на общих IP Railway).
func fetchGitHubLatestByRedirect(ctx context.Context, repo string) (*AppVersionInfo, error) {
	endpoint := fmt.Sprintf("https://github.com/%s/releases/latest", repo)
	req, err := http.NewRequestWithContext(ctx, http.MethodHead, endpoint, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "MusicMatch-UpdateCenter/1.0")

	noRedirectClient := &http.Client{
		Timeout: 6 * time.Second,
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	resp, err := noRedirectClient.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()

	loc := strings.TrimSpace(resp.Header.Get("Location"))
	idx := strings.Index(loc, "/releases/tag/")
	if idx < 0 {
		return nil, fmt.Errorf("no release tag redirect (status=%d)", resp.StatusCode)
	}
	rawTag := strings.TrimSpace(loc[idx+len("/releases/tag/"):])
	version := normalizeSemver(rawTag)
	if version == "" {
		return nil, fmt.Errorf("empty tag version")
	}

	pageURL := fmt.Sprintf("https://github.com/%s/releases/tag/%s", repo, rawTag)
	directAPK := fmt.Sprintf("https://github.com/%s/releases/download/%s/MusicMatch-android.apk", repo, rawTag)
	return &AppVersionInfo{
		LatestVersion:  version,
		MinVersion:     normalizeSemver(os.Getenv("APP_MIN_VERSION")),
		Changelog:      "",
		DownloadURL:    directAPK,
		ReleasePageURL: pageURL,
		Source:         "github_redirect",
	}, nil
}

func resolveAppVersionInfo(ctx context.Context) AppVersionInfo {
	// 1. Явное переопределение через переменные окружения Railway (если задано)
	envVer := normalizeSemver(os.Getenv("APP_LATEST_VERSION"))
	envURL := strings.TrimSpace(os.Getenv("APP_DOWNLOAD_URL"))
	envChangelog := strings.TrimSpace(os.Getenv("APP_CHANGELOG"))
	envMinVer := normalizeSemver(os.Getenv("APP_MIN_VERSION"))
	repo := strings.TrimSpace(os.Getenv("GITHUB_RELEASE_REPO"))
	if repo == "" {
		repo = defaultReleaseRepo
	}
	defaultPage := fmt.Sprintf("https://github.com/%s/releases/latest", repo)

	if envVer != "" {
		dl := envURL
		if dl == "" {
			dl = defaultPage
		}
		return AppVersionInfo{
			LatestVersion:  envVer,
			MinVersion:     envMinVer,
			Changelog:      envChangelog,
			DownloadURL:    dl,
			ReleasePageURL: defaultPage,
			Source:         "env",
		}
	}

	// 2. Кэш GitHub Releases (5 минут)
	appVersionCacheMu.RLock()
	if appVersionCache != nil && time.Now().Before(appVersionExpires) {
		cached := *appVersionCache
		appVersionCacheMu.RUnlock()
		return cached
	}
	appVersionCacheMu.RUnlock()

	if info, err := fetchGitHubLatestRelease(ctx, repo); err == nil && info != nil {
		if envURL != "" {
			info.DownloadURL = envURL
		}
		if envChangelog != "" {
			info.Changelog = envChangelog
		}
		appVersionCacheMu.Lock()
		cp := *info
		appVersionCache = &cp
		appVersionExpires = time.Now().Add(5 * time.Minute)
		appVersionCacheMu.Unlock()
		return *info
	}

	// 2b. Запасной метод без лимитов GitHub API: 302 редирект с /releases/latest -> /releases/tag/vX.Y.Z
	if info, err := fetchGitHubLatestByRedirect(ctx, repo); err == nil && info != nil {
		if envURL != "" {
			info.DownloadURL = envURL
		}
		if envChangelog != "" {
			info.Changelog = envChangelog
		}
		appVersionCacheMu.Lock()
		cp := *info
		appVersionCache = &cp
		appVersionExpires = time.Now().Add(5 * time.Minute)
		appVersionCacheMu.Unlock()
		return *info
	}

	// 3. Безопасный fallback, если GitHub релиз ещё не опубликован
	dl := envURL
	if dl == "" {
		dl = defaultPage
	}
	return AppVersionInfo{
		LatestVersion:  defaultAppVersion,
		MinVersion:     envMinVer,
		Changelog:      envChangelog,
		DownloadURL:    dl,
		ReleasePageURL: defaultPage,
		Source:         "default",
	}
}

// GET /app/version — метаданные последней версии мобильного приложения для Центра обновлений.
func AppVersionHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.Method != http.MethodGet {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	info := resolveAppVersionInfo(r.Context())
	json.NewEncoder(w).Encode(info)
}

// GET /app/download/latest — постоянная точка скачивания последнего APK (302 редирект).
func AppDownloadLatestHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		sendJSONError(w, "Метод не поддерживается", http.StatusMethodNotAllowed)
		return
	}
	info := resolveAppVersionInfo(r.Context())
	target := strings.TrimSpace(info.DownloadURL)
	if target == "" {
		target = defaultReleasePageURL
	}
	http.Redirect(w, r, target, http.StatusFound)
}
