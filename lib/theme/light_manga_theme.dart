import 'package:flutter/material.dart';

/// Gallery Pure 浅色设计系统令牌（现代无边框美术馆白底风格）。
///
/// 纯净画廊白主画布（#FFFFFF）+ 极浅灰侧栏（#F6F7F9）+ 精致珊瑚红主强调（#E5384F），
/// 让漫画封面色彩成为唯一视觉主角。
abstract final class LightMangaTheme {
  static const Color canvas = Color(0xFFFFFFFF);
  static const Color rail = Color(0xFFF6F7F9);
  static const Color surfaceSubtle = Color(0xFFF1F3F6);
  static const Color surfaceHover = Color(0xFFE8EBF0);
  static const Color hairline = Color(0xFFE6E8EE);
  static const Color border = Color(0xFFD5D9E2);

  static const Color inkPrimary = Color(0xFF111318);
  static const Color inkSecondary = Color(0xFF5C6373);
  static const Color inkMuted = Color(0xFF8C93A4);
  static const Color coralAccent = Color(0xFFE5384F);
  static const Color coralAccentSoft = Color(0x18E5384F);

  // ── 兼容既有符号别名 ──
  static const Color pureWhite = canvas;
  static const Color eggshell = canvas;
  static const Color warmTaupe = surfaceSubtle;
  static const Color stone = hairline;
  static const Color ash = border;
  static const Color charcoal = inkPrimary;
  static const Color mutedSlate = inkSecondary;
  static const Color pureBlack = inkPrimary;
  static const Color violetSpark = coralAccent;
  static const Color emberOrange = coralAccent;
  static const Color sageMint = Color(0xFF16A34A);

  static const Color pearlBase = canvas;
  static const Color roseMist = surfaceSubtle;
  static const Color mauveShadow = inkSecondary;
  static const Color orchidIris = coralAccent;
  static const Color dustyPlum = inkPrimary;

  static const Color brandInk = inkPrimary;
  static const Color brandInkDeep = inkPrimary;
  static const Color surface = canvas;
  static const Color surfaceContainerLowest = canvas;
  static const Color surfaceContainerLow = rail;
  static const Color surfaceContainer = surfaceSubtle;
  static const Color surfaceContainerHigh = surfaceHover;
  static const Color surfaceContainerHighest = Color(0xFFDFE3EB);
  static const Color onSurface = inkPrimary;
  static const Color onSurfaceVariant = inkSecondary;
  static const Color outline = border;
  static const Color outlineVariant = hairline;

  static ColorScheme apply(
    ColorScheme base, {
    required bool applyPaletteAccents,
  }) {
    var scheme = base.copyWith(
      surface: canvas,
      surfaceDim: surfaceSubtle,
      surfaceBright: canvas,
      surfaceContainerLowest: canvas,
      surfaceContainerLow: rail,
      surfaceContainer: surfaceSubtle,
      surfaceContainerHigh: surfaceHover,
      surfaceContainerHighest: surfaceContainerHighest,
      onSurface: onSurface,
      onSurfaceVariant: onSurfaceVariant,
      outline: outline,
      outlineVariant: outlineVariant,
      inverseSurface: inkPrimary,
      onInverseSurface: canvas,
      surfaceTint: Colors.transparent,
      shadow: Colors.black,
    );

    if (applyPaletteAccents) {
      scheme = scheme.copyWith(
        primary: coralAccent,
        onPrimary: canvas,
        primaryContainer: coralAccentSoft,
        onPrimaryContainer: coralAccent,
        secondary: inkPrimary,
        onSecondary: canvas,
        secondaryContainer: surfaceSubtle,
        onSecondaryContainer: inkPrimary,
        tertiary: const Color(0xFF2563EB),
        onTertiary: canvas,
        tertiaryContainer: const Color(0x182563EB),
        onTertiaryContainer: const Color(0xFF1D4ED8),
        inversePrimary: const Color(0xFFFF8A98),
      );
    }

    return scheme;
  }
}
