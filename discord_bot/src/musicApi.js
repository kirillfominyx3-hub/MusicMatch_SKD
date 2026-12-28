import { config } from './config.js';

const YOUTUBE_ID_REGEX = /^[A-Za-z0-9_-]{11}$/;
const DEFAULT_TIMEOUT_MS = 12_000;

function pickBestThumbnail(thumbnails) {
  if (!Array.isArray(thumbnails) || thumbnails.length === 0) {
    return '';
  }
  let best = thumbnails[0];
  let bestArea = (best?.width || 0) * (best?.height || 0);
  for (const item of thumbnails) {
    if (!item?.url) continue;
    const area = (item.width || 0) * (item.height || 0);
    if (area >= bestArea) {
      best = item;
      bestArea = area;
    }
  }
  return best?.url || '';
}

function extractArtistFromRaw(raw) {
  if (typeof raw?.artist === 'string' && raw.artist.trim()) {
    return raw.artist.trim();
  }
  if (Array.isArray(raw?.artists) && raw.artists.length > 0) {
    const names = raw.artists
      .map((a) => (typeof a === 'string' ? a : a?.name))
      .filter((name) => typeof name === 'string' && name.trim())
      .map((name) => name.trim());
    if (names.length > 0) {
      return names.join(', ');
    }
  }
  if (typeof raw?.author_name === 'string' && raw.author_name.trim()) {
    return raw.author_name.trim();
  }
  return 'Неизвестный исполнитель';
}

export function normalizeTrack(raw, requestedBy = '') {
  if (!raw || typeof raw !== 'object') {
    return null;
  }
  const videoId = String(raw.videoId ?? raw.video_id ?? raw.id ?? '').trim();
  if (!videoId) {
    return null;
  }
  const title = String(raw.title || 'Без названия').trim() || 'Без названия';
  const artist = extractArtistFromRaw(raw);
  let thumbnailUrl = String(
    raw.thumbnailUrl ?? raw.thumbnail_url ?? pickBestThumbnail(raw.thumbnails) ?? ''
  ).trim();
  if (!thumbnailUrl && YOUTUBE_ID_REGEX.test(videoId)) {
    thumbnailUrl = `https://i.ytimg.com/vi/${videoId}/hqdefault.jpg`;
  }
  const rawDuration = raw.durationSeconds ?? raw.duration_seconds ?? 0;
  const parsedDuration = Number(rawDuration);
  const durationSeconds =
    Number.isFinite(parsedDuration) && parsedDuration > 0
      ? Math.round(parsedDuration)
      : 0;
  const source = String(raw.source || 'youtube').trim() || 'youtube';
  const reqBy = String(requestedBy || raw.requestedBy || raw.requested_by || '').trim();

  return {
    videoId,
    title,
    artist,
    thumbnailUrl,
    durationSeconds,
    source,
    requestedBy: reqBy,
  };
}

export function extractYouTubeVideoId(input) {
  const raw = String(input || '').trim();
  if (!raw) return null;

  let parsed;
  try {
    parsed = new URL(raw);
  } catch {
    return null;
  }

  const host = parsed.hostname.toLowerCase().replace(/^www\./, '');
  if (host === 'youtu.be') {
    const id = parsed.pathname.split('/').filter(Boolean)[0] || '';
    return YOUTUBE_ID_REGEX.test(id) ? id : null;
  }

  if (
    host === 'youtube.com' ||
    host === 'm.youtube.com' ||
    host === 'music.youtube.com'
  ) {
    const vParam = parsed.searchParams.get('v') || '';
    if (YOUTUBE_ID_REGEX.test(vParam)) {
      return vParam;
    }
    const parts = parsed.pathname.split('/').filter(Boolean);
    if (
      parts.length >= 2 &&
      (parts[0] === 'shorts' || parts[0] === 'embed' || parts[0] === 'live')
    ) {
      return YOUTUBE_ID_REGEX.test(parts[1]) ? parts[1] : null;
    }
  }

  return null;
}

export function isSpotifyTrackUrl(input) {
  const raw = String(input || '').trim();
  if (!raw) return false;
  try {
    const parsed = new URL(raw);
    const host = parsed.hostname.toLowerCase();
    if (host !== 'open.spotify.com' && host !== 'play.spotify.com') {
      return false;
    }
    const parts = parsed.pathname.split('/').filter(Boolean);
    return parts.some((segment, idx) => segment === 'track' && Boolean(parts[idx + 1]));
  } catch {
    return false;
  }
}

