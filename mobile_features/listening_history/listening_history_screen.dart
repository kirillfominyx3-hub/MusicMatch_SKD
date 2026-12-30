import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:musicmatch/core/domain/track.dart';
import 'package:musicmatch/core/presentation/app_toast.dart';
import 'package:musicmatch/features/player/presentation/player_provider.dart';

const _kHistoryKey = 'mobile_listening_history_v1';
const _kMaxHistory = 100;

class HistoryEntry {
  final Track track;
  final int playedAtMs;

  const HistoryEntry({required this.track, required this.playedAtMs});

  Map<String, dynamic> toJson() => {
        'track': track.toJson(),
        'played_at_ms': playedAtMs,
      };

  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
        track: Track.fromBackendJson(
          Map<String, dynamic>.from(j['track'] as Map? ?? const {}),
        ),
        playedAtMs: (j['played_at_ms'] as num?)?.toInt() ?? 0,
      );
}

final listeningHistoryProvider =
    StateNotifierProvider<ListeningHistoryNotifier, List<HistoryEntry>>(
  (ref) => ListeningHistoryNotifier(ref),
);

class ListeningHistoryNotifier extends StateNotifier<List<HistoryEntry>> {
  final Ref _ref;
  ProviderSubscription<Track?>? _sub;

  ListeningHistoryNotifier(this._ref) : super(const []) {
    _load();
    _sub = _ref.listen<Track?>(
      playerProvider.select((s) => s.currentTrack),
      (prev, next) {
        if (next != null && next.id.isNotEmpty && prev?.id != next.id) {
          record(next);
        }
      },
    );
  }

  void _load() {
    if (!Hive.isBoxOpen('user_prefs')) return;
    try {
      final raw = Hive.box('user_prefs').get(_kHistoryKey);
      if (raw is! String || raw.isEmpty) return;
      final list = jsonDecode(raw) as List<dynamic>;
      state = list
          .whereType()
          .map((e) => HistoryEntry.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.track.id.isNotEmpty)
          .toList();
    } catch (_) {}
  }

  void _persist(List<HistoryEntry> list) {
    if (!Hive.isBoxOpen('user_prefs')) return;
    try {
      Hive.box('user_prefs').put(
        _kHistoryKey,
        jsonEncode(list.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  void record(Track track) {
    final next = [
      HistoryEntry(
        track: track,
        playedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
      ...state.where((e) => e.track.id != track.id),
    ];
    if (next.length > _kMaxHistory) next.removeRange(_kMaxHistory, next.length);
    state = next;
    _persist(next);
  }

  void clear() {
    state = const [];
    _persist(const []);
  }

  @override
  void dispose() {
    _sub?.close();
    super.dispose();
  }
}

class ListeningHistoryScreen extends ConsumerWidget {
  const ListeningHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(listeningHistoryProvider);
    final tracks = history.map((e) => e.track).toList();

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0D),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'История прослушиваний',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
        actions: [
          if (history.isNotEmpty)
            IconButton(
              tooltip: 'Очистить историю',
              icon: const Icon(Icons.delete_outline_rounded,
                  color: Colors.white70),
              onPressed: () {
                ref.read(listeningHistoryProvider.notifier).clear();
                AppToast.info(context, 'История очищена');
              },
            ),
        ],
      ),
      body: history.isEmpty
          ? const Center(
              child: Text(
                'История пока пуста',
                style: TextStyle(color: Colors.white54, fontSize: 14),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: history.length,
              itemBuilder: (ctx, i) {
                final item = history[i];
                final t = item.track;
                return RepaintBoundary(
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF141419),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.06),
                      ),
                    ),
                    child: ListTile(
                      onTap: () => ref
                          .read(playerProvider.notifier)
                          .play(t, queue: tracks),
                      leading: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: t.thumbnailUrl != null &&
                                t.thumbnailUrl!.isNotEmpty
                            ? CachedNetworkImage(
                                imageUrl: t.thumbnailUrl!,
                                width: 42,
                                height: 42,
                                memCacheWidth: 126,
                                fit: BoxFit.cover,
                                errorWidget: (_, __, ___) => _fallback(),
                              )
                            : _fallback(),
                      ),
                      title: Text(
                        t.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 13.5),
                      ),
                      subtitle: Text(
                        t.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white54, fontSize: 11.5),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _fallback() => Container(
        width: 42,
        height: 42,
        color: const Color(0xFF1F1F26),
        child: const Icon(Icons.music_note_rounded,
            color: Colors.white38, size: 19),
      );
}