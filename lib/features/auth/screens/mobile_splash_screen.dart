import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/services/auth_service.dart';
import 'login_screen.dart';

/// Нативная анимированная заставка MusicMatch для мобильного APK.
/// Также поддерживает интерактивный режим предпросмотра (`/#/splash?preview=1`),
/// чтобы можно было смотреть, замедлять (0.5x) и перематывать анимацию в браузере.
class MobileSplashScreen extends ConsumerStatefulWidget {
  final bool previewMode;

  const MobileSplashScreen({
    super.key,
    this.previewMode = false,
  });

  @override
  ConsumerState<MobileSplashScreen> createState() => _MobileSplashScreenState();
}

class _MobileSplashScreenState extends ConsumerState<MobileSplashScreen>
    with SingleTickerProviderStateMixin {
  static const _baseDurationMs = 2400;

  late final AnimationController _ctrl;
  bool _navigated = false;
  bool _slowMo = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: _baseDurationMs),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && !widget.previewMode) {
          _goNext();
        }
      });
    _ctrl.forward();
  }

  void _goNext() {
    if (_navigated || !mounted || widget.previewMode) return;
    _navigated = true;
    final isLoggedIn = ref.read(authUserProvider) != null;
    if (isLoggedIn) {
      context.go('/home');
    } else {
      context.go('/login?mode=register&fromSplash=1');
    }
  }

  void _replay() {
    _ctrl.duration = Duration(
      milliseconds: _slowMo ? _baseDurationMs * 2 : _baseDurationMs,
    );
    _ctrl.forward(from: 0);
  }

  void _toggleSlowMo() {
    setState(() => _slowMo = !_slowMo);
    final current = _ctrl.value;
    final wasAnimating = _ctrl.isAnimating;
    _ctrl.duration = Duration(
      milliseconds: _slowMo ? _baseDurationMs * 2 : _baseDurationMs,
    );
    if (wasAnimating) {
      _ctrl.forward(from: current);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stage = _buildSplashStage();

    if (!widget.previewMode) {
      return Scaffold(
        backgroundColor: const Color(0xFF09090D),
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _goNext,
          child: stage,
        ),
      );
    }

    // Режим предпросмотра для быстрой проверки в браузере (/#/splash?preview=1)
    final isDesktop = MediaQuery.sizeOf(context).width >= 600;
    return Scaffold(
      backgroundColor: const Color(0xFF050508),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.movie_filter_rounded,
                        color: Color(0xFF00E5FF),
                        size: 18,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Предпросмотр заставки APK',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: () => context.go('/login?mode=register'),
                    child: const Text(
                      'К регистрации →',
                      style: TextStyle(color: Color(0xFF00E5FF), fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: isDesktop
                    ? Container(
                        width: 375,
                        height: 740,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(38),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.18),
                            width: 3,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.65),
                              blurRadius: 36,
                              offset: const Offset(0, 14),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(35),
                          child: stage,
                        ),
                      )
                    : stage,
              ),
            ),
            _buildPreviewControls(),
          ],
        ),
      ),
    );
  }

  Widget _buildPreviewControls() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      decoration: BoxDecoration(
        color: const Color(0xFF0E1019),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: AnimatedBuilder(
            animation: _ctrl,
            builder: (_, __) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Text(
                        '${(_ctrl.value * 100).round()}%',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      Expanded(
                        child: Slider(
                          value: _ctrl.value,
                          activeColor: const Color(0xFF00E5FF),
                          inactiveColor: Colors.white12,
                          onChanged: (v) {
                            _ctrl.stop();
                            _ctrl.value = v;
                          },
                        ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed: _replay,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF7C4DFF),
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.replay_rounded, size: 17),
                        label: const Text('Повторить'),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: () {
                          if (_ctrl.isAnimating) {
                            _ctrl.stop();
                          } else if (_ctrl.value >= 0.99) {
                            _replay();
                          } else {
                            _ctrl.forward();
                          }
                          setState(() {});
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.2),
                          ),
                        ),
                        icon: Icon(
                          _ctrl.isAnimating
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 18,
                        ),
                        label: Text(_ctrl.isAnimating ? 'Пауза' : 'Пуск'),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton(
                        onPressed: _toggleSlowMo,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _slowMo
                              ? const Color(0xFF00E5FF)
                              : Colors.white70,
                          side: BorderSide(
                            color: _slowMo
                                ? const Color(0xFF00E5FF)
                                : Colors.white.withValues(alpha: 0.2),
                          ),
                        ),
                        child: Text(_slowMo ? '0.5×' : '1.0×'),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildSplashStage() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        final maxDiag = math.sqrt(w * w + h * h);

        return Container(
          color: const Color(0xFF09090D),
          child: AnimatedBuilder(
            animation: _ctrl,
            builder: (context, _) {
              final t = _ctrl.value;

              // 1. Появление иконки (0.00 -> 0.28)
              final iconIn = Curves.easeOutBack
                  .transform((t / 0.28).clamp(0.0, 1.0));

              // 2. Появление названия MusicMatch (0.14 -> 0.38)
              final titleIn = Curves.easeOutCubic
                  .transform(((t - 0.14) / 0.24).clamp(0.0, 1.0));

              // 3. Звуковые кольца вокруг логотипа (0.12 -> 0.56)
              final ringT = ((t - 0.12) / 0.44).clamp(0.0, 1.0);

              // 4. Уход текста перед сжатием (0.52 -> 0.64)
              final titleOut = Curves.easeInCubic
                  .transform(((t - 0.52) / 0.12).clamp(0.0, 1.0));
              final titleOpacity = (titleIn * (1.0 - titleOut)).clamp(0.0, 1.0);

              // 5. Плавный морфинг самой иконки в светящуюся точку (0.54 -> 0.72)
              final morphToDot = Curves.easeInOutCubic
                  .transform(((t - 0.54) / 0.18).clamp(0.0, 1.0));

              // 6. Круговой портал: точка раскрывается прямо в реальный экран регистрации (0.72 -> 1.00)
              final portal = Curves.easeInOutQuart
                  .transform(((t - 0.72) / 0.28).clamp(0.0, 1.0));

              final baseSize = 88.0 * iconIn.clamp(0.0, 1.15);
              final morphedSize = baseSize + (16.0 - baseSize) * morphToDot;
              final morphedRadius =
                  (26.0 * (1.0 - morphToDot)) + (morphedSize * 0.5 * morphToDot);
              final glyphOpacity = (1.0 - morphToDot * 1.5).clamp(0.0, 1.0);

              final revealRadius = portal * (maxDiag * 0.62);
              final ringEdgeOpacity = portal > 0
                  ? (1.0 - Curves.easeIn.transform(portal)).clamp(0.0, 1.0)
                  : 0.0;

              return Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _SplashBackdropPainter(
                        glowProgress: (1.0 - morphToDot * 0.45).clamp(0.0, 1.0),
                      ),
                    ),
                  ),

                  // Два мягких звуковых кольца вокруг логотипа
                  if (ringT > 0 && ringT < 1 && morphToDot < 0.5)
                    ...List.generate(2, (idx) {
                      final local =
                          ((ringT - idx * 0.22) / 0.78).clamp(0.0, 1.0);
                      if (local <= 0 || local >= 1) {
                        return const SizedBox.shrink();
                      }
                      final scale = 1.0 + local * 1.45;
                      final alpha = (1.0 - local) *
                          0.38 *
                          (1.0 - morphToDot * 2.0).clamp(0.0, 1.0);
                      return Center(
                        child: Transform.scale(
                          scale: scale,
                          child: Container(
                            width: 92,
                            height: 92,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: (idx == 0
                                        ? const Color(0xFF00E5FF)
                                        : const Color(0xFF7C4DFF))
                                    .withValues(alpha: alpha),
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                      );
                    }),

                  // Иконка 88×88 -> светящаяся точка 16×16 строго по центру тёмного фона
                  if (portal < 0.12)
                    Center(
                      child: Opacity(
                        opacity: (1.0 - portal / 0.12).clamp(0.0, 1.0),
                        child: Container(
                          width: morphedSize,
                          height: morphedSize,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(morphedRadius),
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Color(0xFF7C4DFF),
                                Color(0xFF00D4FF),
                                Color(0xFF1ED760),
                              ],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF00D4FF)
                                    .withValues(alpha: 0.34),
                                blurRadius: 24,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: glyphOpacity > 0.02
                              ? Center(
                                  child: Opacity(
                                    opacity: glyphOpacity,
                                    child: const Icon(
                                      Icons.graphic_eq_rounded,
                                      color: Colors.white,
                                      size: 46,
                                    ),
                                  ),
                                )
                              : null,
                        ),
                      ),
                    ),

                  // Название MusicMatch под иконкой (контрастно на тёмном обсидиане)
                  if (titleOpacity > 0.01)
                    Positioned(
                      top: h * 0.5 + 64,
                      left: 24,
                      right: 24,
                      child: Opacity(
                        opacity: titleOpacity,
                        child: Transform.translate(
                          offset: Offset(
                            0,
                            (1.0 - titleIn) * 14 + titleOut * 10,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                'MusicMatch',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 30,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -0.8,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'ТВОЯ МУЗЫКА И ВОЛНА',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.72),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 2.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // Реальный экран регистрации, раскрывающийся ИЗНУТРИ светящейся точки!
                  if (portal > 0.001)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ClipPath(
                          clipper: _CircularPortalClipper(radius: revealRadius),
                          child: const LoginScreen(
                            initialTab: 1,
                            skipEntranceAnimation: true,
                          ),
                        ),
                      ),
                    ),

                  // Тонкая неоновая кромка раскрывающегося портала
                  if (portal > 0.001 && ringEdgeOpacity > 0.02)
                    IgnorePointer(
                      child: CustomPaint(
                        painter: _PortalEdgeRingPainter(
                          radius: revealRadius,
                          opacity: ringEdgeOpacity,
                        ),
                        size: Size.infinite,
                      ),
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _SplashBackdropPainter extends CustomPainter {
  final double glowProgress;

  const _SplashBackdropPainter({required this.glowProgress});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFF7C4DFF).withValues(alpha: 0.16 * glowProgress),
          const Color(0xFF00E5FF).withValues(alpha: 0.06 * glowProgress),
          Colors.transparent,
        ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(
        Rect.fromCircle(center: center, radius: size.shortestSide * 0.65),
      );
    canvas.drawCircle(center, size.shortestSide * 0.65, paint);
  }

  @override
  bool shouldRepaint(covariant _SplashBackdropPainter oldDelegate) =>
      oldDelegate.glowProgress != glowProgress;
}

class _CircularPortalClipper extends CustomClipper<Path> {
  final double radius;

  const _CircularPortalClipper({required this.radius});

  @override
  Path getClip(Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    return Path()..addOval(Rect.fromCircle(center: center, radius: radius));
  }

  @override
  bool shouldReclip(covariant _CircularPortalClipper oldClipper) =>
      oldClipper.radius != radius;
}

class _PortalEdgeRingPainter extends CustomPainter {
  final double radius;
  final double opacity;

  const _PortalEdgeRingPainter({
    required this.radius,
    required this.opacity,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..shader = SweepGradient(
        colors: [
          const Color(0xFF7C4DFF).withValues(alpha: opacity * 0.9),
          const Color(0xFF00E5FF).withValues(alpha: opacity),
          const Color(0xFF1ED760).withValues(alpha: opacity * 0.85),
          const Color(0xFF7C4DFF).withValues(alpha: opacity * 0.9),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: math.max(radius, 1)));
    canvas.drawCircle(center, radius, paint);
  }

  @override
  bool shouldRepaint(covariant _PortalEdgeRingPainter oldDelegate) =>
      oldDelegate.radius != radius || oldDelegate.opacity != opacity;
}
