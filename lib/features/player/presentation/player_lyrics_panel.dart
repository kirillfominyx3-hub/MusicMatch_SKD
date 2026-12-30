// ============================================================
// ТЕКСТ ПЕСНИ (Apple Music Synced Karaoke Lyrics + Plain)
// ============================================================

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:musicmatch/mobile_features/index.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/domain/track.dart';
import '../../../core/presentation/app_toast.dart';
import '../../../core/services/music_service.dart';
import 'player_provider.dart';

/// Открывает шторку текста песни на мобильных экранах.
void showPlayerLyricsSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final maxHeight = MediaQuery.sizeOf(ctx).height * 0.78;
      return Container(
        constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: 600),
        decoration: BoxDecoration(
          color: const Color(0xFF141225),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.12),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.6),
              blurRadius: 32,
              offset: const Offset(0, -8),
            ),
          ],
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 8),
              const Expanded(child: PlayerLyricsPanel(showHeader: true)),
            ],
          ),
        ),
      );
    },
  );
}

/// Панель текста песни с синхронизированной караоке-прокруткой и кликом для перемотки.
class PlayerLyricsPanel extends ConsumerStatefulWidget {
  final bool showHeader;

  const PlayerLyricsPanel({super.key, this.showHeader = false});

  @override
  ConsumerState<PlayerLyricsPanel> createState() => _PlayerLyricsPanelState();
}

class _PlayerLyricsPanelState extends ConsumerState<PlayerLyricsPanel> {
  static final Map<String, TrackLyrics> _cache = {};

  String? _loadedTrackId;
  bool _isLoading = false;
  bool _isTranscribing = false;
  TrackLyrics? _lyrics;
  int _lastScrolledIndex = -1;
  DateTime _userScrolledUntil = DateTime.fromMillisecondsSinceEpoch(0);
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadLyrics(Track track, {bool forceRefresh = false}) async {
    if (!forceRefresh && !_cache.containsKey(track.id)) {
      final offlineLyrics = LyricsOfflineCache.get(track.id);
      if (offlineLyrics != null) _cache[track.id] = offlineLyrics;
    }
    if (!forceRefresh && _cache.containsKey(track.id)) {
      if (mounted) {
        setState(() {
          _loadedTrackId = track.id;
          _lyrics = _cache[track.id];
          _isLoading = false;
          _lastScrolledIndex = -1;
          _lineKeys.clear();
        });
      }
      return;
    }

    setState(() {
      _loadedTrackId = track.id;
      _isLoading = true;
      _lyrics = null;
      _lastScrolledIndex = -1;
      _lineKeys.clear();
    });

    final result = await ref.read(musicServiceProvider).getLyrics(track);
    _cache[track.id] = result;
    LyricsOfflineCache.save(track.id, result);
    if (!mounted || _loadedTrackId != track.id) return;
    setState(() {
      _lyrics = result;
      _isLoading = false;
    });
  }

  String _getAuthToken() {
    if (!Hive.isBoxOpen('user_prefs')) return '';
    return (Hive.box('user_prefs').get('token') as String?)?.trim() ?? '';
  }

