import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../domain/track.dart';
import 'music_service.dart';
import 'offline_cache_stub.dart'
    if (dart.library.io) 'offline_cache_io.dart' as io;

const String _kOfflineIndexKey = 'offline_tracks_index_v1';
const String _kOfflineLimitKey = 'offline_cache_limit_mb';
const int kDefaultOfflineLimitMB = 1024;

class OfflineTrackEntry {
  final String trackId;
  final String title;
  final String artist;
  final String? thumbnailUrl;
  final int durationSeconds;
  final String source;
  final String localPath;
  final int sizeBytes;
  final int savedAtMs;

  const OfflineTrackEntry({
    required this.trackId,
    required this.title,
    required this.artist,
    this.thumbnailUrl,
    required this.durationSeconds,
    required this.source,
    required this.localPath,
    required this.sizeBytes,
    required this.savedAtMs,
  });

  Map<String, dynamic> toJson() => {
        'track_id': trackId,
        'title': title,
        'artist': artist,
        'thumbnail_url': thumbnailUrl,
        'duration_seconds': durationSeconds,
        'source': source,
        'local_path': localPath,
        'size_bytes': sizeBytes,
        'saved_at_ms': savedAtMs,
      };

  factory OfflineTrackEntry.fromJson(Map<String, dynamic> j) =>
      OfflineTrackEntry(
        trackId: (j['track_id'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        artist: (j['artist'] ?? '').toString(),
        thumbnailUrl: j['thumbnail_url']?.toString(),
        durationSeconds: (j['duration_seconds'] as num?)?.toInt() ?? 0,
        source: (j['source'] ?? 'youtube').toString(),
        localPath: (j['local_path'] ?? '').toString(),
        sizeBytes: (j['size_bytes'] as num?)?.toInt() ?? 0,
        savedAtMs: (j['saved_at_ms'] as num?)?.toInt() ?? 0,
      );
}

class OfflineCacheState {
  final Map<String, OfflineTrackEntry> entries;
  final Set<String> downloadingIds;
  final String? activePlaylistProgress; // e.g. "12 / 39"
  final int limitMB;

  const OfflineCacheState({
    this.entries = const {},
    this.downloadingIds = const {},
    this.activePlaylistProgress,
    this.limitMB = kDefaultOfflineLimitMB,
  });

  bool isSupported() => !kIsWeb;

  bool isSaved(String trackId) => entries.containsKey(trackId);

  bool isDownloading(String trackId) => downloadingIds.contains(trackId);

  int get totalBytes =>
      entries.values.fold(0, (sum, e) => sum + e.sizeBytes);

  OfflineCacheState copyWith({
    Map<String, OfflineTrackEntry>? entries,
    Set<String>? downloadingIds,
    String? activePlaylistProgress,
    int? limitMB,
    bool clearProgress = false,
  }) {
    return OfflineCacheState(
      entries: entries ?? this.entries,
      downloadingIds: downloadingIds ?? this.downloadingIds,
      activePlaylistProgress: clearProgress
          ? null
          : (activePlaylistProgress ?? this.activePlaylistProgress),
      limitMB: limitMB ?? this.limitMB,
    );
  }
}

final offlineCacheProvider =
    StateNotifierProvider<OfflineCacheNotifier, OfflineCacheState>((ref) {
  return OfflineCacheNotifier(ref.read(musicServiceProvider));
});

class OfflineCacheNotifier extends StateNotifier<OfflineCacheState> {
  final MusicService _musicService;

  OfflineCacheNotifier(this._musicService) : super(const OfflineCacheState()) {
    _loadIndex();
  }

  static String _safeId(String raw) =>
      raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

  static String keyForTrack(Track track) =>
      (track.youtubeId?.trim().isNotEmpty == true
              ? track.youtubeId!.trim()
              : track.id.trim());

  void _loadIndex() {
    if (kIsWeb || !Hive.isBoxOpen('user_prefs')) return;
    try {
      final box = Hive.box('user_prefs');
      final savedLimit = (box.get(_kOfflineLimitKey) as num?)?.toInt();
      final limitMB = (savedLimit != null && savedLimit >= 100)
          ? savedLimit
          : kDefaultOfflineLimitMB;
      final raw = box.get(_kOfflineIndexKey);
      if (raw is! String || raw.isEmpty) {
        state = state.copyWith(limitMB: limitMB);
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        state = state.copyWith(limitMB: limitMB);
        return;
      }
      final map = <String, OfflineTrackEntry>{};
      decoded.forEach((k, v) {
        if (v is Map) {
          final entry =
              OfflineTrackEntry.fromJson(Map<String, dynamic>.from(v));
          if (entry.trackId.isNotEmpty &&
              io.offlineFileExistsSync(entry.localPath)) {
            map[entry.trackId] = entry;
          }
        }
      });
      state = state.copyWith(entries: map, limitMB: limitMB);
    } catch (_) {}
  }

  Future<void> setLimitMB(int mb) async {
    if (mb < 100) return;
    if (!kIsWeb && Hive.isBoxOpen('user_prefs')) {
      Hive.box('user_prefs').put(_kOfflineLimitKey, mb);
    }
    state = state.copyWith(limitMB: mb);
    await _evictIfOverLimit();
  }

  Future<void> _evictIfOverLimit() async {
    if (kIsWeb) return;
    final maxBytes = state.limitMB * 1024 * 1024;
    var currentBytes = state.totalBytes;
    if (currentBytes <= maxBytes) return;

    final sorted = state.entries.values.toList()
      ..sort((a, b) => a.savedAtMs.compareTo(b.savedAtMs));
    final next = Map<String, OfflineTrackEntry>.from(state.entries);
    for (final entry in sorted) {
      if (currentBytes <= maxBytes) break;
      await io.deleteOfflineFile(entry.localPath);
      next.remove(entry.trackId);
      currentBytes -= entry.sizeBytes;
    }
    _persistIndex(next);
    state = state.copyWith(entries: next);
  }

  void _persistIndex(Map<String, OfflineTrackEntry> map) {
    if (kIsWeb || !Hive.isBoxOpen('user_prefs')) return;
    try {
      final encoded = jsonEncode(
        map.map((k, v) => MapEntry(k, v.toJson())),
      );
      Hive.box('user_prefs').put(_kOfflineIndexKey, encoded);
    } catch (_) {}
  }

  /// Мгновенная синхронная проверка локального оффлайн-файла для плеера.
  String? getLocalPathIfValid(Track track) {
    if (kIsWeb) return null;
    final key = keyForTrack(track);
    final entry = state.entries[key];
    if (entry == null) return null;
    if (!io.offlineFileExistsSync(entry.localPath)) {
      return null;
    }
    return entry.localPath;
  }

  Future<bool> saveTrack(Track track) async {
    if (kIsWeb || track.isLocal) return false;
    final key = keyForTrack(track);
    if (key.isEmpty) return false;
    if (state.entries.containsKey(key) &&
        io.offlineFileExistsSync(state.entries[key]!.localPath)) {
      return true;
    }
    if (state.downloadingIds.contains(key)) return false;

    state = state.copyWith(
      downloadingIds: {...state.downloadingIds, key},
    );

    try {
      final url = _musicService.getStreamProxyUrl(
        key,
        title: track.title,
        artist: track.artist,
      );
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 60),
          followRedirects: true,
          responseType: ResponseType.bytes,
        ),
      );
      final resp = await dio.get<List<int>>(url);
      final code = resp.statusCode ?? 0;
      final bytes = resp.data;
      if (code < 200 || code >= 300 || bytes == null) {
        return false;
      }
      final saved = await io.writeOfflineAudioBytes(
        _safeId(key),
        bytes,
      );
      if (saved == null) return false;

      final entry = OfflineTrackEntry(
        trackId: key,
        title: track.title,
        artist: track.artist,
        thumbnailUrl: track.thumbnailUrl,
        durationSeconds: track.duration.inSeconds,
        source: track.source,
        localPath: saved.path,
        sizeBytes: saved.sizeBytes,
        savedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      final next = Map<String, OfflineTrackEntry>.from(state.entries)
        ..[key] = entry;
      _persistIndex(next);
      state = state.copyWith(entries: next);
      await _evictIfOverLimit();
      return true;
    } catch (_) {
      return false;
    } finally {
      final nextDownloading = Set<String>.from(state.downloadingIds)
        ..remove(key);
      state = state.copyWith(downloadingIds: nextDownloading);
    }
  }

  Future<void> removeTrack(String trackId) async {
    if (kIsWeb || trackId.isEmpty) return;
    final entry = state.entries[trackId];
    if (entry != null) {
      await io.deleteOfflineFile(entry.localPath);
    }
    final next = Map<String, OfflineTrackEntry>.from(state.entries)
      ..remove(trackId);
    _persistIndex(next);
    state = state.copyWith(entries: next);
  }

  Future<({int saved, int total})> savePlaylist(List<Track> tracks) async {
    if (kIsWeb || tracks.isEmpty) return (saved: 0, total: 0);
    var savedCount = 0;
    final total = tracks.length;
    for (var i = 0; i < total; i++) {
      state = state.copyWith(
        activePlaylistProgress: '${i + 1} / $total',
      );
      final ok = await saveTrack(tracks[i]);
      if (ok) savedCount++;
    }
    state = state.copyWith(clearProgress: true);
    return (saved: savedCount, total: total);
  }

  Future<void> clearAll() async {
    if (kIsWeb) return;
    await io.clearOfflineDirectory();
    _persistIndex(const {});
    state = state.copyWith(entries: const {}, clearProgress: true);
  }
}
