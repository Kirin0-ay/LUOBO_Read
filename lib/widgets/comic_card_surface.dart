import 'package:flutter/material.dart';

import '../theme/app_radius.dart';
import '../theme/app_shadows.dart';
import '../theme/liquid_glass_tokens.dart';
import '../utils/adaptive_motion.dart';

/// 现代无边框海报卡片容器：
/// 12px 圆角纯画面展示 + 悬停微浮起与封面轻缓缩放（1.035x）+ 零冗余边框与角标干扰。
class ComicCardSurface extends StatefulWidget {
  final Widget child;
  final BorderRadius? borderRadius;
  final bool showHoverArrow;

  const ComicCardSurface({
    super.key,
    required this.child,
    this.borderRadius,
    this.showHoverArrow = false,
  });

  @override
  State<ComicCardSurface> createState() => _ComicCardSurfaceState();
}

class _ComicCardSurfaceState extends State<ComicCardSurface> {
  bool _hovered = false;
  bool _pressed = false;
  Offset _normalizedPointer = Offset.zero;

  void _updatePointer(Offset localPosition) {
    final size = context.size;
    if (size == null || size.width <= 0 || size.height <= 0) return;
    final nx = ((localPosition.dx / size.width) - 0.5) * 2;
    final ny = ((localPosition.dy / size.height) - 0.5) * 2;
    final next = Offset(nx.clamp(-1.0, 1.0), ny.clamp(-1.0, 1.0));
    if ((next - _normalizedPointer).distanceSquared > 0.0025) {
      setState(() => _normalizedPointer = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final radius = widget.borderRadius ?? AppRadius.mdR;
    final reduced = prefersReducedMotion(context);
    final hoverActive = _hovered && !reduced;
    final pressActive = _pressed && !reduced;
    final interactiveActive = (_hovered || _pressed) && !reduced;
    final targetTilt = interactiveActive ? _normalizedPointer : Offset.zero;

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        _updatePointer(e.localPosition);
        if (!_pressed) setState(() => _pressed = true);
      },
      onPointerMove: (e) {
        if (_pressed) _updatePointer(e.localPosition);
      },
      onPointerUp: (_) {
        if (_pressed) {
          setState(() {
            _pressed = false;
            if (!_hovered) _normalizedPointer = Offset.zero;
          });
        }
      },
      onPointerCancel: (_) {
        if (_pressed) {
          setState(() {
            _pressed = false;
            if (!_hovered) _normalizedPointer = Offset.zero;
          });
        }
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (e) {
          setState(() => _hovered = true);
          _updatePointer(e.localPosition);
        },
        onHover: (e) => _updatePointer(e.localPosition),
        onExit: (_) => setState(() {
          _hovered = false;
          _normalizedPointer = Offset.zero;
        }),
        child: TweenAnimationBuilder<Offset>(
          tween: Tween<Offset>(end: targetTilt),
          duration: adaptiveDuration(
            context,
            const Duration(milliseconds: 190),
          ),
          curve: Curves.easeOutCubic,
          builder: (context, tilt, child) {
            final matrix = Matrix4.identity()
              ..setEntry(3, 2, 0.0011)
              ..rotateX(-tilt.dy * 0.068)
              ..rotateY(tilt.dx * 0.068);
            if (hoverActive) {
              matrix.translateByDouble(0.0, -3.5, 0.0, 1.0);
            }
            return Transform(
              alignment: Alignment.center,
              transform: matrix,
              child: child,
            );
          },
          child: AnimatedScale(
            scale: pressActive ? LiquidGlassTokens.pressScale : 1.0,
            duration: adaptiveDuration(
              context,
              LiquidGlassTokens.pressDuration,
            ),
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              duration: adaptiveDuration(
                context,
                const Duration(milliseconds: 220),
              ),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                borderRadius: radius,
                boxShadow: (_hovered || _pressed)
                    ? AppShadows.md(cs)
                    : AppShadows.sm(cs),
              ),
              foregroundDecoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(
                          alpha: (_hovered || _pressed) ? 0.34 : 0.14,
                        )
                      : Colors.white.withValues(
                          alpha: (_hovered || _pressed) ? 0.85 : 0.55,
                        ),
                  width: 0.75,
                ),
              ),
              child: ClipRRect(
                borderRadius: radius,
                child: ColoredBox(
                  color: cs.surfaceContainer,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedScale(
                        scale: hoverActive ? 1.038 : 1.0,
                        duration: adaptiveDuration(
                          context,
                          const Duration(milliseconds: 260),
                        ),
                        curve: Curves.easeOutCubic,
                        child: widget.child,
                      ),
                      // React Bits GlareHover 风格：悬停时光泽沿光标方向柔滑掠过封面。
                      if (!reduced)
                        IgnorePointer(
                          child: AnimatedOpacity(
                            opacity: interactiveActive ? 1.0 : 0.0,
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOutCubic,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: RadialGradient(
                                  center: Alignment(
                                    _normalizedPointer.dx * 0.75,
                                    _normalizedPointer.dy * 0.75,
                                  ),
                                  radius: 0.95,
                                  colors: [
                                    Colors.white.withValues(
                                      alpha: isDark ? 0.16 : 0.22,
                                    ),
                                    Colors.white.withValues(alpha: 0.0),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
