import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../domain/track.dart';
import '../presentation/app_toast.dart';
import '../presentation/liquid_glass.dart';
import 'api_config.dart';

part 'discord/discord_models.dart';
part 'discord/discord_link_dialog.dart';

const Color kDiscordBlurple = Color(0xFF5865F2);
const Color kDiscordBlurpleLight = Color(0xFF7983F5);

int _parseInt(dynamic value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

class _DiscordIdSetNotifier extends StateNotifier<Set<String>> {
  _DiscordIdSetNotifier() : super(const {});

  void add(String id) {
    if (state.contains(id)) return;
    state = {...state, id};
  }

  void remove(String id) {
    if (!state.contains(id)) return;
    final next = Set<String>.from(state)..remove(id);
    state = next;
  }
}

/// Трек videoId (или playlist:<name>), которые прямо сейчас отправляются в Discord
final discordSendingIdsProvider =
    StateNotifierProvider<_DiscordIdSetNotifier, Set<String>>(
  (ref) => _DiscordIdSetNotifier(),
);

/// Трек videoId (или playlist:<name>), недавно успешно отправленные (зелёная галочка 3 сек)
final discordSentIdsProvider =
    StateNotifierProvider<_DiscordIdSetNotifier, Set<String>>(
  (ref) => _DiscordIdSetNotifier(),
);

/// Индикатор выполняющейся команды управления голосовым плеером
final discordControlBusyProvider = StateProvider<bool>((ref) => false);

final discordServiceProvider = Provider<DiscordService>((ref) => DiscordService());

final discordStatusProvider =
    FutureProvider.autoDispose<DiscordStatus>((ref) async {
  final baseUrl = ref.watch(apiBaseUrlProvider);
  final token = Hive.isBoxOpen('user_prefs')
      ? (Hive.box('user_prefs').get('token') as String? ?? '')
      : '';
  if (token.isEmpty) {
    return const DiscordStatus.empty();
  }
  return ref.read(discordServiceProvider).fetchStatus(baseUrl, token);
});

class DiscordService {
  static String trackKey(Track track) {
    final yt = track.youtubeId;
    if (yt != null && yt.isNotEmpty) return yt;
    return track.id;
  }

  static String playlistKey(String playlistName) => 'playlist:$playlistName';

  String _getToken() {
    if (Hive.isBoxOpen('user_prefs')) {
      return Hive.box('user_prefs').get('token') as String? ?? '';
    }
    return '';
  }

  Map<String, dynamic>? _asMap(dynamic data) {
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is String && data.isNotEmpty) {
      try {
        final decoded = json.decode(data);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }

  String _extractDioError(DioException e, String fallback) {
    final map = _asMap(e.response?.data);
    final serverError = map?['error']?.toString().trim() ?? '';
    if (serverError.isNotEmpty) return serverError;
    final detail = map?['detail']?.toString().trim() ?? '';
    if (detail.isNotEmpty) return detail;

    final statusCode = e.response?.statusCode ?? 0;
    if (statusCode == 503) {
      return 'Discord-бот сейчас не в сети. Попробуйте через пару секунд.';
    }
    if (statusCode == 504 ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return 'Discord-бот не ответил вовремя. Проверьте, что вы в голосовом канале.';
    }
    return fallback;
  }

  void _safeInvalidateStatus(WidgetRef ref) {
    try {
      ref.invalidate(discordStatusProvider);
    } catch (_) {}
  }

  Future<DiscordStatus> fetchStatus(String baseUrl, String token) async {
    final resp = await Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 6),
      ),
    ).get(
      '/discord/status',
      options: Options(headers: {'Authorization': 'Bearer $token'}),
    );
    final map = _asMap(resp.data);
    if (map == null) {
      throw const FormatException('Некорректный ответ сервера Discord');
    }
    return DiscordStatus.fromJson(map);
  }

  Future<DiscordLinkPayload?> createLinkCode(String baseUrl, String token) async {
    try {
      final resp = await Dio(
        BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
        ),
      ).post(
        '/discord/link',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final map = _asMap(resp.data);
      if (map == null) return null;
      final payload = DiscordLinkPayload.fromJson(map);
      if (payload.code.isEmpty) return null;
      return payload;
    } catch (_) {
      return null;
    }
  }

  Future<void> openInviteUrl(String inviteUrl) async {
    final trimmed = inviteUrl.trim();
    if (trimmed.isEmpty) return;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<bool> showDiscordLinkDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final token = _getToken();
    if (token.isEmpty) {
      AppToast.error(context, 'Войдите в аккаунт для привязки Discord');
      return false;
    }
    final baseUrl = ref.read(apiBaseUrlProvider);

    final linkedNow = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _DiscordLinkDialog(
        service: this,
        baseUrl: baseUrl,
        token: token,
        onLinked: () => _safeInvalidateStatus(ref),
      ),
    );

    return linkedNow == true;
  }

  Future<void> unlinkAccount(BuildContext context, WidgetRef ref) async {
    final token = _getToken();
    if (token.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xEE161426),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.15)),
        ),
        title: const Text(
          'Отвязать Discord?',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        content: const Text(
          'Вы сможете снова привязать аккаунт Discord в любой момент командой /link.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Отмена', style: TextStyle(color: Colors.white54)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Отвязать'),
          ),
        ],
      ),
    );

    if (confirm != true) return;
    final baseUrl = ref.read(apiBaseUrlProvider);
    try {
      await Dio(
        BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
        ),
      ).delete(
        '/discord/link',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      _safeInvalidateStatus(ref);
      if (context.mounted) {
        AppToast.info(context, 'Discord отвязан');
      }
    } catch (_) {
      if (context.mounted) {
        AppToast.error(context, 'Не удалось отвязать Discord');
      }
    }
  }

  Future<void> playTrackWithUi(
    BuildContext context,
    WidgetRef ref,
    Track track, {
    bool playNow = false,
  }) async {
    final token = _getToken();
    if (token.isEmpty) {
      AppToast.error(context, 'Войдите в аккаунт для воспроизведения в Discord');
      return;
    }

    final videoId = trackKey(track);
    if (videoId.isEmpty) return;

    if (ref.read(discordSendingIdsProvider).contains(videoId)) return;

    final sendingNotifier = ref.read(discordSendingIdsProvider.notifier);
    final sentNotifier = ref.read(discordSentIdsProvider.notifier);
    final baseUrl = ref.read(apiBaseUrlProvider);

    sendingNotifier.add(videoId);
    try {
      final status = await fetchStatus(baseUrl, token);
      if (!status.linked) {
        sendingNotifier.remove(videoId);
        if (!context.mounted) return;
        final linkedNow = await showDiscordLinkDialog(context, ref);
        if (!linkedNow || !context.mounted) return;
        sendingNotifier.add(videoId);
      }

      if (context.mounted) {
        AppToast.info(context, 'Включаем в Discord: ${track.title}...');
      }

      final resp = await Dio(
        BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 12),
        ),
      ).post(
        '/discord/play',
        data: {
          'video_id': videoId,
          'title': track.title,
          'artist': track.artist,
          'thumbnail_url': track.thumbnailUrl ?? '',
          'duration_seconds': track.duration.inSeconds,
          'source': track.source.isNotEmpty ? track.source : 'youtube',
          'play_now': playNow,
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );

      final map = _asMap(resp.data);
      final message = map?['message']?.toString().trim();

      sentNotifier.add(videoId);
      Future.delayed(const Duration(seconds: 3), () {
        sentNotifier.remove(videoId);
      });

      Future.delayed(const Duration(milliseconds: 450), () {
        _safeInvalidateStatus(ref);
      });

      if (context.mounted) {
        AppToast.success(
          context,
          (message != null && message.isNotEmpty)
              ? message
              : 'Добавлено в Discord: ${track.title}',
        );
      }
    } on DioException catch (e) {
      if (!context.mounted) return;
      final errorMsg = _extractDioError(
        e,
        'Не удалось включить трек в Discord. Проверьте голосовой канал.',
      );
      AppToast.error(context, errorMsg);
    } catch (_) {
      if (context.mounted) {
        AppToast.error(context, 'Не удалось отправить трек в Discord');
      }
    } finally {
      sendingNotifier.remove(videoId);
    }
  }

  Future<void> playPlaylistWithUi(
    BuildContext context,
    WidgetRef ref,
    String playlistName,
    List<Track> tracks,
  ) async {
    final token = _getToken();
    if (token.isEmpty) {
      AppToast.error(context, 'Войдите в аккаунт для воспроизведения в Discord');
      return;
    }
    if (tracks.isEmpty) {
      AppToast.info(context, 'Плейлист пуст');
      return;
    }

    final key = playlistKey(playlistName);
    if (ref.read(discordSendingIdsProvider).contains(key)) return;

    final sendingNotifier = ref.read(discordSendingIdsProvider.notifier);
    final sentNotifier = ref.read(discordSentIdsProvider.notifier);
    final baseUrl = ref.read(apiBaseUrlProvider);

    sendingNotifier.add(key);
    try {
      final status = await fetchStatus(baseUrl, token);
      if (!status.linked) {
        sendingNotifier.remove(key);
        if (!context.mounted) return;
        final linkedNow = await showDiscordLinkDialog(context, ref);
        if (!linkedNow || !context.mounted) return;
        sendingNotifier.add(key);
      }

      final batch = tracks.take(100).toList();
      if (context.mounted) {
        AppToast.info(
          context,
          'Отправляем плейлист «$playlistName» (${batch.length}) в Discord...',
        );
      }

      final resp = await Dio(
        BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 12),
        ),
      ).post(
        '/discord/play-playlist',
        data: {
          'name': playlistName,
          'tracks': batch
              .map(
                (t) => {
                  'video_id': trackKey(t),
                  'title': t.title,
                  'artist': t.artist,
                  'thumbnail_url': t.thumbnailUrl ?? '',
                  'duration_seconds': t.duration.inSeconds,
                  'source': t.source.isNotEmpty ? t.source : 'youtube',
                },
              )
              .toList(),
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );

      final map = _asMap(resp.data);
      final message = map?['message']?.toString().trim();
      final queued = _parseInt(map?['queued'], fallback: batch.length);

      sentNotifier.add(key);
      Future.delayed(const Duration(seconds: 3), () {
        sentNotifier.remove(key);
      });

      Future.delayed(const Duration(milliseconds: 450), () {
        _safeInvalidateStatus(ref);
      });

      if (context.mounted) {
        AppToast.success(
          context,
          (message != null && message.isNotEmpty)
              ? message
              : 'Добавлено в Discord: $queued трек(ов) из «$playlistName»',
        );
      }
    } on DioException catch (e) {
      if (!context.mounted) return;
      final errorMsg = _extractDioError(
        e,
        'Не удалось включить плейлист в Discord. Проверьте голосовой канал.',
      );
      AppToast.error(context, errorMsg);
    } catch (_) {
      if (context.mounted) {
        AppToast.error(context, 'Не удалось отправить плейлист в Discord');
      }
    } finally {
      sendingNotifier.remove(key);
    }
  }

  Future<void> sendControlWithUi(
    BuildContext context,
    WidgetRef ref,
    String action, {
    String value = '',
  }) async {
    final token = _getToken();
    if (token.isEmpty) {
      AppToast.error(context, 'Войдите в аккаунт для управления Discord-ботом');
      return;
    }
    if (ref.read(discordControlBusyProvider)) return;

    final busyNotifier = ref.read(discordControlBusyProvider.notifier);
    busyNotifier.state = true;
    final baseUrl = ref.read(apiBaseUrlProvider);

    try {
      final resp = await Dio(
        BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 12),
        ),
      ).post(
        '/discord/control',
        data: {
          'action': action,
          'value': value,
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );

      final map = _asMap(resp.data);
      final message = map?['message']?.toString().trim();

      if (context.mounted) {
        AppToast.success(
          context,
          (message != null && message.isNotEmpty)
              ? message
              : _defaultControlFeedback(action),
        );
      }

      await Future.delayed(const Duration(milliseconds: 400));
      _safeInvalidateStatus(ref);
    } on DioException catch (e) {
      if (context.mounted) {
        final errorMsg = _extractDioError(
          e,
          'Не удалось выполнить команду Discord-бота',
        );
        AppToast.error(context, errorMsg);
      }
    } catch (_) {
      if (context.mounted) {
        AppToast.error(context, 'Ошибка управления Discord-ботом');
      }
    } finally {
      busyNotifier.state = false;
    }
  }

  String _defaultControlFeedback(String action) {
    switch (action) {
      case 'pause':
        return 'Воспроизведение в Discord на паузе';
      case 'resume':
        return 'Воспроизведение в Discord продолжено';
      case 'skip':
        return 'Трек пропущен';
      case 'previous':
        return 'Предыдущий трек';
      case 'stop':
        return 'Воспроизведение остановлено';
      case 'leave':
        return 'Бот вышел из голосового канала';
      case 'shuffle':
        return 'Очередь перемешана';
      case 'loop':
        return 'Режим повтора обновлён';
      case 'volume':
        return 'Громкость обновлена';
      default:
        return 'Команда отправлена в Discord';
    }
  }
}
