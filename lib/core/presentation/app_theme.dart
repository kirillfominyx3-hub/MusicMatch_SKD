import 'package:flutter/material.dart';

class AppTheme {
  AppTheme._();

  static const _primaryColor = Colors.white; // Editorial dark: чистый белый акцент
  static const _secondaryColor = Color(0xFFD4D4D8); // Нейтральный светло-серый акцент
  static const _surfaceDark = Color(0xFF121217);

  static const glassBorderColor = Color(0x14FFFFFF); // Деликатная 1px грань
  static const glassSurfaceColor = Color(0xE6121217); // Чистая графитовая поверхность
  static const glassAccentGlow = Color(0x18FFFFFF);
  static const glassHighlight = Color(0x0DFFFFFF);

  static final ThemeData dark = ThemeData(
    useMaterial3: true,
    visualDensity: VisualDensity.compact,
    brightness: Brightness.dark,
    colorScheme: const ColorScheme.dark(
      primary: _primaryColor,
      secondary: _secondaryColor,
      surface: _surfaceDark,
      onPrimary: Color(0xFF0A0A0D),
      onSurface: Colors.white,
    ),
    scaffoldBackgroundColor: Colors.transparent, // Позволяет LiquidBackground светить сквозь экран
    cardColor: glassSurfaceColor,
    dialogTheme: const DialogThemeData(
      backgroundColor: Color(0xFF141419),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      toolbarHeight: 48,
      centerTitle: true,
      titleTextStyle: TextStyle(
        color: Colors.white,
        fontSize: 16,
        fontWeight: FontWeight.bold,
        letterSpacing: 0.3,
      ),
      iconTheme: IconThemeData(color: Colors.white, size: 20),
    ),
    listTileTheme: const ListTileThemeData(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 0),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 52,
      backgroundColor: Colors.transparent,
      indicatorColor: _primaryColor.withOpacity(0.2),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600);
        }
        return const TextStyle(color: Colors.white38, fontSize: 11);
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return const IconThemeData(color: _primaryColor, size: 20);
        }
        return const IconThemeData(color: Colors.white54, size: 20);
      }),
    ),
    textTheme: const TextTheme(
      headlineLarge: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
      headlineMedium: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
      titleLarge: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
      bodyLarge: TextStyle(color: Colors.white, fontSize: 13),
      bodyMedium: TextStyle(color: Colors.white70, fontSize: 12),
      labelSmall: TextStyle(color: Colors.white38, fontSize: 10),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      filled: true,
      fillColor: Colors.white.withOpacity(0.06),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: glassBorderColor, width: 1),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: glassBorderColor, width: 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _primaryColor, width: 1.5),
      ),
      hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0A0A0D),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        elevation: 0,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xF5141419),
      contentTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
      actionTextColor: _secondaryColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: glassBorderColor, width: 1),
      ),
      elevation: 10,
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 148),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: _SmoothPageTransitionsBuilder(),
        TargetPlatform.iOS: _SmoothPageTransitionsBuilder(),
        TargetPlatform.linux: _SmoothPageTransitionsBuilder(),
        TargetPlatform.macOS: _SmoothPageTransitionsBuilder(),
        TargetPlatform.windows: _SmoothPageTransitionsBuilder(),
      },
    ),
  );
  static const lightBorderColor = Color(0x14000000);
  static const lightSurfaceColor = Color(0xF2FFFFFF);
  static const _primaryLight = Color(0xFF121217);
  static const _secondaryLight = Color(0xFF52525B);
  static const _surfaceLight = Color(0xFFF5F5F7);

  static final ThemeData light = ThemeData(
    useMaterial3: true,
    visualDensity: VisualDensity.compact,
    brightness: Brightness.light,
    colorScheme: const ColorScheme.light(
      primary: _primaryLight,
      secondary: _secondaryLight,
      surface: _surfaceLight,
      onPrimary: Colors.white,
      onSurface: _primaryLight,
    ),
    scaffoldBackgroundColor: Colors.transparent,
    cardColor: lightSurfaceColor,
    dialogTheme: const DialogThemeData(
      backgroundColor: Colors.white,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      toolbarHeight: 48,
      centerTitle: true,
      titleTextStyle: TextStyle(
        color: _primaryLight,
        fontSize: 16,
        fontWeight: FontWeight.bold,
        letterSpacing: 0.3,
      ),
      iconTheme: IconThemeData(color: _primaryLight, size: 20),
    ),
    listTileTheme: const ListTileThemeData(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 0),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 52,
      backgroundColor: Colors.transparent,
      indicatorColor: _primaryLight.withOpacity(0.10),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return const TextStyle(color: _primaryLight, fontSize: 11, fontWeight: FontWeight.w600);
        }
        return const TextStyle(color: Color(0x88121217), fontSize: 11);
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return const IconThemeData(color: _primaryLight, size: 20);
        }
        return const IconThemeData(color: Color(0x99121217), size: 20);
      }),
    ),
    textTheme: const TextTheme(
      headlineLarge: TextStyle(color: _primaryLight, fontSize: 22, fontWeight: FontWeight.bold),
      headlineMedium: TextStyle(color: _primaryLight, fontSize: 18, fontWeight: FontWeight.w600),
      titleLarge: TextStyle(color: _primaryLight, fontSize: 15, fontWeight: FontWeight.w600),
      bodyLarge: TextStyle(color: _primaryLight, fontSize: 13),
      bodyMedium: TextStyle(color: Color(0xCC121217), fontSize: 12),
      labelSmall: TextStyle(color: Color(0x80121217), fontSize: 10),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      filled: true,
      fillColor: Colors.black.withOpacity(0.04),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: lightBorderColor, width: 1),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: lightBorderColor, width: 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _primaryLight, width: 1.5),
      ),
      hintStyle: const TextStyle(color: Color(0x66121217), fontSize: 13),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: _primaryLight,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        elevation: 0,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xF5FFFFFF),
      contentTextStyle: const TextStyle(
        color: _primaryLight,
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
      actionTextColor: _secondaryLight,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: lightBorderColor, width: 1),
      ),
      elevation: 10,
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 148),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: _SmoothPageTransitionsBuilder(),
        TargetPlatform.iOS: _SmoothPageTransitionsBuilder(),
        TargetPlatform.linux: _SmoothPageTransitionsBuilder(),
        TargetPlatform.macOS: _SmoothPageTransitionsBuilder(),
        TargetPlatform.windows: _SmoothPageTransitionsBuilder(),
      },
    ),
  );
}

class _SmoothPageTransitionsBuilder extends PageTransitionsBuilder {
  const _SmoothPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.025),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}
