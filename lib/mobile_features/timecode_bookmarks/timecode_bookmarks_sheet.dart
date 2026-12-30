import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:musicmatch/core/domain/track.dart';
import 'package:musicmatch/core/presentation/app_toast.dart';
import 'package:musicmatch/features/player/presentation/player_provider.dart';

const _kBookmarksKey = 'mobile_timecode_bookmarks_v1';

class TimecodeBookmark {
  final String id;
  final int timeMs;
  final String label;

  const TimecodeBookmark({
    required this.id,
    required this.timeMs,
    required this.label,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'time_ms': timeMs,
        'label': label,
      };

  factory TimecodeBookmark.fromJson(Map<String, dynamic> j) => TimecodeBookmark(
        id: (j['id'] ?? '').toString(),
        timeMs: (j['time_ms'] as num?)?.toInt() ?? 0,
        label: (j['label'] ?? '').toString(),
      );
}

typedef _BookmarksMap = Map<String, List<TimecodeBookmark>>;

final timecodeBookmarksProvider = StateNotifierProvider<TimecodeBookmarksNotifier, _BookmarksMap>(
  (ref) => TimecodeBookmarksNotifier(),
);

class TimecodeBookmarksNotifier extends StateNotifier<_BookmarksMap> {
  TimecodeBookmarksNotifier() : super(const {}) {
    _load();
  }

  void _load() {
    if (!Hive.isBoxOpen('user_prefs')) return;
    try {
      final raw = Hive.box('user_prefs').get(_kBookmarksKey);
      if (raw is! String || raw.isEmpty) return;
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final next = <String, List<TimecodeBookmark>>{};
      decoded.forEach((k, v) {
        if (v is List) {
          next[k] = v
              .whereType()
              .map((m) =>
                  TimecodeBookmark.fromJson(Map<String, dynamic>.from(m)))
              .toList()
            ..sort((a, b) => a.timeMs.compareTo(b.timeMs));
        }
      });
      state = next;
    } catch (_) {}
  }

  void _persist(Map<String, List<TimecodeBookmark>> map) {
    if (!Hive.isBoxOpen('user_prefs')) return;
    try {
      Hive.box('user_prefs').put(
        _kBookmarksKey,
        jsonEncode(
          map.map((k, v) => MapEntry(k, v.map((b) => b.toJson()).toList())),
        ),
      );
    } catch (_) {}
  }

  void add(String trackId, int timeMs, String label) {
    final clean = label.trim().isEmpty ? 'Момент' : label.trim();
    final list = List<TimecodeBookmark>.from(state[trackId] ?? const [])
      ..add(
        TimecodeBookmark(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          timeMs: timeMs,
          label: clean,
        ),
      )
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));
    final next = Map<String, List<TimecodeBookmark>>.from(state)
      ..[trackId] = list;
    state = next;
    _persist(next);
  }

  void remove(String trackId, String bookmarkId) {
    final list = (state[trackId] ?? const [])
        .where((b) => b.id != bookmarkId)
        .toList();
    final next = Map<String, List<TimecodeBookmark>>.from(state);
    if (list.isEmpty) {
      next.remove(trackId);
    } else {
      next[trackId] = list;
    }
    state = next;
    _persist(next);
  }
}

Future<void> showTimecodeBookmarksSheet(BuildContext context, Track track) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF141419),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => _TimecodeBookmarksSheet(track: track),
  );
}

class _TimecodeBookmarksSheet extends ConsumerStatefulWidget {
  final Track track;

  const _TimecodeBookmarksSheet({required this.track});

  @override
  ConsumerState<_TimecodeBookmarksSheet> createState() =>
      _TimecodeBookmarksSheetState();
}

class _TimecodeBookmarksSheetState
    extends ConsumerState<_TimecodeBookmarksSheet> {
  final _labelCtrl = TextEditingController();

  @override
  void dispose() {
    _labelCtrl.dispose();
    super.dispose();
  }

  String _fmt(int ms) {
    final total = (ms / 1000).floor();
    final m = total ~/ 60;
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(timecodeBookmarksProvider)[widget.track.id] ?? const [];
    final currentPos = ref.watch(playerPositionProvider);

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          14,
          16,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Закладки · ${widget.track.title}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _labelCtrl,
                    style: const TextStyle(color: Colors.white, fontSize: 13.5),
                    decoration: InputDecoration(
                      hintText: 'Подпись (${_fmt(currentPos.inMilliseconds)})',
                      hintStyle: const TextStyle(color: Colors.white38),
                      filled: true,
                      fillColor: const Color(0xFF1E1E26),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF0A0A0D),
                  ),
                  onPressed: () {
                    final ms = ref.read(playerPositionProvider).inMilliseconds;
                    ref.read(timecodeBookmarksProvider.notifier).add(
                          widget.track.id,
                          ms,
                          _labelCtrl.text,
                        );
                    _labelCtrl.clear();
                    AppToast.success(context, 'Закладка на ${_fmt(ms)}');
                  },
                  child: const Text('Добавить'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: Text(
                    'Нет закладок для этого трека',
                    style: TextStyle(color: Colors.white54, fontSize: 13),
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: list.length,
                  itemBuilder: (ctx, i) {
                    final b = list[i];
                    return ListTile(
                      leading: Text(
                        _fmt(b.timeMs),
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      title: Text(
                        b.label,
                        style: const TextStyle(color: Colors.white70, fontSize: 13.5),
                      ),
                      onTap: () {
                        ref
                            .read(playerProvider.notifier)
                            .seek(Duration(milliseconds: b.timeMs));
                        Navigator.pop(context);
                      },
                      trailing: IconButton(
                        icon: const Icon(Icons.close_rounded,
                            color: Colors.white38, size: 18),
                        onPressed: () => ref
                            .read(timecodeBookmarksProvider.notifier)
                            .remove(widget.track.id, b.id),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
