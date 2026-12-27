import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'liquid_glass_tokens.dart';

/// Immersive reader chrome tokens (Gallery Pure minimalist style).
@immutable
class ReaderChrome {
  const ReaderChrome._();

  static const Color surface = Color(0xF5FFFFFF);
  static const Color onSurface = Color(0xFF111318);
  static const Color onSurfaceMuted = Color(0xCC4B5263);
  static const Color onSurfaceSubtle = Color(0xFF6B7280);
  static const Color onSurfaceFaint = Color(0x666B7280);
  static const Color trackInactive = Color(0x336B7280);
  static const Color controlScrim = Color(0xEBFFFFFF);
  static const Color indicatorScrim = Color(0xF2F6F7F9);

  static Color get actionFill => onSurface.withValues(alpha: 0.06);
  static Color get actionBorder => const Color(0xFFE5E7EB);
  static Color get actionPrimaryFill =>
      const Color(0xFFE5384F).withValues(alpha: 0.14);

  static Color dimOverlay(double alpha) =>
      const Color(0xFF0D0E12).withValues(alpha: alpha.clamp(0.0, 1.0));

  static const SystemUiOverlayStyle systemUiToolbar = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: surface,
    systemNavigationBarIconBrightness: Brightness.dark,
  );

  static const SystemUiOverlayStyle systemUiImmersive = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.dark,
  );

  static ButtonStyle get outlinedActionStyle => OutlinedButton.styleFrom(
    foregroundColor: onSurface,
    side: BorderSide(color: actionBorder),
    backgroundColor: actionFill,
    shape: const StadiumBorder(),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  );

  static ButtonStyle get filledActionStyle => FilledButton.styleFrom(
    foregroundColor: const Color(0xFFE5384F),
    backgroundColor: actionPrimaryFill,
    shape: const StadiumBorder(),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  );

  /// 按当前主题深浅色返回自适应阅读器配色：
  /// 浅色保持 Gallery Pure 白底风格，深色匹配软件主体 StudioAmbientBackdrop 暗色毛玻璃风格。
  static ReaderChromePalette of(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    if (!isDark) {
      return ReaderChromePalette(
        isDark: false,
        surface: surface,
        canvasFill: surface,
        placeholderFill: surface,
        barSurface: Colors.white.withValues(alpha: 0.74),
        bottomBarSurface: Colors.white.withValues(alpha: 0.76),
        onSurface: onSurface,
        onSurfaceMuted: onSurfaceMuted,
        onSurfaceSubtle: onSurfaceSubtle,
        onSurfaceFaint: onSurfaceFaint,
        trackInactive: trackInactive,
        controlScrim: controlScrim,
        indicatorScrim: indicatorScrim,
        border: onSurface.withValues(alpha: 0.09),
        actionFill: actionFill,
        actionBorder: actionBorder,
        actionPrimaryFill: actionPrimaryFill,
        actionPrimaryForeground: const Color(0xFFE5384F),
        systemUiToolbar: systemUiToolbar,
        systemUiImmersive: systemUiImmersive,
      );
    }

    final isAmoled = cs.surface == Colors.black;
    final darkSurface = isAmoled ? Colors.black : LiquidGlassTokens.darkCanvasBase;
    const darkOnSurface = LiquidGlassTokens.darkInkPrimary;
    const darkOnSurfaceMuted = Color(0xCCF3F4F8);
    const darkOnSurfaceSubtle = LiquidGlassTokens.darkInkSecondary;
    const darkOnSurfaceFaint = LiquidGlassTokens.darkInkTertiary;
    const darkBarBase = Color(0xFF0E1320);

    return ReaderChromePalette(
      isDark: true,
      surface: darkSurface,
      canvasFill: Colors.transparent,
      placeholderFill: const Color(0x14FFFFFF),
      barSurface: darkBarBase.withValues(alpha: 0.56),
      bottomBarSurface: darkBarBase.withValues(alpha: 0.58),
      onSurface: darkOnSurface,
      onSurfaceMuted: darkOnSurfaceMuted,
      onSurfaceSubtle: darkOnSurfaceSubtle,
      onSurfaceFaint: darkOnSurfaceFaint,
      trackInactive: const Color(0x3DFFFFFF),
      controlScrim: darkBarBase.withValues(alpha: 0.72),
      indicatorScrim: darkBarBase.withValues(alpha: 0.80),
      border: Colors.white.withValues(alpha: 0.22),
      actionFill: Colors.white.withValues(alpha: 0.08),
      actionBorder: Colors.white.withValues(alpha: 0.20),
      actionPrimaryFill: cs.primary.withValues(alpha: 0.24),
      actionPrimaryForeground: cs.primary,
      systemUiToolbar: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: darkSurface,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      systemUiImmersive: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
    );
  }
}

@immutable
class ReaderChromePalette {
  const ReaderChromePalette({
    required this.isDark,
    required this.surface,
    required this.canvasFill,
    required this.placeholderFill,
    required this.barSurface,
    required this.bottomBarSurface,
    required this.onSurface,
    required this.onSurfaceMuted,
    required this.onSurfaceSubtle,
    required this.onSurfaceFaint,
    required this.trackInactive,
    required this.controlScrim,
    required this.indicatorScrim,
    required this.border,
    required this.actionFill,
    required this.actionBorder,
    required this.actionPrimaryFill,
    required this.actionPrimaryForeground,
    required this.systemUiToolbar,
    required this.systemUiImmersive,
  });

  final bool isDark;
  final Color surface;
  final Color canvasFill;
  final Color placeholderFill;
  final Color barSurface;
  final Color bottomBarSurface;
  final Color onSurface;
  final Color onSurfaceMuted;
  final Color onSurfaceSubtle;
  final Color onSurfaceFaint;
  final Color trackInactive;
  final Color controlScrim;
  final Color indicatorScrim;
  final Color border;
  final Color actionFill;
  final Color actionBorder;
  final Color actionPrimaryFill;
  final Color actionPrimaryForeground;
  final SystemUiOverlayStyle systemUiToolbar;
  final SystemUiOverlayStyle systemUiImmersive;

  ButtonStyle get outlinedActionStyle => OutlinedButton.styleFrom(
    foregroundColor: onSurface,
    side: BorderSide(color: actionBorder),
    backgroundColor: actionFill,
    shape: const StadiumBorder(),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  );

  ButtonStyle get filledActionStyle => FilledButton.styleFrom(
    foregroundColor: actionPrimaryForeground,
    backgroundColor: actionPrimaryFill,
    shape: const StadiumBorder(),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  );
}
