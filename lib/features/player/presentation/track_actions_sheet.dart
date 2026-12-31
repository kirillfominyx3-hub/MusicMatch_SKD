import '../../../core/presentation/app_colors.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/domain/track.dart';
import '../../../core/presentation/app_toast.dart';
import '../../../core/services/discord_service.dart';
import '../../../core/services/music_service.dart';
import '../../../core/services/offline_cache_service.dart';
import '../../../core/services/telegram_service.dart';
import '../../../core/utils/web_actions.dart';
import '../../playlists/presentation/playlists_screen.dart';
import 'liked_tracks_provider.dart';
import 'player_provider.dart';
import 'package:musicmatch/mobile_features/index.dart';

Map<String, dynamic> trackToChatCardMap(Track track) => {
      'id': track.id,
      'videoId': track.youtubeId ?? track.id,
      'title': track.title,
      'artist': track.artist,
      'thumbnailUrl': track.thumbnailUrl ?? '',
      'duration_seconds': track.duration.inSeconds,
      'source': track.source,
    };

Future<void> downloadTrack(
  BuildContext context,
  WidgetRef ref,
  Track track,
) async {
  final videoId = track.youtubeId ?? track.id;
  if (videoId.isEmpty) return;

  final filename = '${track.artist} - ${track.title}.m4a';
  final url = ref
      .read(musicServiceProvider)
      .getDownloadUrl(videoId, title: '${track.artist} - ${track.title}');

  final isUnmetered = await AndroidNativeBridge.isUnmeteredNetwork();
  if (!isUnmetered && context.mounted) {
    final allow = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        backgroundColor: context.surfaceColor,
        title: Text('Мобильный интернет', style: TextStyle(color: context.textPrimary)),
        content: Text(
          'Сейчас используется мобильная сеть. Всё равно скачать трек?',
          style: TextStyle(color: context.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: Text('Отмена', style: TextStyle(color: context.textSecondary)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dlgCtx, true),
            child: const Text('Скачать'),
          ),
        ],
      ),
    );
    if (allow != true) return;
  }

  if (context.mounted) {
    AppToast.info(context, 'Скачивание: ${track.title}...');
  }
  final ok = await triggerFileDownload(url, filename);
  if (context.mounted) {
    if (ok) {
      AppToast.success(context, 'Трек сохранён в Загрузки: $filename');
    } else {
      AppToast.error(context, 'Не удалось скачать трек');
    }
  }
}

Future<void> showShareTrackSheet(
  BuildContext context,
  WidgetRef ref,
  Track track,
) async {
  await showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    backgroundColor: context.surfaceAlt,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetCtx) => _ShareTrackSheet(track: track),
  );
}

