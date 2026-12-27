import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 极光氛围预设（来自 Liquid Glass Design Spec `tokens.json` `auroraPresets`）。
class LiquidAuroraPreset {
  const LiquidAuroraPreset({
    required this.stop0,
    required this.stop1,
    required this.stop2,
    this.radialOpacity = 0.15,
  });

  final Color stop0;
  final Color stop1;
  final Color stop2;
  final double radialOpacity;
}

/// Liquid Glass 设计系统全量收敛令牌（严格对齐 `Duoasa/Liquid-Glass-Design-Spec` `tokens.json`）。
abstract final class LiquidGlassTokens {
  // ── Accents ────────────────────────────────────────────────────────
  static const Color blue = Color(0xFF5C94FA);
  static const Color emerald = Color(0xFF4CDB90);
  static const Color emeraldGlassTint = Color(0x662EDB7A); // rgba(46,219,122,0.40)
  static const Color emeraldSolidFallback = Color(0xFF29B86B);
  static const Color amber = Color(0xFFFABE52);
  static const Color violet = Color(0xFFAD8FFF);
  static const Color cyan = Color(0xFF52D1EB);
  static const Color coral = Color(0xFFFF7A75);

  // ── Dark Surfaces (4-layer architecture) ───────────────────────────
  /// Layer 1: 深色基底与微亮 scrim（white 0.062 @ 0.84 -> white 0.080 @ 0.90）
  static const Color darkCanvasBase = Color(0xFF0A0C12);
  static const Color darkScrimTop = Color(0xD6101010); // white 0.062 @ 0.84
  static const Color darkScrimBottom = Color(0xE6141414); // white 0.080 @ 0.90
  static const Color darkScrimTopReduced = Color(0xFA101010);
  static const Color darkScrimBottomReduced = Color(0xFA141414);

  /// Layer 3: 单层暗色内嵌容器（杜绝玻璃叠玻璃与双层边框）
  static const Color darkInsetCard = Color(0x38000000); // rgba(0,0,0,0.22)
  static const Color darkInsetCardReduced = Color(0x66000000); // rgba(0,0,0,0.40)
  static const Color darkInputField = Color(0x5C000000); // rgba(0,0,0,0.36)
  static const Color darkStatusPill = Color(0x3D000000); // rgba(0,0,0,0.24)
  static const Color darkSegmentTrack = Color(0x47000000); // rgba(0,0,0,0.28)
  static const Color islandSolidShell = Color(0xFF000000);
  static const Color islandDarkCardFill = Color(0xA30F0F0F); // white 0.06 @ 0.64

  // ── Light Surfaces (Light Mode compatibility) ──────────────────────
  static const Color lightCanvasBase = Color(0xFFF3F6FC);
  static const Color lightInsetCard = Color(0xB8FFFFFF);
  static const Color lightInputField = Color(0xCCFFFFFF);
  static const Color lightSegmentTrack = Color(0x140F172A);

  // ── Dark Ink ───────────────────────────────────────────────────────
  static const Color darkInkPrimary = Color(0xF5FFFFFF); // white 0.96
  static const Color darkInkSecondary = Color(0x9EFFFFFF); // white 0.62
  static const Color darkInkTertiary = Color(0x75FFFFFF); // white 0.46
  static const Color onPrimaryGlassButton = Color(0xFF0F0F0F);
  static const Color onPrimaryGlassButtonDisabled = Color(0xFF424242);

  // ── Light Ink ──────────────────────────────────────────────────────
  static const Color lightInkPrimary = Color(0xFF0F172A);
  static const Color lightInkSecondary = Color(0xFF475569);
  static const Color lightInkTertiary = Color(0xFF64748B);

  // ── Dark Borders ───────────────────────────────────────────────────
  static const List<Color> windowTopLitGradient = [
    Color(0x3DFFFFFF), // 0.24
    Color(0x14FFFFFF), // 0.08
    Color(0x0AFFFFFF), // 0.04
  ];
  static const List<Color> windowTopLitGradientHighContrast = [
    Color(0x70FFFFFF), // 0.44
    Color(0x33FFFFFF), // 0.20
    Color(0x0AFFFFFF), // 0.04
  ];
  static const List<Color> lightTopLitGradient = [
    Color(0xEBFFFFFF), // 0.92
    Color(0x80FFFFFF), // 0.50
    Color(0x2E0F172A), // subtle bottom anchor
  ];
  static const Color cardSubtleBorder = Color(0x12FFFFFF); // white 0.07
  static const Color hairlineDivider = Color(0x12FFFFFF); // white 0.07
  static const Color lightCardSubtleBorder = Color(0x180F172A);
  static const Color lightHairlineDivider = Color(0x140F172A);
  static const Color focusRing = Color(0x61FFFFFF); // white 0.38
  static const Color highContrastStroke = Color(0x4DFFFFFF); // white 0.30

