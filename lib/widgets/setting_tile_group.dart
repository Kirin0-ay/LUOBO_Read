import 'package:flutter/material.dart';

import '../theme/app_radius.dart';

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

  const SettingTileGroup({
    super.key,
    required this.children,
    this.color,
    this.gap = 2,
    this.outerRadius = AppRadius.lg,
    this.innerRadius = AppRadius.xs,
    this.axis = Axis.vertical,
    this.firstTileGradient,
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
    final bg = color ?? cs.surfaceBright;
    final count = children.length;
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
    return Column(
      children: [
        for (int i = 0; i < count; i++) ...[
          _SettingTile(
            background: bg,
            borderRadius: _radiusFor(i, count, Axis.vertical),
            gradient: i == 0 ? firstTileGradient : null,
            child: children[i],
          ),
          if (i != count - 1) SizedBox(height: gap),
        ],
      ],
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
    final elevation = Theme.of(context).cardTheme.elevation ?? 0;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.9)),
      ),
      child: Material(
        color: gradient == null ? background : Colors.transparent,
        borderRadius: borderRadius,
        clipBehavior: Clip.antiAlias,
        elevation: elevation,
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
