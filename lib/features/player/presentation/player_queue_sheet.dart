// ============================================================
// ОЧЕРЕДЬ ВОСПРОИЗВЕДЕНИЯ (Bottom Sheet + Desktop Panel)
// ============================================================

import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart' show LoopMode;

import '../../../core/domain/track.dart';
import 'player_provider.dart';

/// Открывает шторку очереди воспроизведения поверх навигации.
void showPlayerQueueSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final maxHeight = MediaQuery.sizeOf(ctx).height * 0.72;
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
              const Expanded(
                child: PlayerQueuePanel(isSheet: true),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Панель очереди воспроизведения (используется и в шторке, и в desktop-плеере).
class PlayerQueuePanel extends ConsumerWidget {
  final bool isSheet;

  const PlayerQueuePanel({super.key, this.isSheet = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerProvider);
    final currentTrack = state.currentTrack;
    final queue = state.queue;

    final currentIdx = currentTrack == null
        ? -1
        : queue.indexWhere((t) => t.id == currentTrack.id);

    final hasUpNext = currentIdx >= 0 && currentIdx < queue.length - 1;
    final effectiveQueue =
        queue.isEmpty && currentTrack != null ? [currentTrack] : queue;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Заголовок + быстрые кнопки
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 12, 10),
          child: Row(
            children: [
              const Icon(
                Icons.queue_music_rounded,
                color: Color(0xFF00E5FF),
                size: 20,
              ),
              const SizedBox(width: 8),
              const Text(
                'Очередь',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${effectiveQueue.length}',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Spacer(),
              // Переключатель бесконечного автопродолжения («Радио по треку»)
              Tooltip(
                message: state.autoRadio
                    ? 'Радио по треку вкл. — в конце очереди подберутся похожие'
                    : 'Включить автопродолжение очереди («Радио»)',
                child: InkWell(
                  onTap: () =>
                      ref.read(playerProvider.notifier).toggleAutoRadio(),
                  borderRadius: BorderRadius.circular(999),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: state.autoRadio
                          ? const Color(0xFF00E5FF).withValues(alpha: 0.16)
                          : Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: state.autoRadio
                            ? const Color(0xFF00E5FF).withValues(alpha: 0.55)
                            : Colors.white.withValues(alpha: 0.10),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.all_inclusive_rounded,
                          size: 14,
                          color: state.autoRadio
                              ? const Color(0xFF00E5FF)
                              : Colors.white54,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Радио',
                          style: TextStyle(
                            color: state.autoRadio
                                ? const Color(0xFF00E5FF)
                                : Colors.white54,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 2),
              IconButton(
                tooltip: 'Перемешать',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.shuffle_rounded,
                  size: 19,
                  color: state.isShuffled
                      ? const Color(0xFF00E5FF)
                      : Colors.white54,
                ),
                onPressed: () =>
                    ref.read(playerProvider.notifier).toggleShuffle(),
              ),
              IconButton(
                tooltip: 'Повтор',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  state.loopMode == LoopMode.one
                      ? Icons.repeat_one_rounded
                      : Icons.repeat_rounded,
                  size: 19,
                  color: state.loopMode != LoopMode.off
                      ? const Color(0xFF00E5FF)
                      : Colors.white54,
                ),
                onPressed: () =>
                    ref.read(playerProvider.notifier).cycleLoopMode(),
              ),
              if (hasUpNext)
                TextButton(
                  onPressed: () =>
                      ref.read(playerProvider.notifier).clearUpNext(),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white54,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 32),
                  ),
                  child: const Text(
                    'Очистить',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
            ],
          ),
        ),

        Divider(height: 1, color: Colors.white.withValues(alpha: 0.07)),

        Expanded(
          child: effectiveQueue.isEmpty
              ? const Center(
                  child: Text(
                    'Очередь пуста',
                    style: TextStyle(color: Colors.white54, fontSize: 13),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
                  itemCount:
                      effectiveQueue.length + (state.isFetchingRadio ? 1 : 0),
                  itemBuilder: (context, idx) {
                    if (idx >= effectiveQueue.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFF00E5FF),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Радио подбирает похожие треки…',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.55),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      );
                    }
                    final track = effectiveQueue[idx];
                    final isCurrent = currentTrack?.id == track.id;
                    final isPlayed = currentIdx >= 0 && idx < currentIdx;

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: _QueueTrackTile(
                        index: idx + 1,
                        track: track,
                        isCurrent: isCurrent,
                        isPlayed: isPlayed,
                        isPlaying: state.isPlaying,
                        onTap: () {
                          if (isCurrent) {
                            ref
                                .read(playerProvider.notifier)
                                .togglePlayPause();
                          } else {
                            ref
                                .read(playerProvider.notifier)
                                .playFromQueue(idx);
                          }
                        },
                        onRemove: (!isCurrent && queue.length > 1)
                            ? () => ref
                                .read(playerProvider.notifier)
                                .removeFromQueue(idx)
                            : null,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _QueueTrackTile extends StatelessWidget {
  final int index;
  final Track track;
  final bool isCurrent;
  final bool isPlayed;
  final bool isPlaying;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  const _QueueTrackTile({
    required this.index,
    required this.track,
    required this.isCurrent,
    required this.isPlayed,
    required this.isPlaying,
    required this.onTap,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isCurrent
          ? const Color(0xFF7C4DFF).withValues(alpha: 0.16)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        hoverColor: Colors.white.withValues(alpha: 0.06),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: isCurrent
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: const Color(0xFF7C4DFF).withValues(alpha: 0.45),
                  ),
                )
              : null,
          child: Row(
            children: [
              // Номер трека в очереди
              SizedBox(
                width: 22,
                child: Text(
                  '$index',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: isCurrent
                        ? const Color(0xFF00E5FF)
                        : isPlayed
                            ? Colors.white30
                            : Colors.white54,
                    fontSize: 11.5,
                    fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 8),

              // Обложка
              ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: SizedBox(
                  width: 42,
                  height: 42,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (track.thumbnailUrl != null &&
                          track.thumbnailUrl!.isNotEmpty)
                        CachedNetworkImage(
                          imageUrl: track.thumbnailUrl!,
                          memCacheWidth: 84,
                          memCacheHeight: 84,
                          fadeInDuration: const Duration(milliseconds: 100),
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => _coverFallback(),
                        )
                      else
                        _coverFallback(),
                      if (isCurrent)
                        Container(
                          color: Colors.black.withValues(alpha: 0.48),
                          child: Center(
                            child: isPlaying
                                ? const _AnimatedEqualizerBars()
                                : const Icon(
                                    Icons.pause_rounded,
                                    color: Color(0xFF00E5FF),
                                    size: 20,
                                  ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),

              // Название и артист
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      style: TextStyle(
                        color: isCurrent
                            ? const Color(0xFF00E5FF)
                            : isPlayed
                                ? Colors.white.withValues(alpha: 0.72)
                                : Colors.white,
                        fontSize: 13.5,
                        fontWeight:
                            isCurrent ? FontWeight.w700 : FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      track.artist,
                      style: TextStyle(
                        color: isPlayed ? Colors.white38 : Colors.white54,
                        fontSize: 11.5,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),

              if (onRemove != null)
                IconButton(
                  icon: const Icon(
                    Icons.close_rounded,
                    color: Colors.white38,
                    size: 18,
                  ),
                  tooltip: 'Убрать из очереди',
                  visualDensity: VisualDensity.compact,
                  onPressed: onRemove,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _coverFallback() {
    return Container(
      color: const Color(0xFF1F1D36),
      child: const Icon(Icons.music_note_rounded, color: Colors.white30, size: 20),
    );
  }
}

/// Плавная медленная анимация полосок эквалайзера поверх обложки активного трека.
class _AnimatedEqualizerBars extends StatefulWidget {
  const _AnimatedEqualizerBars();

  @override
  State<_AnimatedEqualizerBars> createState() => _AnimatedEqualizerBarsState();
}

class _AnimatedEqualizerBarsState extends State<_AnimatedEqualizerBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1700),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const phases = [0.0, 1.5, 3.1, 4.6];
    const minH = 4.0;
    const maxH = 17.0;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value * 2 * math.pi;
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: List.generate(phases.length, (i) {
            final wave = 0.5 + 0.5 * math.sin(t + phases[i]);
            final height = minH + (maxH - minH) * wave;
            return Container(
              width: 2.8,
              height: height,
              margin: const EdgeInsets.symmetric(horizontal: 1.4),
              decoration: BoxDecoration(
                color: Colors.white70,
                borderRadius: BorderRadius.circular(2),
              ),
            );
          }),
        );
      },
    );
  }
}
