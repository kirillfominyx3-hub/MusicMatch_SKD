import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/presentation/app_toast.dart';
import '../../core/presentation/music_animations.dart';
import '../player/presentation/player_provider.dart';
import 'local_tracks_provider.dart';

Future<void> showLocalTracksSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _LocalTracksSheet(),
  );
}

class _LocalTracksSheet extends ConsumerStatefulWidget {
  const _LocalTracksSheet();

  @override
  ConsumerState<_LocalTracksSheet> createState() => _LocalTracksSheetState();
}

class _LocalTracksSheetState extends ConsumerState<_LocalTracksSheet> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _importTracks() async {
    final added =
        await ref.read(localTracksProvider.notifier).importFromDevice();
    if (!mounted) return;
    if (added > 0) {
      AppToast.success(context, 'Добавлено треков с телефона: $added');
    }
  }

  Future<void> _editTrackDialog(LocalTrackEntry entry) async {
    final titleCtrl = TextEditingController(text: entry.title);
    final artistCtrl = TextEditingController(text: entry.artist);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141624),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
        ),
        title: const Text(
          'Редактировать трек',
          style: TextStyle(color: Colors.white, fontSize: 16),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              style: const TextStyle(color: Colors.white, fontSize: 14),
              decoration: const InputDecoration(labelText: 'Название'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: artistCtrl,
              style: const TextStyle(color: Colors.white, fontSize: 14),
              decoration: const InputDecoration(labelText: 'Исполнитель'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена', style: TextStyle(color: Colors.white54)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF1ED760),
              foregroundColor: const Color(0xFF07130B),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    if (saved == true && mounted) {
      ref.read(localTracksProvider.notifier).updateMetadata(
            entry.id,
            title: titleCtrl.text,
            artist: artistCtrl.text,
          );
      AppToast.success(context, 'Метаданные обновлены');
    }
    titleCtrl.dispose();
    artistCtrl.dispose();
  }

  Future<void> _confirmDelete(LocalTrackEntry entry) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141624),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
        ),
        title: const Text(
          'Удалить с устройства?',
          style: TextStyle(color: Colors.white, fontSize: 16),
        ),
        content: Text(
          'Трек «${entry.title}» будет удалён из памяти MusicMatch.',
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена', style: TextStyle(color: Colors.white54)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await ref.read(localTracksProvider.notifier).deleteTrack(entry.id);
      if (mounted) AppToast.show(context, 'Трек удалён');
    }
  }

  String _formatFileSize(int bytes) {
    final mb = bytes / (1024 * 1024);
    if (mb < 1) return '${(bytes / 1024).round()} КБ';
    return '${mb.toStringAsFixed(1)} МБ';
  }

  @override
  Widget build(BuildContext context) {
    final localState = ref.watch(localTracksProvider);
    final currentTrackId =
        ref.watch(playerProvider.select((s) => s.currentTrack?.id));
    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));

    final maxH = MediaQuery.sizeOf(context).height * 0.90;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    final queryLower = _query.toLowerCase();
    final filtered = queryLower.isEmpty
        ? localState.entries
        : localState.entries
            .where(
              (e) =>
                  e.title.toLowerCase().contains(queryLower) ||
                  e.artist.toLowerCase().contains(queryLower),
            )
            .toList();

    final allTracks = localState.tracks;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        constraints: BoxConstraints(maxHeight: maxH),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF131624), Color(0xFF0A0B12)],
          ),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              // Шапка
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF1ED760), Color(0xFF00C2FF)],
                        ),
                      ),
                      child: const Icon(
                        Icons.smartphone_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Flexible(
                                child: Text(
                                  'Музыка с телефона',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.3,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1ED760)
                                      .withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: const Text(
                                  'ОФЛАЙН',
                                  style: TextStyle(
                                    color: Color(0xFF1ED760),
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            localState.entries.isEmpty
                                ? 'Храните и слушайте свои файлы без интернета'
                                : '${localState.entries.length} треков · ${localState.formattedSize} в памяти',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.56),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Закрыть',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, color: Colors.white54),
                    ),
                  ],
                ),
              ),

              // Панель быстрых действий: Загрузить + Слушать + Перемешать
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
                child: Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: SizedBox(
                        height: 44,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF1ED760), Color(0xFF00C2FF)],
                            ),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: ElevatedButton.icon(
                            onPressed:
                                localState.isImporting ? null : _importTracks,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              shadowColor: Colors.transparent,
                              foregroundColor: const Color(0xFF06130B),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            icon: localState.isImporting
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Color(0xFF06130B),
                                    ),
                                  )
                                : const Icon(Icons.upload_file_rounded, size: 19),
                            label: Text(
                              localState.isImporting
                                  ? 'Копируем...'
                                  : 'Загрузить треки',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (allTracks.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 44,
                        width: 44,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding: EdgeInsets.zero,
                            foregroundColor: Colors.white,
                            side: BorderSide(
                              color: Colors.white.withValues(alpha: 0.16),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () {
                            ref
                                .read(playerProvider.notifier)
                                .playShuffled(allTracks);
                          },
                          child: const Icon(Icons.shuffle_rounded, size: 20),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 44,
                        width: 44,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            padding: EdgeInsets.zero,
                            backgroundColor:
                                const Color(0xFF7C4DFF).withValues(alpha: 0.25),
                            foregroundColor: const Color(0xFF00E5FF),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () {
                            ref
                                .read(playerProvider.notifier)
                                .play(allTracks.first, queue: allTracks);
                          },
                          child: const Icon(Icons.play_arrow_rounded, size: 24),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              if (localState.entries.length >= 4)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _query = v.trim()),
                    style: const TextStyle(color: Colors.white, fontSize: 13.5),
                    decoration: InputDecoration(
                      hintText: 'Поиск среди загруженных треков...',
                      hintStyle:
                          const TextStyle(color: Colors.white38, fontSize: 13),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: Colors.white38,
                      ),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: Colors.white54,
                              ),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _query = '');
                              },
                            )
                          : null,
                      isDense: true,
                      filled: true,
                      fillColor: const Color(0xFF0B0C14),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(13),
                        borderSide: BorderSide(
                          color: Colors.white.withValues(alpha: 0.10),
                        ),
                      ),
                    ),
                  ),
                ),

              // Список треков или пустое состояние
              Flexible(
                child: localState.entries.isEmpty
                    ? _buildEmptyState()
                    : filtered.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.all(32),
                            child: Text(
                              'Ничего не найдено',
                              style: TextStyle(color: Colors.white54),
                            ),
                          )
                        : ListView.builder(
                            shrinkWrap: true,
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                            itemCount: filtered.length,
                            itemBuilder: (context, i) {
                              final entry = filtered[i];
                              final track = entry.toTrack();
                              final isCurrent = currentTrackId == entry.id;
                              final palette = _localPalette(entry.title);

                              return Container(
                                margin: const EdgeInsets.only(bottom: 7),
                                decoration: BoxDecoration(
                                  color: isCurrent
                                      ? const Color(0xFF1ED760)
                                          .withValues(alpha: 0.12)
                                      : Colors.white.withValues(alpha: 0.03),
                                  borderRadius: BorderRadius.circular(15),
                                  border: Border.all(
                                    color: isCurrent
                                        ? const Color(0xFF1ED760)
                                            .withValues(alpha: 0.45)
                                        : Colors.white.withValues(alpha: 0.06),
                                  ),
                                ),
                                child: ListTile(
                                  contentPadding: const EdgeInsets.fromLTRB(
                                    10,
                                    4,
                                    4,
                                    4,
                                  ),
                                  leading: Container(
                                    width: 46,
                                    height: 46,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(11),
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: palette,
                                      ),
                                    ),
                                    child: Center(
                                      child: isCurrent
                                          ? MiniEqualizerBars(
                                              isPlaying: isPlaying,
                                              size: 16,
                                            )
                                          : const Icon(
                                              Icons.audiotrack_rounded,
                                              color: Colors.white,
                                              size: 21,
                                            ),
                                    ),
                                  ),
                                  title: Text(
                                    entry.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: isCurrent
                                          ? const Color(0xFF1ED760)
                                          : Colors.white,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  subtitle: Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          entry.artist,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white60,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        '· ${entry.extension} · ${_formatFileSize(entry.sizeBytes)}',
                                        style: const TextStyle(
                                          color: Colors.white38,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                  onTap: () => ref
                                      .read(playerProvider.notifier)
                                      .play(track, queue: allTracks),
                                  trailing: PopupMenuButton<String>(
                                    icon: const Icon(
                                      Icons.more_vert_rounded,
                                      color: Colors.white54,
                                      size: 20,
                                    ),
                                    color: const Color(0xFF161829),
                                    onSelected: (v) {
                                      if (v == 'edit') {
                                        _editTrackDialog(entry);
                                      } else if (v == 'queue') {
                                        ref
                                            .read(playerProvider.notifier)
                                            .addToQueue(track);
                                        AppToast.show(
                                          context,
                                          'Добавлено в очередь',
                                        );
                                      } else if (v == 'delete') {
                                        _confirmDelete(entry);
                                      }
                                    },
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(
                                        value: 'edit',
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.edit_rounded,
                                              size: 17,
                                              color: Color(0xFF00E5FF),
                                            ),
                                            SizedBox(width: 9),
                                            Text('Переименовать'),
                                          ],
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'queue',
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.queue_music_rounded,
                                              size: 17,
                                              color: Colors.white70,
                                            ),
                                            SizedBox(width: 9),
                                            Text('В очередь'),
                                          ],
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'delete',
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.delete_outline_rounded,
                                              size: 17,
                                              color: Colors.redAccent,
                                            ),
                                            SizedBox(width: 9),
                                            Text(
                                              'Удалить',
                                              style: TextStyle(
                                                color: Colors.redAccent,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 30),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF1ED760).withValues(alpha: 0.14),
              ),
              child: const Icon(
                Icons.library_music_rounded,
                color: Color(0xFF1ED760),
                size: 28,
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Собственная офлайн-медиатека',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Загружайте MP3, FLAC, M4A, WAV, OGG или целые ZIP-архивы прямо с телефона. Треки сохраняются внутри MusicMatch и играют даже без интернета.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.56),
                fontSize: 12.5,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const _localCoverPalettes = <List<Color>>[
  [Color(0xFF1ED760), Color(0xFF0EA5E9)],
  [Color(0xFF7C4DFF), Color(0xFF00C2FF)],
  [Color(0xFFFF2E63), Color(0xFF7C4DFF)],
  [Color(0xFFF59E0B), Color(0xFFEC4899)],
  [Color(0xFF14B8A6), Color(0xFF6366F1)],
];

List<Color> _localPalette(String seed) {
  var h = 0;
  for (final c in seed.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return _localCoverPalettes[h % _localCoverPalettes.length];
}
