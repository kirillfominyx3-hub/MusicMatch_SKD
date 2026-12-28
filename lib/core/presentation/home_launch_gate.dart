import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/auth_service.dart';

class HomeLaunchState {
  /// Whether the post-login verification curtain is active for the current session.
  final bool gateActive;

  /// True once HomeScreen confirms all initial sections settled + post-frame laid out.
  final bool menuReportedReady;

  /// True when both [menuReportedReady] is true AND the minimum visual beat completed.
  final bool revealStarted;

  /// True once the exit fade animation has finished and the overlay can unmount.
  final bool dismissed;

  const HomeLaunchState({
    this.gateActive = true,
    this.menuReportedReady = false,
    this.revealStarted = false,
    this.dismissed = false,
  });

  HomeLaunchState copyWith({
    bool? gateActive,
    bool? menuReportedReady,
    bool? revealStarted,
    bool? dismissed,
  }) {
    return HomeLaunchState(
      gateActive: gateActive ?? this.gateActive,
      menuReportedReady: menuReportedReady ?? this.menuReportedReady,
      revealStarted: revealStarted ?? this.revealStarted,
      dismissed: dismissed ?? this.dismissed,
    );
  }
}

class HomeLaunchGateNotifier extends StateNotifier<HomeLaunchState> {
  static const Duration minShowcaseBeat = Duration(milliseconds: 700);
  static const Duration maxWaitTimeout = Duration(seconds: 6);

  bool _minBeatElapsed = false;
  bool _menuReady = false;
  Timer? _minBeatTimer;
  Timer? _safetyTimer;

  HomeLaunchGateNotifier() : super(const HomeLaunchState());

  void _cancelTimers() {
    _minBeatTimer?.cancel();
    _minBeatTimer = null;
    _safetyTimer?.cancel();
    _safetyTimer = null;
  }

  /// Arms the post-auth reveal gate on login/registration or logout.
  void armGate() {
    _cancelTimers();
    _minBeatElapsed = false;
    _menuReady = false;
    state = const HomeLaunchState();
  }

  /// Starts the wait window when entering /home.
  void startVerificationWindow() {
    if (!state.gateActive || state.dismissed || state.revealStarted) return;
    if (_minBeatTimer != null || _safetyTimer != null) return;

    _minBeatElapsed = false;
    _minBeatTimer = Timer(minShowcaseBeat, () {
      _minBeatElapsed = true;
      _tryStartReveal();
    });

    // Safety fallback so poor/offline networks never trap the user on the loader.
    _safetyTimer = Timer(maxWaitTimeout, () {
      if (!_menuReady) {
        markMenuReady();
      }
    });
  }

  /// Called once by HomeScreen when all feeds settle and first frame renders.
  /// Avoids intermediate widget rebuilds so the overlay animation stays locked at 60+ FPS.
  void markMenuReady() {
    if (!state.gateActive || state.dismissed || _menuReady) return;
    _menuReady = true;
    state = state.copyWith(menuReportedReady: true);
    _tryStartReveal();
  }

  /// Skips the gate immediately on non-Home deep links.
  void skipGate() {
    _cancelTimers();
    _menuReady = true;
    state = state.copyWith(
      gateActive: false,
      menuReportedReady: true,
      revealStarted: true,
      dismissed: true,
    );
  }

  void markDismissed() {
    _cancelTimers();
    if (!state.dismissed) {
      state = state.copyWith(dismissed: true, revealStarted: true);
    }
  }

  void _tryStartReveal() {
    if (_menuReady && _minBeatElapsed && !state.revealStarted) {
      _cancelTimers();
      state = state.copyWith(
        menuReportedReady: true,
        revealStarted: true,
      );
    }
  }

  @override
  void dispose() {
    _cancelTimers();
    super.dispose();
  }
}

final homeLaunchGateProvider =
    StateNotifierProvider<HomeLaunchGateNotifier, HomeLaunchState>((ref) {
  final notifier = HomeLaunchGateNotifier();
  String? lastUserId = ref.read(authUserProvider)?.userId;

  ref.listen<AuthUser?>(authUserProvider, (prev, next) {
    final nextId = next?.userId;
    if (next == null) {
      lastUserId = null;
      notifier.armGate();
    } else if (lastUserId != nextId) {
      lastUserId = nextId;
      notifier.armGate();
    }
  });

  return notifier;
});

/// Standalone GPU-friendly sonic orbital launch overlay.
/// Visual motion is completely decoupled from data-loading state updates
/// so frame pacing stays silky-smooth until [revealStarted] turns true.
class HomeLaunchOverlay extends StatefulWidget {
  final bool revealStarted;
  final VoidCallback onExitComplete;

  const HomeLaunchOverlay({
    super.key,
    required this.revealStarted,
    required this.onExitComplete,
  });

  @override
  State<HomeLaunchOverlay> createState() => _HomeLaunchOverlayState();
}

