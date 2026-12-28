// ============================================================
// КОМПАКТНЫЙ МИНИ-ПЛЕЕР (Apple Music / Spotify / Tidal style)
// ============================================================

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart' show LoopMode;

import '../../../core/presentation/liquid_glass.dart';
import '../../../core/presentation/music_animations.dart';
import 'liked_tracks_provider.dart';
import 'player_provider.dart';
import 'player_queue_sheet.dart';
import 'widgets/transport_bounce_button.dart';

class MiniPlayerBar extends ConsumerStatefulWidget {
  final bool desktopDock;

  const MiniPlayerBar({super.key, this.desktopDock = false});

  @override
  ConsumerState<MiniPlayerBar> createState() => _MiniPlayerBarState();
}

class _MiniPlayerBarState extends ConsumerState<MiniPlayerBar> {
  double? _dragProgress;
  bool _isHoveringProgress = false;

  @override
  Widget build(BuildContext context) {
    final playerState = ref.watch(playerProvider);

    if (!playerState.hasTrack) return const SizedBox.shrink();

    final track = playerState.currentTrack!;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isWide = screenWidth >= 680;
    final showInlineVolume = screenWidth >= 820;
    final queueCount = playerState.queue.length;

    if (widget.desktopDock) {
      return _buildDesktopDock(
        context: context,
        playerState: playerState,
        queueCount: queueCount,
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(isWide ? 24 : 12, 0, isWide ? 24 : 12, 8),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isWide ? 820 : 520),
          child: LiquidGlassContainer(
            height: isWide ? 66 : 62,
            borderRadius: 20,
            blur: 22,
            opacity: 0.92,
            tintColor: const Color(0xFF101118),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.09),
              width: 1,
            ),
            shadows: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.45),
                blurRadius: 26,
                offset: const Offset(0, 10),
              ),
              BoxShadow(
                color: const Color(0xFF7C4DFF).withValues(
                  alpha: playerState.isPlaying ? 0.18 : 0.06,
                ),
                blurRadius: 22,
              ),
            ],
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                // Интерактивная полоска перемотки (изолирована через Consumer -> весь мини-плеер НЕ ребилдится 5 раз/сек!)
                Consumer(
                  builder: (ctx, cRef, _) {
                    final pos = cRef.watch(playerPositionProvider);
                    final durMs = playerState.duration.inMilliseconds;
                    final liveProgress = durMs > 0
                        ? (pos.inMilliseconds / durMs).clamp(0.0, 1.0)
                        : 0.0;
                    final eff = (_dragProgress ?? liveProgress).clamp(0.0, 1.0);
                    return _InteractiveMiniProgressBar(
                      progress: eff,
                      isActive: _isHoveringProgress || _dragProgress != null,
                      onHoverChanged: (hover) {
                        if (mounted) setState(() => _isHoveringProgress = hover);
                      },
                      onScrubStart: (p) {
                        setState(() => _dragProgress = p);
                      },
                      onScrubUpdate: (p) {
                        setState(() => _dragProgress = p);
                      },
                      onScrubEnd: (p) {
                        setState(() => _dragProgress = null);
                        if (durMs > 0) {
                          final target = Duration(
                            milliseconds: (durMs * p).round(),
                          );
                          cRef.read(playerProvider.notifier).seek(target);
                        }
                      },
                    );
                  },
                ),

                Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: isWide ? 14 : 10),
                    child: Row(
                      children: [
                        // Обложка + Название/Артист (нажатие открывает плеер, свайп переключает трек)
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => context.push('/player'),
                            onHorizontalDragEnd: (details) {
                              final v = details.primaryVelocity ?? 0;
                              if (v < -300) {
                                ref.read(playerProvider.notifier).skipNext();
                              } else if (v > 300) {
                                ref
                                    .read(playerProvider.notifier)
                                    .skipPrevious();
                              }
                            },
                            child: Row(
                              children: [
                                Hero(
                                  tag: 'track_cover_${track.id}',
                                  child: _MiniArtwork(
                                    imageUrl: track.thumbnailUrl,
                                    isPlaying: playerState.isPlaying,
                                    size: isWide ? 44 : 42,
                                  ),
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: TrackChangeSwitcher(
                                    trackKey: ValueKey('mini_${track.id}'),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          track.title,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: -0.1,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          track.artist,
                                          style: const TextStyle(
                                            color: Colors.white54,
                                            fontSize: 11.5,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        // Лайк
                        Consumer(
                          builder: (ctx, cRef, _) {
                            final isLiked = cRef.watch(
                              likedTracksProvider
                                  .select((s) => s.isTrackLiked(track)),
                            );
                            return AnimatedLikeButton(
                              isLiked: isLiked,
                              iconSize: 19,
                              onPressed: () => cRef
                                  .read(likedTracksProvider.notifier)
                                  .toggleLike(track),
                            );
                          },
                        ),

                        // Время трека (только на широких экранах — изолированный Consumer)
                        if (isWide) ...[
                          const SizedBox(width: 6),
                          Consumer(
                            builder: (ctx, cRef, _) {
                              final pos = cRef.watch(playerPositionProvider);
                              final disp = _dragProgress != null
                                  ? Duration(
                                      milliseconds: (playerState
                                                  .duration.inMilliseconds *
                                              _dragProgress!)
                                          .round(),
                                    )
                                  : pos;
                              return Text(
                                '${_formatDuration(disp)} / ${_formatDuration(playerState.duration)}',
                                style: const TextStyle(
                                  color: Colors.white54,
                                  fontSize: 11,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              );
                            },
                          ),
                          const SizedBox(width: 8),
                        ],

                        // Предыдущий трек (на широких экранах)
                        if (isWide)
                          TransportBounceButton(
                            icon: Icons.skip_previous_rounded,
                            size: 21,
                            buttonSize: 32,
                            color: Colors.white70,
                            tooltip: 'Предыдущий трек',
                            onPressed: () => ref
                                .read(playerProvider.notifier)
                                .skipPrevious(),
                          ),

                        const SizedBox(width: 4),

                        // Play / Pause (контрастная белая круглая кнопка в стиле Spotify / Apple Music)
                        _PlayPausePillButton(
                          isPlaying: playerState.isPlaying,
                          isLoading: playerState.isLoading,
                          onTap: () => ref
                              .read(playerProvider.notifier)
                              .togglePlayPause(),
                        ),

                        const SizedBox(width: 4),

                        // Следующий трек
                        TransportBounceButton(
                          icon: Icons.skip_next_rounded,
                          size: 22,
                          buttonSize: 32,
                          color: Colors.white70,
                          tooltip: 'Следующий трек',
                          onPressed: () =>
                              ref.read(playerProvider.notifier).skipNext(),
                        ),

                        // Кнопка очереди воспроизведения (на совсем узких телефонах <430px скрыта, чтобы название трека не сжималось)
                        if (screenWidth >= 430)
                          _QueueIconButton(
                            queueCount: queueCount,
                            onTap: () => showPlayerQueueSheet(context),
                          ),

                        // Громкость: на десктопе — встроенный компактный слайдер, на узких — по желанию в плеере
                        if (showInlineVolume) ...[
                          const SizedBox(width: 2),
                          IconButton(
                            iconSize: 18,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 28,
                              minHeight: 28,
                            ),
                            tooltip: playerState.volume == 0
                                ? 'Включить звук (M)'
                                : 'Выключить звук (M)',
                            icon: Icon(
                              playerState.volume == 0
                                  ? Icons.volume_off_rounded
                                  : playerState.volume < 0.5
                                      ? Icons.volume_down_rounded
                                      : Icons.volume_up_rounded,
                              color: playerState.volume == 0
                                  ? Colors.white38
                                  : Colors.white70,
                            ),
                            onPressed: () =>
                                ref.read(playerProvider.notifier).toggleMute(),
                          ),
                          SizedBox(
                            width: 72,
                            child: SliderTheme(
                              data: SliderThemeData(
                                trackHeight: 3,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 5,
                                ),
                                overlayShape: const RoundSliderOverlayShape(
                                  overlayRadius: 11,
                                ),
                                thumbColor: Colors.white,
                                activeTrackColor: const Color(0xFF00E5FF),
                                inactiveTrackColor:
                                    Colors.white.withValues(alpha: 0.14),
                              ),
                              child: Slider(
                                value: playerState.volume.clamp(0.0, 1.0),
                                onChanged: (v) => ref
                                    .read(playerProvider.notifier)
                                    .setVolume(v),
                              ),
                            ),
                          ),
                        ] else if (isWide) ...[
                          IconButton(
                            iconSize: 18,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 30,
                              minHeight: 30,
                            ),
                            icon: Icon(
                              playerState.volume == 0
                                  ? Icons.volume_off_rounded
                                  : playerState.volume < 0.5
                                      ? Icons.volume_down_rounded
                                      : Icons.volume_up_rounded,
                              color: playerState.volume == 0
                                  ? Colors.white38
                                  : Colors.white70,
                            ),
                            tooltip:
                                'Громкость (${(playerState.volume * 100).round()}%)',
                            onPressed: () => _showVolumeSheet(context, ref),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopDock({
    required BuildContext context,
    required PlayerState playerState,
    required int queueCount,
  }) {
    final track = playerState.currentTrack!;

    return Container(
      height: 78,
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFF0B0C11).withValues(alpha: 0.98),
        border: Border(
          top: BorderSide(
            color: Colors.white.withValues(alpha: 0.07),
            width: 1,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.55),
            blurRadius: 24,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: Column(
        children: [
          Consumer(
            builder: (ctx, cRef, _) {
              final pos = cRef.watch(playerPositionProvider);
              final durMs = playerState.duration.inMilliseconds;
              final liveProgress = durMs > 0
                  ? (pos.inMilliseconds / durMs).clamp(0.0, 1.0)
                  : 0.0;
              final eff = (_dragProgress ?? liveProgress).clamp(0.0, 1.0);
              return _InteractiveMiniProgressBar(
                progress: eff,
                isActive: _isHoveringProgress || _dragProgress != null,
                topBorderRadius: 0,
                onHoverChanged: (hover) {
                  if (mounted) setState(() => _isHoveringProgress = hover);
                },
                onScrubStart: (p) => setState(() => _dragProgress = p),
                onScrubUpdate: (p) => setState(() => _dragProgress = p),
                onScrubEnd: (p) {
                  setState(() => _dragProgress = null);
                  if (durMs > 0) {
                    final target = Duration(
                      milliseconds: (durMs * p).round(),
                    );
                    cRef.read(playerProvider.notifier).seek(target);
                  }
                },
              );
            },
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  // 1. Левая зона: обложка + название + лайк (компактно, как в Spotify)
                  Expanded(
                    flex: 4,
                    child: Row(
                      children: [
                        Flexible(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => context.push('/player'),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Hero(
                                  tag: 'track_cover_${track.id}',
                                  child: _MiniArtwork(
                                    imageUrl: track.thumbnailUrl,
                                    isPlaying: playerState.isPlaying,
                                    size: 48,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Flexible(
                                  child: TrackChangeSwitcher(
                                    trackKey: ValueKey('dock_${track.id}'),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          track.title,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        const SizedBox(height: 2),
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
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Consumer(
                          builder: (ctx, cRef, _) {
                            final isLiked = cRef.watch(
                              likedTracksProvider
                                  .select((s) => s.isTrackLiked(track)),
                            );
                            return AnimatedLikeButton(
                              isLiked: isLiked,
                              iconSize: 20,
                              onPressed: () => cRef
                                  .read(likedTracksProvider.notifier)
                                  .toggleLike(track),
                            );
                          },
                        ),
                      ],
                    ),
                  ),

                  // 2. Центральная зона: транспорт + время
                  Expanded(
                    flex: 4,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              iconSize: 18,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                              tooltip: 'Перемешать',
                              icon: Icon(
                                Icons.shuffle_rounded,
                                color: playerState.isShuffled
                                    ? const Color(0xFF00E5FF)
                                    : Colors.white54,
                              ),
                              onPressed: () => ref
                                  .read(playerProvider.notifier)
                                  .toggleShuffle(),
                            ),
                            const SizedBox(width: 4),
                            TransportBounceButton(
                              icon: Icons.skip_previous_rounded,
                              size: 24,
                              buttonSize: 34,
                              color: Colors.white,
                              tooltip: 'Предыдущий трек',
                              onPressed: () => ref
                                  .read(playerProvider.notifier)
                                  .skipPrevious(),
                            ),
                            const SizedBox(width: 8),
                            _PlayPausePillButton(
                              isPlaying: playerState.isPlaying,
                              isLoading: playerState.isLoading,
                              size: 38,
                              onTap: () => ref
                                  .read(playerProvider.notifier)
                                  .togglePlayPause(),
                            ),
                            const SizedBox(width: 8),
                            TransportBounceButton(
                              icon: Icons.skip_next_rounded,
                              size: 24,
                              buttonSize: 34,
                              color: Colors.white,
                              tooltip: 'Следующий трек',
                              onPressed: () => ref
                                  .read(playerProvider.notifier)
                                  .skipNext(),
                            ),
                            const SizedBox(width: 4),
                            IconButton(
                              iconSize: 18,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                              tooltip: 'Повтор',
                              icon: Icon(
                                playerState.loopMode == LoopMode.one
                                    ? Icons.repeat_one_rounded
                                    : Icons.repeat_rounded,
                                color: playerState.loopMode != LoopMode.off
                                    ? const Color(0xFF00E5FF)
                                    : Colors.white54,
                              ),
                              onPressed: () => ref
                                  .read(playerProvider.notifier)
                                  .cycleLoopMode(),
                            ),
                          ],
                        ),
                        const SizedBox(height: 1),
                        Consumer(
                          builder: (ctx, cRef, _) {
                            final pos = cRef.watch(playerPositionProvider);
                            final disp = _dragProgress != null
                                ? Duration(
                                    milliseconds: (playerState
                                                .duration.inMilliseconds *
                                            _dragProgress!)
                                        .round(),
                                  )
                                : pos;
                            return Text(
                              '${_formatDuration(disp)} / ${_formatDuration(playerState.duration)}',
                              style: const TextStyle(
                                color: Colors.white54,
                                fontSize: 10.5,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),

                  // 3. Правая зона: очередь + громкость + развернуть
                  Expanded(
                    flex: 3,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        _QueueIconButton(
                          queueCount: queueCount,
                          onTap: () => showPlayerQueueSheet(context),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          iconSize: 19,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 30,
                            minHeight: 30,
                          ),
                          tooltip: playerState.volume == 0
                              ? 'Включить звук (M)'
                              : 'Выключить звук (M)',
                          icon: Icon(
                            playerState.volume == 0
                                ? Icons.volume_off_rounded
                                : playerState.volume < 0.5
                                    ? Icons.volume_down_rounded
                                    : Icons.volume_up_rounded,
                            color: playerState.volume == 0
                                ? Colors.white38
                                : Colors.white70,
                          ),
                          onPressed: () =>
                              ref.read(playerProvider.notifier).toggleMute(),
                        ),
                        SizedBox(
                          width: 92,
                          child: SliderTheme(
                            data: SliderThemeData(
                              trackHeight: 3,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 5,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 11,
                              ),
                              thumbColor: Colors.white,
                              activeTrackColor: const Color(0xFF00E5FF),
                              inactiveTrackColor:
                                  Colors.white.withValues(alpha: 0.15),
                            ),
                            child: Slider(
                              value: playerState.volume.clamp(0.0, 1.0),
                              onChanged: (v) => ref
                                  .read(playerProvider.notifier)
                                  .setVolume(v),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          iconSize: 18,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          tooltip: 'Открыть полноэкранный плеер',
                          icon: const Icon(
                            Icons.open_in_full_rounded,
                            color: Colors.white70,
                          ),
                          onPressed: () => context.push('/player'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  void _showVolumeSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      backgroundColor: const Color(0xFF1A182E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Consumer(builder: (context, ref, _) {
          final state = ref.watch(playerProvider);
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Громкость музыки',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      '${(state.volume * 100).round()}%',
                      style: const TextStyle(
                        color: Color(0xFF00E5FF),
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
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
                            : const Color(0xFF00E5FF),
                      ),
                      onPressed: () =>
                          ref.read(playerProvider.notifier).toggleMute(),
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: const SliderThemeData(
                          trackHeight: 3.5,
                          thumbShape:
                              RoundSliderThumbShape(enabledThumbRadius: 7),
                          thumbColor: Colors.white,
                          activeTrackColor: Color(0xFF00E5FF),
                          inactiveTrackColor: Colors.white12,
                        ),
                        child: Slider(
                          value: state.volume.clamp(0.0, 1.0),
                          onChanged: (v) =>
                              ref.read(playerProvider.notifier).setVolume(v),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        });
      },
    );
  }
}

class _InteractiveMiniProgressBar extends StatelessWidget {
  final double progress;
  final bool isActive;
  final double topBorderRadius;
  final ValueChanged<bool> onHoverChanged;
  final ValueChanged<double> onScrubStart;
  final ValueChanged<double> onScrubUpdate;
  final ValueChanged<double> onScrubEnd;

  const _InteractiveMiniProgressBar({
    required this.progress,
    required this.isActive,
    this.topBorderRadius = 20,
    required this.onHoverChanged,
    required this.onScrubStart,
    required this.onScrubUpdate,
    required this.onScrubEnd,
  });

  double _fractionFor(double dx, double width) {
    if (width <= 0) return 0.0;
    return (dx / width).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onHoverChanged(true),
      onExit: (_) => onHoverChanged(false),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final barHeight = isActive ? 5.0 : 3.0;
          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTapDown: (d) => onScrubEnd(_fractionFor(d.localPosition.dx, width)),
            onHorizontalDragStart: (d) =>
                onScrubStart(_fractionFor(d.localPosition.dx, width)),
            onHorizontalDragUpdate: (d) =>
                onScrubUpdate(_fractionFor(d.localPosition.dx, width)),
            onHorizontalDragEnd: (_) => onScrubEnd(progress),
            child: SizedBox(
              height: 10,
              width: width,
              child: Align(
                alignment: Alignment.topCenter,
                child: ClipRRect(
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(topBorderRadius),
                  ),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    height: barHeight,
                    width: width,
                    color: Colors.white.withValues(alpha: 0.08),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: progress.clamp(0.0, 1.0),
                        child: Container(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Color(0xFF7C4DFF),
                                Color(0xFF00E5FF),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _MiniArtwork extends StatelessWidget {
  final String? imageUrl;
  final bool isPlaying;
  final double size;

  const _MiniArtwork({
    required this.imageUrl,
    required this.isPlaying,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 280),
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        boxShadow: [
          BoxShadow(
            color: (isPlaying ? const Color(0xFF7C4DFF) : Colors.black)
                .withValues(alpha: isPlaying ? 0.38 : 0.32),
            blurRadius: isPlaying ? 12 : 6,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: imageUrl != null &&
                (imageUrl!.startsWith('https://') ||
                    imageUrl!.startsWith('http://'))
            ? CachedNetworkImage(
                imageUrl: imageUrl!,
                memCacheWidth: (size * 2).round(),
                memCacheHeight: (size * 2).round(),
                fadeInDuration: const Duration(milliseconds: 120),
                fit: BoxFit.cover,
                placeholder: (_, __) => _placeholder(),
                errorWidget: (_, __, ___) => _placeholder(),
              )
            : _placeholder(),
      ),
    );
  }

  Widget _placeholder() {
    return Container(
      color: const Color(0xFF211E38),
      child: const Icon(
        Icons.music_note_rounded,
        color: Colors.white38,
        size: 20,
      ),
    );
  }
}

class _PlayPausePillButton extends StatelessWidget {
  final bool isPlaying;
  final bool isLoading;
  final double size;
  final VoidCallback onTap;

  const _PlayPausePillButton({
    required this.isPlaying,
    required this.isLoading,
    this.size = 34,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: const CircleBorder(),
      elevation: 4,
      shadowColor: const Color(0xFF7C4DFF).withValues(alpha: 0.45),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: size,
          height: size,
          child: Center(
            child: isLoading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFF141226),
                    ),
                  )
                : MorphingPlayPauseIcon(
                    isPlaying: isPlaying,
                    color: const Color(0xFF121022),
                    size: size * 0.62,
                  ),
          ),
        ),
      ),
    );
  }
}

class _QueueIconButton extends StatelessWidget {
  final int queueCount;
  final VoidCallback onTap;

  const _QueueIconButton({
    required this.queueCount,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      iconSize: 20,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      tooltip: queueCount > 1 ? 'Очередь ($queueCount)' : 'Очередь',
      onPressed: onTap,
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          const Icon(
            Icons.queue_music_rounded,
            color: Colors.white70,
          ),
          if (queueCount > 1)
            Positioned(
              right: -5,
              top: -4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 3.5, vertical: 0.5),
                decoration: BoxDecoration(
                  color: const Color(0xFF7C4DFF),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  queueCount > 9 ? '9+' : '$queueCount',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
