import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Плавный переливающийся shimmer-блок для скелетонов загрузки
class ShimmerSkeletonBox extends StatefulWidget {
  final double? width;
  final double height;
  final double borderRadius;

  const ShimmerSkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.borderRadius = 10,
  });

  @override
  State<ShimmerSkeletonBox> createState() => _ShimmerSkeletonBoxState();
}

class _ShimmerSkeletonBoxState extends State<ShimmerSkeletonBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1350),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          final shift = (_ctrl.value * 2.4) - 1.2;
          return Container(
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.borderRadius),
              gradient: LinearGradient(
                begin: Alignment(shift - 0.8, -0.2),
                end: Alignment(shift + 0.8, 0.2),
                colors: [
                  Colors.white.withValues(alpha: 0.05),
                  const Color(0xFF7C4DFF).withValues(alpha: 0.16),
                  const Color(0xFF00E5FF).withValues(alpha: 0.12),
                  Colors.white.withValues(alpha: 0.05),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Скелетон горизонтальной ленты карточек
class HomeHorizontalFeedSkeleton extends StatelessWidget {
  const HomeHorizontalFeedSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 152,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: 5,
        itemBuilder: (_, __) => Container(
          width: 108,
          margin: const EdgeInsets.symmetric(horizontal: 4),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ShimmerSkeletonBox(width: 108, height: 108, borderRadius: 10),
              SizedBox(height: 6),
              ShimmerSkeletonBox(width: 88, height: 11, borderRadius: 4),
              SizedBox(height: 4),
              ShimmerSkeletonBox(width: 60, height: 10, borderRadius: 4),
            ],
          ),
        ),
      ),
    );
  }
}

/// Скелетон вертикального списка треков
class HomeVerticalFeedSkeleton extends StatelessWidget {
  final int count;
  const HomeVerticalFeedSkeleton({super.key, this.count = 6});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: List.generate(
        count,
        (_) => const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 7),
          child: Row(
            children: [
              ShimmerSkeletonBox(width: 44, height: 44, borderRadius: 8),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ShimmerSkeletonBox(width: 170, height: 13, borderRadius: 5),
                    SizedBox(height: 6),
                    ShimmerSkeletonBox(width: 110, height: 10, borderRadius: 4),
                  ],
                ),
              ),
              SizedBox(width: 12),
              ShimmerSkeletonBox(width: 34, height: 12, borderRadius: 4),
            ],
          ),
        ),
      ),
    );
  }
}

/// Живой мини-эквалайзер для текущего играющего трека
class MiniEqualizerBars extends StatefulWidget {
  final bool isPlaying;
  final double size;

  const MiniEqualizerBars({
    super.key,
    this.isPlaying = true,
    this.size = 16,
  });

  @override
  State<MiniEqualizerBars> createState() => _MiniEqualizerBarsState();
}

