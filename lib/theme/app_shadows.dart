import 'package:flutter/material.dart';

/// 克制柔和的自然环境阴影体系（无彩色霓虹光晕）。
abstract final class AppShadows {
  static List<BoxShadow> sm(ColorScheme cs) {
    final isDark = cs.brightness == Brightness.dark;
    return [
      BoxShadow(
        color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.05),
        blurRadius: isDark ? 12 : 8,
        offset: const Offset(0, 2),
      ),
    ];
  }

  static List<BoxShadow> md(ColorScheme cs) {
    final isDark = cs.brightness == Brightness.dark;
    return [
      BoxShadow(
        color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.10),
        blurRadius: isDark ? 24 : 18,
        offset: const Offset(0, 8),
      ),
    ];
  }

  static List<BoxShadow> lg(ColorScheme cs) {
    final isDark = cs.brightness == Brightness.dark;
    return [
      BoxShadow(
        color: Colors.black.withValues(alpha: isDark ? 0.56 : 0.14),
        blurRadius: isDark ? 36 : 28,
        offset: const Offset(0, 14),
      ),
    ];
  }

  /// 强调主 CTA 按钮的轻盈落影。
  static List<BoxShadow> violetGlow(ColorScheme cs) => [
    BoxShadow(
      color: cs.primary.withValues(alpha: 0.28),
      blurRadius: 16,
      offset: const Offset(0, 4),
    ),
  ];

  static Color floatingTint([double alpha = 0.14]) =>
      Colors.black.withValues(alpha: alpha);
}
