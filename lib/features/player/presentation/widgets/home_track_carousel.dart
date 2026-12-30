part of '../home_screen.dart';

// -----------------------------------------------------------
// Обёртка для горизонтальных списков: кнопки < и > при переполнении
// -----------------------------------------------------------
class _HorizontalScrollControls extends StatefulWidget {
  final Widget Function(ScrollController controller) builder;
  final double arrowTop;
  final double arrowSize;

  const _HorizontalScrollControls({
    required this.builder,
    this.arrowTop = 38,
    this.arrowSize = 32,
  });

  @override
  State<_HorizontalScrollControls> createState() =>
      _HorizontalScrollControlsState();
}

class _HorizontalScrollControlsState extends State<_HorizontalScrollControls> {
  final ScrollController _controller = ScrollController();
  bool _canScrollLeft = false;
  bool _canScrollRight = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_updateArrows);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateArrows());
  }

  @override
  void dispose() {
    _controller.removeListener(_updateArrows);
    _controller.dispose();
    super.dispose();
  }

  void _updateArrows() {
    if (!mounted || !_controller.hasClients) return;
    final pos = _controller.position;
    final left = pos.pixels > 4;
    final right = pos.pixels < pos.maxScrollExtent - 4;
    if (left != _canScrollLeft || right != _canScrollRight) {
      setState(() {
        _canScrollLeft = left;
        _canScrollRight = right;
      });
    }
  }

  void _scrollBy(double delta) {
    if (!_controller.hasClients) return;
    final pos = _controller.position;
    final target = (pos.pixels + delta).clamp(0.0, pos.maxScrollExtent);
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _updateArrows());
        return false;
      },
      child: Stack(
        children: [
          widget.builder(_controller),
          if (_canScrollLeft)
            Positioned(
              left: 6,
              top: widget.arrowTop,
              child: _ScrollArrowButton(
                icon: Icons.chevron_left_rounded,
                size: widget.arrowSize,
                onTap: () => _scrollBy(-300),
              ),
            ),
          if (_canScrollRight)
            Positioned(
              right: 6,
              top: widget.arrowTop,
              child: _ScrollArrowButton(
                icon: Icons.chevron_right_rounded,
                size: widget.arrowSize,
                onTap: () => _scrollBy(300),
              ),
            ),
        ],
      ),
    );
  }
}

class _ScrollArrowButton extends StatelessWidget {
  final IconData icon;
  final double size;
  final VoidCallback onTap;

  const _ScrollArrowButton({
    required this.icon,
    required this.size,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xE6141418),
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
              width: 1,
            ),
          ),
          child: Icon(
            icon,
            color: Colors.white,
            size: size * 0.65,
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------
// Чистый горизонтальный список обложек (Apple Music / Spotify style)
// -----------------------------------------------------------
class _HorizontalTrackList extends ConsumerWidget {
  final List<Track> tracks;

  const _HorizontalTrackList({required this.tracks});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SizedBox(
      height: 204,
      child: _HorizontalScrollControls(
        arrowTop: 60,
        arrowSize: 32,
        builder: (controller) => ListView.builder(
          controller: controller,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: tracks.length,
          itemBuilder: (context, index) => _HoverTrackCard(
            track: tracks[index],
            queue: tracks,
          ),
        ),
      ),
    );
  }
}

class _HoverTrackCard extends ConsumerStatefulWidget {
  final Track track;
  final List<Track> queue;

  const _HoverTrackCard({
    required this.track,
    required this.queue,
  });

  @override
  ConsumerState<_HoverTrackCard> createState() => _HoverTrackCardState();
}

