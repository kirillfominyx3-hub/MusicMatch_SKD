import 'package:flutter/material.dart';

extension AppColorsX on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;

  Color get bgColor => isDark ? const Color(0xFF0A0A0D) : const Color(0xFFF5F5F7);
  Color get sidebarBg => isDark ? const Color(0xFF0B0B0F) : const Color(0xFFFFFFFF);
  Color get surfaceColor => isDark ? const Color(0xFF14141A) : const Color(0xFFFFFFFF);
  Color get surfaceAlt => isDark ? const Color(0xFF18181F) : const Color(0xFFECECF1);

  Color get borderColor => isDark
      ? Colors.white.withValues(alpha: 0.08)
      : Colors.black.withValues(alpha: 0.08);
  Color get borderStrong => isDark
      ? Colors.white.withValues(alpha: 0.14)
      : Colors.black.withValues(alpha: 0.14);

  Color get textPrimary => isDark ? Colors.white : const Color(0xFF121217);
  Color get textSecondary => isDark
      ? Colors.white.withValues(alpha: 0.72)
      : const Color(0xFF121217).withValues(alpha: 0.70);
  Color get textMuted => isDark
      ? Colors.white.withValues(alpha: 0.48)
      : const Color(0xFF121217).withValues(alpha: 0.50);

  Color get chipIdleBg => isDark
      ? Colors.white.withValues(alpha: 0.07)
      : Colors.black.withValues(alpha: 0.06);
  Color get chipSelectedBg => isDark ? Colors.white : const Color(0xFF121217);
  Color get chipSelectedFg => isDark ? const Color(0xFF0A0A0D) : Colors.white;

  Color get hoverBg => isDark
      ? Colors.white.withValues(alpha: 0.05)
      : Colors.black.withValues(alpha: 0.04);
  Color get selectedBg => isDark
      ? Colors.white.withValues(alpha: 0.09)
      : Colors.black.withValues(alpha: 0.07);
}