import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/liquid_glass_tokens.dart';
import '../utils/adaptive_motion.dart';

/// 顶部受光高光描边绘制器（top-lit specular rim）：
/// 按 `Liquid-Glass-Design-Spec` 绘制顶部亮、底部收敛的玻璃折射边缘。
class LiquidTopLitRimPainter extends CustomPainter {
  const LiquidTopLitRimPainter({
    required this.borderRadius,
    required this.colors,
    this.strokeWidth = 0.9,
  });

  final BorderRadius borderRadius;
  final List<Color> colors;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final inset = strokeWidth / 2;
    final rrect = borderRadius.toRRect(rect).deflate(inset);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.38, 1.0],
        colors: colors,
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(LiquidTopLitRimPainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.colors != colors;
}

/// 第 4 层：清透液态玻璃悬浮容器（Clear Liquid Glass + 内镜面高光 + Top-Lit Rim + 可调暗色羽化渐变）。
class LiquidGlassContainer extends StatelessWidget {
  const LiquidGlassContainer({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(
      Radius.circular(LiquidGlassTokens.radiusLg),
    ),
    this.sigma = 16,
    this.tint,
    this.enableFeatheredScrim = false,
    this.tintOpacity = 0.22,
    this.featherStart = 0.08,
    this.featherEnd = 0.92,
    this.featherPower = 1.6,
    this.edgeDarkening = 0.14,
    this.showInnerSheen = true,
    this.shadows,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double sigma;
  final Color? tint;
  final bool enableFeatheredScrim;
  final double tintOpacity;
  final double featherStart;
  final double featherEnd;
  final double featherPower;
  final double edgeDarkening;
  final bool showInnerSheen;
  final List<BoxShadow>? shadows;

  LinearGradient _buildFeatheredGradient() {
    final stops = <double>[0.0, featherStart, 0.5, featherEnd, 1.0];
    double curve(double t) =>
        math.pow(t.clamp(0.0, 1.0), featherPower).toDouble();
    final topA = (tintOpacity * 0.32).clamp(0.0, 0.85);
    final midA = (tintOpacity * curve(0.55)).clamp(0.0, 0.85);
    final botA = (tintOpacity + edgeDarkening).clamp(0.0, 0.90);
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: stops,
      colors: [
        Colors.black.withValues(alpha: topA),
        Colors.black.withValues(alpha: topA * 1.15),
        Colors.black.withValues(alpha: midA),
        Colors.black.withValues(alpha: botA * 0.88),
        Colors.black.withValues(alpha: botA),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final reduced = prefersReducedMotion(context);
    final highContrast = MediaQuery.highContrastOf(context);

    final rimColors = isDark
        ? (highContrast
              ? LiquidGlassTokens.windowTopLitGradientHighContrast
              : const [
                  Color(0x52FFFFFF), // 0.32 crisp top specular
                  Color(0x1CFFFFFF), // 0.11 mid rim
                  Color(0x0DFFFFFF), // 0.05 bottom anchor
                ])
        : LiquidGlassTokens.lightTopLitGradient;

    final boxShadows =
        shadows ??
        [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.09),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ];

    final Color fillColor = reduced
        ? (isDark
              ? const Color(0xEC12151F)
              : Colors.white.withValues(alpha: 0.94))
        : (tint ??
              (isDark
                  ? Colors.white.withValues(alpha: 0.085)
                  : Colors.white.withValues(alpha: 0.64)));

    Widget surface = DecoratedBox(
      decoration: BoxDecoration(
        color: fillColor,
        gradient: (!reduced && showInnerSheen)
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.36, 1.0],
                colors: isDark
                    ? [
                        Colors.white.withValues(alpha: 0.15),
                        Colors.white.withValues(alpha: 0.03),
                        Colors.white.withValues(alpha: 0.0),
                      ]
                    : [
                        Colors.white.withValues(alpha: 0.62),
                        Colors.white.withValues(alpha: 0.18),
                        Colors.white.withValues(alpha: 0.04),
                      ],
              )
            : null,
        borderRadius: borderRadius,
      ),
      child: child,
    );

    if (isDark && enableFeatheredScrim && !reduced) {
      surface = DecoratedBox(
        decoration: BoxDecoration(
          gradient: _buildFeatheredGradient(),
          borderRadius: borderRadius,
        ),
        child: surface,
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: boxShadows,
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: CustomPaint(
          foregroundPainter: LiquidTopLitRimPainter(
            borderRadius: borderRadius,
            colors: rimColors,
            strokeWidth: highContrast ? 1.15 : 0.9,
          ),
          child: reduced
              ? surface
              : BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                  child: surface,
                ),
        ),
      ),
    );
  }
}

