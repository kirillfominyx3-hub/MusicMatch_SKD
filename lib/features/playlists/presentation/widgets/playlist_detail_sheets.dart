part of '../playlists_screen.dart';

class _PlaylistDetailPage extends ConsumerStatefulWidget {
  final String playlistId;
  final VoidCallback onBack;

  const _PlaylistDetailPage({
    required this.playlistId,
    required this.onBack,
  });

  @override
  ConsumerState<_PlaylistDetailPage> createState() =>
      _PlaylistDetailPageState();
}

class _PlaylistDetailPageState extends ConsumerState<_PlaylistDetailPage> {
  bool _prewarmed = false;

  bool get _isLiked => widget.playlistId == 'liked';

  void _openAddTracksPicker(BuildContext context, Playlist pl) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      backgroundColor: context.bgColor,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _PlaylistTrackAddPicker(playlistId: pl.id),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    Playlist pl,
  ) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.surfaceColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: context.borderStrong),
        ),
        title: Text(
          'Удалить плейлист?',
          style: TextStyle(color: context.textPrimary, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'Плейлист «${pl.name}» будет удалён без возможности восстановления.',
          style: TextStyle(color: context.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Отмена', style: TextStyle(color: context.textMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: context.textPrimary,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await ref.read(playlistsProvider.notifier).deletePlaylist(pl.id);
      widget.onBack();
    }
  }

  @override
  Widget build(BuildContext context) {
    final likedTracks = ref.watch(likedTracksProvider).tracks;
    final playlists = ref.watch(playlistsProvider).playlists;
    final currentTrackId =
        ref.watch(playerProvider.select((s) => s.currentTrack?.id));

    Playlist? pl;
    if (!_isLiked) {
      final idx = playlists.indexWhere((p) => p.id == widget.playlistId);
      if (idx == -1) {
        return Scaffold(
          backgroundColor: Colors.transparent,
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Плейлист не найден',
                  style: TextStyle(color: context.textMuted, fontSize: 15),
                ),
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: widget.onBack,
                  icon: Icon(Icons.arrow_back, size: 18),
                  label: const Text(
                    'К плейлистам',
                  ),
                ),
              ],
            ),
          ),
        );
      }
      pl = playlists[idx];
    }

    final title = _isLiked ? 'Любимые треки' : pl!.name;
    final description =
        _isLiked ? 'Треки, которые вы отметили лайком' : pl!.description;
    final tracks = _isLiked ? likedTracks : pl!.tracks;
    final totalDuration = tracks.fold<Duration>(
      Duration.zero,
      (acc, t) => acc + t.duration,
    );
    final accentColor = _isLiked ? const Color(0xFFFF4081) : pl!.colorValue;

    final isWide = MediaQuery.sizeOf(context).width >= 820;

    // Автоматически прогреваем первые 5 треков плейлиста для мгновенного старта.
    if (!_prewarmed && tracks.isNotEmpty) {
      _prewarmed = true;
      final prewarmTracks = tracks.take(5).toList();
      Future.microtask(() {
        if (!mounted) return;
        ref.read(musicServiceProvider).prewarmBatch(prewarmTracks);
      });
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            // Мягкая верхняя подсветка в цвет плейлиста (лёгкая для FPS)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 280,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        accentColor.withValues(alpha: 0.18),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Верхняя полоса с кнопкой «Назад»
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: context.textSecondary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: widget.onBack,
                    icon: Icon(Icons.arrow_back, size: 18),
                    label: const Text(
                      'Плейлисты',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: isWide
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 310,
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.only(bottom: 28),
                                  child: _PlaylistHeroPanel(
                                    isLiked: _isLiked,
                                    playlist: pl,
                                    title: title,
                                    description: description,
                                    tracks: tracks,
                                    totalDuration: totalDuration,
                                    accentColor: accentColor,
                                    onAddTracks: pl == null
                                        ? null
                                        : () => _openAddTracksPicker(
                                              context,
                                              pl!,
                                            ),
                                    onDelete: pl == null
                                        ? null
                                        : () =>
                                            _confirmDelete(context, pl!),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 40),
                              Expanded(
                                child: _PlaylistTrackListPanel(
                                  isLiked: _isLiked,
                                  playlist: pl,
                                  tracks: tracks,
                                  currentTrackId: currentTrackId,
                                  onAddTracks: pl == null
                                      ? null
                                      : () =>
                                          _openAddTracksPicker(context, pl!),
                                ),
                              ),
                            ],
                          ),
                        )
                      : Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                              child: _PlaylistHeroPanel(
                                isLiked: _isLiked,
                                playlist: pl,
                                title: title,
                                description: description,
                                tracks: tracks,
                                totalDuration: totalDuration,
                                accentColor: accentColor,
                                compact: true,
                                onAddTracks: pl == null
                                    ? null
                                    : () => _openAddTracksPicker(context, pl!),
                                onDelete: pl == null
                                    ? null
                                    : () => _confirmDelete(context, pl!),
                              ),
                            ),
                            Expanded(
                              child: _PlaylistTrackListPanel(
                                isLiked: _isLiked,
                                playlist: pl,
                                tracks: tracks,
                                currentTrackId: currentTrackId,
                                onAddTracks: pl == null
                                    ? null
                                    : () => _openAddTracksPicker(context, pl!),
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaylistHeroPanel extends ConsumerWidget {
  final bool isLiked;
  final Playlist? playlist;
  final String title;
  final String description;
  final List<Track> tracks;
  final Duration totalDuration;
  final Color accentColor;
  final bool compact;
  final VoidCallback? onAddTracks;
  final VoidCallback? onDelete;

  const _PlaylistHeroPanel({
    required this.isLiked,
    required this.playlist,
    required this.title,
    required this.description,
    required this.tracks,
    required this.totalDuration,
    required this.accentColor,
    this.compact = false,
    this.onAddTracks,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coverSize = compact ? 156.0 : 228.0;
    final metaLine = [
      isLiked ? 'Коллекция' : 'Плейлист',
      _pluralTracks(tracks.length),
      if (totalDuration.inSeconds > 0) _formatTotalDuration(totalDuration),
    ].join(' • ');

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 6),
        _PlaylistCoverArt(
          isLiked: isLiked,
          accentColor: accentColor,
          tracks: tracks,
          size: coverSize,
        ),
        SizedBox(height: compact ? 14 : 22),
        Text(
          title,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: context.textPrimary,
            fontSize: compact ? 20 : 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          metaLine,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: context.textSecondary,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        if (description.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: Text(
              description.trim(),
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: context.textMuted,
                fontSize: 12.5,
                height: 1.35,
              ),
            ),
          ),
        ],
        SizedBox(height: compact ? 16 : 22),
        // Ряд круглых кнопок в стиле YouTube Music
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _CircleActionBtn(
              icon: Icons.download,
              tooltip: 'Скачать ZIP',
              onTap: tracks.isEmpty
                  ? null
                  : () => _downloadPlaylistAsZip(
                        context,
                        ref,
                        playlistId: isLiked ? 'liked' : playlist!.id,
                        playlistName: title,
                      ),
            ),
            if (!kIsWeb) ...[
              const SizedBox(width: 10),
              Builder(
                builder: (_) {
                  final offlineState = ref.watch(offlineCacheProvider);
                  final allSaved = tracks.isNotEmpty &&
                      tracks.every(
                        (t) => offlineState.isSaved(
                          OfflineCacheNotifier.keyForTrack(t),
                        ),
                      );
                  final busy = offlineState.activePlaylistProgress != null;
                  return _CircleActionBtn(
                    icon: allSaved
                        ? Icons.offline_pin_rounded
                        : Icons.offline_pin_outlined,
                    tooltip: busy
                        ? 'Сохранение ${offlineState.activePlaylistProgress}'
                        : allSaved
                            ? 'Плейлист сохранён оффлайн'
                            : 'Сохранить оффлайн',
                    onTap: tracks.isEmpty || busy
                        ? null
                        : () async {
                            AppToast.info(
                              context,
                              'Сохраняю плейлист оффлайн (${tracks.length} треков)...',
                            );
                            final res = await ref
                                .read(offlineCacheProvider.notifier)
                                .savePlaylist(tracks);
                            if (context.mounted) {
                              AppToast.success(
                                context,
                                'Оффлайн готово: ${res.saved} из ${res.total}',
                              );
                            }
                          },
                  );
                },
              ),
            ],
            const SizedBox(width: 10),
            _CircleActionBtn(
              icon: Icons.shuffle,
              tooltip: 'Перемешать',
              onTap: tracks.isEmpty
                  ? null
                  : () =>
                      ref.read(playerProvider.notifier).playShuffled(tracks),
            ),
            const SizedBox(width: 12),
            // Главная белая круглая кнопка Play
            Tooltip(
              message: 'Слушать',
              child: Material(
                color: tracks.isEmpty ? context.borderStrong : context.chipSelectedBg,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: tracks.isEmpty
                      ? null
                      : () => ref
                          .read(playerProvider.notifier)
                          .play(tracks.first, queue: tracks),
                  child: SizedBox(
                    width: compact ? 48 : 56,
                    height: compact ? 48 : 56,
                    child: Icon(
                      Icons.play_arrow,
                      color: tracks.isEmpty ? context.textMuted : context.chipSelectedFg,
                      size: compact ? 28 : 34,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            if (!isLiked && playlist != null) ...[
              _CircleActionBtn(
                icon: Icons.edit_outlined,
                tooltip: 'Редактировать',
                onTap: () => showPlaylistEditorDialog(
                  context,
                  ref,
                  existing: playlist!,
                ),
              ),
              const SizedBox(width: 10),
            ],
            _PlaylistMoreButton(
              isLiked: isLiked,
              playlist: playlist,
              title: title,
              tracks: tracks,
              onAddTracks: onAddTracks,
              onDelete: onDelete,
            ),
          ],
        ),
        if (!compact && tracks.isNotEmpty) ...[
          const SizedBox(height: 18),
          Builder(
            builder: (_) {
              final key = DiscordService.playlistKey(title);
              final isSending =
                  ref.watch(discordSendingIdsProvider).contains(key);
              final isSent = ref.watch(discordSentIdsProvider).contains(key);
              return OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  backgroundColor: context.hoverBg,
                  foregroundColor:
                      isSent ? const Color(0xFF34D399) : context.textSecondary,
                  side: BorderSide(
                    color: isSent
                        ? const Color(0xFF34D399).withValues(alpha: 0.45)
                        : context.borderStrong,
                  ),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
                onPressed: isSending
                    ? null
                    : () => ref.read(discordServiceProvider).playPlaylistWithUi(
                          context,
                          ref,
                          title,
                          tracks,
                        ),
                icon: isSending
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: context.textSecondary,
                        ),
                      )
                    : Icon(
                        isSent
                            ? Icons.check_circle
                            : Icons.headset_mic,
                        size: 16,
                      ),
                label: Text(
                  isSending
                      ? 'Отправка...'
                      : isSent
                          ? 'Включено в Discord'
                          : 'Включить в Discord',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}

class _PlaylistCoverArt extends StatelessWidget {
  final bool isLiked;
  final Color accentColor;
  final List<Track> tracks;
  final double size;

  const _PlaylistCoverArt({
    required this.isLiked,
    required this.accentColor,
    required this.tracks,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(16);

    Widget inner;
    if (isLiked) {
      inner = Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFFFF4081), Color(0xFF7C4DFF)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Icon(
          Icons.favorite,
          color: context.textPrimary,
          size: size * 0.36,
        ),
      );
    } else {
      final thumbs = <String>[];
      for (final t in tracks) {
        final u = t.thumbnailUrl;
        if (u != null &&
            (u.startsWith('https://') || u.startsWith('http://')) &&
            !thumbs.contains(u)) {
          thumbs.add(u);
          if (thumbs.length == 4) break;
        }
      }

      if (thumbs.length >= 4) {
        inner = Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  Expanded(child: _coverCell(thumbs[0])),
                  Expanded(child: _coverCell(thumbs[1])),
                ],
              ),
            ),
            Expanded(
              child: Row(
                children: [
                  Expanded(child: _coverCell(thumbs[2])),
                  Expanded(child: _coverCell(thumbs[3])),
                ],
              ),
            ),
          ],
        );
      } else if (thumbs.isNotEmpty) {
        inner = _coverCell(thumbs.first);
      } else {
        inner = Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [accentColor, accentColor.withValues(alpha: 0.42)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Icon(
            Icons.queue_music,
            color: context.textPrimary,
            size: size * 0.36,
          ),
        );
      }
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        border: Border.all(color: context.borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: inner,
      ),
    );
  }

  Widget _coverCell(String url) => CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.cover,
        memCacheWidth: 320,
        fadeInDuration: const Duration(milliseconds: 120),
        errorWidget: (context, __, ___) => Container(
          color: context.surfaceAlt,
          child: Icon(Icons.music_note, color: context.borderStrong),
        ),
      );
}

