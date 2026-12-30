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
        backgroundColor: const Color(0xFF141624),
        title: const Text('Мобильный интернет', style: TextStyle(color: Colors.white)),
        content: const Text(
          'Сейчас используется мобильная сеть. Всё равно скачать трек?',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx, false),
            child: const Text('Отмена', style: TextStyle(color: Colors.white60)),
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
    backgroundColor: const Color(0xFF1A1A26),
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
    backgroundColor: const Color(0xFF1A1A26),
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
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    track.artist,
                    style: const TextStyle(color: Colors.white54),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Divider(color: Colors.white12),
                ListTile(
                  leading: Icon(
                    isLiked ? Icons.favorite : Icons.favorite_border,
                    color: isLiked ? Colors.pinkAccent : Colors.white70,
                  ),
                  title: Text(
                    isLiked ? 'Убрать из любимых' : 'Добавить в любимые',
                    style: const TextStyle(color: Colors.white),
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
                  leading: const Icon(
                    Icons.playlist_add,
                    color: Color(0xFF00E5FF),
                  ),
                  title: const Text(
                    'Добавить в плейлист',
                    style: TextStyle(color: Colors.white),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    showAddToPlaylistSheet(context, cRef, track);
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.send_rounded,
                    color: Color(0xFF00E5FF),
                  ),
                  title: const Text(
                    'Поделиться треком',
                    style: TextStyle(color: Colors.white),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    showShareTrackSheet(context, cRef, track);
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.download_outlined,
                    color: Colors.white70,
                  ),
                  title: const Text(
                    'Скачать трек',
                    style: TextStyle(color: Colors.white),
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
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white70,
                                ),
                              )
                            : Icon(
                                isSaved
                                    ? Icons.offline_pin_rounded
                                    : Icons.offline_pin_outlined,
                                color: isSaved
                                    ? const Color(0xFF10B981)
                                    : Colors.white70,
                              ),
                        title: Text(
                          isSaving
                              ? 'Сохранение оффлайн...'
                              : isSaved
                                  ? 'Удалить из оффлайн'
                                  : 'Сохранить оффлайн',
                          style: const TextStyle(color: Colors.white),
                        ),
                        subtitle: Text(
                          isSaved
                              ? 'Доступно без интернета'
                              : 'Слушать без сети и трафика',
                          style: const TextStyle(
                            color: Colors.white54,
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
                        style: const TextStyle(color: Colors.white),
                      ),
                      subtitle: const Text(
                        'Прислать аудиофайл прямо в личку бота',
                        style: TextStyle(color: Colors.white54, fontSize: 11),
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
                        style: const TextStyle(color: Colors.white),
                      ),
                      subtitle: const Text(
                        'Добавить трек в ваш голосовой канал Discord',
                        style: TextStyle(color: Colors.white54, fontSize: 11),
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
                  leading: const Icon(
                    Icons.queue_music,
                    color: Colors.white70,
                  ),
                  title: const Text(
                    'Добавить в очередь',
                    style: TextStyle(color: Colors.white),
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
                  leading: const Icon(Icons.speed_rounded, color: Colors.white70),
                  title: const Text('Скорость и тон', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    showPlaybackSpeedSheet(context);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.bookmark_outline_rounded, color: Colors.white70),
                  title: const Text('Закладки по времени', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    showTimecodeBookmarksSheet(context, track);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.directions_car_outlined, color: Colors.white70),
                  title: const Text('Режим «В дороге»', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DriveModeScreen()));
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.bedtime_outlined, color: Colors.white70),
                  title: const Text('Таймер сна', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    showSleepTimerSheet(context);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.repeat_rounded, color: Colors.white70),
                  title: const Text('A–B повтор', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    showAbLoopSheet(context);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.equalizer_rounded, color: Colors.white70),
                  title: const Text('Системный эквалайзер', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    AndroidNativeBridge.openSystemEqualizer(audioSessionId: cRef.read(playerProvider.notifier).androidAudioSessionId);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.copy, color: Colors.white70),
                  title: const Text(
                    'Скопировать название и ссылку',
                    style: TextStyle(color: Colors.white),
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

Widget _placeholderCover() => Container(
      width: 48,
      height: 48,
      color: const Color(0xFF282838),
      child: const Icon(Icons.music_note, color: Color(0xFF7C4DFF)),
    );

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
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const Text(
              'Поделиться треком',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.06),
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
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          track.artist,
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 12,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy, color: Color(0xFF00E5FF)),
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
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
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
                      style: const TextStyle(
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