Future<void> showTrackOptionsSheet(
  BuildContext context,
  WidgetRef ref,
  Track track,
) async {
  await showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    backgroundColor: context.surfaceAlt,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetCtx) => Consumer(
      builder: (ctx, cRef, _) {
        final isLiked = cRef.watch(
          likedTracksProvider.select((s) => s.isTrackLiked(track)),
        );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: track.thumbnailUrl != null &&
                            track.thumbnailUrl!.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: track.thumbnailUrl!,
                            width: 48,
                            height: 48,
                            memCacheWidth: 144,
                            fadeInDuration: const Duration(milliseconds: 100),
                            fit: BoxFit.cover,
                            errorWidget: (_, __, ___) => _placeholderCover(),
                          )
                        : _placeholderCover(),
                  ),
                  title: Text(
                    track.title,
                    style: TextStyle(
                      color: context.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    track.artist,
                    style: TextStyle(color: context.textMuted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Divider(color: context.borderColor),
                ListTile(
                  leading: Icon(
                    isLiked ? Icons.favorite : Icons.favorite_border,
                    color: isLiked ? Colors.pinkAccent : context.textSecondary,
                  ),
                  title: Text(
                    isLiked ? 'Убрать из любимых' : 'Добавить в любимые',
                    style: TextStyle(color: context.textPrimary),
                  ),
                  onTap: () async {
                    Navigator.pop(sheetCtx);
                    final likedNow = await cRef
                        .read(likedTracksProvider.notifier)
                        .toggleLike(track);
                    if (context.mounted) {
                      AppToast.like(
                        context,
                        likedNow
                            ? 'Добавлено в любимые: ${track.title}'
                            : 'Удалено из любимых',
                        isLiked: likedNow,
                      );
                    }
                  },
                ),
                ListTile(
                  leading: Icon(
                    Icons.playlist_add,
                    color: Color(0xFF00E5FF),
                  ),
                  title: Text(
                    'Добавить в плейлист',
                    style: TextStyle(color: context.textPrimary),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    showAddToPlaylistSheet(context, cRef, track);
                  },
                ),
                ListTile(
                  leading: Icon(
                    Icons.send_rounded,
                    color: Color(0xFF00E5FF),
                  ),
                  title: Text(
                    'Поделиться треком',
                    style: TextStyle(color: context.textPrimary),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    showShareTrackSheet(context, cRef, track);
                  },
                ),
                ListTile(
                  leading: Icon(
                    Icons.download_outlined,
                    color: context.textSecondary,
                  ),
                  title: Text(
                    'Скачать трек',
                    style: TextStyle(color: context.textPrimary),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    downloadTrack(context, cRef, track);
                  },
                ),
                if (!kIsWeb && !track.isLocal)
                  Builder(
                    builder: (_) {
                      final key = OfflineCacheNotifier.keyForTrack(track);
                      final offlineState = cRef.watch(offlineCacheProvider);
                      final isSaved = offlineState.isSaved(key);
                      final isSaving = offlineState.isDownloading(key);
                      return ListTile(
                        leading: isSaving
                            ? SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: context.textSecondary,
                                ),
                              )
                            : Icon(
                                isSaved
                                    ? Icons.offline_pin_rounded
                                    : Icons.offline_pin_outlined,
                                color: isSaved
                                    ? const Color(0xFF10B981)
                                    : context.textSecondary,
                              ),
                        title: Text(
                          isSaving
                              ? 'Сохранение оффлайн...'
                              : isSaved
                                  ? 'Удалить из оффлайн'
                                  : 'Сохранить оффлайн',
                          style: TextStyle(color: context.textPrimary),
                        ),
                        subtitle: Text(
                          isSaved
                              ? 'Доступно без интернета'
                              : 'Слушать без сети и трафика',
                          style: TextStyle(
                            color: context.textMuted,
                            fontSize: 11,
                          ),
                        ),
                        onTap: isSaving
                            ? null
                            : () async {
                                Navigator.pop(sheetCtx);
                                if (isSaved) {
                                  await cRef
                                      .read(offlineCacheProvider.notifier)
                                      .removeTrack(key);
                                  if (context.mounted) {
                                    AppToast.info(
                                      context,
                                      'Удалено из оффлайн: ${track.title}',
                                    );
                                  }
                                } else {
                                  if (context.mounted) {
                                    AppToast.info(
                                      context,
                                      'Сохраняю оффлайн: ${track.title}...',
                                    );
                                  }
                                  final ok = await cRef
                                      .read(offlineCacheProvider.notifier)
                                      .saveTrack(track);
                                  if (context.mounted) {
                                    if (ok) {
                                      AppToast.success(
                                        context,
                                        'Доступно оффлайн: ${track.title}',
                                      );
                                    } else {
                                      AppToast.error(
                                        context,
                                        'Не удалось сохранить оффлайн',
                                      );
                                    }
                                  }
                                }
                              },
                      );
                    },
                  ),
                Builder(
                  builder: (_) {
                    final vid = track.youtubeId ?? track.id;
                    final isSending = cRef.watch(telegramSendingIdsProvider).contains(vid);
                    final isSent = cRef.watch(telegramSentIdsProvider).contains(vid);
                    return ListTile(
                      leading: isSending
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFF29B6F6),
                              ),
                            )
                          : Icon(
                              isSent ? Icons.check_circle_rounded : Icons.telegram,
                              color: isSent
                                  ? const Color(0xFF10B981)
                                  : const Color(0xFF29B6F6),
                            ),
                      title: Text(
                        isSending
                            ? 'Отправка в Telegram...'
                            : isSent
                                ? 'Отправлено в Telegram!'
                                : 'Отправить в Telegram',
                        style: TextStyle(color: context.textPrimary),
                      ),
                      subtitle: Text(
                        'Прислать аудиофайл прямо в личку бота',
                        style: TextStyle(color: context.textMuted, fontSize: 11),
                      ),
                      onTap: isSending
                          ? null
                          : () {
                              Navigator.pop(sheetCtx);
                              ref
                                  .read(telegramServiceProvider)
                                  .sendTrackToTelegram(context, ref, track);
                            },
                    );
                  },
                ),
                Builder(
                  builder: (_) {
                    final vid = DiscordService.trackKey(track);
                    final isSending =
                        cRef.watch(discordSendingIdsProvider).contains(vid);
                    final isSent =
                        cRef.watch(discordSentIdsProvider).contains(vid);
                    return ListTile(
                      leading: isSending
                          ? const SizedBox(
                              width: 22,
                              height: 22,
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
                      title: Text(
                        isSending
                            ? 'Включаем в Discord...'
                            : isSent
                                ? 'Включено в Discord!'
                                : 'Включить в Discord',
                        style: TextStyle(color: context.textPrimary),
                      ),
                      subtitle: Text(
                        'Добавить трек в ваш голосовой канал Discord',
                        style: TextStyle(color: context.textMuted, fontSize: 11),
                      ),
                      onTap: isSending
                          ? null
                          : () {
                              Navigator.pop(sheetCtx);
                              ref
                                  .read(discordServiceProvider)
                                  .playTrackWithUi(context, ref, track);
                            },
                    );
                  },
                ),
                ListTile(
                  leading: Icon(
                    Icons.queue_music,
                    color: context.textSecondary,
                  ),
                  title: Text(
                    'Добавить в очередь',
                    style: TextStyle(color: context.textPrimary),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    final added =
                        cRef.read(playerProvider.notifier).addToQueue(track);
                    if (context.mounted) {
                      AppToast.show(
                        context,
                        added
                            ? 'Трек добавлен в очередь'
                            : 'Трек уже есть в очереди',
                        type: added ? AppToastType.success : AppToastType.info,
                      );
                    }
                  },
                ),
                ListTile(
                  leading: Icon(Icons.speed_rounded, color: context.textSecondary),
                  title: Text('Скорость и тон', style: TextStyle(color: context.textPrimary)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    showPlaybackSpeedSheet(context);
                  },
                ),
                ListTile(
                  leading: Icon(Icons.bookmark_outline_rounded, color: context.textSecondary),
                  title: Text('Закладки по времени', style: TextStyle(color: context.textPrimary)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    showTimecodeBookmarksSheet(context, track);
                  },
                ),
                ListTile(
                  leading: Icon(Icons.directions_car_outlined, color: context.textSecondary),
                  title: Text('Режим «В дороге»', style: TextStyle(color: context.textPrimary)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DriveModeScreen()));
                  },
                ),
                ListTile(
                  leading: Icon(Icons.bedtime_outlined, color: context.textSecondary),
                  title: Text('Таймер сна', style: TextStyle(color: context.textPrimary)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    showSleepTimerSheet(context);
                  },
                ),
                ListTile(
                  leading: Icon(Icons.repeat_rounded, color: context.textSecondary),
                  title: Text('A–B повтор', style: TextStyle(color: context.textPrimary)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    showAbLoopSheet(context);
                  },
                ),
                ListTile(
                  leading: Icon(Icons.equalizer_rounded, color: context.textSecondary),
                  title: Text('Системный эквалайзер', style: TextStyle(color: context.textPrimary)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    AndroidNativeBridge.openSystemEqualizer(audioSessionId: cRef.read(playerProvider.notifier).androidAudioSessionId);
                  },
                ),
                ListTile(
                  leading: Icon(Icons.copy, color: context.textSecondary),
                  title: Text(
                    'Скопировать название и ссылку',
                    style: TextStyle(color: context.textPrimary),
                  ),
                  onTap: () async {
                    Navigator.pop(sheetCtx);
                    final url = cRef
                        .read(musicServiceProvider)
                        .getStreamProxyUrl(track.youtubeId ?? track.id);
                    await Clipboard.setData(
                      ClipboardData(
                        text: '${track.artist} — ${track.title}\n$url',
                      ),
                    );
                    if (context.mounted) {
                      AppToast.success(context, 'Ссылка на трек скопирована');
                    }
                  },
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Widget _placeholderCover() => Builder(builder: (context) => Container(
      width: 48,
      height: 48,
      color: context.surfaceAlt,
      child: Icon(Icons.music_note, color: Color(0xFF7C4DFF)),
    ));

class _ShareTrackSheet extends ConsumerWidget {
  final Track track;

  const _ShareTrackSheet({required this.track});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: context.borderStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text(
              'Поделиться треком',
              style: TextStyle(
                color: context.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: context.chipIdleBg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: track.thumbnailUrl != null &&
                            track.thumbnailUrl!.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: track.thumbnailUrl!,
                            width: 44,
                            height: 44,
                            fit: BoxFit.cover,
                            errorWidget: (_, __, ___) => _placeholderCover(),
                          )
                        : _placeholderCover(),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.title,
                          style: TextStyle(
                            color: context.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          track.artist,
                          style: TextStyle(
                            color: context.textMuted,
                            fontSize: 12,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.copy, color: Color(0xFF00E5FF)),
                    tooltip: 'Скопировать ссылку',
                    onPressed: () async {
                      final url = ref
                          .read(musicServiceProvider)
                          .getStreamProxyUrl(track.youtubeId ?? track.id);
                      await Clipboard.setData(
                        ClipboardData(
                          text: '${track.artist} — ${track.title}\n$url',
                        ),
                      );
                      if (context.mounted) {
                        AppToast.success(context, 'Ссылка на трек скопирована');
                        Navigator.pop(context);
                      }
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Builder(
              builder: (_) {
                final vid = track.youtubeId ?? track.id;
                final isSending = ref.watch(telegramSendingIdsProvider).contains(vid);
                final isSent = ref.watch(telegramSentIdsProvider).contains(vid);
                return SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: isSending
                        ? null
                        : () => ref
                            .read(telegramServiceProvider)
                            .sendTrackToTelegram(context, ref, track),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isSent
                          ? const Color(0xFF10B981).withValues(alpha: 0.22)
                          : const Color(0xFF29B6F6).withValues(alpha: 0.2),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: (isSent ? const Color(0xFF10B981) : const Color(0xFF29B6F6))
                              .withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                    icon: isSending
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFF29B6F6),
                            ),
                          )
                        : Icon(
                            isSent ? Icons.check_circle_rounded : Icons.telegram,
                            color: isSent
                                ? const Color(0xFF10B981)
                                : const Color(0xFF29B6F6),
                            size: 20,
                          ),
                    label: Text(
                      isSending
                          ? 'Отправляем в Telegram...'
                          : isSent
                              ? 'Трек отправлен в Telegram!'
                              : 'Отправить аудиофайл себе в Telegram',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            Builder(
              builder: (_) {
                final vid = DiscordService.trackKey(track);
                final isSending =
                    ref.watch(discordSendingIdsProvider).contains(vid);
                final isSent = ref.watch(discordSentIdsProvider).contains(vid);
                return SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: isSending
                        ? null
                        : () => ref
                            .read(discordServiceProvider)
                            .playTrackWithUi(context, ref, track),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isSent
                          ? const Color(0xFF10B981).withValues(alpha: 0.22)
                          : kDiscordBlurple.withValues(alpha: 0.22),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        vertical: 11,
                        horizontal: 14,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: (isSent
                                  ? const Color(0xFF10B981)
                                  : kDiscordBlurple)
                              .withValues(alpha: 0.55),
                        ),
                      ),
                    ),
                    icon: isSending
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: kDiscordBlurpleLight,
                            ),
                          )
                        : Icon(
                            isSent
                                ? Icons.check_circle_rounded
                                : Icons.headset_mic_rounded,
                            color: isSent
                                ? const Color(0xFF10B981)
                                : kDiscordBlurpleLight,
                            size: 20,
                          ),
                    label: Text(
                      isSending
                          ? 'Включаем в Discord...'
                          : isSent
                              ? 'Трек добавлен в Discord!'
                              : 'Включить в Discord (голосовой канал)',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
