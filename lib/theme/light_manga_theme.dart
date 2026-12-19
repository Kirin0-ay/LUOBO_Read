import 'package:flutter/material.dart';

/// LUOBO Read 浅色清爽现代二次元风（Snow Mist）配色。
///
/// 冷白二次元纸感、白色卡片、樱粉与晴空蓝 / 薄荷绿点缀；
/// 只覆盖浅色中性色与纸面层次，主色仍跟随用户选择的主题种子色。
@immutable
class LightMangaTheme {
  const LightMangaTheme._();

  static const Color canvas = Color(0xFFF6F8FC);
  static const Color paper = Color(0xFFF6F8FC);
  static const Color card = Color(0xFFFFFFFF);
  static const Color ink = Color(0xFF1E2433);
  static const Color inkMuted = Color(0xFF64708A);
  static const Color outline = Color(0xFFD0DBEC);
  static const Color outlineSoft = Color(0xFFE3EAF4);
  static const Color blush = Color(0xFFFF6B8B);
  static const Color sage = Color(0xFF34D399);
  static const Color butter = Color(0xFF38BDF8);

  static ColorScheme apply(ColorScheme base) {
    if (base.brightness != Brightness.light) return base;
    return base.copyWith(
      surface: paper,
      surfaceDim: const Color(0xFFDCE5F2),
      surfaceBright: card,
      surfaceContainerLowest: card,
      surfaceContainerLow: const Color(0xFFFAFCFF),
      surfaceContainer: const Color(0xFFEEF3FA),
      surfaceContainerHigh: const Color(0xFFE5EDF8),
      surfaceContainerHighest: const Color(0xFFDBE6F5),
      onSurface: ink,
      onSurfaceVariant: inkMuted,
      outline: outline,
      outlineVariant: outlineSoft,
      surfaceTint: Colors.transparent,
    );
  }
}
