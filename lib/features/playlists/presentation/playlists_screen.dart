import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/domain/track.dart';
import '../../../core/presentation/app_toast.dart';
import '../../../core/presentation/liquid_glass.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/services/discord_service.dart';
import '../../../core/services/music_service.dart';
import '../../../core/services/offline_cache_service.dart';
import '../../../core/services/telegram_service.dart';
import '../../../core/utils/web_actions.dart';
import '../../local_music/local_tracks_provider.dart';
import '../../local_music/local_tracks_sheet.dart';
import '../../player/presentation/liked_tracks_provider.dart';
import '../../player/presentation/player_provider.dart';
import '../../player/presentation/track_actions_sheet.dart';
import '../domain/playlist.dart';
import 'playlists_provider.dart';
import 'widgets/ai_playlist_sheet.dart';

part 'widgets/playlist_sheets.dart';
part 'widgets/playlist_detail_sheets.dart';
part 'widgets/playlist_track_picker.dart';

Future<void> _downloadPlaylistAsZip(
  BuildContext context,
  WidgetRef ref, {
  required String playlistId,
  required String playlistName,
}) async {
  final token = ref.read(authUserProvider)?.token ?? '';
  if (token.isEmpty) {
    if (context.mounted) {
      AppToast.show(
        context,
        'Войдите в аккаунт для скачивания плейлиста',
        type: AppToastType.info,
      );
    }
    return;
  }
  final safeName = playlistName.trim().isEmpty ? 'playlist' : playlistName.trim();
  final url = ref
      .read(musicServiceProvider)
      .getPlaylistDownloadUrl(playlistId, token: token);
  if (context.mounted) {
    AppToast.show(
      context,
      'Собираем ZIP-архив: $safeName.zip...',
      type: AppToastType.info,
    );
  }
  final ok = await triggerFileDownload(url, '$safeName.zip');
  if (context.mounted && !ok) {
    AppToast.show(
      context,
      'Не удалось скачать архив плейлиста',
      type: AppToastType.error,
    );
  }
}

String _formatTotalDuration(Duration d) {
  if (d.inSeconds <= 0) return '0 мин';
  if (d.inHours > 0) {
    final mins = d.inMinutes % 60;
    return mins > 0 ? '${d.inHours} ч $mins мин' : '${d.inHours} ч';
  }
  if (d.inMinutes > 0) return '${d.inMinutes} мин';
  return '${d.inSeconds} сек';
}

String _formatTrackDuration(Duration d) {
  if (d.inSeconds <= 0) return '';
  final mins = d.inMinutes;
  final secs = (d.inSeconds % 60).toString().padLeft(2, '0');
  return '$mins:$secs';
}

String _pluralTracks(int n) {
  final abs = n.abs();
  final mod100 = abs % 100;
  final mod10 = abs % 10;
  if (mod100 >= 11 && mod100 <= 14) return '$n треков';
  if (mod10 == 1) return '$n трек';
  if (mod10 >= 2 && mod10 <= 4) return '$n трека';
  return '$n треков';
}

class PlaylistsScreen extends ConsumerStatefulWidget {
  const PlaylistsScreen({super.key});

