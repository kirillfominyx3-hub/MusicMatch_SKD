import '../../../core/presentation/app_colors.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/domain/track.dart';
import '../../../core/presentation/app_toast.dart';
import '../../../core/services/api_config.dart';
import '../../../core/services/discord_service.dart';
import '../../../core/services/e2e_service.dart';
import '../../../core/services/music_service.dart';
import '../../../core/services/telegram_service.dart';
import '../../../core/utils/web_actions.dart';
import '../../player/presentation/liked_tracks_provider.dart';
import '../../player/presentation/player_provider.dart';
import '../../player/presentation/track_actions_sheet.dart';
import '../../playlists/presentation/playlists_provider.dart';
import '../domain/chat_rich_payload.dart';
import 'chat_provider.dart';

part 'widgets/peer_profile_sheet.dart';
part 'widgets/chat_track_picker_sheet.dart';
part 'widgets/encrypted_chat_image.dart';

class ChatRichContentView extends ConsumerWidget {
  final ChatRichPayload payload;
  final bool isMe;

  const ChatRichContentView({
    super.key,
    required this.payload,
    required this.isMe,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final baseUrl = ref.watch(apiBaseUrlProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (payload.replyTo != null) _buildReplyQuote(payload.replyTo!),
        if (payload.kind == 'track' && payload.track != null)
          _buildTrackCard(context, ref, payload.track!)
        else if (payload.kind == 'playlist' && payload.playlist != null)
          _buildPlaylistCard(context, ref, payload.playlist!)
        else if (payload.kind == 'action' && payload.action != null)
          _buildActionCard(context, ref, payload.action!)
        else if (payload.kind == 'profile' && payload.profile != null)
          _buildProfileCard(context, ref, payload.profile!)
        else if (payload.kind == 'image' && payload.attachment != null)
          _buildImageCard(context, baseUrl, payload.attachment!)
        else if (payload.kind == 'file' && payload.attachment != null)
          _buildFileCard(baseUrl, payload.attachment!),
        if (payload.text.isNotEmpty) ...[
          if (payload.kind != 'text') const SizedBox(height: 6),
          SelectableText(
            payload.text,
            style: TextStyle(color: context.textPrimary, fontSize: 13.5),
          ),
        ],
      ],
    );
  }