class _MiniEqualizerBarsState extends State<MiniEqualizerBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    if (widget.isPlaying) _ctrl.repeat();
  }

  @override
  void didUpdateWidget(covariant MiniEqualizerBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_ctrl.isAnimating) {
      _ctrl.repeat();
    } else if (!widget.isPlaying && _ctrl.isAnimating) {
      _ctrl.stop();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, __) {
          final t = _ctrl.value * 2 * math.pi;
          final h1 = widget.isPlaying ? (0.35 + 0.65 * (0.5 + 0.5 * math.sin(t))) : 0.35;
          final h2 = widget.isPlaying ? (0.35 + 0.65 * (0.5 + 0.5 * math.sin(t + 1.8))) : 0.65;
          final h3 = widget.isPlaying ? (0.35 + 0.65 * (0.5 + 0.5 * math.sin(t + 3.4))) : 0.45;
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _bar(h1, const Color(0xFF7C4DFF)),
              _bar(h2, const Color(0xFF00E5FF)),
              _bar(h3, const Color(0xFFFF4081)),
            ],
          );
        },
      ),
    );
  }

  Widget _bar(double factor, Color color) {
    return Container(
      width: (widget.size / 5).clamp(2.0, 4.0),
      height: (widget.size * factor).clamp(3.0, widget.size),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

/// Пружинистая кнопка лайка с неоновой вспышкой-кольцом
class AnimatedLikeButton extends StatefulWidget {
  final bool isLiked;
  final double iconSize;
  final VoidCallback onPressed;
  final String? tooltip;
  final Color inactiveColor;

  const AnimatedLikeButton({
    super.key,
    required this.isLiked,
    required this.onPressed,
    this.iconSize = 20,
    this.tooltip,
    this.inactiveColor = Colors.white54,
  });

  @override
  State<AnimatedLikeButton> createState() => _AnimatedLikeButtonState();
}

class _AnimatedLikeButtonState extends State<AnimatedLikeButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scale;
  late final Animation<double> _ring;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _scale = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.38), weight: 40),
      TweenSequenceItem(tween: Tween(begin: 1.38, end: 0.92), weight: 30),
      TweenSequenceItem(tween: Tween(begin: 0.92, end: 1.0), weight: 30),
    ]).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOut));
    _ring = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
  }

  @override
  void didUpdateWidget(covariant AnimatedLikeButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isLiked && widget.isLiked) {
      _ctrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      iconSize: widget.iconSize,
      padding: const EdgeInsets.symmetric(horizontal: 2),
      constraints: BoxConstraints(
        minWidth: widget.iconSize + 10,
        minHeight: widget.iconSize + 10,
      ),
      style: IconButton.styleFrom(
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        hoverColor: Colors.white.withValues(alpha: 0.06),
      ),
      tooltip: widget.tooltip ?? (widget.isLiked ? 'Убрать из любимых' : 'Нравится'),
      onPressed: () {
        _ctrl.forward(from: 0);
        widget.onPressed();
      },
      icon: SizedBox(
        width: widget.iconSize,
        height: widget.iconSize,
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (_, __) {
            return Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                if (_ctrl.isAnimating && widget.isLiked)
                  IgnorePointer(
                    child: Opacity(
                      opacity: (1.0 - _ring.value).clamp(0.0, 1.0),
                      child: Transform.scale(
                        scale: 1.0 + _ring.value * 0.75,
                        child: Container(
                          width: widget.iconSize,
                          height: widget.iconSize,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.pinkAccent,
                              width: 1.6 * (1.0 - _ring.value) + 0.2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Transform.scale(
                  scale: _ctrl.isAnimating ? _scale.value : 1.0,
                  child: Icon(
                    widget.isLiked ? Icons.favorite : Icons.favorite_border,
                    size: widget.iconSize,
                    color: widget.isLiked ? Colors.pinkAccent : widget.inactiveColor,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Неоновый музыкальный радар для экрана ожидания в Знакомствах
class DiscoverRadarLoader extends StatefulWidget {
  final String label;
  const DiscoverRadarLoader({
    super.key,
    this.label = 'Ищем анкеты со схожим музыкальным вкусом...',
  });

  @override
  State<DiscoverRadarLoader> createState() => _DiscoverRadarLoaderState();
}

class _DiscoverRadarLoaderState extends State<DiscoverRadarLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          width: 132,
          height: 132,
          child: AnimatedBuilder(
            animation: _ctrl,
            builder: (_, __) {
              return Stack(
                alignment: Alignment.center,
                children: [
                  for (final offset in [0.0, 0.33, 0.66])
                    _radarRing((_ctrl.value + offset) % 1.0),
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        colors: [Color(0xFFFF4081), Color(0xFF7C4DFF)],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFFF4081).withValues(alpha: 0.45),
                          blurRadius: 18,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: const Icon(Icons.favorite, color: Colors.white, size: 24),
                  ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 14),
        Text(
          widget.label,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
      ],
    );
  }

  Widget _radarRing(double progress) {
    final size = 52.0 + progress * 78.0;
    final opacity = (1.0 - progress).clamp(0.0, 1.0) * 0.65;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: Color.lerp(
            const Color(0xFFFF4081),
            const Color(0xFF00E5FF),
            progress,
          )!
              .withValues(alpha: opacity),
          width: 2,
        ),
      ),
    );
  }
}

/// Три прыгающие с пульсом и масштабированием точки статуса «печатает...» в чате
class TypingDotsIndicator extends StatefulWidget {
  final Color color;
  final double dotSize;
  const TypingDotsIndicator({
    super.key,
    this.color = const Color(0xFF00E5FF),
    this.dotSize = 5.0,
  });

  @override
  State<TypingDotsIndicator> createState() => _TypingDotsIndicatorState();
}

class _TypingDotsIndicatorState extends State<TypingDotsIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            final phase = (_ctrl.value * 2 * math.pi) - i * 0.9;
            final wave = math.max(0.0, math.sin(phase));
            final dy = -3.2 * wave;
            final scale = 0.8 + 0.4 * wave;
            final alpha = 0.45 + 0.55 * wave;
            return Transform.translate(
              offset: Offset(0, dy),
              child: Transform.scale(
                scale: scale,
                child: Container(
                  width: widget.dotSize,
                  height: widget.dotSize,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    color: widget.color.withValues(alpha: alpha),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: widget.color.withValues(alpha: 0.45 * wave),
                        blurRadius: 6,
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        );
      },
    );
  }
}

/// Анимированный пузырь в списке сообщений «MusicMatch Bot печатает...»
class BotTypingBubble extends StatefulWidget {
  final bool isBot;
  final String peerName;

  const BotTypingBubble({
    super.key,
    required this.isBot,
    required this.peerName,
  });

  @override
  State<BotTypingBubble> createState() => _BotTypingBubbleState();
}

class _BotTypingBubbleState extends State<BotTypingBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _glowCtrl;

  @override
  void initState() {
    super.initState();
    _glowCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _glowCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.isBot ? const Color(0xFF00E5FF) : const Color(0xFF7C4DFF);
    return Align(
      alignment: Alignment.centerLeft,
      child: AnimatedBuilder(
        animation: _glowCtrl,
        builder: (_, child) {
          final pulse = 0.22 + 0.35 * _glowCtrl.value;
          return Container(
            margin: const EdgeInsets.only(top: 4, bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  const Color(0xFF1A182D),
                  accent.withValues(alpha: 0.10 + 0.06 * _glowCtrl.value),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(18),
                topRight: Radius.circular(18),
                bottomRight: Radius.circular(18),
                bottomLeft: Radius.circular(4),
              ),
              border: Border.all(
                color: accent.withValues(alpha: pulse),
                width: 1.1,
              ),
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: 0.12 * _glowCtrl.value),
                  blurRadius: 14,
                  spreadRadius: 1,
                ),
              ],
            ),
            child: child,
          );
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.isBot) ...[
              const Icon(Icons.auto_awesome, size: 15, color: Color(0xFF00E5FF)),
              const SizedBox(width: 7),
            ],
            Text(
              widget.isBot ? 'MusicMatch Bot печатает' : '${widget.peerName} печатает',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.85),
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(width: 8),
            TypingDotsIndicator(color: accent, dotSize: 6.0),
          ],
        ),
      ),
    );
  }
}