  // ── Aurora Presets ─────────────────────────────────────────────────
  static const LiquidAuroraPreset brandBlue = LiquidAuroraPreset(
    stop0: Color.fromRGBO(38, 99, 235, 1.0), // [0.15, 0.39, 0.92]
    stop1: Color.fromRGBO(56, 189, 247, 1.0), // [0.22, 0.74, 0.97]
    stop2: Color.fromRGBO(79, 69, 230, 1.0), // [0.31, 0.27, 0.90]
  );
  static const LiquidAuroraPreset substageIndigo = LiquidAuroraPreset(
    stop0: Color.fromRGBO(66, 56, 201, 1.0), // [0.26, 0.22, 0.79]
    stop1: Color.fromRGBO(130, 140, 247, 1.0), // [0.51, 0.55, 0.97]
    stop2: Color.fromRGBO(110, 41, 217, 1.0), // [0.43, 0.16, 0.85]
  );
  static const LiquidAuroraPreset activeEmerald = LiquidAuroraPreset(
    stop0: Color.fromRGBO(5, 150, 105, 1.0), // [0.02, 0.59, 0.41]
    stop1: Color.fromRGBO(51, 212, 153, 1.0), // [0.20, 0.83, 0.60]
    stop2: Color.fromRGBO(3, 133, 199, 1.0), // [0.01, 0.52, 0.78]
  );
  static const LiquidAuroraPreset warningAmber = LiquidAuroraPreset(
    stop0: Color.fromRGBO(194, 64, 13, 1.0), // [0.76, 0.25, 0.05]
    stop1: Color.fromRGBO(250, 145, 61, 1.0), // [0.98, 0.57, 0.24]
    stop2: Color.fromRGBO(191, 23, 92, 1.0), // [0.75, 0.09, 0.36]
  );

  // ── Radii (Continuous Curvature) ───────────────────────────────────
  static const double radiusXs = 8;
  static const double radiusSm = 10;
  static const double radiusMd = 12;
  static const double radiusLg = 14;
  static const double radiusXl = 16;
  static const double radius2xl = 22;
  static const double radius3xl = 24;
  static const double radius4xl = 26;
  static const double radiusMenu = 28;
  static const double radiusDialog = 34;
  static const double radiusSheet = 34;
  static const double radiusFull = 9999;

  /// 同心圆角公式：R_inner = max(0, R_outer - inset)
  static double concentricRadius(double outer, double inset) =>
      math.max(0.0, outer - inset);

  /// LiquidUI 连续超椭圆平滑圆角（smoothing = 1，对齐 Apple continuous curvature）。
  /// Flutter 的 `ContinuousRectangleBorder` 实际视觉曲率约需 `radius * 1.45` 以贴近 squircle。
  static ContinuousRectangleBorder continuousShape(
    double radius, {
    BorderSide side = BorderSide.none,
  }) {
    final scaled = radius >= 999 ? radius : radius * 1.35;
    return ContinuousRectangleBorder(
      borderRadius: BorderRadius.circular(scaled),
      side: side,
    );
  }

  static ContinuousRectangleBorder continuousTopShape(
    double radius, {
    BorderSide side = BorderSide.none,
  }) {
    final scaled = radius * 1.35;
    return ContinuousRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(scaled)),
      side: side,
    );
  }

  // ── Control Heights ────────────────────────────────────────────────
  static const double controlHeightXs = 20;
  static const double controlHeightSm = 28;
  static const double controlHeightMd = 36;
  static const double controlHeightLg = 44;

  // ── Glass Tints ────────────────────────────────────────────────────
  static const double primaryGlassRest = 0.92;
  static const double primaryGlassHover = 0.98;
  static const double primaryGlassPressed = 0.80;
  static const double primaryGlassDisabled = 0.38;

  static const double secondaryGlassRest = 0.06;
  static const double secondaryGlassHover = 0.12;
  static const double secondaryGlassPressed = 0.18;
  static const double secondaryGlassDisabled = 0.03;

  static const double iconGlassRest = 0.06;
  static const double iconGlassHover = 0.12;
  static const double iconGlassPressed = 0.18;

  // ── Text Shadows on Clear Glass ────────────────────────────────────
  static const Shadow darkTextShadow = Shadow(
    color: Color(0x52000000), // rgba(0,0,0,0.32)
    blurRadius: 2,
    offset: Offset(0, 0.5),
  );
  static const Shadow lightTextShadow = Shadow(
    color: Color(0x73FFFFFF), // rgba(255,255,255,0.45)
    blurRadius: 2,
    offset: Offset(0, 0.5),
  );

  // ── Motion ─────────────────────────────────────────────────────────
  static const Duration hoverDuration = Duration(milliseconds: 140);
  static const double hoverScale = 1.01;
  static const Duration pressDuration = Duration(milliseconds: 90);
  static const double pressScale = 0.985;
  static const Duration iconHoverDuration = Duration(milliseconds: 120);
  static const double iconHoverScale = 1.04;
  static const Duration iconPressDuration = Duration(milliseconds: 80);
  static const double iconPressScale = 0.96;
  static const Duration disclosureDuration = Duration(milliseconds: 240);
  static const Curve disclosureCurve = Cubic(0.22, 1.0, 0.36, 1.0);
}
