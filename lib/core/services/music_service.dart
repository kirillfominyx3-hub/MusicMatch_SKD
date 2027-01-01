// ============================================================
// МУЗЫКАЛЬНЫЙ СЕРВИС
// Взаимодействует с нашим Python-бэкендом (FastAPI)
// который использует ytmusicapi + MusicBrainz
// ============================================================

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:just_audio/just_audio.dart';

import '../domain/track.dart';
import 'api_config.dart';
import 'music_preferences_service.dart';

final musicServiceProvider = Provider<MusicService>((ref) {
  final baseUrl = ref.watch(apiBaseUrlProvider);
  return MusicService(backendUrl: baseUrl);
});

class MusicService {
  final String backendUrl;
  late final Dio _dio;
  static final Map<String, List<Track>> _memoryFeedCache = {};

  static void clearMemoryFeedCache() {
    _memoryFeedCache.clear();
  }

  MusicService({String? backendUrl}) : backendUrl = backendUrl ?? ApiConfig.resolveBaseUrl() {
    _dio = Dio(BaseOptions(
      baseUrl: this.backendUrl,
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 12),
    ));
  }

  Future<Response<dynamic>> _getWithRetry(
    String path, {
    Map<String, dynamic>? queryParameters,
    int maxAttempts = 2,
  }) async {
    Object? lastErr;
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        return await _dio.get(path, queryParameters: queryParameters);
      } catch (e) {
        lastErr = e;
        if (attempt + 1 < maxAttempts) {
          await Future.delayed(const Duration(milliseconds: 450));
        }
      }
    }
    throw lastErr!;
  }

  void _saveFeedCache(String cacheKey, List<dynamic> rawResults) {
    try {
      if (rawResults.isEmpty) return;
      final parsed = rawResults.map((r) => Track.fromBackendJson(r)).toList();
      if (parsed.isEmpty) return;
      _memoryFeedCache[cacheKey] = parsed;
      if (Hive.isBoxOpen('user_prefs')) {
        Hive.box('user_prefs').put(cacheKey, json.encode(rawResults));
      }
    } catch (_) {}
  }

  List<Track>? _loadFeedCache(String cacheKey) {
    final mem = _memoryFeedCache[cacheKey];
    if (mem != null && mem.isNotEmpty) return mem;
    try {
      if (Hive.isBoxOpen('user_prefs')) {
        final rawStr = Hive.box('user_prefs').get(cacheKey);
        if (rawStr is String && rawStr.isNotEmpty) {
          final decoded = json.decode(rawStr);
          if (decoded is List && decoded.isNotEmpty) {
            final parsed = decoded.map((r) => Track.fromBackendJson(r)).toList();
            _memoryFeedCache[cacheKey] = parsed;
            return parsed;
          }
        }
      }
    } catch (_) {}
    return null;
  }

  Map<String, dynamic> _parseMap(dynamic data) {
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is String && data.isNotEmpty) {
      try {
        final decoded = json.decode(data);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return {};
  }

  // -----------------------------------------------------------
  // Поиск треков через YouTube Music (без ключей!)
  // Бэкенд использует ytmusicapi — анонимный доступ
  // -----------------------------------------------------------
  Future<List<Track>> search(
    String query, {
    String source = 'all',
    int limit = 25,
    int? minDurationSeconds,
    int? maxDurationSeconds,
    String sort = 'relevance',
  }) async {
    try {
      final params = <String, dynamic>{
        'q': query,
        'limit': limit,
        if (source != 'all') 'source': source,
        if (minDurationSeconds != null && minDurationSeconds > 0) 'min_dur': minDurationSeconds,
        if (maxDurationSeconds != null && maxDurationSeconds > 0) 'max_dur': maxDurationSeconds,
        if (sort != 'relevance') 'sort': sort,
      };
      final response = await _getWithRetry(
        '/music/search',
        queryParameters: params,
      );
      final data = _parseMap(response.data);
      final results = (data['results'] as List?) ?? [];
      return results.map((r) => Track.fromBackendJson(r)).toList();
    } on DioException catch (e) {
      throw MusicException('Ошибка поиска: ${e.message}');
    }
  }

  // -----------------------------------------------------------
  // Получение URL для стриминга трека (прокси через наш сервер — без CORS!)
  // -----------------------------------------------------------
  Future<String> getStreamUrl(String youtubeId) async {
    final response = await _dio.get(
      '/music/stream-url',
      queryParameters: {'video_id': youtubeId},
    );
    final data = _parseMap(response.data);
    return data['url']?.toString() ?? '';
  }

  // -----------------------------------------------------------
  // Прокси-URL для прямого воспроизведения (решает CORS в браузере!)
  // Используй этот метод вместо getStreamUrl для just_audio
  // -----------------------------------------------------------
  String getStreamProxyUrl(
    String youtubeId, {
    String? title,
    String? artist,
    bool exact = true,
  }) {
    final uri = Uri.parse('$backendUrl/music/stream/$youtubeId');
    final params = <String, String>{
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (artist != null && artist.trim().isNotEmpty) 'artist': artist.trim(),
      if (exact) 'exact': '1',
      'v': '2',
    };
    return params.isEmpty ? uri.toString() : uri.replace(queryParameters: params).toString();
  }

  // -----------------------------------------------------------
  // URL для скачивания трека с заголовком Content-Disposition: attachment
  // -----------------------------------------------------------
  String getDownloadUrl(String youtubeId, {String? title}) {
    final uri = Uri.parse('$backendUrl/music/download/$youtubeId');
    return uri.replace(
      queryParameters: {
        'download': '1',
        if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      },
    ).toString();
  }

  // -----------------------------------------------------------
  // Универсальный поиск: поддерживает название И прямые ссылки
  // (YouTube, YouTube Music, VK, Spotify, SoundCloud).
  // -----------------------------------------------------------
  Future<List<Track>> resolveOrSearch(String input, {int limit = 20}) async {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return [];

    final isUrl = trimmed.startsWith('http://') || trimmed.startsWith('https://');
    if (isUrl) {
      final lower = trimmed.toLowerCase();
      if (lower.contains('vk.com') || lower.contains('vk.ru')) {
        final vk = await resolveVKUrl(trimmed, limit: limit);
        return vk.tracks;
      }
      // На Web используем быстрый same-origin /activity/resolve (YouTube oEmbed / Spotify / SoundCloud)
      try {
        final res = await Dio().get(
          'https://musicmatch.bond/activity/resolve',
          queryParameters: {'url': trimmed},
          options: Options(receiveTimeout: const Duration(seconds: 12)),
        );
        final data = _parseMap(res.data);
        final rawTracks = data['tracks'];
        if (rawTracks is List && rawTracks.isNotEmpty) {
          return rawTracks
              .whereType<Map>()
              .map((m) => Track.fromBackendJson(Map<String, dynamic>.from(m)))
              .toList();
        }
        final q = data['query']?.toString().trim() ?? '';
        if (q.isNotEmpty) {
          return search(q, limit: limit);
        }
      } catch (_) {
        // Fallback на обычный поиск ниже
      }
    }

    return search(trimmed, limit: limit);
  }

  // -----------------------------------------------------------
  // URL для скачивания всего плейлиста одним ZIP-архивом
  // -----------------------------------------------------------
  String getPlaylistDownloadUrl(String playlistId, {required String token}) {
    final uri = Uri.parse('$backendUrl/playlists/$playlistId/download');
    return uri.replace(queryParameters: {'token': token}).toString();
  }

  // -----------------------------------------------------------
  // Список понравившихся треков пользователя (JWT обязателен)
  // Возвращает null при ошибке сети/авторизации, чтобы не затирать локальный кэш
  // -----------------------------------------------------------
  Future<List<Track>?> getLikedTracks(String token) async {
    if (token.isEmpty) return null;
    try {
      final response = await _dio.get(
        '/music/likes',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      if (response.statusCode != 200) return null;
      final data = _parseMap(response.data);
      final rawTracks = (data['tracks'] as List?) ?? [];
      return rawTracks
          .whereType<Map>()
          .map((item) => Track.fromBackendJson(Map<String, dynamic>.from(item))
              .copyWith(isLiked: true))
          .toList();
    } catch (_) {
      return null;
    }
  }

  // -----------------------------------------------------------
  // Поставить/снять лайк треку (JWT обязателен)
  // -----------------------------------------------------------
  Future<bool?> toggleLikeTrack(
    Track track,
    String token, {
    bool? liked,
  }) async {
    if (token.isEmpty) return null;
    try {
      final response = await _dio.post(
        '/music/like',
        data: {
          'track': {
            'id': track.id,
            'title': track.title,
            'artist': track.artist,
            'thumbnailUrl': track.thumbnailUrl ?? '',
            'videoId': track.youtubeId ?? track.id,
            'duration_seconds': track.duration.inSeconds,
            'genres': track.genres,
            'source': track.source,
          },
          if (liked != null) 'liked': liked,
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final data = _parseMap(response.data);
      if (data.containsKey('liked')) {
        return data['liked'] == true;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // -----------------------------------------------------------
  // Предварительный прогрев потока трека на бэкенде (для мгновенного старта)
  // -----------------------------------------------------------
  void prewarm(String youtubeId, {String? title, String? artist}) {
    if (youtubeId.trim().isEmpty) return;
    _dio.get('/music/prewarm', queryParameters: {
      'video_id': youtubeId,
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (artist != null && artist.trim().isNotEmpty) 'artist': artist.trim(),
    }).catchError((_) {
      // Игнорируем сетевые ошибки фонового прогрева
      return Response(requestOptions: RequestOptions(path: ''));
    });
  }

  // -----------------------------------------------------------
  // Батч-прогрев треков на бэкенде (до 6 за раз, в фоне)
  // -----------------------------------------------------------
  void prewarmBatch(List<Track> tracks) {
    if (tracks.isEmpty) return;
    final payload = <Map<String, String>>[];
    for (final track in tracks.take(6)) {
      final ytId = track.youtubeId?.trim() ?? '';
      final id = ytId.isNotEmpty ? ytId : track.id.trim();
      if (id.isEmpty) continue;
      payload.add({
        'video_id': id,
        'title': track.title,
        'artist': track.artist,
      });
    }
    if (payload.isEmpty) return;
    _dio.post('/music/prewarm-batch', data: {'tracks': payload}).catchError((_) {
      // Игнорируем сетевые ошибки фонового прогрева
      return Response(requestOptions: RequestOptions(path: ''));
    });
  }

  // -----------------------------------------------------------
  // Статус кэша: какие треки уже есть на диске или в S3
  // -----------------------------------------------------------
  Future<Map<String, bool>> fetchCacheStatus(List<String> ids) async {
    final cleanIds =
        ids.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (cleanIds.isEmpty) return {};
    try {
      final response = await _dio.get(
        '/music/cache-status',
        queryParameters: {'ids': cleanIds.join(',')},
      );
      final data = _parseMap(response.data);
      return data.map((key, value) => MapEntry(key, value == true));
    } catch (_) {
      return {};
    }
  }

  // -----------------------------------------------------------
  // Рекомендации на главной странице (с фильтром, retry и кэшем)
  // -----------------------------------------------------------
  Future<List<Track>> getRecommendations({String? source}) async {
    final src = (source != null && source.isNotEmpty) ? source : 'all';
    final cacheKey = 'cached_feed_recs_$src';
    try {
      final response = await _getWithRetry(
        '/music/recommendations',
        queryParameters: {
          if (src != 'all') 'source': src,
          'limit': 300,
        },
      );
      final data = _parseMap(response.data);
      final results = (data['tracks'] as List?) ?? [];
      if (results.isNotEmpty) {
        _saveFeedCache(cacheKey, results);
        return results.map((r) => Track.fromBackendJson(r)).toList();
      }
      return _loadFeedCache(cacheKey) ?? [];
    } catch (e) {
      final cached = _loadFeedCache(cacheKey);
      if (cached != null && cached.isNotEmpty) return cached;
      rethrow;
    }
  }

  // -----------------------------------------------------------
  // Персональные рекомендации («Для вас») на основе вкусов и лайков
  // -----------------------------------------------------------
  Future<List<Track>> getForYouRecommendations({
    String userId = '',
    String? token,
    List<String> genres = const [],
    List<String> artists = const [],
    int limit = 20,
  }) async {
    final cleanGenres =
        genres.map(stripGenreDecorations).where((s) => s.isNotEmpty).toList();
    final cleanArtists =
        artists.map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    final cacheKey = 'cached_feed_for_you_${userId.isEmpty ? "anon" : userId}';

    try {
      final response = await _dio.get(
        '/music/for-you',
        queryParameters: {
          'limit': limit,
          if (cleanGenres.isNotEmpty) 'genres': cleanGenres.join(','),
          if (cleanArtists.isNotEmpty) 'artists': cleanArtists.join(','),
        },
        options: token != null && token.isNotEmpty
            ? Options(headers: {'Authorization': 'Bearer $token'})
            : null,
      );
      final data = _parseMap(response.data);
      final results = (data['tracks'] as List?) ?? [];
      if (results.isNotEmpty) {
        _saveFeedCache(cacheKey, results);
        return results.map((r) => Track.fromBackendJson(r)).toList();
      }
    } on DioException catch (e) {
      if (e.response?.statusCode != 404) {
        final cached = _loadFeedCache(cacheKey);
        if (cached != null && cached.isNotEmpty) return cached;
      }
    } catch (_) {}

    // Fallback: собираем подборку напрямую через /music/search по вкусам
    final queries = buildClientRecommendationQueries(cleanGenres, cleanArtists);
    if (queries.isNotEmpty) {
      final buckets = await Future.wait(
        queries.map((q) => search(q).catchError((_) => <Track>[])),
      );
      final seen = <String>{};
      final combined = <Track>[];
      final maxLen = buckets.fold<int>(0, (m, b) => b.length > m ? b.length : m);
      for (var row = 0; row < maxLen && combined.length < limit; row++) {
        for (final bucket in buckets) {
          if (row >= bucket.length) continue;
          final t = bucket[row];
          if (seen.add(t.id)) {
            combined.add(t);
            if (combined.length >= limit) break;
          }
        }
      }
      if (combined.isNotEmpty) {
        _memoryFeedCache[cacheKey] = combined;
        return combined;
      }
    }

    return _loadFeedCache(cacheKey) ?? await getRecommendations(source: 'all');
  }

  // -----------------------------------------------------------
  // Трендовые треки (с фильтром, retry и кэшем)
  // -----------------------------------------------------------
  Future<List<Track>> getTrending({String? source}) async {
    final src = (source != null && source.isNotEmpty) ? source : 'all';
    final cacheKey = 'cached_feed_trending_$src';
    try {
      final response = await _getWithRetry(
        '/music/trending',
        queryParameters: {
          if (src != 'all') 'source': src,
          'limit': 40,
        },
      );
      final data = _parseMap(response.data);
      final results = (data['tracks'] as List?) ?? [];
      if (results.isNotEmpty) {
        _saveFeedCache(cacheKey, results);
        return results.map((r) => Track.fromBackendJson(r)).toList();
      }
      return _loadFeedCache(cacheKey) ?? [];
    } catch (e) {
      final cached = _loadFeedCache(cacheKey);
      if (cached != null && cached.isNotEmpty) return cached;
      rethrow;
    }
  }

  // -----------------------------------------------------------
  // Вирусные треки SoundCloud (фонк, ремиксы, андеграунд)
  // -----------------------------------------------------------
  Future<List<Track>> getSoundCloudViral() async {
    const cacheKey = 'cached_feed_sc_viral';
    try {
      final response = await _getWithRetry('/music/soundcloud-viral');
      final data = _parseMap(response.data);
      final results = (data['tracks'] as List?) ?? [];
      if (results.isNotEmpty) {
        _saveFeedCache(cacheKey, results);
        return results.map((r) => Track.fromBackendJson(r)).toList();
      }
      return _loadFeedCache(cacheKey) ?? [];
    } catch (_) {
      return _loadFeedCache(cacheKey) ?? [];
    }
  }

  // -----------------------------------------------------------
  // Топ-чарт VK Музыки (публичный чарт + умный фолбэк)
  // -----------------------------------------------------------
  Future<List<Track>> getVKHits() async {
    const cacheKey = 'cached_feed_vk_hits';
    try {
      final response = await _getWithRetry('/music/vk-hits');
      final data = _parseMap(response.data);
      final results = (data['tracks'] as List?) ?? [];
      if (results.isNotEmpty) {
        _saveFeedCache(cacheKey, results);
        return results.map((r) => Track.fromBackendJson(r)).toList();
      }
      return _loadFeedCache(cacheKey) ?? [];
    } catch (_) {
      return _loadFeedCache(cacheKey) ?? [];
    }
  }

  // -----------------------------------------------------------
  // Импорт и резолв публичной ссылки VK Музыки (плейлист / альбом / трек)
  // -----------------------------------------------------------
  Future<({String title, List<Track> tracks})> resolveVKUrl(
    String url, {
    int limit = 25,
  }) async {
    final response = await _dio.get(
      '/music/vk/resolve',
      queryParameters: {'url': url.trim(), 'limit': limit},
      options: Options(receiveTimeout: const Duration(seconds: 35)),
    );
    final data = _parseMap(response.data);
    final title = (data['title'] as String? ?? '').trim();
    final rawTracks = (data['tracks'] as List?) ?? [];
    final tracks = rawTracks.map((r) => Track.fromBackendJson(r)).toList();
    return (title: title, tracks: tracks);
  }

  // -----------------------------------------------------------
  // Метаданные из MusicBrainz — без регистрации!
  // Лимит: 1 запрос/сек
  // -----------------------------------------------------------
  Future<Map<String, dynamic>?> getMusicBrainzMetadata({
    required String artist,
    required String title,
  }) async {
    try {
      final response = await _dio.get(
        '/music/metadata',
        queryParameters: {'artist': artist, 'title': title},
      );
      final data = _parseMap(response.data);
      return data.isNotEmpty ? data : null;
    } catch (_) {
      return null; // Метаданные опциональны
    }
  }

  // -----------------------------------------------------------
  // Автоматическое обновление музыкального профиля для знакомств
  // -----------------------------------------------------------
  void reportListen({
    required String artist,
    List<String> genres = const [],
    required String token,
  }) {
    if (token.isEmpty || artist.trim().isEmpty) return;
    _dio
        .post(
          '/matching/listen',
          data: {'artist': artist, 'genres': genres},
          options: Options(headers: {'Authorization': 'Bearer $token'}),
        )
        .catchError((_) => Response(requestOptions: RequestOptions(path: '')));
  }

  // -----------------------------------------------------------
  // Текст песни (LRCLIB через Go-бэкенд)
  // -----------------------------------------------------------
  Future<TrackLyrics> getLyrics(Track track) async {
    try {
      final response = await _dio.get(
        '/music/lyrics',
        queryParameters: {
          'title': track.title,
          'artist': track.artist,
          if (track.duration.inSeconds > 0)
            'duration': track.duration.inSeconds,
        },
        options: Options(receiveTimeout: const Duration(seconds: 17)),
      );
      final data = _parseMap(response.data);
      final found = data['found'] == true;
      final synced = data['synced'] == true;
      final rawLines = data['lines'] as List? ?? const [];
      final lines = rawLines
          .whereType<Map>()
          .map(
            (m) => LyricsLine(
              timeMs: (m['time_ms'] as num?)?.toInt() ?? 0,
              text: (m['text'] as String?) ?? '',
            ),
          )
          .where((l) => l.text.isNotEmpty)
          .toList();
      final plain = (data['plain'] as String?) ?? '';
      final source = (data['source'] as String?) ?? '';
      final searchUrl = (data['search_url'] as String?) ?? '';
      return TrackLyrics(
        found: found && (lines.isNotEmpty || plain.isNotEmpty),
        synced: synced && lines.isNotEmpty,
        lines: lines,
        plain: plain,
        source: source,
        searchUrl: searchUrl,
      );
    } catch (_) {
      return const TrackLyrics(found: false);
    }
  }

  // -----------------------------------------------------------
  // Отправить текст песни на ИИ/ручную модерацию
  // -----------------------------------------------------------
  Future<({String status, String reason})> submitLyrics({
    required Track track,
    required String plain,
    required String token,
  }) async {
    final response = await _dio.post(
      '/music/lyrics/submit',
      data: {
        'title': track.title,
        'artist': track.artist,
        'plain': plain,
      },
      options: Options(
        headers: {'Authorization': 'Bearer $token'},
        receiveTimeout: const Duration(seconds: 15),
      ),
    );
    final data = _parseMap(response.data);
    return (
      status: (data['status'] as String?) ?? 'pending',
      reason: (data['reason'] as String?) ?? '',
    );
  }

  // -----------------------------------------------------------
  // ИИ-распознавание текста прямо по аудио трека (Gemini Audio)
  // -----------------------------------------------------------
  Future<TrackLyrics> transcribeLyricsFromAudio({
    required Track track,
    required String token,
  }) async {
    final response = await _dio.post(
      '/music/lyrics/transcribe',
      data: {
        'video_id': track.youtubeId ?? track.id,
        'title': track.title,
        'artist': track.artist,
      },
      options: Options(
        headers: {'Authorization': 'Bearer $token'},
        receiveTimeout: const Duration(seconds: 40),
      ),
    );
    final data = _parseMap(response.data);
    final found = data['found'] == true;
    final plain = (data['plain'] as String?) ?? '';
    return TrackLyrics(
      found: found && plain.isNotEmpty,
      synced: false,
      plain: plain,
      source: (data['source'] as String?) ?? 'ai_audio',
    );
  }

  // -----------------------------------------------------------
  // Похожие треки для «Радио по треку» / автопродолжения очереди
  // -----------------------------------------------------------
  Future<List<Track>> getRadioTracks(
    Track seed, {
    List<String> excludeIds = const [],
    int limit = 6,
  }) async {
    try {
      final response = await _dio.get(
        '/music/radio',
        queryParameters: {
          'artist': seed.artist,
          'title': seed.title,
          if (excludeIds.isNotEmpty) 'exclude': excludeIds.take(40).join(','),
          'limit': limit,
        },
        options: Options(receiveTimeout: const Duration(seconds: 12)),
      );
      final data = _parseMap(response.data);
      final rawTracks = data['tracks'] as List? ?? const [];
      return rawTracks
          .whereType<Map>()
          .map((m) => Track.fromBackendJson(Map<String, dynamic>.from(m)))
          .toList();
    } catch (_) {
      return const [];
    }
  }
}

class LyricsLine {
  final int timeMs;
  final String text;

  const LyricsLine({required this.timeMs, required this.text});
}

class TrackLyrics {
  final bool found;
  final bool synced;
  final List<LyricsLine> lines;
  final String plain;
  final String source;
  final String searchUrl;

  const TrackLyrics({
    required this.found,
    this.synced = false,
    this.lines = const [],
    this.plain = '',
    this.source = '',
    this.searchUrl = '',
  });
}

// Источник аудио для just_audio
class StreamUrlAudioSource extends StreamAudioSource {
  final String trackId;
  final MusicService _musicService;
  String? _cachedUrl;

  StreamUrlAudioSource(this.trackId, this._musicService);

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    _cachedUrl ??= await _musicService.getStreamUrl(trackId);

    final response = await Dio().get<ResponseBody>(
      _cachedUrl!,
      options: Options(
        responseType: ResponseType.stream,
        headers: {
          if (start != null) 'Range': 'bytes=$start-${end ?? ''}',
        },
      ),
    );

    return StreamAudioResponse(
      sourceLength: null,
      contentLength: null,
      offset: start ?? 0,
      stream: response.data!.stream,
      contentType: 'audio/mpeg',
    );
  }
}

class MusicException implements Exception {
  final String message;
  const MusicException(this.message);

  @override
  String toString() => 'MusicException: $message';
}