  Widget _buildReplyQuote(ChatReplyRef reply) {
    return Builder(builder: (context) => Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: context.hoverBg,
        borderRadius: BorderRadius.circular(8),
        border: const Border(
          left: BorderSide(color: Color(0xFF00E5FF), width: 2.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (reply.senderName.isNotEmpty)
            Text(
              reply.senderName,
              style: TextStyle(
                color: Color(0xFF00E5FF),
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          Text(
            reply.preview,
            style: TextStyle(color: context.textSecondary, fontSize: 11.5),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildTrackCard(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> trackMap,
  ) {
    final track = Track.fromBackendJson(trackMap);
    final playerState = ref.watch(playerProvider);
    final isCurrent = playerState.currentTrack?.id == track.id;
    final isPlaying = isCurrent && playerState.isPlaying;
    final isLiked =
        ref.watch(likedTracksProvider.select((s) => s.isTrackLiked(track)));

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: context.hoverBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.borderStrong),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: track.thumbnailUrl != null && track.thumbnailUrl!.isNotEmpty
                ? CachedNetworkImage(
                    imageUrl: track.thumbnailUrl!,
                    width: 46,
                    height: 46,
                    fit: BoxFit.cover,
                    errorWidget: (_, __, ___) => _trackPlaceholder(),
                  )
                : _trackPlaceholder(),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  track.title,
                  style: TextStyle(
                    color: context.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  track.artist,
                  style: TextStyle(color: context.textSecondary, fontSize: 11),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          IconButton(
            iconSize: 20,
            padding: const EdgeInsets.symmetric(horizontal: 2),
            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            icon: Icon(
              isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
              color: const Color(0xFF00E5FF),
              size: 28,
            ),
            onPressed: () {
              if (isCurrent) {
                ref.read(playerProvider.notifier).togglePlayPause();
              } else {
                ref.read(playerProvider.notifier).play(track);
              }
            },
          ),
          IconButton(
            iconSize: 18,
            padding: const EdgeInsets.symmetric(horizontal: 2),
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            icon: Icon(
              isLiked ? Icons.favorite : Icons.favorite_border,
              color: isLiked ? Colors.pinkAccent : context.textSecondary,
            ),
            onPressed: () =>
                ref.read(likedTracksProvider.notifier).toggleLike(track),
          ),
          IconButton(
            iconSize: 18,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            icon: Icon(Icons.download_outlined, color: context.textSecondary),
            onPressed: () => downloadTrack(context, ref, track),
          ),
        ],
      ),
    );
  }

  Widget _trackPlaceholder() => Builder(builder: (context) => Container(
        width: 46,
        height: 46,
        color: context.surfaceAlt,
        child: Icon(Icons.music_note, color: Color(0xFF7C4DFF)),
      ));

  Widget _buildProfileCard(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> profileMap,
  ) {
    final uid = profileMap['user_id']?.toString() ?? '';
    final displayName =
        (profileMap['display_name']?.toString().trim().isNotEmpty == true)
            ? profileMap['display_name'].toString().trim()
            : (profileMap['username']?.toString() ?? 'Пользователь');
    final age = int.tryParse(profileMap['age']?.toString() ?? '') ?? 0;
    final city = profileMap['city']?.toString() ?? '';
    final goal = profileMap['goal']?.toString() ?? '';
    final genres =
        (profileMap['genres'] as List?)?.take(3).map((e) => e.toString()).join(', ') ??
            '';
    final avatar = profileMap['avatar_url']?.toString() ?? '';

    return InkWell(
      onTap: () {
        if (uid.isNotEmpty) {
          showPeerProfileSheet(
            context,
            ref,
            userId: uid,
            fallbackName: displayName,
            initialProfile: profileMap,
          );
        }
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: context.hoverBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFF00E5FF).withOpacity(0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: const Color(0xFF7C4DFF),
                  backgroundImage: avatar.isNotEmpty
                      ? CachedNetworkImageProvider(avatar)
                      : null,
                  child: avatar.isEmpty
                      ? Text(
                          displayName.isNotEmpty
                              ? displayName[0].toUpperCase()
                              : '?',
                          style: TextStyle(color: context.textPrimary),
                        )
                      : null,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Анкета знакомств',
                        style: TextStyle(
                          color: Color(0xFF00E5FF),
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        age > 0 ? '$displayName, $age' : displayName,
                        style: TextStyle(
                          color: context.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (city.isNotEmpty)
                        Text(
                          city,
                          style: TextStyle(
                              color: context.textSecondary, fontSize: 11),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (goal.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                '🎯 $goal',
                style: TextStyle(color: context.textSecondary, fontSize: 12),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (genres.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                '🎧 $genres',
                style: TextStyle(color: context.textSecondary, fontSize: 11),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 8),
            const Text(
              'Открыть анкету →',
              style: TextStyle(
                color: Color(0xFF00E5FF),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImageCard(
    BuildContext context,
    String baseUrl,
    Map<String, dynamic> attachment,
  ) {
    final fullUrl =
        ChatRichPayload.resolveUrl(baseUrl, attachment['url']?.toString() ?? '');
    final name = attachment['name']?.toString() ?? 'image.jpg';
    final isE2E = attachment['e2e'] == true;
    final e2eKey = attachment['e2e_key']?.toString() ?? '';

    if (fullUrl.isEmpty) {
      return Text('📷 Изображение недоступно',
          style: TextStyle(color: context.textMuted));
    }

    if (isE2E && e2eKey.isNotEmpty) {
      return _EncryptedChatImage(
        fullUrl: fullUrl,
        keyBase64: e2eKey,
        filename: name,
      );
    }

    return GestureDetector(
      onTap: () => showDialog(
        context: context,
        builder: (dCtx) => Dialog(
          backgroundColor: Colors.black87,
          insetPadding: const EdgeInsets.all(12),
          child: Stack(
            children: [
              InteractiveViewer(
                child: CachedNetworkImage(
                  imageUrl: fullUrl,
                  fit: BoxFit.contain,
                ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(Icons.download, color: context.textPrimary),
                      onPressed: () {
                        final sep = fullUrl.contains('?') ? '&' : '?';
                        triggerFileDownload('${fullUrl}${sep}download=1', name);
                      },
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: context.textPrimary),
                      onPressed: () => Navigator.pop(dCtx),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: CachedNetworkImage(
          imageUrl: fullUrl,
          width: 220,
          height: 180,
          fit: BoxFit.cover,
          placeholder: (_, __) => Container(
            width: 220,
            height: 140,
            color: context.borderColor,
            child: const Center(
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
          errorWidget: (_, __, ___) => Container(
            width: 220,
            height: 80,
            color: context.borderColor,
            child: Center(
              child: Icon(Icons.broken_image, color: context.textMuted),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFileCard(String baseUrl, Map<String, dynamic> attachment) {
    final fullUrl =
        ChatRichPayload.resolveUrl(baseUrl, attachment['url']?.toString() ?? '');
    final name = attachment['name']?.toString() ?? 'document';
    final size = int.tryParse(attachment['size']?.toString() ?? '0') ?? 0;
    final isE2E = attachment['e2e'] == true;
    final e2eKey = attachment['e2e_key']?.toString() ?? '';

    return Builder(
      builder: (context) => InkWell(
        onTap: () async {
          if (fullUrl.isEmpty) return;
          if (isE2E && e2eKey.isNotEmpty) {
            try {
              AppToast.info(context, 'Расшифровка файла...');
              final bytes = await _fetchAndDecryptAttachment(fullUrl, e2eKey);
              await triggerBytesDownload(bytes, name);
            } catch (_) {
              if (context.mounted) {
                AppToast.error(context, 'Не удалось расшифровать файл');
              }
            }
            return;
          }
          final sep = fullUrl.contains('?') ? '&' : '?';
          triggerFileDownload('${fullUrl}${sep}download=1', name);
        },
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: context.hoverBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: context.borderStrong),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF00E5FF).withOpacity(0.18),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.insert_drive_file_outlined,
                  color: Color(0xFF00E5FF),
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        color: context.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isE2E) ...[
                          Icon(
                            Icons.lock_outline,
                            size: 11,
                            color: Color(0xFF10B981),
                          ),
                          const SizedBox(width: 3),
                        ],
                        if (size > 0)
                          Text(
                            ChatRichPayload.formatBytes(size),
                            style: TextStyle(
                              color: context.textSecondary,
                              fontSize: 11,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.download_outlined, color: Color(0xFF00E5FF), size: 20),
            ],
          ),
        ),
      ),
    );
  }

  Color _parseHexColor(String? raw) {
    final cleaned = (raw ?? '').replaceAll('#', '').trim();
    if (cleaned.length == 6) {
      final val = int.tryParse('FF$cleaned', radix: 16);
      if (val != null) return Color(val);
    }
    return const Color(0xFF7C4DFF);
  }

  Widget _buildPlaylistCard(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> playlistMap,
  ) {
    final name = playlistMap['name']?.toString() ?? 'Подборка MusicMatch';
    final description = playlistMap['description']?.toString() ?? '';
    final accent = _parseHexColor(playlistMap['cover_color']?.toString());
    final rawTracks = (playlistMap['tracks'] is List) ? (playlistMap['tracks'] as List) : const [];
    final tracks = rawTracks
        .whereType<Map>()
        .map((m) => Track.fromBackendJson(Map<String, dynamic>.from(m)))
        .toList();
    final trackCount = (playlistMap['track_count'] as int?) ?? tracks.length;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            accent.withValues(alpha: 0.24),
            Colors.black.withValues(alpha: 0.35),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.queue_music_rounded, color: accent, size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        color: context.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      '$trackCount треков • Сохранено в Плейлисты',
                      style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              description,
              style: TextStyle(color: context.textSecondary, fontSize: 11.5),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (tracks.isNotEmpty) ...[
            const SizedBox(height: 8),
            ...tracks.take(4).map(
                  (t) => Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Row(
                      children: [
                        Icon(Icons.music_note, size: 12, color: context.textMuted),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            '${t.artist} — ${t.title}',
                            style: TextStyle(color: context.textSecondary, fontSize: 11.5),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            if (tracks.length > 4)
              Text(
                '+ ещё ${tracks.length - 4}',
                style: TextStyle(color: context.textMuted, fontSize: 11),
              ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (tracks.isNotEmpty)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () {
                    ref.read(playerProvider.notifier).play(tracks.first, queue: tracks);
                    AppToast.info(context, 'Запускаем «$name»');
                  },
                  icon: Icon(Icons.play_arrow_rounded, size: 16),
                  label: const Text('Включить', style: TextStyle(fontSize: 11.5)),
                ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: context.borderStrong),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () {
                  ref.read(playlistsProvider.notifier).refresh();
                  context.go('/playlists');
                },
                icon: Icon(Icons.open_in_new_rounded, size: 14),
                label: const Text('Открыть', style: TextStyle(fontSize: 11.5)),
              ),
              if (tracks.isNotEmpty)
                IconButton(
                  tooltip: 'Включить в Discord',
                  padding: const EdgeInsets.all(5),
                  constraints: const BoxConstraints(),
                  icon: Icon(Icons.headset_mic_rounded, size: 18, color: Color(0xFF5865F2)),
                  onPressed: () => ref
                      .read(discordServiceProvider)
                      .playPlaylistWithUi(context, ref, name, tracks),
                ),
              if (tracks.isNotEmpty)
                IconButton(
                  tooltip: 'Отправить в Telegram',
                  padding: const EdgeInsets.all(5),
                  constraints: const BoxConstraints(),
                  icon: Icon(Icons.send_rounded, size: 17, color: Color(0xFF29B6F6)),
                  onPressed: () => ref
                      .read(telegramServiceProvider)
                      .sendPlaylistToTelegram(context, ref, name: name, tracks: tracks),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActionCard(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> actionMap,
  ) {
    final type = actionMap['type']?.toString() ?? '';
    final label = actionMap['label']?.toString() ?? 'Действие выполнено';
    final route = actionMap['route']?.toString() ?? '';
    final command = actionMap['command']?.toString() ?? '';
    final trackMap = actionMap['track'] is Map
        ? Map<String, dynamic>.from(actionMap['track'] as Map)
        : null;
    final rawTracks = actionMap['tracks'] is List ? actionMap['tracks'] as List : null;

    IconData icon = Icons.bolt_rounded;
    Color accent = const Color(0xFF00E5FF);
    if (type == 'telegram_sent') {
      icon = Icons.send_rounded;
      accent = const Color(0xFF29B6F6);
    } else if (type == 'discord_queued') {
      icon = Icons.headset_mic_rounded;
      accent = const Color(0xFF5865F2);
    } else if (type == 'play_track' || type == 'play_queue') {
      icon = Icons.play_circle_fill_rounded;
    } else if (type == 'open_tab') {
      icon = Icons.open_in_new_rounded;
      accent = const Color(0xFF7C4DFF);
    }

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        if (type == 'open_tab' && route.isNotEmpty) {
          if (route == '/playlists') {
            ref.read(playlistsProvider.notifier).refresh();
          }
          context.go(route);
        } else if (type == 'play_queue' && rawTracks != null && rawTracks.isNotEmpty) {
          final queue = rawTracks
              .whereType<Map>()
              .map((m) => Track.fromBackendJson(Map<String, dynamic>.from(m)))
              .toList();
          if (queue.isNotEmpty) {
            ref.read(playerProvider.notifier).play(queue.first, queue: queue);
          }
        } else if (type == 'play_track' && trackMap != null) {
          final track = Track.fromBackendJson(trackMap);
          ref.read(playerProvider.notifier).play(track, queue: [track]);
        } else if (type == 'player_control' && command.isNotEmpty) {
          final notifier = ref.read(playerProvider.notifier);
          final player = ref.read(playerProvider);
          if ((command == 'pause' || command == 'resume') && player.hasTrack) {
            notifier.togglePlayPause();
          } else if (command == 'next') {
            notifier.skipNext();
          } else if (command == 'prev') {
            notifier.skipPrevious();
          } else if (command == 'shuffle' && player.queue.isNotEmpty) {
            notifier.playShuffled(player.queue);
          }
        } else if ((type == 'telegram_sent' || type == 'discord_queued') && trackMap != null) {
          final track = Track.fromBackendJson(trackMap);
          ref.read(playerProvider.notifier).play(track, queue: [track]);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: accent.withValues(alpha: 0.4)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: accent, size: 18),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  color: context.textPrimary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.chevron_right_rounded, color: accent, size: 16),
          ],
        ),
      ),
    );
  }
}