  @override
  ConsumerState<PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends ConsumerState<PlaylistsScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      ref.read(playlistsProvider.notifier).refresh();
      ref.read(likedTracksProvider.notifier).refresh();
    });
  }

  void _openLikedTracksSheet() {
    ref.read(selectedPlaylistIdProvider.notifier).state = 'liked';
  }

  void _openPlaylistDetail(String playlistId) {
    ref.read(selectedPlaylistIdProvider.notifier).state = playlistId;
  }

  Future<void> _confirmDelete(Playlist pl) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF18162A),
        title: const Text('Удалить плейлист?', style: TextStyle(color: Colors.white)),
        content: Text(
          'Плейлист «${pl.name}» будет удалён без возможности восстановления.',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirm == true && mounted) {
      await ref.read(playlistsProvider.notifier).deletePlaylist(pl.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedId = ref.watch(selectedPlaylistIdProvider);
    if (selectedId != null) {
      return _PlaylistDetailPage(
        playlistId: selectedId,
        onBack: () =>
            ref.read(selectedPlaylistIdProvider.notifier).state = null,
      );
    }

    final plState = ref.watch(playlistsProvider);
    final likedState = ref.watch(likedTracksProvider);
    final localState = ref.watch(localTracksProvider);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'Плейлисты',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, size: 20),
            tooltip: 'Обновить',
            onPressed: () {
              ref.read(playlistsProvider.notifier).refresh();
              ref.read(likedTracksProvider.notifier).refresh();
            },
          ),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: TextButton.icon(
              style: TextButton.styleFrom(
                backgroundColor: Colors.white.withValues(alpha: 0.08),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              ),
              onPressed: () => showImportPlaylistDialog(context, ref),
              icon: const Icon(Icons.download_rounded, size: 16, color: Colors.white),
              label: const Text('Импорт', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: TextButton.icon(
              style: TextButton.styleFrom(
                backgroundColor: const Color(0xFF7C4DFF).withValues(alpha: 0.25),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: const BorderSide(color: Color(0xFF7C4DFF)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              ),
              onPressed: () => showPlaylistEditorDialog(context, ref),
              icon: const Icon(Icons.add, size: 17, color: Color(0xFF00E5FF)),
              label: const Text('Создать', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: RefreshIndicator(
            onRefresh: () async {
              await ref.read(playlistsProvider.notifier).refresh();
              await ref.read(likedTracksProvider.notifier).refresh();
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
              children: [
                // 1. Встроенный смарт-плейлист: Любимые треки
                LiquidGlassContainer(
                  borderRadius: 20,
                  padding: const EdgeInsets.all(14),
                  onTap: _openLikedTracksSheet,
                  child: Row(
                    children: [
                      Container(
                        width: 58,
                        height: 58,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFFF4081), Color(0xFF7C4DFF)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(Icons.favorite, color: Colors.white, size: 28),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Любимые треки',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${_pluralTracks(likedState.tracks.length)} • Ваша коллекция ❤️',
                              style: const TextStyle(color: Colors.white60, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      if (likedState.tracks.isNotEmpty) ...[
                        IconButton(
                          icon: const Icon(Icons.shuffle, color: Colors.white70, size: 20),
                          tooltip: 'Перемешать любимые',
                          onPressed: () => ref
                              .read(playerProvider.notifier)
                              .playShuffled(likedState.tracks),
                        ),
                        IconButton(
                          icon: const Icon(
                            Icons.play_circle_filled,
                            color: Color(0xFF00E5FF),
                            size: 34,
                          ),
                          tooltip: 'Слушать любимые',
                          onPressed: () => ref.read(playerProvider.notifier).play(
                                likedState.tracks.first,
                                queue: likedState.tracks,
                              ),
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 12),

                // 2. Эксклюзив для APK: Локальная музыка с телефона (офлайн-медиатека)
                if (!kIsWeb) ...[
                  GestureDetector(
                    onTap: () => showLocalTracksSheet(context),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            const Color(0xFF1ED760).withValues(alpha: 0.20),
                            const Color(0xFF00C2FF).withValues(alpha: 0.12),
                            const Color(0xFF111320).withValues(alpha: 0.94),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color:
                              const Color(0xFF1ED760).withValues(alpha: 0.36),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 54,
                            height: 54,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [Color(0xFF1ED760), Color(0xFF00C2FF)],
                              ),
                              borderRadius: BorderRadius.circular(15),
                            ),
                            child: const Icon(
                              Icons.smartphone_rounded,
                              color: Colors.white,
                              size: 26,
                            ),
                          ),
                          const SizedBox(width: 14),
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
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.2,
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
                                            .withValues(alpha: 0.18),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: const Text(
                                        'APK',
                                        style: TextStyle(
                                          color: Color(0xFF1ED760),
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  localState.entries.isEmpty
                                      ? 'Загружайте свои MP3/FLAC • Играет без интернета'
                                      : '${_pluralTracks(localState.entries.length)} · ${localState.formattedSize} • Офлайн',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.66),
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (localState.entries.isNotEmpty)
                            IconButton(
                              tooltip: 'Слушать локальные треки',
                              icon: const Icon(
                                Icons.play_circle_filled,
                                color: Color(0xFF1ED760),
                                size: 34,
                              ),
                              onPressed: () {
                                final list = localState.tracks;
                                ref
                                    .read(playerProvider.notifier)
                                    .play(list.first, queue: list);
                              },
                            )
                          else
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.white.withValues(alpha: 0.10),
                              ),
                              child: const Icon(
                                Icons.add_rounded,
                                color: Color(0xFF1ED760),
                                size: 20,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                // 3. ИИ-подбор плейлиста по настроению
                GestureDetector(
                  onTap: () => showAiPlaylistGeneratorSheet(context),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          const Color(0xFF7C4DFF).withValues(alpha: 0.24),
                          const Color(0xFF00E5FF).withValues(alpha: 0.14),
                          const Color(0xFF141628).withValues(alpha: 0.92),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Colors.white70.withValues(alpha: 0.34),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color:
                              const Color(0xFF7C4DFF).withValues(alpha: 0.16),
                          blurRadius: 20,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 54,
                          height: 54,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Color(0xFF7C4DFF),
                                Color(0xFF00D4FF),
                                Color(0xFF1ED760),
                              ],
                            ),
                            borderRadius: BorderRadius.circular(15),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF00D4FF)
                                    .withValues(alpha: 0.28),
                                blurRadius: 12,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.auto_awesome_rounded,
                            color: Colors.white,
                            size: 26,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Flexible(
                                    child: Text(
                                      'Собрать плейлист с ИИ',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.2,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 7),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.white70
                                          .withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: const Text(
                                      'AI',
                                      style: TextStyle(
                                        color: Color(0xFF00E5FF),
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'Опишите настроение — подберём треки под ваш вайб',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.65),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withValues(alpha: 0.10),
                          ),
                          child: const Icon(
                            Icons.arrow_forward_rounded,
                            color: Color(0xFF00E5FF),
                            size: 18,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 20),

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'МОИ ПЛЕЙЛИСТЫ (${plState.playlists.length})',
                      style: const TextStyle(
                        fontSize: 11,
                        letterSpacing: 1.2,
                        fontWeight: FontWeight.bold,
                        color: Colors.white54,
                      ),
                    ),
                    if (plState.isLoading)
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
                const SizedBox(height: 10),

                if (plState.playlists.isEmpty)
                  LiquidGlassContainer(
                    borderRadius: 20,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
                    child: Column(
                      children: [
                        const Icon(Icons.library_music_outlined,
                            color: Color(0xFF00E5FF), size: 46),
                        const SizedBox(height: 12),
                        const Text(
                          'Создайте свой первый плейлист',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Собирайте треки по настроению, меняйте порядок, слушайте вперемешку и делитесь подборками.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white54, fontSize: 13),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF7C4DFF),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () => showPlaylistEditorDialog(context, ref),
                          icon: const Icon(Icons.add),
                          label: const Text('Создать плейлист'),
                        ),
                      ],
                    ),
                  )
                else
                  ...plState.playlists.map((pl) {
                    final coverThumb = pl.tracks.isNotEmpty
                        ? pl.tracks.first.thumbnailUrl
                        : null;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: LiquidGlassContainer(
                        borderRadius: 18,
                        padding: const EdgeInsets.all(12),
                        onTap: () => _openPlaylistDetail(pl.id),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: coverThumb != null &&
                                      (coverThumb.startsWith('https://') ||
                                          coverThumb.startsWith('http://'))
                                  ? CachedNetworkImage(
                                      imageUrl: coverThumb,
                                      width: 54,
                                      height: 54,
                                      memCacheWidth: 108,
                                      memCacheHeight: 108,
                                      fadeInDuration:
                                          const Duration(milliseconds: 120),
                                      fit: BoxFit.cover,
                                      errorWidget: (_, __, ___) => _colorCover(pl),
                                    )
                                  : _colorCover(pl),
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
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (pl.description.isNotEmpty)
                                    Text(
                                      pl.description,
                                      style: const TextStyle(
                                        color: Colors.white54,
                                        fontSize: 12,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${_pluralTracks(pl.trackCount)} • ${_formatTotalDuration(pl.totalDuration)}',
                                    style: const TextStyle(
                                      color: Colors.white38,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (pl.tracks.isNotEmpty)
                              IconButton(
                                icon: const Icon(
                                  Icons.play_circle_filled,
                                  color: Color(0xFF7C4DFF),
                                  size: 32,
                                ),
                                tooltip: 'Воспроизвести',
                                onPressed: () => ref
                                    .read(playerProvider.notifier)
                                    .play(pl.tracks.first, queue: pl.tracks),
                              ),
                            PopupMenuButton<String>(
                              color: const Color(0xFF171625),
                              elevation: 12,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                                side: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.1),
                                ),
                              ),
                              icon: const Icon(Icons.more_vert, color: Colors.white54),
                              onSelected: (val) async {
                                if (val == 'edit') {
                                  await showPlaylistEditorDialog(context, ref, existing: pl);
                                } else if (val == 'download') {
                                  await _downloadPlaylistAsZip(
                                    context,
                                    ref,
                                    playlistId: pl.id,
                                    playlistName: pl.name,
                                  );
                                } else if (val == 'telegram') {
                                  await ref
                                      .read(telegramServiceProvider)
                                      .sendPlaylistToTelegram(
                                        context,
                                        ref,
                                        name: pl.name,
                                        tracks: pl.tracks,
                                      );
                                } else if (val == 'discord') {
                                  await ref
                                      .read(discordServiceProvider)
                                      .playPlaylistWithUi(
                                        context,
                                        ref,
                                        pl.name,
                                        pl.tracks,
                                      );
                                } else if (val == 'copy') {
                                  final text = [
                                    '🎵 Плейлист: ${pl.name}',
                                    for (var i = 0; i < pl.tracks.length; i++)
                                      '${i + 1}. ${pl.tracks[i].artist} — ${pl.tracks[i].title}',
                                  ].join('\n');
                                  await Clipboard.setData(ClipboardData(text: text));
                                  if (context.mounted) {
                                    AppToast.show(
                                      context,
                                      'Треклист скопирован',
                                      type: AppToastType.success,
                                    );
                                  }
                                } else if (val == 'delete') {
                                  await _confirmDelete(pl);
                                }
                              },
                              itemBuilder: (_) => [
                                const PopupMenuItem(
                                  value: 'edit',
                                  child: Row(
                                    children: [
                                      Icon(Icons.edit_outlined, color: Colors.white70, size: 18),
                                      SizedBox(width: 12),
                                      Text('Редактировать', style: TextStyle(color: Colors.white, fontSize: 14)),
                                    ],
                                  ),
                                ),
                                if (pl.tracks.isNotEmpty)
                                  const PopupMenuItem(
                                    value: 'download',
                                    child: Row(
                                      children: [
                                        Icon(Icons.download_rounded, color: Color(0xFF34D399), size: 18),
                                        SizedBox(width: 12),
                                        Text('Скачать плейлист', style: TextStyle(color: Colors.white, fontSize: 14)),
                                      ],
                                    ),
                                  ),
                                const PopupMenuItem(
                                  value: 'telegram',
                                  child: Row(
                                    children: [
                                      Icon(Icons.telegram, color: Color(0xFF29B6F6), size: 18),
                                      SizedBox(width: 12),
                                      Text('Отправить в Telegram', style: TextStyle(color: Colors.white, fontSize: 14)),
                                    ],
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'discord',
                                  child: Row(
                                    children: [
                                      Icon(Icons.headset_mic_rounded, color: kDiscordBlurple, size: 18),
                                      SizedBox(width: 12),
                                      Text('Включить в Discord', style: TextStyle(color: Colors.white, fontSize: 14)),
                                    ],
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'copy',
                                  child: Row(
                                    children: [
                                      Icon(Icons.content_copy_rounded, color: Colors.white70, size: 18),
                                      SizedBox(width: 12),
                                      Text('Скопировать список', style: TextStyle(color: Colors.white, fontSize: 14)),
                                    ],
                                  ),
                                ),
                                const PopupMenuDivider(height: 12),
                                const PopupMenuItem(
                                  value: 'delete',
                                  child: Row(
                                    children: [
                                      Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 18),
                                      SizedBox(width: 12),
                                      Text('Удалить', style: TextStyle(color: Colors.redAccent, fontSize: 14)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _colorCover(Playlist pl) => Container(
        width: 54,
        height: 54,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [pl.colorValue, pl.colorValue.withValues(alpha: 0.45)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: const Icon(Icons.queue_music, color: Colors.white, size: 26),
      );
}

Widget _trackArt(Track track) => ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: track.thumbnailUrl != null &&
              (track.thumbnailUrl!.startsWith('https://') ||
                  track.thumbnailUrl!.startsWith('http://'))
          ? CachedNetworkImage(
              imageUrl: track.thumbnailUrl!,
              width: 40,
              height: 40,
              memCacheWidth: 80,
              memCacheHeight: 80,
              fadeInDuration: const Duration(milliseconds: 100),
              fit: BoxFit.cover,
              errorWidget: (_, __, ___) => Container(
                width: 40,
                height: 40,
                color: Colors.white10,
                child: const Icon(Icons.music_note, color: Color(0xFF7C4DFF), size: 18),
              ),
            )
          : Container(
              width: 40,
              height: 40,
              color: Colors.white10,
              child: const Icon(Icons.music_note, color: Color(0xFF7C4DFF), size: 18),
            ),
    );

Future<void> showImportPlaylistDialog(BuildContext context, WidgetRef ref) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _ImportPlaylistDialog(ref: ref),
  );
}

class _ImportPlaylistDialog extends StatefulWidget {
  final WidgetRef ref;
  const _ImportPlaylistDialog({required this.ref});

  @override
  State<_ImportPlaylistDialog> createState() => _ImportPlaylistDialogState();
}

class _ImportPlaylistDialogState extends State<_ImportPlaylistDialog> {
  final _urlController = TextEditingController();
  final _nameController = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _urlController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final url = _urlController.text.trim();
    if (url.isEmpty || (!url.startsWith('https://') && !url.startsWith('http://'))) {
      setState(() => _error = 'Вставьте ссылку вида https://...');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final created = await widget.ref
          .read(playlistsProvider.notifier)
          .importPlaylistFromUrl(url, name: _nameController.text.trim());
      if (!mounted) return;
      if (created == null) {
        setState(() {
          _loading = false;
          _error = 'Не удалось перенести плейлист';
        });
        return;
      }
      AppToast.show(
        context,
        'Перенесено треков: ${created.tracks.length} («${created.name}»)',
        type: AppToastType.success,
      );
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Ошибка импорта: проверьте, что плейлист публичный';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF14141A),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
      title: const Text(
        'Импорт плейлиста',
        style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
      ),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'YouTube, Spotify, VK Музыка или SoundCloud (публичный плейлист/альбом, до 1000 треков).',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.65), fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _urlController,
              enabled: !_loading,
              style: const TextStyle(color: Colors.white, fontSize: 13.5),
              decoration: InputDecoration(
                hintText: 'https://open.spotify.com/playlist/...',
                hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.35)),
                filled: true,
                fillColor: Colors.black.withValues(alpha: 0.35),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.15)),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _nameController,
              enabled: !_loading,
              maxLength: 60,
              style: const TextStyle(color: Colors.white, fontSize: 13.5),
              decoration: InputDecoration(
                hintText: 'Своё название (необязательно)',
                hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.35)),
                counterStyle: TextStyle(color: Colors.white.withValues(alpha: 0.35), fontSize: 10),
                filled: true,
                fillColor: Colors.black.withValues(alpha: 0.35),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.15)),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(_error!, style: const TextStyle(color: Color(0xFFFB7185), fontSize: 12)),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF60A5FA),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  minimumSize: const Size(0, 28),
                ),
                onPressed: _loading
                    ? null
                    : () {
                        final parentContext = Navigator.of(context).context;
                        Navigator.of(context).pop();
                        showImportVKPlaylistDialog(parentContext, widget.ref);
                      },
                icon: const Icon(Icons.download_rounded, size: 15),
                label: const Text(
                  'Расширенный импорт из VK Музыки',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _loading ? null : () => Navigator.of(context).pop(),
          child: const Text('Отмена', style: TextStyle(color: Colors.white70)),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: const Color(0xFF0A0A0D),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          onPressed: _loading ? null : _submit,
          child: _loading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF0A0A0D)),
                )
              : const Text('Перенести', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }
}
