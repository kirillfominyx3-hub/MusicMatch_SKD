import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:musicmatch/core/domain/track.dart';
import 'package:musicmatch/core/presentation/app_toast.dart';
import 'package:musicmatch/core/services/offline_cache_service.dart';
import 'package:musicmatch/features/player/presentation/player_provider.dart';

class OfflineLibraryScreen extends ConsumerStatefulWidget {
  const OfflineLibraryScreen({super.key});

  @override
  ConsumerState<OfflineLibraryScreen> createState() =>
      _OfflineLibraryScreenState();
}

class _OfflineLibraryScreenState extends ConsumerState<OfflineLibraryScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Track _entryToTrack(OfflineTrackEntry e) => Track(
        id: e.trackId,
        youtubeId: e.trackId,
        title: e.title,
        artist: e.artist,
        thumbnailUrl: e.thumbnailUrl,
        duration: Duration(seconds: e.durationSeconds),
        source: e.source,
      );

  String _formatSize(int bytes) {
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} ГБ';
    return '${mb.toStringAsFixed(1)} МБ';
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      return Scaffold(
        backgroundColor: const Color(0xFF0A0A0D),
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: const Text('Скачанное / Оффлайн'),
        ),
        body: const Center(
          child: Text(
            'Оффлайн-кэш доступен только в Android-приложении',
            style: TextStyle(color: Colors.white54, fontSize: 14),
          ),
        ),
      );
    }

    final cache = ref.watch(offlineCacheProvider);
    final currentId =
        ref.watch(playerProvider.select((s) => s.currentTrack?.id));
    final entries = cache.entries.values.toList()
      ..sort((a, b) => b.savedAtMs.compareTo(a.savedAtMs));

    final q = _query.toLowerCase();
    final filtered = q.isEmpty
        ? entries
        : entries
            .where(
              (e) =>
                  e.title.toLowerCase().contains(q) ||
                  e.artist.toLowerCase().contains(q),
            )
            .toList();
    final allTracks = filtered.map(_entryToTrack).toList();

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0D),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'Скачанное / Оффлайн',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
        actions: [
          if (entries.isNotEmpty)
            IconButton(
              tooltip: 'Очистить всё',
              icon: const Icon(Icons.delete_sweep_outlined,
                  color: Colors.white70),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    backgroundColor: const Color(0xFF141419),
                    title: const Text(
                      'Удалить весь оффлайн-кэш?',
                      style: TextStyle(color: Colors.white, fontSize: 16),
                    ),
                    content: Text(
                      'Будет освобождено ${_formatSize(cache.totalBytes)}.',
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Отмена',
                            style: TextStyle(color: Colors.white54)),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.redAccent,
                        ),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Удалить'),
                      ),
                    ],
                  ),
                );
                if (ok == true) {
                  await ref.read(offlineCacheProvider.notifier).clearAll();
                  if (context.mounted) {
                    AppToast.success(context, 'Оффлайн-кэш очищен');
                  }
                }
              },
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF141419),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.offline_pin_rounded,
                          color: Colors.white, size: 19),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${entries.length} треков · ${_formatSize(cache.totalBytes)} из ${cache.limitMB} МБ',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (cache.activePlaylistProgress != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Сохранение плейлиста: ${cache.activePlaylistProgress}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  if (allTracks.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: const Color(0xFF0A0A0D),
                            ),
                            onPressed: () => ref
                                .read(playerProvider.notifier)
                                .play(allTracks.first, queue: allTracks),
                            icon: const Icon(Icons.play_arrow_rounded, size: 20),
                            label: const Text('Играть всё'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: BorderSide(
                              color: Colors.white.withValues(alpha: 0.18),
                            ),
                          ),
                          onPressed: () => ref
                              .read(playerProvider.notifier)
                              .playShuffled(allTracks),
                          icon: const Icon(Icons.shuffle_rounded, size: 18),
                          label: const Text('Микс'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (entries.length >= 4)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _query = v.trim()),
                style: const TextStyle(color: Colors.white, fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: 'Поиск по скачанным...',
                  hintStyle:
                      const TextStyle(color: Colors.white38, fontSize: 13),
                  prefixIcon: const Icon(Icons.search_rounded,
                      size: 18, color: Colors.white54),
                  filled: true,
                  fillColor: const Color(0xFF141419),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
          Expanded(
            child: entries.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Пока нет сохранённых треков.\nНажмите ••• → «Сохранить оффлайн» или иконку оффлайн в плейлисте.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white54, fontSize: 13),
                      ),
                    ),
                  )
                : filtered.isEmpty
                    ? const Center(
                        child: Text(
                          'Ничего не найдено',
                          style: TextStyle(color: Colors.white54),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        itemCount: filtered.length,
                        itemBuilder: (ctx, i) {
                          final entry = filtered[i];
                          final track = _entryToTrack(entry);
                          final isActive = currentId == entry.trackId;
                          return RepaintBoundary(
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 6),
                              decoration: BoxDecoration(
                                color: isActive
                                    ? Colors.white.withValues(alpha: 0.10)
                                    : const Color(0xFF141419),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: Colors.white.withValues(
                                    alpha: isActive ? 0.22 : 0.06,
                                  ),
                                ),
                              ),
                              child: ListTile(
                                onTap: () => ref
                                    .read(playerProvider.notifier)
                                    .play(track, queue: allTracks),
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: entry.thumbnailUrl != null &&
                                          entry.thumbnailUrl!.isNotEmpty
                                      ? CachedNetworkImage(
                                          imageUrl: entry.thumbnailUrl!,
                                          width: 44,
                                          height: 44,
                                          memCacheWidth: 132,
                                          fit: BoxFit.cover,
                                          errorWidget: (_, __, ___) =>
                                              _coverFallback(),
                                        )
                                      : _coverFallback(),
                                ),
                                title: Text(
                                  entry.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: isActive
                                        ? Colors.white
                                        : Colors.white.withValues(alpha: 0.92),
                                    fontSize: 13.5,
                                    fontWeight: isActive
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                                subtitle: Text(
                                  '${entry.artist} · ${_formatSize(entry.sizeBytes)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 11.5,
                                  ),
                                ),
                                trailing: IconButton(
                                  tooltip: 'Удалить из оффлайн',
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    color: Colors.white54,
                                    size: 20,
                                  ),
                                  onPressed: () async {
                                    await ref
                                        .read(offlineCacheProvider.notifier)
                                        .removeTrack(entry.trackId);
                                    if (context.mounted) {
                                      AppToast.info(
                                        context,
                                        'Удалено: ${entry.title}',
                                      );
                                    }
                                  },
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

  Widget _coverFallback() => Container(
        width: 44,
        height: 44,
        color: const Color(0xFF1F1F26),
        child: const Icon(Icons.music_note_rounded,
            color: Colors.white38, size: 20),
      );
}