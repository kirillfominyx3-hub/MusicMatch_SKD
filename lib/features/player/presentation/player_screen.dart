// ============================================================
// ПОЛНОЭКРАННЫЙ ПЛЕЕР (Apple Music / Spotify / Tidal style)
// ============================================================

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart' show LoopMode;

import '../../../core/domain/track.dart';
import '../../../core/presentation/liquid_glass.dart';
import '../../../core/presentation/music_animations.dart';
import '../../../core/presentation/streaming_logos.dart';
import '../../../core/services/discord_service.dart';
import '../../../core/services/telegram_service.dart';
import 'liked_tracks_provider.dart';
import 'player_keyboard_handler.dart';
import 'player_lyrics_panel.dart';
import 'player_provider.dart';
import 'player_queue_sheet.dart';
import 'track_actions_sheet.dart';
import 'vinyl_disc_widget.dart';
import 'widgets/home_wave_hero.dart' show currentTrackAccentProvider;
import 'widgets/transport_bounce_button.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  double? _dragProgress;
  bool _vinylMode = false;
  int _desktopSideTab = 0; // 0 = Очередь, 1 = Текст песни

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerProvider);
    final track = state.currentTrack;

    if (track == null) {
      return Scaffold(
        backgroundColor: const Color(0xFF0A0914),
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
        ),
        body: const Center(
          child: Text(
            'Ничего не играет',
            style: TextStyle(color: Colors.white60, fontSize: 15),
          ),
        ),
      );
    }

    final screenSize = MediaQuery.sizeOf(context);
    final screenWidth = screenSize.width;
    final screenHeight = screenSize.height;
    final isDesktopSplit = screenWidth >= 880;

    return PlayerKeyboardHandler(
      child: Scaffold(
        backgroundColor: const Color(0xFF090714),
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: true,
          leading: IconButton(
            icon: const Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 32,
              color: Colors.white,
            ),
            tooltip: 'Свернуть',
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'СЕЙЧАС ИГРАЕТ',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.4,
                  color: Colors.white54,
                ),
              ),
              const SizedBox(height: 3),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _SourceBadge(source: track.source),
                  if (track.isPreview) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFB74D).withValues(alpha: 0.20),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color:
                              const Color(0xFFFFB74D).withValues(alpha: 0.65),
                          width: 0.8,
                        ),
                      ),
                      child: const Text(
                        '30с превью',
                        style: TextStyle(
                          color: Color(0xFFFFCA6A),
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.more_horiz_rounded, color: Colors.white),
              tooltip: 'Ещё',
              onPressed: () => showTrackOptionsSheet(context, ref, track),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            // 1. Живой анимированный фон (обложка + перетекающие пятна + дыхание + виньетка)
            _PlayerAnimatedBackdrop(
              imageUrl: track.thumbnailUrl,
              accentColor: ref.watch(currentTrackAccentProvider),
              isPlaying: state.isPlaying,
            ),

            // 2. Основной контент (на десктопе — 2 колонки с живой очередью справа)
            SafeArea(
              child: isDesktopSplit
                  ? Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1080),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(28, 12, 28, 24),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                flex: 6,
                                child: SingleChildScrollView(
                                  child: _buildPlayerControlsColumn(
                                    context: context,
                                    track: track,
                                    state: state,
                                    artworkSize: screenHeight < 840 ? 248 : 292,
                                    showQueueButton: false,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 32),
                              Expanded(
                                flex: 5,
                                child: Container(
                                  height: 540,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.05),
                                    borderRadius: BorderRadius.circular(24),
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.10),
                                    ),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: const BorderRadius.all(
                                      Radius.circular(24),
                                    ),
                                    child: Column(
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            14,
                                            12,
                                            14,
                                            6,
                                          ),
                                          child: Container(
                                            padding: const EdgeInsets.all(3),
                                            decoration: BoxDecoration(
                                              color: Colors.white
                                                  .withValues(alpha: 0.06),
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                            ),
                                            child: Row(
                                              children: [
                                                _buildSideTabButton(
                                                  index: 0,
                                                  icon: Icons
                                                      .queue_music_rounded,
                                                  label: 'Очередь',
                                                ),
                                                _buildSideTabButton(
                                                  index: 1,
                                                  icon: Icons.lyrics_rounded,
                                                  label: 'Текст песни',
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        Expanded(
                                          child: AnimatedSwitcher(
                                            duration: const Duration(
                                              milliseconds: 220,
                                            ),
                                            child: _desktopSideTab == 0
                                                ? const PlayerQueuePanel(
                                                    key: ValueKey('side-queue'),
                                                  )
                                                : const PlayerLyricsPanel(
                                                    key:
                                                        ValueKey('side-lyrics'),
                                                  ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 440),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                          child: _buildPlayerControlsColumn(
                            context: context,
                            track: track,
                            state: state,
                            artworkSize: (screenWidth - 76).clamp(220.0, 310.0),
                            showQueueButton: true,
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlayerControlsColumn({
    required BuildContext context,
    required Track track,
    required PlayerState state,
    required double artworkSize,
    required bool showQueueButton,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Обложка с пружинным уменьшением на паузе (Apple Music style) или Винил
        AnimatedScale(
          scale: state.isPlaying ? 1.0 : 0.91,
          duration: const Duration(milliseconds: 360),
          curve: Curves.easeOutBack,
          child: Hero(
            tag: 'track_cover_${track.id}',
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              child: _vinylMode
                  ? VinylDiscWidget(
                      key: const ValueKey('vinyl'),
                      imageUrl: track.thumbnailUrl,
                      isPlaying: state.isPlaying,
                      size: artworkSize,
                    )
                  : _HeroArtworkCard(
                      key: const ValueKey('cover'),
                      imageUrl: track.thumbnailUrl,
                      isPlaying: state.isPlaying,
                      size: artworkSize,
                    ),
            ),
          ),
        ),

        const SizedBox(height: 14),

        // Переключатель стиля: Обложка / Винил
        _ArtworkModeToggle(
          vinylMode: _vinylMode,
          onChanged: (v) => setState(() => _vinylMode = v),
        ),

        const SizedBox(height: 22),

        // Название, исполнитель и лайк
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    track.artist,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.68),
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Consumer(
              builder: (ctx, cRef, _) {
                final isLiked = cRef.watch(
                  likedTracksProvider.select((s) => s.isTrackLiked(track)),
                );
                return Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    shape: BoxShape.circle,
                  ),
                  child: AnimatedLikeButton(
                    isLiked: isLiked,
                    iconSize: 24,
                    onPressed: () => cRef
                        .read(likedTracksProvider.notifier)
                        .toggleLike(track),
                  ),
                );
              },
            ),
          ],
        ),

        const SizedBox(height: 16),

        // Тактильный прогресс-бар и время (изолированный Consumer -> PlayerScreen НЕ ребилдится 5 раз/сек!)
        Consumer(
          builder: (ctx, cRef, _) {
            final livePos = cRef.watch(playerPositionProvider);
            final durMs = state.duration.inMilliseconds;
            final liveProgress = durMs > 0
                ? (livePos.inMilliseconds / durMs).clamp(0.0, 1.0)
                : 0.0;
            final eff = (_dragProgress ?? liveProgress).clamp(0.0, 1.0);
            final dispPos = _dragProgress != null
                ? Duration(milliseconds: (durMs * eff).round())
                : livePos;

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SliderTheme(
                  data: SliderThemeData(
                    trackHeight: 4,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6.5,
                      elevation: 3,
                    ),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 15),
                    thumbColor: Colors.white,
                    activeTrackColor: Colors.white,
                    inactiveTrackColor: Colors.white.withValues(alpha: 0.18),
                    overlayColor: Colors.white.withValues(alpha: 0.16),
                  ),
                  child: Slider(
                    value: eff,
                    onChangeStart: (v) => setState(() => _dragProgress = v),
                    onChanged: (v) => setState(() => _dragProgress = v),
                    onChangeEnd: (v) {
                      setState(() => _dragProgress = null);
                      if (durMs > 0) {
                        final newPos = Duration(
                          milliseconds: (durMs * v).round(),
                        );
                        cRef.read(playerProvider.notifier).seek(newPos);
                      }
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _formatDuration(dispPos),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        _formatDuration(state.duration),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),

        const SizedBox(height: 16),

        // Основные кнопки управления (Spotify / Apple Music rhythm)
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _ToggleControlIcon(
              icon: Icons.shuffle_rounded,
              isActive: state.isShuffled,
              tooltip: 'Перемешать',
              onPressed: () =>
                  ref.read(playerProvider.notifier).toggleShuffle(),
            ),
            TransportBounceButton(
              icon: Icons.skip_previous_rounded,
              size: 38,
              buttonSize: 52,
              color: Colors.white,
              tooltip: 'Предыдущий',
              onPressed: () => ref.read(playerProvider.notifier).skipPrevious(),
            ),
            // Главная белая кнопка Play/Pause
            GestureDetector(
              onTap: () => ref.read(playerProvider.notifier).togglePlayPause(),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.white.withValues(
                        alpha: state.isPlaying ? 0.28 : 0.14,
                      ),
                      blurRadius: 24,
                      spreadRadius: 1,
                    ),
                    BoxShadow(
                      color: const Color(0xFF7C4DFF).withValues(alpha: 0.35),
                      blurRadius: 28,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Center(
                  child: state.isLoading
                      ? const SizedBox(
                          width: 26,
                          height: 26,
                          child: CircularProgressIndicator(
                            color: Color(0xFF121022),
                            strokeWidth: 2.6,
                          ),
                        )
                      : Icon(
                          state.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: const Color(0xFF100E1E),
                          size: 38,
                        ),
                ),
              ),
            ),
            TransportBounceButton(
              icon: Icons.skip_next_rounded,
              size: 38,
              buttonSize: 52,
              color: Colors.white,
              tooltip: 'Следующий',
              onPressed: () => ref.read(playerProvider.notifier).skipNext(),
            ),
            _ToggleControlIcon(
              icon: state.loopMode == LoopMode.one
                  ? Icons.repeat_one_rounded
                  : Icons.repeat_rounded,
              isActive: state.loopMode != LoopMode.off,
              tooltip: 'Повтор',
              onPressed: () =>
                  ref.read(playerProvider.notifier).cycleLoopMode(),
            ),
          ],
        ),

        const SizedBox(height: 22),

        // Регулятор громкости
        LiquidGlassContainer(
          borderRadius: 16,
          blur: 14,
          opacity: 0.45,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          child: Row(
            children: [
              IconButton(
                icon: Icon(
                  state.volume == 0
                      ? Icons.volume_off_rounded
                      : state.volume < 0.5
                          ? Icons.volume_down_rounded
                          : Icons.volume_up_rounded,
                  color: state.volume == 0
                      ? Colors.white38
                      : Colors.white.withValues(alpha: 0.85),
                  size: 20,
                ),
                tooltip:
                    state.volume == 0 ? 'Включить звук (M)' : 'Выключить звук (M)',
                onPressed: () => ref.read(playerProvider.notifier).toggleMute(),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderThemeData(
                    trackHeight: 3,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 5.5),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 12),
                    thumbColor: Colors.white,
                    activeTrackColor: Colors.white.withValues(alpha: 0.9),
                    inactiveTrackColor: Colors.white.withValues(alpha: 0.16),
                  ),
                  child: Slider(
                    value: state.volume.clamp(0.0, 1.0),
                    onChanged: (val) =>
                        ref.read(playerProvider.notifier).setVolume(val),
                  ),
                ),
              ),
              SizedBox(
                width: 38,
                child: Text(
                  '${(state.volume * 100).round()}%',
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 11,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // На мобильных: 2 широкие стеклянные кнопки «Очередь» и «Текст песни» сверху,
        // а 4 кнопки действий ниже — чтобы ничего не слипалось на узких экранах!
        if (showQueueButton) ...[
          Row(
            children: [
              Expanded(
                child: _PrimaryPlayerTabPill(
                  icon: Icons.queue_music_rounded,
                  label: 'Очередь',
                  onTap: () => showPlayerQueueSheet(context),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _PrimaryPlayerTabPill(
                  icon: Icons.lyrics_rounded,
                  label: 'Текст песни',
                  onTap: () => showPlayerLyricsSheet(context),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
        ],

        // Нижняя панель быстрых действий (Telegram, Discord, Скачать, Поделиться)
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            Consumer(
              builder: (ctx, tRef, _) {
                final videoId = track.youtubeId ?? track.id;
                final isSending =
                    tRef.watch(telegramSendingIdsProvider).contains(videoId);
                final isSent =
                    tRef.watch(telegramSentIdsProvider).contains(videoId);
                return _QuickActionPill(
                  icon: isSent ? Icons.check_circle_rounded : Icons.telegram,
                  label: 'Telegram',
                  color: isSent
                      ? const Color(0xFF10B981)
                      : const Color(0xFF29B6F6),
                  isLoading: isSending,
                  onTap: isSending
                      ? null
                      : () => tRef
                          .read(telegramServiceProvider)
                          .sendTrackToTelegram(context, tRef, track),
                );
              },
            ),
            Consumer(
              builder: (ctx, dRef, _) {
                final videoId = DiscordService.trackKey(track);
                final isSending =
                    dRef.watch(discordSendingIdsProvider).contains(videoId);
                final isSent =
                    dRef.watch(discordSentIdsProvider).contains(videoId);
                return _QuickActionPill(
                  icon: isSent
                      ? Icons.check_circle_rounded
                      : Icons.headset_mic_rounded,
                  label: 'Discord',
                  color: isSent ? const Color(0xFF10B981) : kDiscordBlurple,
                  isLoading: isSending,
                  onTap: isSending
                      ? null
                      : () => dRef
                          .read(discordServiceProvider)
                          .playTrackWithUi(context, dRef, track),
                );
              },
            ),
            _QuickActionPill(
              icon: Icons.download_rounded,
              label: 'Скачать',
              onTap: () => downloadTrack(context, ref, track),
            ),
            _QuickActionPill(
              icon: Icons.ios_share_rounded,
              label: 'Поделиться',
              onTap: () => showShareTrackSheet(context, ref, track),
            ),
          ],
        ),

        // Жанры трека
        if (track.genres.isNotEmpty) ...[
          const SizedBox(height: 16),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: track.genres
                .take(3)
                .map(
                  (g) => Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                    child: Text(
                      g,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
        ],
      ],
    );
  }

  Widget _buildSideTabButton({
    required int index,
    required IconData icon,
    required String label,
  }) {
    final selected = _desktopSideTab == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _desktopSideTab = index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? Colors.white.withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? const Color(0xFF00E5FF) : Colors.white54,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: selected ? Colors.white : Colors.white60,
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

/// Анимированный фон плеера (Комбо: «живая» обложка + мягкое северное сияние).
/// Размытый слой изолирован в RepaintBoundary, чтобы GPU трансформировал его в 60 FPS.
class _PlayerAnimatedBackdrop extends StatefulWidget {
  final String? imageUrl;
  final Color accentColor;
  final bool isPlaying;

  const _PlayerAnimatedBackdrop({
    required this.imageUrl,
    required this.accentColor,
    required this.isPlaying,
  });

  @override
  State<_PlayerAnimatedBackdrop> createState() =>
      _PlayerAnimatedBackdropState();
}

class _PlayerAnimatedBackdropState extends State<_PlayerAnimatedBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  late Widget _orbPrimary;
  late Widget _orbSecondary;
  late Widget _orbTertiary;
  late Widget _orbBreathing;

  @override
  void initState() {
    super.initState();
    _rebuildOrbs(widget.accentColor);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 16),
    );
    if (widget.isPlaying) {
      _controller.repeat();
    }
  }

  /// Предсоздаём сферы сияния только при смене акцента (0 аллокаций Gradient/Shader на кадр).
  void _rebuildOrbs(Color base) {
    final hsv = HSVColor.fromColor(base);
    final primary = hsv
        .withSaturation((hsv.saturation * 1.35).clamp(0.62, 0.92))
        .withValue(0.95)
        .toColor();
    final secondary = hsv
        .withHue((hsv.hue + 48) % 360)
        .withSaturation((hsv.saturation * 1.25).clamp(0.55, 0.88))
        .withValue(0.92)
        .toColor();
    final tertiary = hsv
        .withHue((hsv.hue - 42 + 360) % 360)
        .withSaturation((hsv.saturation * 1.30).clamp(0.58, 0.90))
        .withValue(0.88)
        .toColor();

    _orbPrimary = RepaintBoundary(
      child: _StaticGlowOrb(
        size: 820,
        color: primary.withValues(alpha: 0.56),
      ),
    );
    _orbSecondary = RepaintBoundary(
      child: _StaticGlowOrb(
        size: 760,
        color: secondary.withValues(alpha: 0.46),
      ),
    );
    _orbTertiary = RepaintBoundary(
      child: _StaticGlowOrb(
        size: 680,
        color: tertiary.withValues(alpha: 0.40),
      ),
    );
    _orbBreathing = RepaintBoundary(
      child: _StaticGlowOrb(
        size: 780,
        color: primary.withValues(alpha: 0.48),
      ),
    );
  }

  @override
  void didUpdateWidget(covariant _PlayerAnimatedBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.accentColor != oldWidget.accentColor) {
      _rebuildOrbs(widget.accentColor);
    }
    if (widget.isPlaying != oldWidget.isPlaying) {
      if (widget.isPlaying) {
        if (!_controller.isAnimating) {
          _controller.repeat();
        }
      } else {
        if (_controller.isAnimating) {
          _controller.stop(canceled: false);
        }
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Статичный шелковистый блюр обложки: растеризуется ОДИН РАЗ при смене трека
    // (НЕ трансформируется каждый кадр, поэтому WebGL не плодит FBO-текстуры в памяти GPU).
    final staticBlurredArtwork =
        (widget.imageUrl != null && widget.imageUrl!.isNotEmpty)
            ? RepaintBoundary(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 650),
                  child: SizedBox.expand(
                    key: ValueKey(widget.imageUrl),
                    child: ImageFiltered(
                      imageFilter: ui.ImageFilter.blur(
                        sigmaX: kIsWeb ? 16 : 36,
                        sigmaY: kIsWeb ? 16 : 36,
                      ),
                      child: Opacity(
                        opacity: 0.42,
                        child: CachedNetworkImage(
                          imageUrl: widget.imageUrl!,
                          memCacheWidth: 160,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ),
                ),
              )
            : null;

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Глубокая ночная подложка
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF140F2B),
                  Color(0xFF0B0917),
                  Color(0xFF06050D),
                ],
              ),
            ),
          ),

          // 2. Шелковистый размытый фон обложки (статичный слой — 0 утечек GPU)
          if (staticBlurredArtwork != null)
            ClipRect(child: staticBlurredArtwork),

          // 3. Живые перетекающие цветовые пятна + заметное дыхание в центре
          ClipRect(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  final t = _controller.value * 2 * math.pi;
                  // Заметный цикл дыхания (~4с на вдох/выдох при цикле 16с)
                  final pulse = widget.isPlaying
                      ? (0.5 + 0.5 * math.sin(t * 4))
                      : 0.30;
                  final breatheScale = 0.82 + 0.38 * pulse;
                  final breatheOpacity = 0.42 + 0.54 * pulse;

                  return Stack(
                    children: [
                      // Пятно 1 (левая верхняя видимая зона)
                      Align(
                        alignment: const Alignment(-0.62, -0.42),
                        child: Transform.translate(
                          offset: Offset(
                            160 * math.cos(t),
                            110 * math.sin(t + 0.4),
                          ),
                          child: _orbPrimary,
                        ),
                      ),
                      // Пятно 2 (правая нижняя видимая зона)
                      Align(
                        alignment: const Alignment(0.62, 0.42),
                        child: Transform.translate(
                          offset: Offset(
                            150 * math.sin(t + 1.5),
                            115 * math.cos(t + 0.9),
                          ),
                          child: _orbSecondary,
                        ),
                      ),
                      // Пятно 3 (плавающий акцент между обложкой и очередью)
                      Align(
                        alignment: const Alignment(0.18, -0.22),
                        child: Transform.translate(
                          offset: Offset(
                            190 * math.cos(t * 2 + 2.2),
                            120 * math.sin(t + 2.6),
                          ),
                          child: _orbTertiary,
                        ),
                      ),
                      // Дышащее свечение за обложкой / центром
                      Align(
                        alignment: const Alignment(-0.22, -0.05),
                        child: Opacity(
                          opacity: breatheOpacity,
                          child: Transform.scale(
                            scale: breatheScale,
                            child: _orbBreathing,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),

          // 4. Лёгкий тёмный scrim — сохраняет читаемость, но не гасит цветовые пятна
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  const Color(0xFF090714).withValues(alpha: 0.18),
                  const Color(0xFF090714).withValues(alpha: 0.30),
                  const Color(0xFF080712).withValues(alpha: 0.68),
                ],
                stops: const [0.0, 0.50, 1.0],
              ),
            ),
          ),

          // 5. Мягкая радиальная виньетка по краям — собирает фокус на обложке и очереди
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0.0, -0.06),
                  radius: 1.22,
                  colors: [
                    Colors.transparent,
                    const Color(0xFF06040D).withValues(alpha: 0.18),
                    const Color(0xFF05040B).withValues(alpha: 0.62),
                  ],
                  stops: const [0.48, 0.80, 1.0],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StaticGlowOrb extends StatelessWidget {
  final double size;
  final Color color;

  const _StaticGlowOrb({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            color,
            color.withValues(alpha: color.a * 0.35),
            Colors.transparent,
          ],
          stops: const [0.0, 0.48, 1.0],
        ),
      ),
    );
  }
}

class _HeroArtworkCard extends StatelessWidget {
  final String? imageUrl;
  final bool isPlaying;
  final double size;

  const _HeroArtworkCard({
    super.key,
    required this.imageUrl,
    required this.isPlaying,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 360),
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isPlaying ? 0.62 : 0.42),
            blurRadius: isPlaying ? 38 : 20,
            spreadRadius: isPlaying ? 2 : 0,
            offset: Offset(0, isPlaying ? 18 : 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: imageUrl != null && imageUrl!.isNotEmpty
            ? CachedNetworkImage(
                imageUrl: imageUrl!,
                fit: BoxFit.cover,
                placeholder: (_, __) => _fallback(),
                errorWidget: (_, __, ___) => _fallback(),
              )
            : _fallback(),
      ),
    );
  }

  Widget _fallback() {
    return Container(
      color: const Color(0xFF18181F),
      child: const Icon(
        Icons.music_note_rounded,
        color: Colors.white24,
        size: 72,
      ),
    );
  }
}

