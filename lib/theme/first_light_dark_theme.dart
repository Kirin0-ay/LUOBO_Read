import 'package:flutter/material.dart';

/// Obsidian Cinema 深色设计系统令牌（保留原版黑曜石 + 珊瑚/樱花粉配色，配合 Liquid Glass 光学材质）。
///
/// 以极简中性黑曜石底色（#0D0E12 / #090A0D / #16181F）承托彩色漫画封面，
/// 唯一高饱和行动点采用编辑部珊瑚粉红（#FF4D5E，经 softenDarkColorScheme 收敛为樱花粉）。
abstract final class FirstLightDarkTheme {
  // ── Obsidian Cinema 核心中性色阶 ──
  static const Color obsidianCanvas = Color(0xFF0D0E12);
  static const Color obsidianRail = Color(0xFF090A0D);
  static const Color obsidianSurface = Color(0xFF16181F);
  static const Color obsidianSurfaceHover = Color(0xFF20232D);
  static const Color obsidianSurfaceHighest = Color(0xFF2A2E3B);
  static const Color obsidianHairline = Color(0xFF232632);
  static const Color obsidianBorderSubtle = Color(0x14FFFFFF);

  // ── 文本与主强调色（经 softenDarkColorScheme 自动收敛至护眼樱花粉明度） ──
  static const Color inkPrimary = Color(0xFFECEEF2);
  static const Color inkSecondary = Color(0xFFC5CAD6);
  static const Color inkMuted = Color(0xFF8B92A5);
  static const Color coralAccent = Color(0xFFFF4D5E);
  static const Color coralAccentSoft = Color(0x24FF4D5E);
  static const Color pureWhite = Color(0xFFFFFFFF);

  // ── 兼容既有符号别名（避免旧引用报错） ──
  static const Color midnightCanvas = obsidianCanvas;
  static const Color steelPlate = obsidianSurfaceHover;
  static const Color fogVeil = inkMuted;
  static const Color moonMist = inkSecondary;
  static const Color frostGlow = inkPrimary;
  static const Color iceHighlight = pureWhite;
  static const Color iceHighlightEnd = inkSecondary;
  static const Color voidViolet = coralAccent;
  static const Color blueprintBlue = coralAccent;
  static const Color gridlineBlue = obsidianHairline;
  static const Color glassEdge = obsidianBorderSubtle;
  static const Color glassEdgeStrong = Color(0x28FFFFFF);
  static const Color frostedGlass = obsidianSurface;
  static const Color ghostFill = Color(0x0FFFFFFF);
  static const Color ghostFillHover = Color(0x1CFFFFFF);
  static const Color luminousFill = Color(0x18FFFFFF);
  static const Color deepGlass = Color(0xEB0D0E12);

  static const Color starlight = inkPrimary;
  static const Color skyBlue = coralAccent;
  static const Color twilightBlue = obsidianSurfaceHover;
  static const Color midnightBlue = obsidianSurface;
  static const Color deepSpace = obsidianCanvas;

  static const Color surfaceBase = obsidianCanvas;
  static const Color surfaceLow = obsidianRail;
  static const Color surfaceCard = obsidianSurface;
  static const Color surfaceHigh = obsidianSurfaceHover;
  static const Color surfaceHighest = obsidianSurfaceHighest;

  static const Color onSurface = inkPrimary;
  static const Color onSurfaceVariant = inkSecondary;
  static const Color outline = Color(0xFF343847);
  static const Color outlineVariant = obsidianHairline;

  static ColorScheme apply(
    ColorScheme base, {
    required bool applyPaletteAccents,
    bool amoled = false,
  }) {
    final surface = amoled ? const Color(0xFF000000) : surfaceBase;
    final low = amoled ? const Color(0xFF000000) : surfaceLow;
    final mid = amoled ? const Color(0xFF0A0B0E) : surfaceCard;
    final high = amoled ? const Color(0xFF14161D) : surfaceHigh;
    final highest = amoled ? const Color(0xFF1F222C) : surfaceHighest;

    var scheme = base.copyWith(
      surface: surface,
      surfaceDim: surface,
      surfaceBright: mid,
      surfaceContainerLowest: low,
      surfaceContainerLow: low,
      surfaceContainer: mid,
      surfaceContainerHigh: high,
      surfaceContainerHighest: highest,
      onSurface: onSurface,
      onSurfaceVariant: onSurfaceVariant,
      outline: outline,
      outlineVariant: amoled ? const Color(0xFF1E2028) : outlineVariant,
      inverseSurface: inkPrimary,
      onInverseSurface: obsidianCanvas,
      surfaceTint: Colors.transparent,
      shadow: Colors.black,
    );

    if (applyPaletteAccents) {
      scheme = scheme.copyWith(
        primary: coralAccent,
        onPrimary: pureWhite,
        primaryContainer: coralAccentSoft,
        onPrimaryContainer: pureWhite,
        secondary: inkSecondary,
        onSecondary: obsidianCanvas,
        secondaryContainer: obsidianSurfaceHover,
        onSecondaryContainer: inkPrimary,
        tertiary: const Color(0xFF5B9BFF),
        onTertiary: obsidianCanvas,
        tertiaryContainer: const Color(0x245B9BFF),
        onTertiaryContainer: inkPrimary,
        inversePrimary: coralAccent,
      );
    }

    return scheme;
  }
}