class _CircleActionBtn extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  const _CircleActionBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: context.hoverBg,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(
              icon,
              color: disabled ? context.borderStrong : context.textPrimary,
              size: 19,
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaylistMoreButton extends ConsumerWidget {
  final bool isLiked;
  final Playlist? playlist;
  final String title;
  final List<Track> tracks;
  final VoidCallback? onAddTracks;
  final VoidCallback? onDelete;

  const _PlaylistMoreButton({
    required this.isLiked,
    required this.playlist,
    required this.title,
    required this.tracks,
    this.onAddTracks,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Material(
      color: context.borderColor,
      shape: const CircleBorder(),
      child: PopupMenuButton<String>(
        color: context.surfaceColor,
        elevation: 12,
        tooltip: 'Ещё',
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: context.borderColor),
        ),
        icon: Icon(Icons.more_vert, color: context.textPrimary, size: 19),
        onSelected: (val) async {
          if (val == 'add' && onAddTracks != null) {
            onAddTracks!();
          } else if (val == 'discord') {
            await ref
                .read(discordServiceProvider)
                .playPlaylistWithUi(context, ref, title, tracks);
          } else if (val == 'telegram') {
            await ref.read(telegramServiceProvider).sendPlaylistToTelegram(
                  context,
                  ref,
                  name: title,
                  tracks: tracks,
                );
          } else if (val == 'copy') {
            final text = [
              '🎵 Плейлист: $title',
              for (var i = 0; i < tracks.length; i++)
                '${i + 1}. ${tracks[i].artist} — ${tracks[i].title}',
            ].join('\n');
            await Clipboard.setData(ClipboardData(text: text));
            if (context.mounted) {
              AppToast.show(
                context,
                'Треклист скопирован',
                type: AppToastType.success,
              );
            }
          } else if (val == 'delete' && onDelete != null) {
            onDelete!();
          }
        },
        itemBuilder: (_) => [
          if (!isLiked && onAddTracks != null)
            PopupMenuItem(
              value: 'add',
              child: Row(
                children: [
                  Icon(Icons.add, color: context.textSecondary, size: 18),
                  SizedBox(width: 12),
                  Text(
                    'Добавить треки',
                    style: TextStyle(color: context.textPrimary, fontSize: 14),
                  ),
                ],
              ),
            ),
          if (tracks.isNotEmpty) ...[
            PopupMenuItem(
              value: 'discord',
              child: Row(
                children: [
                  Icon(
                    Icons.headset_mic,
                    color: kDiscordBlurple,
                    size: 18,
                  ),
                  SizedBox(width: 12),
                  Text(
                    'Включить в Discord',
                    style: TextStyle(color: context.textPrimary, fontSize: 14),
                  ),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'telegram',
              child: Row(
                children: [
                  Icon(Icons.telegram, color: Color(0xFF29B6F6), size: 18),
                  SizedBox(width: 12),
                  Text(
                    'Отправить в Telegram',
                    style: TextStyle(color: context.textPrimary, fontSize: 14),
                  ),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'copy',
              child: Row(
                children: [
                  Icon(
                    Icons.content_copy,
                    color: context.textSecondary,
                    size: 18,
                  ),
                  SizedBox(width: 12),
                  Text(
                    'Скопировать список',
                    style: TextStyle(color: context.textPrimary, fontSize: 14),
                  ),
                ],
              ),
            ),
          ],
          if (!isLiked && onDelete != null) ...[
            const PopupMenuDivider(height: 12),
            const PopupMenuItem(
              value: 'delete',
              child: Row(
                children: [
                  Icon(
                    Icons.delete_outline,
                    color: Colors.redAccent,
                    size: 18,
                  ),
                  SizedBox(width: 12),
                  Text(
                    'Удалить',
                    style: TextStyle(color: Colors.redAccent, fontSize: 14),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PlaylistTrackListPanel extends ConsumerWidget {
  final bool isLiked;
  final Playlist? playlist;
  final List<Track> tracks;
  final String? currentTrackId;
  final VoidCallback? onAddTracks;

  const _PlaylistTrackListPanel({
    required this.isLiked,
    required this.playlist,
    required this.tracks,
    required this.currentTrackId,
    this.onAddTracks,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (tracks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: context.hoverBg,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: context.borderColor,
                  ),
                ),
                child: Icon(
                  isLiked
                      ? Icons.favorite_border
                      : Icons.music_note,
                  color: context.textMuted,
                  size: 30,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                isLiked
                    ? 'Нет любимых треков'
                    : 'В плейлисте пока нет треков',
                style: TextStyle(
                  color: context.textSecondary,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                isLiked
                    ? 'Нажмите ❤️ у любого трека, чтобы сохранить его здесь'
                    : 'Найдите по названию или вставьте ссылку YouTube / Spotify / VK',
                textAlign: TextAlign.center,
                style: TextStyle(color: context.textMuted, fontSize: 12.5),
              ),
              if (!isLiked && onAddTracks != null) ...[
                const SizedBox(height: 18),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: context.chipSelectedBg,
                    foregroundColor: context.chipSelectedFg,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                  ),
                  onPressed: onAddTracks,
                  icon: Icon(Icons.add, size: 18),
                  label: const Text(
                    'Добавить треки',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Заголовок списка треков
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: Row(
            children: [
              Icon(Icons.sort, color: context.textMuted, size: 18),
              const SizedBox(width: 8),
              Text(
                _pluralTracks(tracks.length),
                style: TextStyle(
                  color: context.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              if (!isLiked && onAddTracks != null)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    backgroundColor: context.borderColor,
                    foregroundColor: context.textPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                      side: BorderSide(
                        color: context.borderColor,
                      ),
                    ),
                  ),
                  onPressed: onAddTracks,
                  icon: Icon(Icons.add, size: 17),
                  label: const Text(
                    'Добавить треки',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: isLiked
              ? ListView.builder(
                  padding: const EdgeInsets.only(bottom: 28),
                  itemCount: tracks.length,
                  itemBuilder: (_, i) {
                    final track = tracks[i];
                    return _PlaylistTrackRow(
                      key: ValueKey('liked_${track.id}_$i'),
                      track: track,
                      isActive: currentTrackId == track.id,
                      isLikedView: true,
                      index: i,
                      onPlay: () => ref
                          .read(playerProvider.notifier)
                          .play(track, queue: tracks),
                      onRemoveOrUnlike: () => ref
                          .read(likedTracksProvider.notifier)
                          .toggleLike(track),
                    );
                  },
                )
              : ReorderableListView.builder(
                  padding: const EdgeInsets.only(bottom: 28),
                  buildDefaultDragHandles: false,
                  itemCount: tracks.length,
                  onReorder: (oldIdx, newIdx) => ref
                      .read(playlistsProvider.notifier)
                      .reorderTracks(playlist!.id, oldIdx, newIdx),
                  itemBuilder: (_, i) {
                    final track = tracks[i];
                    return _PlaylistTrackRow(
                      key: ValueKey('${playlist!.id}_${track.id}_$i'),
                      track: track,
                      isActive: currentTrackId == track.id,
                      isLikedView: false,
                      index: i,
                      onPlay: () => ref
                          .read(playerProvider.notifier)
                          .play(track, queue: tracks),
                      onRemoveOrUnlike: () => ref
                          .read(playlistsProvider.notifier)
                          .removeTrack(playlist!.id, track.id),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _PlaylistTrackRow extends ConsumerWidget {
  final Track track;
  final bool isActive;
  final bool isLikedView;
  final int index;
  final VoidCallback onPlay;
  final VoidCallback onRemoveOrUnlike;

  const _PlaylistTrackRow({
    super.key,
    required this.track,
    required this.isActive,
    required this.isLikedView,
    required this.index,
    required this.onPlay,
    required this.onRemoveOrUnlike,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dur = _formatTrackDuration(track.duration);
    final isLiked = ref.watch(
      likedTracksProvider.select((s) => s.isLiked(track.id)),
    );
    return Material(
      color: isActive
          ? context.borderColor
          : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onPlay,
        borderRadius: BorderRadius.circular(10),
        hoverColor: context.hoverBg,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: context.hoverBg,
              ),
            ),
          ),
          child: Row(
            children: [
              if (!isLikedView)
                ReorderableDragStartListener(
                  index: index,
                  child: Padding(
                    padding: EdgeInsets.only(right: 10),
                    child: Icon(
                      Icons.drag_handle,
                      color: context.textMuted,
                      size: 18,
                    ),
                  ),
                ),
              _trackArt(track),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color:
                            isActive ? const Color(0xFF00E5FF) : context.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      track.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                icon: Icon(
                  isLiked ? Icons.favorite : Icons.favorite_border,
                  color: isLiked ? const Color(0xFFFF4081) : context.textMuted,
                  size: 18,
                ),
                tooltip: isLiked ? 'Убрать из любимых' : 'Нравится',
                onPressed: () =>
                    ref.read(likedTracksProvider.notifier).toggleLike(track),
                visualDensity: VisualDensity.compact,
              ),
              if (!isLikedView)
                IconButton(
                  icon: Icon(
                    Icons.remove_circle_outline,
                    color: context.textMuted,
                    size: 18,
                  ),
                  tooltip: 'Убрать из плейлиста',
                  onPressed: onRemoveOrUnlike,
                  visualDensity: VisualDensity.compact,
                ),
              IconButton(
                icon: Icon(
                  Icons.more_vert,
                  color: context.textMuted,
                  size: 18,
                ),
                tooltip: 'Опции',
                onPressed: () => showTrackOptionsSheet(context, ref, track),
                visualDensity: VisualDensity.compact,
              ),
              if (dur.isNotEmpty)
                SizedBox(
                  width: 44,
                  child: Text(
                    dur,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: context.textMuted,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
