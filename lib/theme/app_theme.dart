// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Material You 品牌主题：青蓝主色 (#2A6489)、柔和圆角描边卡片、低饱和底色。
class AppTheme {
  AppTheme._();

  static const Color seedColor = Color(0xFF2A6489);
  static const Color studioBackground = Color(0xFFFFF8FF);
  static const Color studioCard = Color(0xFFF2F1F7);
  static const Color sectionHeaderTeal = Color(0xFF2F6479);

  static final ColorScheme lightScheme = ColorScheme.fromSeed(
    seedColor: seedColor,
    brightness: Brightness.light,
    surface: studioBackground,
    primary: seedColor,
  );

  static final ColorScheme darkScheme = ColorScheme.fromSeed(
    seedColor: seedColor,
    brightness: Brightness.dark,
  );

  static Color get actionButtonBackground => lightScheme.primary;
  static Color get actionButtonForeground => Colors.white;

  static Color scaffoldBackgroundFor(Brightness b) =>
      b == Brightness.light ? studioBackground : darkScheme.surface;

  static Color cardColorFor(Brightness b) =>
      b == Brightness.light ? studioCard : const Color(0xFF1E2329);

  static ThemeData buildTheme(ColorScheme scheme) {
    final isLight = scheme.brightness == Brightness.light;
    final bg = isLight ? studioBackground : scheme.surface;
    final cardColor = isLight ? studioCard : scheme.surfaceContainerLow;
    final borderColor = isLight
        ? const Color(0xFFB8BCC6).withValues(alpha: 0.7)
        : scheme.outlineVariant.withValues(alpha: 0.6);

    return ThemeData(
      colorScheme: scheme.copyWith(surface: bg),
      useMaterial3: true,
      scaffoldBackgroundColor: bg,
      cardColor: cardColor,
      cardTheme: CardThemeData(
        color: cardColor,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: borderColor),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
        labelStyle: TextStyle(color: scheme.onSurfaceVariant),
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        iconTheme: IconThemeData(color: scheme.onSurface, size: 26),
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 26,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.2,
        ),
        systemOverlayStyle: overlayStyleFor(Brightness.light),
      ),
      switchTheme: SwitchThemeData(
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.transparent;
          return isLight ? const Color(0xFF747780) : scheme.outline;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return isLight ? const Color(0xFF2A6489) : scheme.primary;
          }
          return isLight ? const Color(0xFFE1E3EB) : scheme.surfaceContainerHigh;
        }),
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return isLight ? const Color(0xFF6D6F76) : scheme.outline;
        }),
      ),
      menuButtonTheme: const MenuButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
          ),
        ),
      ),
    );
  }

  static final ThemeData light = buildTheme(lightScheme);
  static final ThemeData dark = buildTheme(darkScheme);

  static Color surfaceFor(Brightness brightness) =>
      scaffoldBackgroundFor(brightness);

  static SystemUiOverlayStyle overlayStyleFor(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final background = surfaceFor(brightness);
    return SystemUiOverlayStyle(
      statusBarColor: background,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: background,
      systemNavigationBarIconBrightness:
          isDark ? Brightness.light : Brightness.dark,
    );
  }
}
