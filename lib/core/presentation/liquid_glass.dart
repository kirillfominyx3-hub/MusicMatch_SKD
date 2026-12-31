import 'dart:ui';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

/// Универсальный контейнер в стиле «Жидкого стекла» (Glassmorphism & Liquid Glow)
class LiquidGlassContainer extends StatelessWidget {
  final Widget child;
  final double? width;
  final double? height;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double borderRadius;
  final double blur;
  final Color? tintColor;
  final double opacity;
  final Border? border;
  final List<BoxShadow>? shadows;
  final VoidCallback? onTap;
  /// По умолчанию отключено для плавных 60-120 FPS при скролле на Android и Web:
  /// многослойные BackdropFilter в списках вызывают микрофризы GPU.
  final bool enableRealBlur;

  const LiquidGlassContainer({
    super.key,
    required this.child,
    this.width,
    this.height,
    this.padding,
    this.margin,
    this.borderRadius = 20,
    this.blur = 16,
    this.tintColor,
    this.opacity = 0.65,
    this.border,
    this.shadows,
    this.onTap,
    this.enableRealBlur = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final defaultTint = tintColor ?? (isDark ? const Color(0xFF121217) : Colors.white);
    final highlightColor = isDark
        ? Colors.white.withValues(alpha: !enableRealBlur ? 0.10 : 0.12)
        : Colors.white.withValues(alpha: 0.95);
    final tailColor = isDark
        ? Colors.white.withValues(alpha: !enableRealBlur ? 0.04 : 0.03)
        : Colors.white.withValues(alpha: 0.72);

    final effectiveBorder = border ??
        Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.07),
          width: 1.0,
        );

    final effectiveShadows = shadows ??
        [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: kIsWeb ? 0.26 : 0.38)
                : Colors.black.withValues(alpha: kIsWeb ? 0.06 : 0.08),
            blurRadius: kIsWeb ? 10 : 20,
            offset: const Offset(0, 6),
          ),
        ];

    final useBlur = enableRealBlur && !kIsWeb && blur > 0;
    final innerBox = Container(
      padding: padding,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: !useBlur
              ? [
                  highlightColor,
                  defaultTint.withValues(alpha: (opacity + (isDark ? 0.14 : 0.22)).clamp(0.0, 0.96)),
                  defaultTint.withValues(alpha: (opacity + (isDark ? 0.08 : 0.16)).clamp(0.0, 0.94)),
                  tailColor,
                ]
              : [
                  highlightColor,
                  defaultTint.withValues(alpha: isDark ? opacity : (opacity + 0.15).clamp(0.0, 0.92)),
                  defaultTint.withValues(alpha: isDark ? opacity * 0.9 : (opacity + 0.08).clamp(0.0, 0.88)),
                  tailColor,
                ],
          stops: const [0.0, 0.25, 0.85, 1.0],
        ),
        borderRadius: BorderRadius.circular(borderRadius),
        border: effectiveBorder,
      ),
      child: child,
    );

    final safeSigma = blur.clamp(0.0, 12.0);
    Widget content = RepaintBoundary(
      child: Container(
        width: width,
        height: height,
        margin: margin,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(borderRadius),
          boxShadow: effectiveShadows,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(borderRadius),
          child: !useBlur
              ? innerBox
              : BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: safeSigma, sigmaY: safeSigma),
                  child: innerBox,
                ),
        ),
      ),
    );

    if (onTap != null) {
      return GestureDetector(
        onTap: onTap,
        child: content,
      );
    }
    return content;
  }
}

/// Органический фон с «жидкими» светящимися сферами (Fluid Ambient Orbs)
class LiquidBackground extends StatelessWidget {
  final Widget child;

  const LiquidBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      children: [
        // 1. Глубокий темный космический градиент и сферы изолированы в RepaintBoundary,
        // чтобы GPU растеризовал фон один раз и не перерисовывал при скролле.
        Positioned.fill(
          child: RepaintBoundary(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: isDark
                            ? const [
                                Color(0xFF0E0E12),
                                Color(0xFF0A0A0D),
                                Color(0xFF070709),
                              ]
                            : const [
                                Color(0xFFF6F6F9),
                                Color(0xFFF0F0F5),
                                Color(0xFFE8E8EF),
                              ],
                      ),
                    ),
                  ),
                ),

                // 2. Едва заметное верхнее атмосферное свечение (editorial dark)
                Positioned(
                  top: -160,
                  right: -120,
                  child: IgnorePointer(
                    child: Container(
                      width: 480,
                      height: 480,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            (isDark ? Colors.white.withValues(alpha: 0.025) : Colors.black.withValues(alpha: 0.03)),
                            Colors.transparent,
                          ],
                          stops: const [0.0, 0.7],
                        ),
                      ),
                    ),
                  ),
                ),

                // 3. Деликатная глубина внизу
                Positioned(
                  bottom: 0,
                  left: -140,
                  child: IgnorePointer(
                    child: Container(
                      width: 420,
                      height: 420,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            Colors.white.withValues(alpha: 0.012),
                            Colors.transparent,
                          ],
                          stops: const [0.0, 0.65],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // 4. Контент поверх фона
        child,
      ],
    );
  }
}