/// 轻量液态玻璃胶囊/按钮壳（用于搜索条、圆形按钮、分段条、筛选条等高频控件）：
/// 自带清透模糊、内部镜面反光和顶部受光高光描边，避免平涂 Material 质感。
class LiquidGlassPill extends StatelessWidget {
  const LiquidGlassPill({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(
      Radius.circular(LiquidGlassTokens.radiusFull),
    ),
    this.tint,
    this.sigma = 14,
    this.selected = false,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final Color? tint;
  final double sigma;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final reduced = prefersReducedMotion(context);
    final highContrast = MediaQuery.highContrastOf(context);

    final baseTint =
        tint ??
        (selected
            ? (isDark
                  ? cs.primary.withValues(alpha: 0.30)
                  : cs.primary.withValues(alpha: 0.16))
            : (isDark
                  ? Colors.white.withValues(alpha: 0.075)
                  : Colors.white.withValues(alpha: 0.66)));

    final rimColors = isDark
        ? (selected
              ? [
                  Colors.white.withValues(alpha: 0.46),
                  cs.primary.withValues(alpha: 0.38),
                  Colors.white.withValues(alpha: 0.10),
                ]
              : (highContrast
                    ? LiquidGlassTokens.windowTopLitGradientHighContrast
                    : const [
                        Color(0x42FFFFFF),
                        Color(0x16FFFFFF),
                        Color(0x0AFFFFFF),
                      ]))
        : LiquidGlassTokens.lightTopLitGradient;

    final inner = DecoratedBox(
      decoration: BoxDecoration(
        color: reduced
            ? (isDark
                  ? const Color(0xE0161A26)
                  : Colors.white.withValues(alpha: 0.92))
            : baseTint,
        gradient: !reduced
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.45, 1.0],
                colors: isDark
                    ? [
                        Colors.white.withValues(alpha: selected ? 0.22 : 0.12),
                        Colors.white.withValues(alpha: 0.02),
                        Colors.transparent,
                      ]
                    : [
                        Colors.white.withValues(alpha: 0.58),
                        Colors.white.withValues(alpha: 0.12),
                        Colors.transparent,
                      ],
              )
            : null,
        borderRadius: borderRadius,
      ),
      child: child,
    );

    return ClipRRect(
      borderRadius: borderRadius,
      child: CustomPaint(
        foregroundPainter: LiquidTopLitRimPainter(
          borderRadius: borderRadius,
          colors: rimColors,
          strokeWidth: highContrast ? 1.0 : 0.8,
        ),
        child: reduced
            ? inner
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                child: inner,
              ),
      ),
    );
  }
}

/// 第 3 层：单层暗色内嵌容器卡片（Inset Dark Card）。
///
/// 严格遵循规范：暗色模式为 `rgba(0,0,0,0.22)` + 顶部微亮发丝描边，
/// 杜绝玻璃叠玻璃与双层边框；浅色模式平滑退化为通透薄雾白卡。
class LiquidInsetCard extends StatelessWidget {
  const LiquidInsetCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.radius = LiquidGlassTokens.radiusLg,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduced = prefersReducedMotion(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final br = BorderRadius.circular(radius);

    final bg =
        color ??
        (isDark
            ? (reduced
                  ? LiquidGlassTokens.darkInsetCardReduced
                  : LiquidGlassTokens.darkInsetCard)
            : LiquidGlassTokens.lightInsetCard);

    final borderColor = isDark
        ? (highContrast
              ? LiquidGlassTokens.highContrastStroke
              : LiquidGlassTokens.cardSubtleBorder)
        : LiquidGlassTokens.lightCardSubtleBorder;

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: br,
        border: Border.all(
          color: borderColor,
          width: highContrast ? 1.0 : 0.65,
        ),
      ),
      child: child,
    );
  }
}

/// 0.5px 内缩 10px 发丝线分隔符（`components.md` 单层卡片内部唯一允许的分隔线）。
class LiquidHairlineDivider extends StatelessWidget {
  const LiquidHairlineDivider({super.key, this.indent = 10});

  final double indent;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Divider(
      height: 0.5,
      thickness: 0.5,
      indent: indent,
      endIndent: indent,
      color: isDark
          ? LiquidGlassTokens.hairlineDivider
          : LiquidGlassTokens.lightHairlineDivider,
    );
  }
}

/// 发光微胶囊标签（Luminous Glass Micro-Badge，如更新/未读/在线状态）。
class LiquidGlassMicroBadge extends StatelessWidget {
  const LiquidGlassMicroBadge({
    super.key,
    required this.label,
    this.icon,
    this.tint = LiquidGlassTokens.emeraldGlassTint,
    this.solidFallback = LiquidGlassTokens.emeraldSolidFallback,
  });

  final String label;
  final IconData? icon;
  final Color tint;
  final Color solidFallback;

  @override
  Widget build(BuildContext context) {
    final reduced = prefersReducedMotion(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final bg = (reduced || highContrast) ? solidFallback : tint;
    final br = BorderRadius.circular(LiquidGlassTokens.radiusFull);

    final badge = Container(
      height: LiquidGlassTokens.controlHeightXs,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: br,
        border: Border.all(
          color: Colors.white.withValues(alpha: highContrast ? 0.42 : 0.28),
          width: 0.65,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: Colors.white),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: Colors.white,
              height: 1.0,
              shadows: [LiquidGlassTokens.darkTextShadow],
            ),
          ),
        ],
      ),
    );

    if (reduced) return badge;
    return ClipRRect(
      borderRadius: br,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: badge,
      ),
    );
  }
}