class _ArtworkModeToggle extends StatelessWidget {
  final bool vinylMode;
  final ValueChanged<bool> onChanged;

  const _ArtworkModeToggle({
    required this.vinylMode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segment(
            label: 'Обложка',
            icon: Icons.album_outlined,
            selected: !vinylMode,
            onTap: () => onChanged(false),
          ),
          _segment(
            label: 'Винил',
            icon: Icons.motion_photos_on_rounded,
            selected: vinylMode,
            onTap: () => onChanged(true),
          ),
        ],
      ),
    );
  }

  Widget _segment({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? Colors.white.withValues(alpha: 0.18)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 13,
              color: selected ? Colors.white : Colors.white54,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : Colors.white54,
                fontSize: 11,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToggleControlIcon extends StatelessWidget {
  final IconData icon;
  final bool isActive;
  final String tooltip;
  final VoidCallback onPressed;

  const _ToggleControlIcon({
    required this.icon,
    required this.isActive,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: Icon(
            icon,
            color: isActive ? const Color(0xFF00E5FF) : Colors.white54,
            size: 22,
          ),
          tooltip: tooltip,
          onPressed: onPressed,
        ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: isActive ? 4 : 0,
          height: isActive ? 4 : 0,
          decoration: const BoxDecoration(
            color: Color(0xFF00E5FF),
            shape: BoxShape.circle,
          ),
        ),
      ],
    );
  }
}