  Future<void> _transcribeAudio(Track track) async {
    final token = _getAuthToken();
    if (token.isEmpty) {
      if (mounted) {
        AppToast.show(
          context,
          'Войдите в аккаунт для ИИ-распознавания текста',
          type: AppToastType.info,
        );
      }
      return;
    }

    setState(() => _isTranscribing = true);
    try {
      final result = await ref
          .read(musicServiceProvider)
          .transcribeLyricsFromAudio(track: track, token: token);
      if (!mounted || _loadedTrackId != track.id) return;
      if (result.found) {
        _cache[track.id] = result;
    LyricsOfflineCache.save(track.id, result);
        setState(() {
          _lyrics = result;
          _isTranscribing = false;
        });
        AppToast.success(context, 'Текст распознан с помощью ИИ!');
      } else {
        setState(() => _isTranscribing = false);
        AppToast.show(
          context,
          'ИИ не услышал вокал (возможно, это инструментал)',
          type: AppToastType.info,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isTranscribing = false);
      String msg = 'Не удалось распознать текст по аудио';
      if (e is DioException && e.response?.data is Map) {
        final detail = (e.response!.data as Map)['detail']?.toString();
        if (detail != null && detail.isNotEmpty) msg = detail;
      }
      AppToast.error(context, msg);
    }
  }

  Future<void> _openSubmitLyricsDialog(Track track) async {
    final token = _getAuthToken();
    if (token.isEmpty) {
      AppToast.show(
        context,
        'Войдите в аккаунт, чтобы добавить текст песни',
        type: AppToastType.info,
      );
      return;
    }

    final controller = TextEditingController();
    bool submitting = false;

    await showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF171529),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Добавить текст песни',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '${track.artist} — ${track.title}',
                style: const TextStyle(
                  color: Colors.white54,
                  fontSize: 12,
                  fontWeight: FontWeight.normal,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Текст автоматически проверит ИИ-модератор (или администратор) перед публикацией.',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.58),
                    fontSize: 11.5,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: controller,
                  maxLines: 10,
                  minLines: 6,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Вставьте текст песни (минимум 4 строки)…',
                    hintStyle: const TextStyle(color: Colors.white30),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.05),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text(
                'Отмена',
                style: TextStyle(color: Colors.white54),
              ),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF7C4DFF),
                foregroundColor: Colors.white,
              ),
              onPressed: submitting
                  ? null
                  : () async {
                      final plain = controller.text.trim();
                      if (plain.length < 80) {
                        AppToast.show(
                          context,
                          'Слишком короткий текст (минимум 80 символов и 4 строки)',
                          type: AppToastType.info,
                        );
                        return;
                      }
                      setDialogState(() => submitting = true);
                      try {
                        final res = await ref
                            .read(musicServiceProvider)
                            .submitLyrics(
                              track: track,
                              plain: plain,
                              token: token,
                            );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (!mounted) return;
                        if (res.status == 'approved') {
                          final approvedLyrics = TrackLyrics(
                            found: true,
                            synced: false,
                            plain: plain,
                            source: 'community',
                          );
                          _cache[track.id] = approvedLyrics;
                          LyricsOfflineCache.save(track.id, approvedLyrics);
                          setState(() => _lyrics = approvedLyrics);
                          AppToast.success(
                            context,
                            'Текст одобрен ИИ-модератором и опубликован!',
                          );
                        } else if (res.status == 'pending') {
                          AppToast.show(
                            context,
                            'Текст отправлен на проверку администратору.',
                            type: AppToastType.info,
                          );
                        } else {
                          AppToast.error(
                            context,
                            'Отклонено модерацией: ${res.reason.isNotEmpty ? res.reason : 'не прошло проверку'}',
                          );
                        }
                      } catch (e) {
                        setDialogState(() => submitting = false);
                        if (!mounted) return;
                        String msg = 'Ошибка отправки текста';
                        if (e is DioException && e.response?.data is Map) {
                          final detail =
                              (e.response!.data as Map)['detail']?.toString();
                          if (detail != null && detail.isNotEmpty) msg = detail;
                        }
                        AppToast.error(context, msg);
                      }
                    },
              icon: submitting
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.send_rounded, size: 16),
              label: const Text('Отправить'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
  }

  int _findActiveLineIndex(List<LyricsLine> lines, int positionMs) {
    if (lines.isEmpty) return -1;
    // Небольшой опережающий сдвиг 250мс делает подсветку визуально точнее
    final effectiveMs = positionMs + 250;
    var active = -1;
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].timeMs <= effectiveMs) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }

  void _scrollToActiveLine(int index) {
    if (index < 0 || index == _lastScrolledIndex) return;
    if (DateTime.now().isBefore(_userScrolledUntil)) return;
    _lastScrolledIndex = index;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _lineKeys[index]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.36,
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final track = ref.watch(playerProvider.select((s) => s.currentTrack));
    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));

    if (track == null) {
      return const Center(
        child: Text(
          'Выберите трек, чтобы увидеть текст',
          style: TextStyle(color: Colors.white54, fontSize: 13),
        ),
      );
    }

    if (_loadedTrackId != track.id && !_isLoading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadLyrics(track);
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showHeader) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 16, 10),
            child: Row(
              children: [
                const Icon(
                  Icons.lyrics_rounded,
                  color: Color(0xFF00E5FF),
                  size: 20,
                ),
                const SizedBox(width: 8),
                const Text(
                  'Текст песни',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                if (_lyrics?.synced == true)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white70.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Text(
                      'Синхр.',
                      style: TextStyle(
                        color: Color(0xFF00E5FF),
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: Colors.white.withValues(alpha: 0.07)),
        ],
        Expanded(
          child: _buildBody(track, isPlaying),
        ),
      ],
    );
  }

  Widget _buildBody(Track track, bool isPlaying) {
    if (_isLoading || _lyrics == null) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: Color(0xFF00E5FF),
              ),
            ),
            SizedBox(height: 12),
            Text(
              'Ищем текст песни…',
              style: TextStyle(color: Colors.white54, fontSize: 13),
            ),
          ],
        ),
      );
    }

    final lyrics = _lyrics!;
    if (!lyrics.found) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.music_off_rounded,
                size: 36,
                color: Colors.white.withValues(alpha: 0.24),
              ),
              const SizedBox(height: 12),
              const Text(
                'Текст не найден',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Возможно, это инструментал, кавер или редкий ремикс.',
                style: TextStyle(color: Colors.white54, fontSize: 12),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              // Главные действия: ИИ-распознавание по аудио + добавить текст (с модерацией)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed:
                        _isTranscribing ? null : () => _transcribeAudio(track),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF7C4DFF),
                      foregroundColor: Colors.white,
                    ),
                    icon: _isTranscribing
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.graphic_eq_rounded, size: 16),
                    label: Text(
                      _isTranscribing
                          ? 'ИИ слушает трек…'
                          : 'Распознать по аудио (ИИ)',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _isTranscribing
                        ? null
                        : () => _openSubmitLyricsDialog(track),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF00E5FF),
                      side: BorderSide(
                        color: Colors.white70.withValues(alpha: 0.45),
                      ),
                    ),
                    icon: const Icon(Icons.edit_note_rounded, size: 16),
                    label: const Text(
                      'Добавить текст',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: () => _loadLyrics(track, forceRefresh: true),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Повторить'),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white70,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () {
                      final q = Uri.encodeQueryComponent(
                        '${track.artist} ${track.title}',
                      );
                      final uri = Uri.tryParse('https://genius.com/search?q=$q');
                      if (uri != null) {
                        launchUrl(uri, mode: LaunchMode.externalApplication);
                      }
                    },
                    icon: const Icon(Icons.auto_stories_rounded, size: 15),
                    label: const Text('Найти на Genius'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFFFFF64),
                      side: BorderSide(
                        color: const Color(0xFFFFFF64).withValues(alpha: 0.35),
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () {
                      final fallbackUrl = lyrics.searchUrl.isNotEmpty
                          ? lyrics.searchUrl
                          : 'https://duckduckgo.com/?q=${Uri.encodeQueryComponent('${track.artist} ${track.title} текст песни lyrics')}';
                      final uri = Uri.tryParse(fallbackUrl);
                      if (uri != null) {
                        launchUrl(uri, mode: LaunchMode.externalApplication);
                      }
                    },
                    icon: const Icon(Icons.travel_explore_rounded, size: 15),
                    label: const Text('DuckDuckGo'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white70,
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.18),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    // Синхронизированный режим (Apple Music karaoke style) — слушает playerPositionProvider изолированно
    if (lyrics.synced && lyrics.lines.isNotEmpty) {
      return Consumer(
        builder: (context, cRef, _) {
          final posMs = cRef.watch(playerPositionProvider).inMilliseconds;
          final activeIndex = _findActiveLineIndex(lyrics.lines, posMs);
          if (isPlaying) {
            _scrollToActiveLine(activeIndex);
          }

          return NotificationListener<UserScrollNotification>(
            onNotification: (_) {
              _userScrolledUntil =
                  DateTime.now().add(const Duration(seconds: 4));
              return false;
            },
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 48),
              itemCount: lyrics.lines.length,
              itemBuilder: (context, i) {
                final line = lyrics.lines[i];
                final isActive = i == activeIndex;
                final isPast = activeIndex >= 0 && i < activeIndex;
                final key = _lineKeys.putIfAbsent(i, () => GlobalKey());

                return GestureDetector(
                  key: key,
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    _userScrolledUntil = DateTime.fromMillisecondsSinceEpoch(0);
                    cRef
                        .read(playerProvider.notifier)
                        .seek(Duration(milliseconds: line.timeMs));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      style: TextStyle(
                        color: isActive
                            ? Colors.white
                            : isPast
                                ? Colors.white.withValues(alpha: 0.34)
                                : Colors.white.withValues(alpha: 0.56),
                        fontSize: isActive ? 20 : 16.5,
                        fontWeight:
                            isActive ? FontWeight.w800 : FontWeight.w600,
                        height: 1.38,
                        shadows: isActive
                            ? [
                                Shadow(
                                  color: const Color(0xFF7C4DFF)
                                      .withValues(alpha: 0.55),
                                  blurRadius: 16,
                                ),
                              ]
                            : null,
                      ),
                      child: Text(line.text),
                    ),
                  ),
                );
              },
            ),
          );
        },
      );
    }

    // Обычный текст без таймкодов
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            lyrics.plain,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.86),
              fontSize: 15.5,
              fontWeight: FontWeight.w500,
              height: 1.65,
            ),
          ),
          if (lyrics.source.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(
              'Источник: ${_formatLyricsSource(lyrics.source)}',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.35),
                fontSize: 11,
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _formatLyricsSource(String src) {
    return switch (src.toLowerCase()) {
      'lrclib' => 'LRCLIB',
      'netease' => 'NetEase Music',
      'musixmatch' => 'Musixmatch',
      'genius' => 'Genius',
      'lyrist' => 'Lyrist',
      'lyrics.ovh' => 'Lyrics.ovh',
      'duckduckgo' => 'DuckDuckGo',
      'gemini' => 'Gemini AI',
      'ai_audio' => 'ИИ-расшифровка аудио',
      'community' => 'Сообщество MusicMatch',
      _ => src,
    };
  }
}
