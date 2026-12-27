import 'package:flutter/material.dart';

import '../theme/app_radius.dart';
import '../theme/liquid_glass_tokens.dart';
import '../utils/adaptive_motion.dart';
import 'studio_motion.dart';

/// A group of setting tiles separated by small gaps instead of dividers.
class SettingTileGroup extends StatelessWidget {
  final List<Widget> children;
  final Color? color;
  final double gap;
  final double outerRadius;
  final double innerRadius;
  final Gradient? firstTileGradient;

  /// [Axis.vertical] stacks tiles (default); [Axis.horizontal] puts them in a row.
  final Axis axis;

  /// When true, renders all vertical children inside a single unified rounded card
  /// separated by subtle inset hairline dividers instead of individual elevated slabs.
  final bool unified;

  const SettingTileGroup({
    super.key,
    required this.children,
    this.color,
    this.gap = 2,
    this.outerRadius = AppRadius.lg,
    this.innerRadius = AppRadius.xs,
    this.axis = Axis.vertical,
    this.firstTileGradient,
    this.unified = false,
  });

  BorderRadius _radiusFor(int index, int count, Axis axis) {
    if (count == 1) {
      return BorderRadius.circular(outerRadius);
    }
    final isFirst = index == 0;
    final isLast = index == count - 1;
    switch (axis) {
      case Axis.vertical:
        return BorderRadius.only(
          topLeft: Radius.circular(isFirst ? outerRadius : innerRadius),
          topRight: Radius.circular(isFirst ? outerRadius : innerRadius),
          bottomLeft: Radius.circular(isLast ? outerRadius : innerRadius),
          bottomRight: Radius.circular(isLast ? outerRadius : innerRadius),
        );
      case Axis.horizontal:
        return BorderRadius.only(
          topLeft: Radius.circular(isFirst ? outerRadius : innerRadius),
          bottomLeft: Radius.circular(isFirst ? outerRadius : innerRadius),
          topRight: Radius.circular(isLast ? outerRadius : innerRadius),
          bottomRight: Radius.circular(isLast ? outerRadius : innerRadius),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final bg = color ?? cs.surfaceContainerLow;
    final count = children.length;
    if (count == 0) return const SizedBox.shrink();

    if (axis == Axis.horizontal) {
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (int i = 0; i < count; i++) ...[
              Expanded(
                child: _SettingTile(
                  background: bg,
                  borderRadius: _radiusFor(i, count, Axis.horizontal),
                  gradient: i == 0 ? firstTileGradient : null,
                  child: children[i],
                ),
              ),
              if (i != count - 1) SizedBox(width: gap),
            ],
          ],
        ),
      );
    }

    // Liquid Glass Layer 3 单层暗色内嵌分组卡片（杜绝玻璃叠玻璃与双层边框）。
    final radius = BorderRadius.circular(LiquidGlassTokens.radiusLg);
    final reduced = prefersReducedMotion(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final cardDecoration = BoxDecoration(
      borderRadius: radius,
      color: color != null
          ? color!.withValues(alpha: reduced ? 0.90 : (isDark ? 0.34 : 0.74))
          : (isDark
                ? (reduced
                      ? LiquidGlassTokens.darkInsetCardReduced
                      : LiquidGlassTokens.darkInsetCard)
                : LiquidGlassTokens.lightInsetCard),
      border: Border.all(
        color: isDark
            ? (highContrast
                  ? LiquidGlassTokens.highContrastStroke
                  : LiquidGlassTokens.cardSubtleBorder)
            : LiquidGlassTokens.lightCardSubtleBorder,
        width: highContrast ? 1.0 : 0.65,
      ),
    );

    final innerCard = DecoratedBox(
      decoration: cardDecoration,
      child: Material(
        color: Colors.transparent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < count; i++) ...[
              if (i == 0 && firstTileGradient != null)
                Ink(
                  decoration: BoxDecoration(gradient: firstTileGradient),
                  child: children[i],
                )
              else
                children[i],
              if (i != count - 1)
                Divider(
                  height: 0.5,
                  thickness: 0.5,
                  indent: unified ? 58 : 10,
                  endIndent: 10,
                  color: isDark
                      ? LiquidGlassTokens.hairlineDivider
                      : LiquidGlassTokens.lightHairlineDivider,
                ),
            ],
          ],
        ),
      ),
    );

    return StudioSpotlightSurface(
      borderRadius: radius,
      child: ClipRRect(
        borderRadius: radius,
        child: innerCard,
      ),
    );
  }
}

class _SettingTile extends StatelessWidget {
  final Widget child;
  final Color background;
  final BorderRadius borderRadius;
  final Gradient? gradient;

  const _SettingTile({
    required this.child,
    required this.background,
    required this.borderRadius,
    this.gradient,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        border: isDark
            ? Border.all(color: Colors.white.withValues(alpha: 0.06))
            : Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Material(
        color: gradient == null ? background : Colors.transparent,
        borderRadius: borderRadius,
        clipBehavior: Clip.antiAlias,
        surfaceTintColor: Colors.transparent,
        child: gradient == null
            ? child
            : Ink(
                decoration: BoxDecoration(
                  gradient: gradient,
                  borderRadius: borderRadius,
                ),
                child: child,
              ),
      ),
    );
  }
}
