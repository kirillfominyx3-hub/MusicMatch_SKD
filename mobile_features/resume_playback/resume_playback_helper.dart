import 'dart:convert';

import 'package:hive_flutter/hive_flutter.dart';
import 'package:musicmatch/core/domain/track.dart';

class SavedPlaybackSession {
  final Track track;
  final Duration position;
  final int savedAtMs;

  const SavedPlaybackSession({
    required this.track,
    required this.position,
    required this.savedAtMs,
  });
}

class ResumePlaybackHelper {
  ResumePlaybackHelper._();

  static const String _key = 'mobile_resume_session_v1';

  static void save(Track track, Duration position) {
    if (!Hive.isBoxOpen('user_prefs') || track.id.isEmpty) return;
    try {
      Hive.box('user_prefs').put(
        _key,
        jsonEncode({
          'track': track.toJson(),
          'pos_ms': position.inMilliseconds,
          'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
        }),
      );
    } catch (_) {}
  }

  static SavedPlaybackSession? load() {
    if (!Hive.isBoxOpen('user_prefs')) return null;
    try {
      final raw = Hive.box('user_prefs').get(_key);
      if (raw is! String || raw.isEmpty) return null;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final track = Track.fromBackendJson(
        Map<String, dynamic>.from(map['track'] as Map? ?? const {}),
      );
      if (track.id.isEmpty) return null;
      return SavedPlaybackSession(
        track: track,
        position: Duration(milliseconds: (map['pos_ms'] as num?)?.toInt() ?? 0),
        savedAtMs: (map['saved_at_ms'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  static void clear() {
    if (!Hive.isBoxOpen('user_prefs')) return;
    try {
      Hive.box('user_prefs').delete(_key);
    } catch (_) {}
  }
}