export function isSoundCloudUrl(input) {
  const raw = String(input || '').trim();
  if (!raw) return false;
  try {
    const parsed = new URL(raw);
    const host = parsed.hostname.toLowerCase().replace(/^www\./, '');
    if (host !== 'soundcloud.com' && host !== 'm.soundcloud.com' && host !== 'on.soundcloud.com') {
      return false;
    }
    return parsed.pathname.split('/').filter(Boolean).length >= 1;
  } catch {
    return false;
  }
}

export function isVKMusicUrl(input) {
  const raw = String(input || '').trim();
  if (!raw) return false;
  try {
    const parsed = new URL(raw);
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
      return false;
    }
    const host = parsed.hostname.toLowerCase().replace(/^www\./, '');
    if (host !== 'vk.com' && host !== 'm.vk.com' && host !== 'vk.ru' && host !== 'm.vk.ru') {
      return false;
    }
    const p = parsed.pathname.toLowerCase();
    return (
      p.includes('/music/playlist/') ||
      p.includes('/music/album/') ||
      p.includes('/audios') ||
      p.includes('/audio')
    );
  } catch {
    return false;
  }
}

async function fetchJson(url, { fetchImpl = fetch, timeoutMs = DEFAULT_TIMEOUT_MS } = {}) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const res = await fetchImpl(url, {
      method: 'GET',
      headers: {
        Accept: 'application/json',
        'User-Agent': 'MusicMatchDiscordBot/1.0',
      },
      signal: controller.signal,
    });
    if (!res.ok) {
      throw new Error(`HTTP ${res.status} for ${url}`);
    }
    return await res.json();
  } finally {
    clearTimeout(timer);
  }
}

export function getStreamUrl(videoId, title = '', apiUrl = config.musicmatchApiUrl, { exact = false } = {}) {
  const base = String(apiUrl || config.musicmatchApiUrl).replace(/\/+$/, '');
  const rawId = String(videoId || '').trim();
  const id = encodeURIComponent(rawId);
  const params = [];
  const cleanTitle = String(title || '').trim();
  if (cleanTitle) params.push(`title=${encodeURIComponent(cleanTitle)}`);
  if (exact) params.push('exact=1');
  return `${base}/music/stream/${id}${params.length ? `?${params.join('&')}` : ''}`;
}

export async function searchTracks(query, limit = 5, options = {}) {
  const q = String(query || '').trim();
  if (!q) {
    return [];
  }
  const apiUrl = String(options.apiUrl || config.musicmatchApiUrl).replace(/\/+$/, '');
  const clampedLimit = Math.max(1, Math.min(50, Number(limit) || 5));
  const url = `${apiUrl}/music/search?q=${encodeURIComponent(q)}&limit=${clampedLimit}`;
  const data = await fetchJson(url, options);
  const rawList = Array.isArray(data?.results)
    ? data.results
    : Array.isArray(data?.tracks)
      ? data.tracks
      : [];
  return rawList
    .slice(0, clampedLimit)
    .map((item) => normalizeTrack(item, options.requestedBy || ''))
    .filter(Boolean);
}

export async function getTrending(source = 'all', limit = 10, options = {}) {
  const apiUrl = String(options.apiUrl || config.musicmatchApiUrl).replace(/\/+$/, '');
  const safeSource = String(source || 'all').trim() || 'all';
  const clampedLimit = Math.max(1, Math.min(50, Number(limit) || 10));
  const url = `${apiUrl}/music/trending?source=${encodeURIComponent(safeSource)}&limit=${clampedLimit}`;
  const data = await fetchJson(url, options);
  const rawList = Array.isArray(data?.tracks)
    ? data.tracks
    : Array.isArray(data?.results)
      ? data.results
      : [];
  return rawList
    .slice(0, clampedLimit)
    .map((item) => normalizeTrack(item, options.requestedBy || ''))
    .filter(Boolean);
}

