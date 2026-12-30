import 'dart:convert';

import 'package:hive_flutter/hive_flutter.dart';
import 'package:musicmatch/core/services/music_service.dart';

/// Локальный Hive-кэш текстов песен (до 150 треков) для оффлайн-просмотра.
class LyricsOfflineCache {
  LyricsOfflineCache._();

  static const String _boxKey = 'mobile_lyrics_cache_v1';
  static const int _maxEntries = 150;

  static Map<String, dynamic> _readAll() {
    if (!Hive.isBoxOpen('user_prefs')) return {};
    try {
      final raw = Hive.box('user_prefs').get(_boxKey);
      if (raw is! String || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return {};
  }

  static void _writeAll(Map<String, dynamic> data) {
    if (!Hive.isBoxOpen('user_prefs')) return;
    try {
      Hive.box('user_prefs').put(_boxKey, jsonEncode(data));
    } catch (_) {}
  }

  static TrackLyrics? get(String trackId) {
    if (trackId.isEmpty) return null;
    final all = _readAll();
    final item = all[trackId];
    if (item is! Map) return null;
    final rawLines = (item['lines'] as List?) ?? const [];
    final lines = rawLines
        .whereType()
        .map(
          (m) => LyricsLine(
            timeMs: (m['time_ms'] as num?)?.toInt() ?? 0,
            text: (m['text'] ?? '').toString(),
          ),
        )
        .where((l) => l.text.isNotEmpty)
        .toList();
    final plain = (item['plain'] ?? '').toString();
    if (lines.isEmpty && plain.isEmpty) return null;
    return TrackLyrics(
      found: true,
      synced: item['synced'] == true && lines.isNotEmpty,
      lines: lines,
      plain: plain,
      source: (item['source'] ?? 'cache').toString(),
      searchUrl: (item['search_url'] ?? '').toString(),
    );
  }

  static void save(String trackId, TrackLyrics lyrics) {
    if (trackId.isEmpty || !lyrics.found) return;
    final all = _readAll();
    all[trackId] = {
      'synced': lyrics.synced,
      'plain': lyrics.plain,
      'source': lyrics.source,
      'search_url': lyrics.searchUrl,
      'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
      'lines': lyrics.lines
          .map((l) => {'time_ms': l.timeMs, 'text': l.text})
          .toList(),
    };
    if (all.length > _maxEntries) {
      final sortedKeys = all.keys.toList()
        ..sort((a, b) {
          final am = ((all[a] as Map?)?['saved_at_ms'] as num?)?.toInt() ?? 0;
          final bm = ((all[b] as Map?)?['saved_at_ms'] as num?)?.toInt() ?? 0;
          return am.compareTo(bm);
        });
      while (all.length > _maxEntries && sortedKeys.isNotEmpty) {
        all.remove(sortedKeys.removeAt(0));
      }
    }
    _writeAll(all);
  }

  static void clear() => _writeAll({});

  static int count() => _readAll().length;
}