class _HoverTrackCardState extends ConsumerState<_HoverTrackCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final isCurrent = ref.watch(
      playerProvider.select((s) => s.currentTrack?.id == track.id),
    );
    final isPlayingCurrent = isCurrent &&
        ref.watch(playerProvider.select((s) => s.isPlaying));
    final showPlay = _hovered || isCurrent;
    final hasArt = track.thumbnailUrl != null &&
        (track.thumbnailUrl!.startsWith('https://') ||
            track.thumbnailUrl!.startsWith('http://'));

    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: () => ref
              .read(playerProvider.notifier)
              .play(track, queue: widget.queue),
          onLongPress: () => showTrackOptionsSheet(context, ref, track),
          child: SizedBox(
            width: 148,
            child: Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      children: [
                        () {
                          final isLetterboxedYtThumb = hasArt &&
                              (track.thumbnailUrl!.contains('i.ytimg.com/vi/') ||
                                  track.thumbnailUrl!.contains('img.youtube.com/vi/')) &&
                              !track.thumbnailUrl!.contains('maxresdefault');
                          final img = hasArt
                              ? CachedNetworkImage(
                                  imageUrl: track.thumbnailUrl!,
                                  width: 134,
                                  height: 134,
                                  memCacheWidth: 268,
                                  memCacheHeight: 268,
                                  fit: BoxFit.cover,
                                  errorWidget: (_, __, ___) => _artFallback(),
                                )
                              : _artFallback();
                          return isLetterboxedYtThumb
                              ? Transform.scale(scale: 1.36, child: img)
                              : img;
                        }(),
                        if (track.isPreview)
                          Positioned(
                            left: 6,
                            bottom: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                '30с',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        // Кнопка Play появляется только по наведению или на текущем треке
                        Positioned(
                          right: 8,
                          bottom: 8,
                          child: AnimatedOpacity(
                            opacity: showPlay ? 1.0 : 0.0,
                            duration: const Duration(milliseconds: 160),
                            child: AnimatedScale(
                              scale: showPlay ? 1.0 : 0.85,
                              duration: const Duration(milliseconds: 160),
                              child: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white,
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.35),
                                      blurRadius: 8,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: Icon(
                                  isPlayingCurrent
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  color: const Color(0xFF0A0A0D),
                                  size: 20,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 9),
                  Text(
                    track.title,
                    style: TextStyle(
                      color: isCurrent ? Colors.white : Colors.white.withValues(alpha: 0.94),
                      fontSize: 13,
                      fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
                      letterSpacing: -0.1,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      _PlatformBadge(source: track.source, isMini: true),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          track.artist,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.5),
                            fontSize: 11.5,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _artFallback() {
    return Container(
      width: 134,
      height: 134,
      color: const Color(0xFF18181F),
      child: Icon(
        Icons.music_note_rounded,
        color: Colors.white.withValues(alpha: 0.28),
        size: 30,
      ),
    );
  }
}

// -----------------------------------------------------------
// Чистая строка трека в вертикальной ленте
// -----------------------------------------------------------
class _TrackTile extends ConsumerWidget {
  final Track track;
  final List<Track>? queue;

  const _TrackTile({required this.track, this.queue});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isCurrentTrack = ref.watch(
      playerProvider.select((s) => s.currentTrack?.id == track.id),
    );
    final isPlayingCurrent = isCurrentTrack &&
        ref.watch(playerProvider.select((s) => s.isPlaying));
    final isCompact = ref.watch(compactListsProvider);
    final artSize = isCompact ? 38.0 : 46.0;
    final hasArt = track.thumbnailUrl != null &&
        (track.thumbnailUrl!.startsWith('https://') ||
            track.thumbnailUrl!.startsWith('http://'));

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => ref.read(playerProvider.notifier).play(track, queue: queue),
        onLongPress: () => showTrackOptionsSheet(context, ref, track),
        hoverColor: Colors.white.withValues(alpha: 0.045),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: 16,
            vertical: isCompact ? 4 : 8,
          ),
          color: isCurrentTrack
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.transparent,
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(isCompact ? 6 : 8),
                child: hasArt
                    ? CachedNetworkImage(
                        imageUrl: track.thumbnailUrl!,
                        width: artSize,
                        height: artSize,
                        memCacheWidth: 92,
                        memCacheHeight: 92,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => _rowFallback(artSize),
                      )
                    : _rowFallback(artSize),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      style: TextStyle(
                        color: isCurrentTrack
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.92),
                        fontWeight:
                            isCurrentTrack ? FontWeight.w700 : FontWeight.w500,
                        fontSize: 13.5,
                        letterSpacing: -0.1,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        _PlatformBadge(source: track.source),
                        Expanded(
                          child: Text(
                            track.artist,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.48),
                              fontSize: 11.5,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (isCurrentTrack) ...[
                MiniEqualizerBars(isPlaying: isPlayingCurrent, size: 14),
                const SizedBox(width: 10),
              ],
              Text(
                _formatDuration(track.duration),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.36),
                  fontSize: 11.5,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 4),
              Consumer(
                builder: (ctx, cRef, _) {
                  final isLiked = cRef.watch(
                    likedTracksProvider.select((s) => s.isTrackLiked(track)),
                  );
                  return AnimatedLikeButton(
                    isLiked: isLiked,
                    iconSize: 18,
                    onPressed: () =>
                        cRef.read(likedTracksProvider.notifier).toggleLike(track),
                  );
                },
              ),
              IconButton(
                iconSize: 18,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                icon: Icon(
                  Icons.more_horiz_rounded,
                  color: Colors.white.withValues(alpha: 0.45),
                ),
                onPressed: () => showTrackOptionsSheet(context, ref, track),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rowFallback(double size) {
    return Container(
      width: size,
      height: size,
      color: const Color(0xFF18181F),
      child: Icon(
        Icons.music_note_rounded,
        color: Colors.white.withValues(alpha: 0.28),
        size: size * 0.44,
      ),
    );
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

class _RetryTracksWidget extends StatefulWidget {
  final VoidCallback onRetry;
  const _RetryTracksWidget({required this.onRetry});

  @override
  State<_RetryTracksWidget> createState() => _RetryTracksWidgetState();
}

class _RetryTracksWidgetState extends State<_RetryTracksWidget> {
  static DateTime? _lastAutoRetry;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    // Автоматически повторяем попытку не чаще раза в 15 секунд, чтобы избежать бесконечного цикла
    if (_lastAutoRetry == null || now.difference(_lastAutoRetry!).inSeconds >= 15) {
      _lastAutoRetry = now;
      Future.delayed(const Duration(milliseconds: 2500), () {
        if (mounted) widget.onRetry();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
      child: Center(
        child: TextButton.icon(
          onPressed: widget.onRetry,
          style: TextButton.styleFrom(
            foregroundColor: Colors.white70,
            backgroundColor: Colors.white.withValues(alpha: 0.06),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          icon: const Icon(Icons.refresh_rounded, size: 16),
          label: const Text(
            'Подключение к каталогу… Обновить',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
          ),
        ),
      ),
    );
  }
}
