import 'package:flutter/material.dart';

import '../theme/app_radius.dart';
import '../theme/app_shadows.dart';
import '../utils/adaptive_motion.dart';

/// Shared clipped surface for manga cover cards.
class ComicCardSurface extends StatefulWidget {
  final Widget child;
  final BorderRadius? borderRadius;

  const ComicCardSurface({super.key, required this.child, this.borderRadius});

  @override
  State<ComicCardSurface> createState() => _ComicCardSurfaceState();
}

class _ComicCardSurfaceState extends State<ComicCardSurface> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = widget.borderRadius ?? AppRadius.lgR;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: adaptiveDuration(context, const Duration(milliseconds: 160)),
        curve: Curves.easeOutCubic,
        transform: _hovered ? Matrix4.translationValues(0, -2, 0) : null,
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: _hovered ? AppShadows.md(cs) : const [],
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(
            color: _hovered
                ? cs.primary.withValues(alpha: 0.65)
                : cs.outlineVariant,
          ),
        ),
        child: Card(
          clipBehavior: Clip.antiAlias,
          margin: EdgeInsets.zero,
          shape: widget.borderRadius == null
              ? null
              : RoundedRectangleBorder(borderRadius: widget.borderRadius!),
          child: widget.child,
        ),
      ),
    );
  }
}
