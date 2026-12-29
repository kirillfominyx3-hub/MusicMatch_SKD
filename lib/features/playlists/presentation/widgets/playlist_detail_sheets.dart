part of '../playlists_screen.dart';

class _LikedPlaylistDetailSheet extends ConsumerWidget {
  const _LikedPlaylistDetailSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final likedTracks = ref.watch(likedTracksProvider).tracks;
    return DraggableScrollableSheet(
      initialChildSize: 0.8,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      expand: false,
      builder: (_, scrollCtrl) => Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
            child: Row(
              children: [
                const Icon(Icons.favorite, color: Colors.pinkAccent, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Любимые треки (${likedTracks.length})',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (likedTracks.isNotEmpty) ...[
                  IconButton(
                    icon: const Icon(Icons.telegram, color: Color(0xFF29B6F6)),
                    tooltip: 'Отправить в Telegram (до 10 треков)',
                    onPressed: () => ref
                        .read(telegramServiceProvider)
                        .sendPlaylistToTelegram(
                          context,
                          ref,
                          name: 'Любимые треки',
                          tracks: likedTracks,
                        ),
                  ),
                  Builder(
                    builder: (_) {
                      final key = DiscordService.playlistKey('Любимые треки');
                      final isSending =
                          ref.watch(discordSendingIdsProvider).contains(key);
                      final isSent =
                          ref.watch(discordSentIdsProvider).contains(key);
                      return IconButton(
                        icon: isSending
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: kDiscordBlurple,
                                ),
                              )
                            : Icon(
                                isSent
                                    ? Icons.check_circle_rounded
                                    : Icons.headset_mic_rounded,
                                color: isSent
                                    ? const Color(0xFF10B981)
                                    : kDiscordBlurple,
                              ),
                        tooltip: 'Включить в Discord (до 25 треков)',
                        onPressed: isSending
                            ? null
                            : () => ref
                                .read(discordServiceProvider)
                                .playPlaylistWithUi(
                                  context,
                                  ref,
                                  'Любимые треки',
                                  likedTracks,
                                ),
                      );
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.download_rounded, color: Color(0xFF34D399)),
                    tooltip: 'Скачать весь плейлист (ZIP)',
                    onPressed: () => _downloadPlaylistAsZip(
                      context,
                      ref,
                      playlistId: 'liked',
                      playlistName: 'Любимые треки',
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.shuffle, color: Color(0xFF00E5FF)),
                    tooltip: 'Перемешать',
                    onPressed: () => ref
                        .read(playerProvider.notifier)
                        .playShuffled(likedTracks),
                  ),
                  IconButton(
                    icon: const Icon(Icons.play_circle_filled,
                        color: Color(0xFF7C4DFF), size: 32),
                    tooltip: 'Слушать всё',
                    onPressed: () => ref
                        .read(playerProvider.notifier)
                        .play(likedTracks.first, queue: likedTracks),
                  ),
                ],
              ],
            ),
          ),
          const Divider(color: Colors.white12, height: 1),
          Expanded(
            child: likedTracks.isEmpty
                ? const Center(
                    child: Text(
                      'Нажмите ❤️ у любого трека, чтобы добавить его сюда',
                      style: TextStyle(color: Colors.white54),
                    ),
                  )
                : ListView.builder(
                    controller: scrollCtrl,
                    itemCount: likedTracks.length,
                    itemBuilder: (_, i) {
                      final track = likedTracks[i];
                      return ListTile(
                        leading: _trackArt(track),
                        title: Text(
                          track.title,
                          style: const TextStyle(color: Colors.white, fontSize: 14),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          track.artist,
                          style: const TextStyle(color: Colors.white54, fontSize: 12),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.favorite,
                                  color: Colors.pinkAccent, size: 18),
                              onPressed: () => ref
                                  .read(likedTracksProvider.notifier)
                                  .toggleLike(track),
                            ),
                            IconButton(
                              icon: const Icon(Icons.more_vert,
                                  color: Colors.white54, size: 18),
                              onPressed: () =>
                                  showTrackOptionsSheet(context, ref, track),
                            ),
                          ],
                        ),
                        onTap: () => ref
                            .read(playerProvider.notifier)
                            .play(track, queue: likedTracks),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _CustomPlaylistDetailSheet extends ConsumerWidget {
  final String playlistId;

  const _CustomPlaylistDetailSheet({required this.playlistId});

  void _openAddTracksPicker(BuildContext context, WidgetRef ref, Playlist pl) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF141419),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _PlaylistTrackAddPicker(playlistId: pl.id),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider).playlists;
    final idx = playlists.indexWhere((p) => p.id == playlistId);
    if (idx == -1) {
      return const SizedBox(
        height: 200,
        child: Center(
          child: Text('Плейлист удалён', style: TextStyle(color: Colors.white54)),
        ),
      );
    }
    final pl = playlists[idx];

    return DraggableScrollableSheet(
      initialChildSize: 0.84,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, __) => Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 16, 8),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [pl.colorValue, pl.colorValue.withValues(alpha: 0.45)],
                    ),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.queue_music, color: Colors.white, size: 26),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pl.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (pl.description.isNotEmpty)
                        Text(
                          pl.description,
                          style: const TextStyle(color: Colors.white60, fontSize: 12),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.edit_outlined, color: Colors.white70, size: 20),
                  tooltip: 'Редактировать',
                  onPressed: () =>
                      showPlaylistEditorDialog(context, ref, existing: pl),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF7C4DFF),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: pl.tracks.isEmpty
                      ? null
                      : () => ref
                          .read(playerProvider.notifier)
                          .play(pl.tracks.first, queue: pl.tracks),
                  icon: const Icon(Icons.play_arrow, size: 18),
                  label: const Text('Слушать'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF00E5FF),
                    side: const BorderSide(color: Color(0xFF00E5FF)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: pl.tracks.isEmpty
                      ? null
                      : () => ref
                          .read(playerProvider.notifier)
                          .playShuffled(pl.tracks),
                  icon: const Icon(Icons.shuffle, size: 16),
                  label: const Text('Перемешать'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () => _openAddTracksPicker(context, ref, pl),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Добавить треки'),
                ),
                Builder(
                  builder: (_) {
                    final key = DiscordService.playlistKey(pl.name);
                    final isSending =
                        ref.watch(discordSendingIdsProvider).contains(key);
                    final isSent =
                        ref.watch(discordSentIdsProvider).contains(key);
                    return OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: isSent
                            ? const Color(0xFF10B981)
                            : kDiscordBlurpleLight,
                        side: BorderSide(
                          color: (isSent
                                  ? const Color(0xFF10B981)
                                  : kDiscordBlurple)
                              .withValues(alpha: 0.65),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: pl.tracks.isEmpty || isSending
                          ? null
                          : () => ref
                              .read(discordServiceProvider)
                              .playPlaylistWithUi(
                                context,
                                ref,
                                pl.name,
                                pl.tracks,
                              ),
                      icon: isSending
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: kDiscordBlurpleLight,
                              ),
                            )
                          : Icon(
                              isSent
                                  ? Icons.check_circle_rounded
                                  : Icons.headset_mic_rounded,
                              size: 16,
                            ),
                      label: Text(
                        isSending
                            ? 'Отправка...'
                            : isSent
                                ? 'В Discord!'
                                : 'Включить в Discord',
                      ),
                    );
                  },
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF34D399),
                    side: BorderSide(
                      color: const Color(0xFF34D399).withValues(alpha: 0.6),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: pl.tracks.isEmpty
                      ? null
                      : () => _downloadPlaylistAsZip(
                            context,
                            ref,
                            playlistId: pl.id,
                            playlistName: pl.name,
                          ),
                  icon: const Icon(Icons.download_rounded, size: 16),
                  label: const Text('Скачать ZIP'),
                ),
              ],
            ),
          ),
          const Divider(color: Colors.white12, height: 1),
          Expanded(
            child: pl.tracks.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.music_off_outlined, color: Colors.white24, size: 42),
                        const SizedBox(height: 10),
                        const Text(
                          'В плейлисте пока нет треков',
                          style: TextStyle(color: Colors.white54),
                        ),
                        const SizedBox(height: 10),
                        TextButton.icon(
                          onPressed: () => _openAddTracksPicker(context, ref, pl),
                          icon: const Icon(Icons.add, color: Color(0xFF00E5FF)),
                          label: const Text(
                            'Добавить первый трек',
                            style: TextStyle(color: Color(0xFF00E5FF)),
                          ),
                        ),
                      ],
                    ),
                  )
                : ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    itemCount: pl.tracks.length,
                    onReorder: (oldIdx, newIdx) => ref
                        .read(playlistsProvider.notifier)
                        .reorderTracks(pl.id, oldIdx, newIdx),
                    itemBuilder: (_, i) {
                      final track = pl.tracks[i];
                      return ListTile(
                        key: ValueKey('${pl.id}_${track.id}'),
                        leading: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ReorderableDragStartListener(
                              index: i,
                              child: const Padding(
                                padding: EdgeInsets.only(right: 6),
                                child: Icon(Icons.drag_handle, color: Colors.white30, size: 18),
                              ),
                            ),
                            _trackArt(track),
                          ],
                        ),
                        title: Text(
                          track.title,
                          style: const TextStyle(color: Colors.white, fontSize: 13.5),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          track.artist,
                          style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.remove_circle_outline,
                                  color: Colors.redAccent, size: 18),
                              tooltip: 'Убрать из плейлиста',
                              onPressed: () => ref
                                  .read(playlistsProvider.notifier)
                                  .removeTrack(pl.id, track.id),
                            ),
                            IconButton(
                              icon: const Icon(Icons.more_vert,
                                  color: Colors.white54, size: 18),
                              onPressed: () =>
                                  showTrackOptionsSheet(context, ref, track),
                            ),
                          ],
                        ),
                        onTap: () => ref
                            .read(playerProvider.notifier)
                            .play(track, queue: pl.tracks),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