async function resolveYouTubeUrl(videoId, options = {}) {
  const oembedUrl = `https://www.youtube.com/oembed?url=${encodeURIComponent(
    `https://www.youtube.com/watch?v=${videoId}`
  )}&format=json`;
  try {
    const meta = await fetchJson(oembedUrl, {
      ...options,
      timeoutMs: options.timeoutMs || 6_000,
    });
    const track = normalizeTrack(
      {
        videoId,
        title: meta?.title || `YouTube (${videoId})`,
        artist: meta?.author_name || 'YouTube',
        thumbnailUrl: meta?.thumbnail_url || `https://i.ytimg.com/vi/${videoId}/hqdefault.jpg`,
        durationSeconds: 0,
        source: 'youtube',
      },
      options.requestedBy || ''
    );
    return track ? [track] : [];
  } catch {
    const fallback = normalizeTrack(
      {
        videoId,
        title: `YouTube (${videoId})`,
        artist: 'YouTube',
        thumbnailUrl: `https://i.ytimg.com/vi/${videoId}/hqdefault.jpg`,
        durationSeconds: 0,
        source: 'youtube',
      },
      options.requestedBy || ''
    );
    return fallback ? [fallback] : [];
  }
}

async function resolveSpotifyUrl(url, options = {}) {
  const oembedUrl = `https://open.spotify.com/oembed?url=${encodeURIComponent(url)}`;
  const meta = await fetchJson(oembedUrl, {
    ...options,
    timeoutMs: options.timeoutMs || 6_000,
  });
  const title = String(meta?.title || '').trim();
  const author = String(meta?.author_name || '').trim();
  const query = [title, author].filter(Boolean).join(' ').trim();
  if (!query) {
    return [];
  }
  const tracks = await searchTracks(query, options.limit || 5, options);
  if (tracks.length > 0 && !tracks[0].thumbnailUrl && meta?.thumbnail_url) {
    tracks[0].thumbnailUrl = meta.thumbnail_url;
  }
  return tracks;
}

async function resolveSoundCloudUrl(url, options = {}) {
  const oembedUrl = `https://soundcloud.com/oembed?format=json&url=${encodeURIComponent(url)}`;
  const meta = await fetchJson(oembedUrl, {
    ...options,
    timeoutMs: options.timeoutMs || 6_000,
  });
  let title = String(meta?.title || '').trim();
  const author = String(meta?.author_name || '').trim();
  if (author && title.toLowerCase().endsWith(` by ${author.toLowerCase()}`)) {
    title = title.slice(0, -(` by ${author}`).length).trim();
  }
  const query =
    author && !title.toLowerCase().includes(author.toLowerCase())
      ? `${author} ${title}`.trim()
      : title || author;
  if (!query) {
    return [];
  }
  const tracks = await searchTracks(query, options.limit || 5, options);
  if (tracks.length > 0 && !tracks[0].thumbnailUrl && meta?.thumbnail_url) {
    tracks[0].thumbnailUrl = meta.thumbnail_url;
  }
  return tracks;
}

async function resolveVKUrl(url, options = {}) {
  const apiUrl = String(options.apiUrl || config.musicmatchApiUrl).replace(/\/+$/, '');
  const limit = Math.max(1, Math.min(25, Number(options.limit) || 20));
  const endpoint = `${apiUrl}/music/vk/resolve?url=${encodeURIComponent(url)}&limit=${limit}`;
  const data = await fetchJson(endpoint, {
    ...options,
    timeoutMs: options.timeoutMs || 25_000,
  });
  const rawList = Array.isArray(data?.tracks) ? data.tracks : [];
  const tracks = rawList
    .slice(0, limit)
    .map((item) => normalizeTrack(item, options.requestedBy || ''))
    .filter(Boolean);
  if (tracks.length > 0 && typeof data?.title === 'string' && data.title.trim()) {
    tracks.playlistTitle = data.title.trim();
  }
  return tracks;
}

export async function resolveQueryOrUrl(input, options = {}) {
  const trimmed = String(input || '').trim();
  if (!trimmed) {
    return [];
  }

  const ytVideoId = extractYouTubeVideoId(trimmed);
  if (ytVideoId) {
    return resolveYouTubeUrl(ytVideoId, options);
  }

  if (isSpotifyTrackUrl(trimmed)) {
    return resolveSpotifyUrl(trimmed, options);
  }

  if (isSoundCloudUrl(trimmed)) {
    return resolveSoundCloudUrl(trimmed, options);
  }

  if (isVKMusicUrl(trimmed)) {
    return resolveVKUrl(trimmed, { ...options, limit: options.vkLimit || 25 });
  }

  return searchTracks(trimmed, options.limit || 5, options);
}