/// Плавное появление сообщений в чате (slide + fade)
class AnimatedMessageEntrance extends StatelessWidget {
  final Widget child;
  final bool isMe;

  const AnimatedMessageEntrance({
    super.key,
    required this.child,
    required this.isMe,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (_, value, c) {
        return Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset((isMe ? 14 : -14) * (1 - value), 6 * (1 - value)),
            child: c,
          ),
        );
      },
      child: child,
    );
  }
}

/// Тактильный микро-отскок при нажатии на кнопки и карточки
class TapScaleButton extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;

  const TapScaleButton({
    super.key,
    required this.child,
    required this.onTap,
  });

  @override
  State<TapScaleButton> createState() => _TapScaleButtonState();
}

class _TapScaleButtonState extends State<TapScaleButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) {
        setState(() => _pressed = false);
        widget.onTap();
      },
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.91 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Плавный морфинг иконки Play ↔ Pause (AnimatedIcons.play_pause)
class MorphingPlayPauseIcon extends StatefulWidget {
  final bool isPlaying;
  final double size;
  final Color color;

  const MorphingPlayPauseIcon({
    super.key,
    required this.isPlaying,
    this.size = 24,
    this.color = Colors.white,
  });

  @override
  State<MorphingPlayPauseIcon> createState() => _MorphingPlayPauseIconState();
}

class _MorphingPlayPauseIconState extends State<MorphingPlayPauseIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: widget.isPlaying ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant MorphingPlayPauseIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying != oldWidget.isPlaying) {
      if (widget.isPlaying) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedIcon(
      icon: AnimatedIcons.play_pause,
      progress: CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic),
      size: widget.size,
      color: widget.color,
    );
  }
}

/// Одноразовое мягкое каскадное появление плиток и секций (Transform + Opacity)
class StaggeredReveal extends StatefulWidget {
  final Widget child;
  final int index;
  final int stepMs;
  final double offsetY;

  const StaggeredReveal({
    super.key,
    required this.child,
    this.index = 0,
    this.stepMs = 40,
    this.offsetY = 12,
  });

  @override
  State<StaggeredReveal> createState() => _StaggeredRevealState();
}

class _StaggeredRevealState extends State<StaggeredReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<double> _dy;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );
    final curved = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    _opacity = curved;
    _dy = Tween<double>(begin: widget.offsetY, end: 0).animate(curved);

    final delay = (widget.index * widget.stepMs).clamp(0, 280);
    if (delay == 0) {
      _ctrl.forward();
    } else {
      Future<void>.delayed(Duration(milliseconds: delay), () {
        if (mounted) _ctrl.forward();
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, child) => Opacity(
        opacity: _opacity.value,
        child: Transform.translate(
          offset: Offset(0, _dy.value),
          child: child,
        ),
      ),
      child: widget.child,
    );
  }
}

/// Плавная смена метаданных/обложки трека без наложения и скачков ширины.
class TrackChangeSwitcher extends StatelessWidget {
  final Key trackKey;
  final Widget child;

  const TrackChangeSwitcher({
    super.key,
    required this.trackKey,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ClipRect(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeOut,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment: Alignment.centerLeft,
            fit: StackFit.passthrough,
            children: [
              for (final prev in previousChildren)
                IgnorePointer(child: prev),
              if (currentChild != null) currentChild,
            ],
          ),
          transitionBuilder: (widget, anim) => FadeTransition(
            opacity: anim,
            child: widget,
          ),
          child: KeyedSubtree(key: trackKey, child: child),
        ),
      ),
    );
  }
}
