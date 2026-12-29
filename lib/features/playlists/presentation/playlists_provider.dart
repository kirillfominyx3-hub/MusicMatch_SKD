import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../../core/domain/track.dart';
import '../../../core/services/api_config.dart';
import '../../../core/services/auth_service.dart';
import '../domain/playlist.dart';

class PlaylistsState {
  final List<Playlist> playlists;
  final bool isLoading;
  final String? error;

  const PlaylistsState({
    this.playlists = const [],
    this.isLoading = false,
    this.error,
  });

  PlaylistsState copyWith({
    List<Playlist>? playlists,
    bool? isLoading,
    String? error,
    bool clearError = false,
  }) {
    return PlaylistsState(
      playlists: playlists ?? this.playlists,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

final selectedPlaylistIdProvider = StateProvider<String?>((ref) => null);

final playlistsProvider =
    StateNotifierProvider<PlaylistsNotifier, PlaylistsState>((ref) {
  final baseUrl = ref.watch(apiBaseUrlProvider);
  final user = ref.watch(authUserProvider);
  return PlaylistsNotifier(baseUrl: baseUrl, user: user);
});

class PlaylistsNotifier extends StateNotifier<PlaylistsState> {
  final String baseUrl;
  final AuthUser? _user;
  late final Dio _dio;
  bool _isCreating = false;
  DateTime? _lastCreateAt;
  final Set<String> _inFlightAddKeys = {};

  PlaylistsNotifier({required this.baseUrl, AuthUser? user})
      : _user = user,
        super(const PlaylistsState()) {
    _dio = Dio(BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
    ));
    _loadCached();
    refresh();
  }

  String get _cacheKey => 'playlists_${_user?.userId ?? 'guest'}';

  String get _token {
    final user = _user;
    if (user != null && user.token.isNotEmpty) return user.token;
    if (Hive.isBoxOpen('user_prefs')) {
      return Hive.box('user_prefs').get('token') as String? ?? '';
    }
    return '';
  }

  Options get _authOptions =>
      Options(headers: {'Authorization': 'Bearer $_token'});

  Map<String, dynamic> _parseMap(dynamic raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.isNotEmpty) {
      try {
        final decoded = json.decode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return {};
  }

  void _loadCached() {
    try {
      if (!Hive.isBoxOpen('user_prefs')) return;
      final raw = Hive.box('user_prefs').get(_cacheKey);
      if (raw is String && raw.isNotEmpty) {
        final decoded = json.decode(raw);
        if (decoded is List) {
          final list = decoded
              .whereType<Map>()
              .map((m) => Playlist.fromJson(Map<String, dynamic>.from(m)))
              .toList();
          state = state.copyWith(playlists: list);
        }
      }
    } catch (_) {}
  }

  void _saveCached(List<Playlist> list) {
    try {
      if (!Hive.isBoxOpen('user_prefs')) return;
      Hive.box('user_prefs')
          .put(_cacheKey, json.encode(list.map((p) => p.toJson()).toList()));
    } catch (_) {}
  }

  Future<void> refresh() async {
    if (_token.isEmpty) return;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final resp = await _dio.get('/playlists', options: _authOptions);
      if (!mounted) return;
      final data = _parseMap(resp.data);
      final rawList = (data['playlists'] as List?) ?? [];
      final parsed = rawList
          .whereType<Map>()
          .map((m) => Playlist.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      state = state.copyWith(playlists: parsed, isLoading: false);
      _saveCached(parsed);
    } catch (_) {
      if (mounted) {
        state = state.copyWith(
          isLoading: false,
          error: 'Не удалось синхронизировать плейлисты',
        );
      }
    }
  }

  Future<Playlist?> createPlaylist({
    required String name,
    String description = '',
    String coverColor = '#7C4DFF',
  }) async {
    if (_token.isEmpty || name.trim().isEmpty) return null;
    final now = DateTime.now();
    if (_isCreating ||
        (_lastCreateAt != null &&
            now.difference(_lastCreateAt!) < const Duration(milliseconds: 500))) {
      return null;
    }
    _isCreating = true;
    _lastCreateAt = now;
    try {
      final resp = await _dio.post(
        '/playlists',
        data: {
          'name': name.trim(),
          'description': description.trim(),
          'cover_color': coverColor,
        },
        options: _authOptions,
      );
      final created = Playlist.fromJson(_parseMap(resp.data));
      if (created.id.isEmpty) return null;
      final updated = [created, ...state.playlists];
      state = state.copyWith(playlists: updated, clearError: true);
      _saveCached(updated);
      return created;
    } catch (_) {
      return null;
    } finally {
      _isCreating = false;
    }
  }

  Future<bool> updatePlaylist({
    required String playlistId,
    String? name,
    String? description,
    String? coverColor,
  }) async {
    if (_token.isEmpty) return false;
    try {
      final resp = await _dio.put(
        '/playlists/$playlistId',
        data: {
          if (name != null) 'name': name.trim(),
          if (description != null) 'description': description.trim(),
          if (coverColor != null) 'cover_color': coverColor,
        },
        options: _authOptions,
      );
      final edited = Playlist.fromJson(_parseMap(resp.data));
      if (edited.id.isEmpty) return false;
      final updated = state.playlists
          .map((p) => p.id == playlistId ? edited : p)
          .toList();
      state = state.copyWith(playlists: updated);
      _saveCached(updated);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Импортирует публичный плейлист по ссылке (YouTube, Spotify, VK, SoundCloud).
  Future<Playlist?> importPlaylistFromUrl(
    String url, {
    String name = '',
    String description = '',
    String coverColor = '#5E5CE6',
    int maxTracks = 1000,
  }) async {
    if (_token.isEmpty) return null;
    final resp = await _dio.post(
      '/playlists/import',
      data: {
        'url': url.trim(),
        'name': name.trim(),
        'description': description.trim(),
        'cover_color': coverColor,
        'max_tracks': maxTracks,
      },
      options: _authOptions.copyWith(
        receiveTimeout: const Duration(seconds: 180),
      ),
    );
    final created = Playlist.fromJson(_parseMap(resp.data));
    if (created.id.isEmpty) return null;
    if (mounted) {
      final updated = [created, ...state.playlists.where((p) => p.id != created.id)];
      state = state.copyWith(playlists: updated);
      _saveCached(updated);
    }
    return created;
  }

  Future<bool> deletePlaylist(String playlistId) async {
    if (_token.isEmpty) return false;
    final prev = state.playlists;
    final updated = prev.where((p) => p.id != playlistId).toList();
    state = state.copyWith(playlists: updated);
    _saveCached(updated);
    try {
      await _dio.delete('/playlists/$playlistId', options: _authOptions);
      return true;
    } catch (_) {
      if (mounted) {
        state = state.copyWith(playlists: prev);
        _saveCached(prev);
      }
      return false;
    }
  }

  Future<bool> addTrack(String playlistId, Track track) async {
    if (_token.isEmpty) return false;
    final key = '${playlistId}_${track.id}';
    if (_inFlightAddKeys.contains(key)) return false;
    _inFlightAddKeys.add(key);
    try {
      final resp = await _dio.post(
        '/playlists/$playlistId/tracks',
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
        },
        options: _authOptions,
      );
      final edited = Playlist.fromJson(_parseMap(resp.data));
      if (edited.id.isEmpty) return false;
      final updated = state.playlists
          .map((p) => p.id == playlistId ? edited : p)
          .toList();
      state = state.copyWith(playlists: updated);
      _saveCached(updated);
      return true;
    } catch (_) {
      return false;
    } finally {
      _inFlightAddKeys.remove(key);
    }
  }

  Future<bool> removeTrack(String playlistId, String trackId) async {
    if (_token.isEmpty) return false;
    final prev = state.playlists;
    final optimistic = prev.map((p) {
      if (p.id != playlistId) return p;
      return p.copyWith(
        tracks: p.tracks.where((t) => t.id != trackId).toList(),
      );
    }).toList();
    state = state.copyWith(playlists: optimistic);
    _saveCached(optimistic);

    try {
      final resp = await _dio.delete(
        '/playlists/$playlistId/tracks/$trackId',
        options: _authOptions,
      );
      final edited = Playlist.fromJson(_parseMap(resp.data));
      if (edited.id.isNotEmpty && mounted) {
        final synced = state.playlists
            .map((p) => p.id == playlistId ? edited : p)
            .toList();
        state = state.copyWith(playlists: synced);
        _saveCached(synced);
      }
      return true;
    } catch (_) {
      if (mounted) {
        state = state.copyWith(playlists: prev);
        _saveCached(prev);
      }
      return false;
    }
  }

  Future<void> reorderTracks(
    String playlistId,
    int oldIndex,
    int newIndex,
  ) async {
    final idx = state.playlists.indexWhere((p) => p.id == playlistId);
    if (idx == -1) return;
    final pl = state.playlists[idx];
    final tracks = List<Track>.from(pl.tracks);
    if (oldIndex < 0 || oldIndex >= tracks.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    final moved = tracks.removeAt(oldIndex);
    tracks.insert(newIndex.clamp(0, tracks.length), moved);

    final updated = List<Playlist>.from(state.playlists);
    updated[idx] = pl.copyWith(tracks: tracks);
    state = state.copyWith(playlists: updated);
    _saveCached(updated);

    if (_token.isEmpty) return;
    try {
      await _dio.put(
        '/playlists/$playlistId/reorder',
        data: {'track_ids': tracks.map((t) => t.id).toList()},
        options: _authOptions,
      );
    } catch (_) {}
  }

  Future<(int remaining, int limit)> fetchAiPlaylistQuota() async {
    if (_token.isEmpty) return (0, 10);
    try {
      final resp = await _dio.get(
        '/music/ai-playlist',
        options: _authOptions,
      );
      final data = _parseMap(resp.data);
      final rem = (data['remaining_today'] as num?)?.toInt() ?? 10;
      final lim = (data['daily_limit'] as num?)?.toInt() ?? 10;
      return (rem, lim);
    } catch (_) {
      return (10, 10);
    }
  }

  Future<AiPlaylistDraft> generateAiPlaylist({
    required String prompt,
    int count = 10,
    bool useTastes = true,
  }) async {
    if (_token.isEmpty) {
      return const AiPlaylistDraft(
        error: 'Войдите в аккаунт, чтобы использовать ИИ-подбор',
      );
    }
    try {
      final resp = await _dio.post(
        '/music/ai-playlist',
        data: {
          'prompt': prompt.trim(),
          'count': count,
          'use_tastes': useTastes,
        },
        options: _authOptions.copyWith(
          receiveTimeout: const Duration(seconds: 45),
        ),
      );
      final data = _parseMap(resp.data);
      final rawTracks = (data['tracks'] as List?) ?? const [];
      final tracks = rawTracks
          .whereType<Map>()
          .map((m) => Track.fromBackendJson(Map<String, dynamic>.from(m)))
          .where((t) => t.id.isNotEmpty)
          .toList();
      return AiPlaylistDraft(
        title: (data['title'] as String?)?.trim() ?? 'ИИ-подборка',
        description: (data['description'] as String?)?.trim() ?? '',
        tracks: tracks,
        aiPowered: data['ai_powered'] == true,
        remainingToday: (data['remaining_today'] as num?)?.toInt() ?? 0,
        dailyLimit: (data['daily_limit'] as num?)?.toInt() ?? 10,
      );
    } on DioException catch (e) {
      final data = _parseMap(e.response?.data);
      final msg = (data['error'] as String?)?.trim();
      return AiPlaylistDraft(
        error: (msg != null && msg.isNotEmpty)
            ? msg
            : 'Не удалось собрать подборку. Попробуйте ещё раз',
        remainingToday: (data['remaining_today'] as num?)?.toInt(),
        dailyLimit: (data['daily_limit'] as num?)?.toInt(),
      );
    } catch (_) {
      return const AiPlaylistDraft(
        error: 'Ошибка сети при генерации плейлиста',
      );
    }
  }

  Future<Playlist?> saveAiPlaylistDraft({
    required String title,
    required String description,
    required List<Track> tracks,
    String coverColor = '#7C4DFF',
  }) async {
    final created = await createPlaylist(
      name: title.trim().isEmpty ? 'ИИ-подборка' : title.trim(),
      description: description.trim(),
      coverColor: coverColor,
    );
    if (created == null) return null;
    for (final track in tracks) {
      await addTrack(created.id, track);
    }
    await refresh();
    return state.playlists.cast<Playlist?>().firstWhere(
          (p) => p?.id == created.id,
          orElse: () => created,
        );
  }
}

class AiPlaylistDraft {
  final String title;
  final String description;
  final List<Track> tracks;
  final bool aiPowered;
  final int? remainingToday;
  final int? dailyLimit;
  final String? error;

  const AiPlaylistDraft({
    this.title = '',
    this.description = '',
    this.tracks = const [],
    this.aiPowered = false,
    this.remainingToday,
    this.dailyLimit,
    this.error,
  });

  bool get hasError => error != null && error!.isNotEmpty;
}
