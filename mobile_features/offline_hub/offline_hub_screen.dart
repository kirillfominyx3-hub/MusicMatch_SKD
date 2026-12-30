import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:musicmatch/core/domain/track.dart';
import 'package:musicmatch/core/services/offline_cache_service.dart';
import 'package:musicmatch/features/player/presentation/player_provider.dart';

class OfflineHubScreen extends ConsumerStatefulWidget {
  final List<Track> localTracks;

  const OfflineHubScreen({
    super.key,
    this.localTracks = const [],
  });

  @override
  ConsumerState<OfflineHubScreen> createState() => _OfflineHubScreenState();
}

class _OfflineHubScreenState extends ConsumerState<OfflineHubScreen> {
  int _tab = 0; // 0 = все, 1 = скачанные, 2 = с телефона

  Track _entryToTrack(OfflineTrackEntry e) => Track(
        id: e.trackId,
        youtubeId: e.trackId,
        title: e.title,
        artist: e.artist,
        thumbnailUrl: e.thumbnailUrl,
        duration: Duration(seconds: e.durationSeconds),
        source: e.source,
      );

  @override
  Widget build(BuildContext context) {
    final cached = kIsWeb
        ? const <Track>[]
        : (ref.watch(offlineCacheProvider).entries.values.toList()
              ..sort((a, b) => b.savedAtMs.compareTo(a.savedAtMs)))
            .map(_entryToTrack)
            .toList();
    final local = widget.localTracks;

    final List<Track> shown = switch (_tab) {
      1 => cached,
      2 => local,
      _ => [...cached, ...local],
    };

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0D),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'Без интернета',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Column(
              children: [
                if (shown.isNotEmpty)
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF0A0A0D),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () => ref
                          .read(playerProvider.notifier)
                          .playShuffled(shown),
                      icon: const Icon(Icons.shuffle_rounded, size: 20),
                      label: Text('Волна без сети (${shown.length})'),
                    ),
                  ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _FilterChipBtn(
                      label: 'Все (${cached.length + local.length})',
                      selected: _tab == 0,
                      onTap: () => setState(() => _tab = 0),
                    ),
                    const SizedBox(width: 8),
                    _FilterChipBtn(
                      label: 'Скачанные (${cached.length})',
                      selected: _tab == 1,
                      onTap: () => setState(() => _tab = 1),
                    ),
                    const SizedBox(width: 8),
                    _FilterChipBtn(
                      label: 'С телефона (${local.length})',
                      selected: _tab == 2,
                      onTap: () => setState(() => _tab = 2),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: shown.isEmpty
                ? const Center(
                    child: Text(
                      'В этом разделе пока пусто',
                      style: TextStyle(color: Colors.white54, fontSize: 14),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    itemCount: shown.length,
                    itemBuilder: (ctx, i) {
                      final t = shown[i];
                      return Container(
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
                              .play(t, queue: shown),
                          leading: Icon(
                            t.isLocal
                                ? Icons.phone_android_rounded
                                : Icons.offline_pin_rounded,
                            color: Colors.white60,
                            size: 20,
                          ),
                          title: Text(
                            t.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                            ),
                          ),
                          subtitle: Text(
                            t.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _FilterChipBtn extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChipBtn({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? Colors.white : const Color(0xFF141419),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: Colors.white.withValues(alpha: selected ? 0.0 : 0.08),
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: selected ? const Color(0xFF0A0A0D) : Colors.white70,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}