class _HomeLaunchOverlayState extends State<HomeLaunchOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _loopCtrl;
  late final AnimationController _exitCtrl;
  bool _exiting = false;

  @override
  void initState() {
    super.initState();
    _loopCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat();

    _exitCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 480),
    );
    _exitCtrl.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        widget.onExitComplete();
      }
    });

    if (widget.revealStarted) {
      _triggerExit();
    }
  }

  @override
  void didUpdateWidget(covariant HomeLaunchOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revealStarted && !_exiting) {
      _triggerExit();
    }
  }

  void _triggerExit() {
    if (_exiting) return;
    _exiting = true;
    _exitCtrl.forward();
  }

  @override
  void dispose() {
    _loopCtrl.dispose();
    _exitCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final exitAnim = CurvedAnimation(
      parent: _exitCtrl,
      curve: Curves.easeInOutCubic,
    );

    return IgnorePointer(
      ignoring: _exiting || widget.revealStarted,
      child: AnimatedBuilder(
        animation: exitAnim,
        builder: (context, child) {
          final opacity = (1.0 - exitAnim.value).clamp(0.0, 1.0);
          final scale = 1.0 + 0.045 * exitAnim.value;
          return Opacity(
            opacity: opacity,
            child: Transform.scale(scale: scale, child: child),
          );
        },
        child: Container(
          color: const Color(0xFF0A0A0D),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    RepaintBoundary(
                      child: AnimatedBuilder(
                        animation: _loopCtrl,
                        builder: (_, __) => CustomPaint(
                          size: const Size(220, 220),
                          painter: _SonicOrbitPainter(_loopCtrl.value),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'MusicMatch',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 25,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Твой музыкальный мир',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.60),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 18),
                    RepaintBoundary(
                      child: AnimatedBuilder(
                        animation: _loopCtrl,
                        builder: (_, __) => CustomPaint(
                          size: const Size(164, 4),
                          painter: _HorizonShimmerPainter(_loopCtrl.value),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pure geometric orbital gyroscope + circular equalizer spectrum + sonar ripples.
/// All motion loops seamlessly at integer harmonics of 2*pi across t in [0..1],
/// with zero blur-filter shaders for steady 60+ FPS on Flutter Web CanvasKit.
class _SonicOrbitPainter extends CustomPainter {
  final double t;

  const _SonicOrbitPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    const twoPi = math.pi * 2;
    final primaryAngle = t * twoPi;
    final reverseAngle = -t * twoPi * 2;

    // 1. Soft radial aurora bloom (fast GPU gradient, no MaskFilter.blur)
    final glowRadius = 96.0 + 10.0 * math.sin(primaryAngle * 2);
    final bloomPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFF7C4DFF).withValues(alpha: 0.30),
          const Color(0xFF00E5FF).withValues(alpha: 0.14),
          const Color(0xFF1ED760).withValues(alpha: 0.04),
          Colors.transparent,
        ],
        stops: const [0.0, 0.45, 0.72, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: glowRadius));
    canvas.drawCircle(center, glowRadius, bloomPaint);

    // 2. Two continuous outward sonar ripples
    for (int w = 0; w < 2; w++) {
      final phase = (t * 2 + w * 0.5) % 1.0;
      final rippleRadius = 38.0 + phase * 68.0;
      final rippleAlpha = math.pow(1.0 - phase, 2.0) * 0.34;
      final ripplePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = (w == 0 ? const Color(0xFF00E5FF) : const Color(0xFF7C4DFF))
            .withValues(alpha: rippleAlpha.toDouble());
      canvas.drawCircle(center, rippleRadius, ripplePaint);
    }

    // 3. Outer precision orbital dial ticks (36 crisp marks slowly rotating)
    const tickCount = 36;
    const dialRadius = 92.0;
    final tickPaint = Paint()
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < tickCount; i++) {
      final a = (i / tickCount) * twoPi + primaryAngle * 0.5;
      final isAccent = i % 3 == 0;
      final len = isAccent ? 6.0 : 3.0;
      tickPaint.color = Colors.white.withValues(alpha: isAccent ? 0.35 : 0.14);
      final p1 = Offset(
        center.dx + math.cos(a) * dialRadius,
        center.dy + math.sin(a) * dialRadius,
      );
      final p2 = Offset(
        center.dx + math.cos(a) * (dialRadius + len),
        center.dy + math.sin(a) * (dialRadius + len),
      );
      canvas.drawLine(p1, p2, tickPaint);
    }

    // 4. Outer counter-rotating gradient orbital arc + orbiting photon dot
    final outerRect = Rect.fromCircle(center: center, radius: 78);
    final outerArcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        transform: GradientRotation(reverseAngle),
        colors: [
          Colors.transparent,
          const Color(0xFFFF4D9D).withValues(alpha: 0.75),
          const Color(0xFF7C4DFF),
          const Color(0xFF00E5FF),
        ],
        stops: const [0.0, 0.3, 0.7, 1.0],
      ).createShader(outerRect);
    canvas.drawArc(
      outerRect,
      reverseAngle,
      math.pi * 1.15,
      false,
      outerArcPaint,
    );

    final outerDotAngle = reverseAngle + math.pi * 1.15;
    final outerDotPos = Offset(
      center.dx + math.cos(outerDotAngle) * 78,
      center.dy + math.sin(outerDotAngle) * 78,
    );
    canvas.drawCircle(
      outerDotPos,
      3.5,
      Paint()..color = const Color(0xFF00E5FF),
    );

    // 5. 32-bar harmonic circular audio equalizer halo
    const barCount = 32;
    const innerSpectrumR = 46.0;
    final barPaint = Paint()
      ..strokeWidth = 2.8
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i < barCount; i++) {
      final theta = (i / barCount) * twoPi;
      final wave = 0.5 +
          0.32 * math.sin(theta * 3 - primaryAngle * 3) +
          0.18 * math.cos(theta * 5 + primaryAngle * 2);
      final barLen = 5.0 + wave * 15.0;
      final colorT = (i / barCount + t) % 1.0;
      final color = Color.lerp(
        Color.lerp(
          const Color(0xFF7C4DFF),
          const Color(0xFF00E5FF),
          (math.sin(colorT * twoPi) + 1) / 2,
        ),
        const Color(0xFF1ED760),
        (math.cos(colorT * twoPi) + 1) / 4,
      )!;
      barPaint.color = color.withValues(alpha: 0.88);
      final pStart = Offset(
        center.dx + math.cos(theta) * innerSpectrumR,
        center.dy + math.sin(theta) * innerSpectrumR,
      );
      final pEnd = Offset(
        center.dx + math.cos(theta) * (innerSpectrumR + barLen),
        center.dy + math.sin(theta) * (innerSpectrumR + barLen),
      );
      canvas.drawLine(pStart, pEnd, barPaint);
    }

    // 6. Inner fast gyroscope ring
    final innerRect = Rect.fromCircle(center: center, radius: 40);
    final innerArcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        transform: GradientRotation(primaryAngle * 2),
        colors: [
          Colors.transparent,
          const Color(0xFF1ED760).withValues(alpha: 0.85),
          const Color(0xFF00E5FF),
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(innerRect);
    canvas.drawArc(
      innerRect,
      primaryAngle * 2,
      math.pi * 1.35,
      false,
      innerArcPaint,
    );

    // 7. Central sonic core disc (breathing scale)
    final coreRadius = 31.0 + 1.5 * math.sin(primaryAngle * 2);
    final coreRect = Rect.fromCircle(center: center, radius: coreRadius);
    canvas.drawCircle(
      center,
      coreRadius,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF7C4DFF),
            Color(0xFF00C2FF),
            Color(0xFF1ED760),
          ],
        ).createShader(coreRect),
    );

    // Subtle specular rim highlight
    canvas.drawCircle(
      center,
      coreRadius - 0.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Colors.white.withValues(alpha: 0.35),
    );

    // Crisp harmonic 5-bar waveform glyph inside core
    final glyphPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round;
    const glyphOffsets = [-11.0, -5.5, 0.0, 5.5, 11.0];
    const baseHeights = [7.0, 12.0, 16.0, 11.0, 7.0];
    for (int i = 0; i < glyphOffsets.length; i++) {
      final pulse = 0.75 + 0.32 * math.sin(primaryAngle * 4 + i * 0.9);
      final halfH = baseHeights[i] * pulse * 0.55;
      final x = center.dx + glyphOffsets[i];
      canvas.drawLine(
        Offset(x, center.dy - halfH),
        Offset(x, center.dy + halfH),
        glyphPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SonicOrbitPainter oldDelegate) =>
      oldDelegate.t != t;
}

class _HorizonShimmerPainter extends CustomPainter {
  final double t;

  const _HorizonShimmerPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final trackRect = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(999),
    );
    canvas.drawRRect(
      trackRect,
      Paint()..color = Colors.white.withValues(alpha: 0.08),
    );

    final sweep = (t * 2) % 1.0;
    final beamWidth = size.width * 0.48;
    final startX = -beamWidth + sweep * (size.width + beamWidth);
    final beamRect = Rect.fromLTWH(startX, 0, beamWidth, size.height);

    canvas.save();
    canvas.clipRRect(trackRect);
    canvas.drawRect(
      beamRect,
      Paint()
        ..shader = const LinearGradient(
          colors: [
            Colors.transparent,
            Color(0xFF7C4DFF),
            Color(0xFF00E5FF),
            Color(0xFF1ED760),
            Colors.transparent,
          ],
        ).createShader(beamRect),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _HorizonShimmerPainter oldDelegate) =>
      oldDelegate.t != t;
}