class _PrimaryPlayerTabPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _PrimaryPlayerTabPill({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 44,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.12),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: Colors.white70),
              const SizedBox(width: 8),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? color;
  final bool isLoading;
  final VoidCallback? onTap;

  const _QuickActionPill({
    required this.icon,
    required this.label,
    this.color,
    this.isLoading = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveColor = color ?? Colors.white70;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.10),
                ),
              ),
              child: Center(
                child: isLoading
                    ? SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: effectiveColor,
                        ),
                      )
                    : Icon(icon, size: 20, color: effectiveColor),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white60,
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SourceBadge extends StatelessWidget {
  final String source;

  const _SourceBadge({required this.source});

  @override
  Widget build(BuildContext context) {
    final (bg, border, textColor, label, logoSource) = switch (source) {
      'soundcloud' => (
          const Color(0xFFFF5500).withValues(alpha: 0.22),
          const Color(0xFFFF5500).withValues(alpha: 0.55),
          const Color(0xFFFF7733),
          'SoundCloud',
          'soundcloud',
        ),
      'spotify' => (
          const Color(0xFF1DB954).withValues(alpha: 0.22),
          const Color(0xFF1DB954).withValues(alpha: 0.55),
          const Color(0xFF1ED760),
          'Spotify',
          'spotify',
        ),
      _ => (
          const Color(0xFFFF0000).withValues(alpha: 0.20),
          const Color(0xFFFF3333).withValues(alpha: 0.45),
          const Color(0xFFFF6666),
          'YouTube Music',
          'youtube',
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StreamingLogo(source: logoSource, size: 11),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: textColor,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
