import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../models/comic.dart' hide Theme;
import '../theme/app_radius.dart';
import '../theme/liquid_glass_tokens.dart';
import '../utils/adaptive_motion.dart';
import '../utils/cover_brightness_filter.dart';
import 'cover_image.dart';
import 'liquid_glass_kit.dart';

/// 轻量直通背景容器（保留符号兼容，零花哨网格干扰）。
class AuthKitBackdrop extends StatelessWidget {
  const AuthKitBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// 清晰现代标题文本（保留符号兼容）。
class AuthKitGradientText extends StatelessWidget {
  const AuthKitGradientText(
    this.text, {
    super.key,
    required this.style,
    this.maxLines,
    this.overflow = TextOverflow.ellipsis,
  });

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow overflow;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: maxLines,
      overflow: overflow,
      style: style,
    );
  }
}

/// 简洁语义标签（保留符号兼容）。
class AuthKitEyebrow extends StatelessWidget {
  const AuthKitEyebrow({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: cs.onSurfaceVariant,
        letterSpacing: 0.6,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

/// 温和入场淡入上滑微交互。
class StudioStaggeredReveal extends StatefulWidget {
  const StudioStaggeredReveal({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.offsetY = 10,
  });

  final Widget child;
  final Duration delay;
  final double offsetY;

  @override
  State<StudioStaggeredReveal> createState() => _StudioStaggeredRevealState();
}

class _StudioStaggeredRevealState extends State<StudioStaggeredReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
  );
  late final Animation<double> _opacity = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void initState() {
    super.initState();
    if (widget.delay == Duration.zero) {
      _controller.forward();
    } else {
      Future<void>.delayed(widget.delay, () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (prefersReducedMotion(context)) return widget.child;
    return AnimatedBuilder(
      animation: _opacity,
      child: widget.child,
      builder: (context, child) {
        final t = _opacity.value;
        final scale = 0.975 + 0.025 * t;
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, widget.offsetY * (1 - t)),
            child: Transform.scale(scale: scale, child: child),
          ),
        );
      },
    );
  }
}

/// React Bits `BlurText` 风格入场：标题文字从轻微柔焦 + 上移平滑聚焦清晰。
class StudioBlurTextReveal extends StatefulWidget {
  const StudioBlurTextReveal({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 340),
    this.offsetY = 8,
    this.maxSigma = 5.0,
  });

  final Widget child;
  final Duration duration;
  final double offsetY;
  final double maxSigma;

  @override
  State<StudioBlurTextReveal> createState() => _StudioBlurTextRevealState();
}

class _StudioBlurTextRevealState extends State<StudioBlurTextReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void initState() {
    super.initState();
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (prefersReducedMotion(context)) return widget.child;
    return AnimatedBuilder(
      animation: _curve,
      child: widget.child,
      builder: (context, child) {
        final t = _curve.value;
        final sigma = widget.maxSigma * (1 - t);
        Widget current = Transform.translate(
          offset: Offset(0, widget.offsetY * (1 - t)),
          child: Opacity(opacity: t.clamp(0.0, 1.0), child: child),
        );
        if (sigma > 0.15) {
          current = ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
            child: current,
          );
        }
        return current;
      },
    );
  }
}

/// React Bits `SpotlightCard` 风格：悬停时追踪光标的柔和径向聚光灯效果。
class StudioSpotlightSurface extends StatefulWidget {
  const StudioSpotlightSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(14)),
    this.spotlightColor,
    this.radius = 220,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final Color? spotlightColor;
  final double radius;

  @override
  State<StudioSpotlightSurface> createState() => _StudioSpotlightSurfaceState();
}

class _StudioSpotlightSurfaceState extends State<StudioSpotlightSurface>
    with SingleTickerProviderStateMixin {
  final ValueNotifier<Offset?> _pointerNotifier = ValueNotifier<Offset?>(null);
  late final AnimationController _opacityController;
  late final Listenable _paintListenable;

  @override
  void initState() {
    super.initState();
    _opacityController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      value: 0.0,
    );
    _paintListenable = Listenable.merge([_pointerNotifier, _opacityController]);
  }

  @override
  void dispose() {
    _pointerNotifier.dispose();
    _opacityController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (prefersReducedMotion(context)) return widget.child;
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final glowColor =
        widget.spotlightColor ??
        (isDark
            ? cs.primary.withValues(alpha: 0.11)
            : cs.primary.withValues(alpha: 0.06));

    return MouseRegion(
      onEnter: (e) {
        _pointerNotifier.value = e.localPosition;
        _opacityController.forward();
      },
      onHover: (e) {
        _pointerNotifier.value = e.localPosition;
      },
      onExit: (_) {
        _opacityController.reverse();
      },
      child: ClipRRect(
        borderRadius: widget.borderRadius,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            widget.child,
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _SpotlightGlowPainter(
                      repaint: _paintListenable,
                      pointerNotifier: _pointerNotifier,
                      opacityController: _opacityController,
                      color: glowColor,
                      radius: widget.radius,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpotlightGlowPainter extends CustomPainter {
  const _SpotlightGlowPainter({
    required super.repaint,
    required this.pointerNotifier,
    required this.opacityController,
    required this.color,
    required this.radius,
  });

  final ValueNotifier<Offset?> pointerNotifier;
  final AnimationController opacityController;
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final c = pointerNotifier.value;
    final opacity = opacityController.value;
    if (c == null || opacity <= 0.005) return;
    final effectiveColor = color.withValues(alpha: color.a * opacity);
    final rect = Rect.fromCircle(center: c, radius: radius);
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [effectiveColor, effectiveColor.withValues(alpha: 0)],
        stops: const [0.0, 1.0],
      ).createShader(rect);
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(covariant _SpotlightGlowPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}

/// React Bits `Magnet` 风格：悬停时向光标方向产生克制磁吸位移，移出弹性回位。
class StudioMagnet extends StatefulWidget {
  const StudioMagnet({
    super.key,
    required this.child,
    this.maxOffset = 4.5,
  });

  final Widget child;
  final double maxOffset;

  @override
  State<StudioMagnet> createState() => _StudioMagnetState();
}

class _StudioMagnetState extends State<StudioMagnet> {
  Offset _offset = Offset.zero;

  void _updateOffset(Offset localPosition) {
    final size = context.size;
    if (size == null || size.width <= 0 || size.height <= 0) return;
    final dx = ((localPosition.dx / size.width) - 0.5) * 2;
    final dy = ((localPosition.dy / size.height) - 0.5) * 2;
    final target = Offset(
      (dx * widget.maxOffset).clamp(-widget.maxOffset, widget.maxOffset),
      (dy * widget.maxOffset).clamp(-widget.maxOffset, widget.maxOffset),
    );
    if ((target - _offset).distanceSquared > 0.04) {
      setState(() => _offset = target);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (prefersReducedMotion(context)) return widget.child;
    return MouseRegion(
      onHover: (e) => _updateOffset(e.localPosition),
      onExit: (_) {
        if (_offset != Offset.zero) setState(() => _offset = Offset.zero);
      },
      child: TweenAnimationBuilder<Offset>(
        tween: Tween<Offset>(end: _offset),
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        child: widget.child,
        builder: (context, value, child) =>
            Transform.translate(offset: value, child: child),
      ),
    );
  }
}

/// React Bits `ClickSpark` 风格：点击瞬间在触点绽放克制微光射线。
class StudioClickSpark extends StatefulWidget {
  const StudioClickSpark({
    super.key,
    required this.child,
    this.sparkColor,
    this.sparkCount = 8,
    this.sparkRadius = 18,
  });

  final Widget child;
  final Color? sparkColor;
  final int sparkCount;
  final double sparkRadius;

  @override
  State<StudioClickSpark> createState() => _StudioClickSparkState();
}

class _StudioClickSparkState extends State<StudioClickSpark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );
  Offset? _origin;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _trigger(Offset localPosition) {
    if (prefersReducedMotion(context)) return;
    setState(() => _origin = localPosition);
    _controller.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.sparkColor ?? Theme.of(context).colorScheme.primary;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) => _trigger(e.localPosition),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          widget.child,
          if (_origin != null)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) {
                    if (_controller.isDismissed || _controller.isCompleted) {
                      return const SizedBox.shrink();
                    }
                    final t = Curves.easeOutQuart.transform(_controller.value);
                    return CustomPaint(
                      painter: _ClickSparkPainter(
                        origin: _origin!,
                        progress: t,
                        color: color,
                        count: widget.sparkCount,
                        maxRadius: widget.sparkRadius,
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ClickSparkPainter extends CustomPainter {
  const _ClickSparkPainter({
    required this.origin,
    required this.progress,
    required this.color,
    required this.count,
    required this.maxRadius,
  });

  final Offset origin;
  final double progress;
  final Color color;
  final int count;
  final double maxRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final alpha = (1.0 - progress).clamp(0.0, 1.0);
    if (alpha <= 0.01) return;
    final paint = Paint()
      ..color = color.withValues(alpha: alpha * 0.85)
      ..strokeWidth = 1.8 * (1 - progress * 0.4)
      ..strokeCap = StrokeCap.round;
    final inner = maxRadius * (0.25 + 0.55 * progress);
    final outer = maxRadius * (0.45 + 0.55 * progress);
    for (var i = 0; i < count; i++) {
      final angle = (2 * math.pi * i) / count;
      final dir = Offset(math.cos(angle), math.sin(angle));
      canvas.drawLine(origin + dir * inner, origin + dir * outer, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ClickSparkPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.origin != origin;
}

/// Liquid Glass 清透悬浮容器（对齐 `Duoasa/Liquid-Glass-Design-Spec` Layer 4）：
/// 仅用于悬浮胶囊、下拉菜单弹层、底部弹窗、阅读器 HUD 等下方有真实画面透出的窗口，
/// 采用低雾度清透模糊 + 顶部受光渐变高光描边（0.24 -> 0.08 -> 0.04）+ 无障碍 4 态回退。
class StudioGlassSurface extends StatelessWidget {
  const StudioGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(
      Radius.circular(LiquidGlassTokens.radiusLg),
    ),
    this.sigma = 16,
    this.tint,
    this.borderColor,
    this.shadows,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double sigma;
  final Color? tint;
  final Color? borderColor;
  final List<BoxShadow>? shadows;

  @override
  Widget build(BuildContext context) {
    if (borderColor == null) {
      return LiquidGlassContainer(
        borderRadius: borderRadius,
        sigma: sigma,
        tint: tint,
        shadows: shadows,
        child: child,
      );
    }

    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final reduced = prefersReducedMotion(context);
    final highContrast = MediaQuery.highContrastOf(context);

    final boxShadows =
        shadows ??
        [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.08),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ];

    final surface = DecoratedBox(
      decoration: BoxDecoration(
        color: reduced
            ? (isDark
                  ? const Color(0xEC12141C)
                  : Colors.white.withValues(alpha: 0.94))
            : (tint ??
                  (isDark
                      ? Colors.white.withValues(alpha: 0.065)
                      : Colors.white.withValues(alpha: 0.62))),
        borderRadius: borderRadius,
        border: Border.all(
          color: highContrast && isDark
              ? LiquidGlassTokens.highContrastStroke
              : borderColor!,
          width: highContrast ? 1.0 : 0.75,
        ),
      ),
      child: child,
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: boxShadows,
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: reduced
            ? surface
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                child: surface,
              ),
      ),
    );
  }
}

/// Liquid Glass 四层光学底板（Layer 1 深色 Scrim + Layer 2 暗色微极光，兼容浅色模式）：
/// 在深色模式下以 `brandBlue` 低频暗色微极光 + 0.15 顶部径向柔光为清透玻璃提供真实折射色源；
/// 浅色模式下提供轻盈冷白微极光底板，本身 100% 不透明（零重影）。
class StudioAmbientBackdrop extends StatelessWidget {
  const StudioAmbientBackdrop({
    super.key,
    required this.child,
    this.intensity = 1.0,
    this.aurora = LiquidGlassTokens.brandBlue,
  });

  final Widget child;
  final double intensity;
  final LiquidAuroraPreset aurora;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final isAmoled = isDark && cs.surface == Colors.black;

    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _StudioAmbientBackdropPainter(
                baseColor: isAmoled
                    ? Colors.black
                    : (isDark
                          ? const Color(0xFF0A0D15)
                          : LiquidGlassTokens.lightCanvasBase),
                stop0: cs.primary,
                stop1: cs.tertiary,
                stop2: cs.secondary,
                radialOpacity: aurora.radialOpacity,
                isDark: isDark,
                isAmoled: isAmoled,
                intensity: intensity,
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _StudioAmbientBackdropPainter extends CustomPainter {
  const _StudioAmbientBackdropPainter({
    required this.baseColor,
    required this.stop0,
    required this.stop1,
    required this.stop2,
    required this.radialOpacity,
    required this.isDark,
    required this.isAmoled,
    required this.intensity,
  });

  final Color baseColor;
  final Color stop0;
  final Color stop1;
  final Color stop2;
  final double radialOpacity;
  final bool isDark;
  final bool isAmoled;
  final double intensity;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = baseColor);

    final scale = (isAmoled ? 0.50 : 1.0) * intensity;
    final maxDim = math.max(size.width, size.height);
    if (maxDim <= 0) return;

    // Layer 1: Dark scrim subtle luminance slope (scrimTop -> scrimBottom)
    if (isDark && !isAmoled) {
      final scrimPaint = Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x0DFFFFFF), Color(0x05FFFFFF), Color(0x14000000)],
          stops: [0.0, 0.45, 1.0],
        ).createShader(rect);
      canvas.drawRect(rect, scrimPaint);
    }

    void drawOrb(Offset center, double radius, Color color, double alpha) {
      final a = (alpha * scale).clamp(0.0, 0.45);
      if (a <= 0.001) return;
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: a),
            color.withValues(alpha: a * 0.38),
            color.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.50, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }

    // Layer 2: 低频暗色微极光（tokens.json auroraPresets，为上方清透玻璃提供清晰可折射色源）
    drawOrb(
      Offset(size.width * 0.48, size.height * 0.03),
      maxDim * 0.58,
      stop0,
      isDark ? radialOpacity * 1.95 : 0.20,
    );
    drawOrb(
      Offset(size.width * 0.88, size.height * 0.18),
      maxDim * 0.48,
      stop1,
      isDark ? radialOpacity * 1.55 : 0.16,
    );
    drawOrb(
      Offset(size.width * 0.12, size.height * 0.68),
      maxDim * 0.54,
      stop2,
      isDark ? radialOpacity * 1.45 : 0.14,
    );
    drawOrb(
      Offset(size.width * 0.84, size.height * 0.90),
      maxDim * 0.44,
      stop1,
      isDark ? radialOpacity * 1.30 : 0.13,
    );
  }

  @override
  bool shouldRepaint(_StudioAmbientBackdropPainter oldDelegate) =>
      oldDelegate.baseColor != baseColor ||
      oldDelegate.stop0 != stop0 ||
      oldDelegate.stop1 != stop1 ||
      oldDelegate.stop2 != stop2 ||
      oldDelegate.radialOpacity != radialOpacity ||
      oldDelegate.isDark != isDark ||
      oldDelegate.isAmoled != isAmoled ||
      oldDelegate.intensity != intensity;
}

/// 按钮轻弹性按压反馈（严格对齐 Liquid Glass motion.press: 90ms / 0.985）。
class StudioPressScale extends StatefulWidget {
  const StudioPressScale({
    super.key,
    required this.child,
    this.pressedScale = LiquidGlassTokens.pressScale,
  });

  final Widget child;
  final double pressedScale;

  @override
  State<StudioPressScale> createState() => _StudioPressScaleState();
}

class _StudioPressScaleState extends State<StudioPressScale> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduced = prefersReducedMotion(context);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        if (!_pressed) setState(() => _pressed = true);
      },
      onPointerUp: (_) {
        if (_pressed) setState(() => _pressed = false);
      },
      onPointerCancel: (_) {
        if (_pressed) setState(() => _pressed = false);
      },
      child: AnimatedScale(
        scale: (_pressed && !reduced) ? widget.pressedScale : 1.0,
        duration: adaptiveDuration(context, LiquidGlassTokens.pressDuration),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// 现代影院级焦点画廊（Apple TV+ / Crunchyroll / MUBI 风格）：
/// 以漫画原画为全出血柔焦氛围底图 + 深色渐变蒙版，右侧清晰展示竖版海报，
/// 左侧极简排布标题、题材标签、热度与高对比主行动按钮。
class StudioEditorialSpotlight extends StatefulWidget {
  const StudioEditorialSpotlight({
    super.key,
    required this.comics,
    required this.sourceLabel,
    required this.ctaLabel,
    required this.onOpenComic,
  });

  final List<Comic> comics;
  final String sourceLabel;
  final String ctaLabel;
  final ValueChanged<Comic> onOpenComic;

  @override
  State<StudioEditorialSpotlight> createState() =>
      _StudioEditorialSpotlightState();
}

class _StudioEditorialSpotlightState extends State<StudioEditorialSpotlight> {
  int _index = 0;

  List<Comic> get _featured => widget.comics.take(5).toList(growable: false);

  void _step(int delta) {
    final len = _featured.length;
    if (len <= 1) return;
    setState(() => _index = (_index + delta + len) % len);
  }

  @override
  void didUpdateWidget(covariant StudioEditorialSpotlight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_index >= _featured.length) {
      _index = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _featured;
    if (list.isEmpty) return const SizedBox.shrink();
    final comic = list[_index.clamp(0, list.length - 1)];
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 680;
        final height = wide ? 248.0 : 204.0;
        final coverW = wide ? 142.0 : 104.0;
        final coverH = wide ? 196.0 : 146.0;

        return ClipRRect(
          borderRadius: AppRadius.lgR,
          child: SizedBox(
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // 1. 全出血封面氛围虚化底图
                AnimatedSwitcher(
                  duration: adaptiveDuration(
                    context,
                    const Duration(milliseconds: 360),
                  ),
                  child: SizedBox.expand(
                    key: ValueKey('hero-bg-${comic.pathWord}'),
                    child: ImageFiltered(
                      imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                      child: Transform.scale(
                        scale: 1.15,
                        child: CoverImage(
                          url: comic.cover,
                          width: double.infinity,
                          height: height,
                        ),
                      ),
                    ),
                  ),
                ),
                // 2. 影院级深色平滑蒙版（保证浅色/深色模式下前景文字都具备超高可读性）
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      stops: [0.0, 0.56, 1.0],
                      colors: [
                        Color(0xEC0B0C10),
                        Color(0xCC0D0E14),
                        Color(0x780D0E14),
                      ],
                    ),
                  ),
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0.55, 1.0],
                      colors: [
                        Colors.transparent,
                        Color(0xCC090A0D),
                      ],
                    ),
                  ),
                ),
                // 3. 主内容区
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    wide ? 32 : 18,
                    wide ? 24 : 16,
                    wide ? 32 : 18,
                    wide ? 20 : 14,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: adaptiveDuration(
                            context,
                            const Duration(milliseconds: 240),
                          ),
                          child: Column(
                            key: ValueKey('hero-meta-${comic.pathWord}'),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              // 来源标识胶囊
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.14),
                                  borderRadius: AppRadius.fullR,
                                ),
                                child: Text(
                                  widget.sourceLabel,
                                  style: tt.labelSmall?.copyWith(
                                    color: Colors.white.withValues(alpha: 0.92),
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              // 主标题
                              Text(
                                comic.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: (wide
                                        ? tt.headlineMedium
                                        : tt.titleLarge)
                                    ?.copyWith(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      height: 1.18,
                                      letterSpacing: -0.4,
                                    ),
                              ),
                              const SizedBox(height: 10),
                              // 题材与作者元信息
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (comic.authors.isNotEmpty)
                                    Text(
                                      comic.authors.first.name,
                                      style: tt.bodySmall?.copyWith(
                                        color: Colors.white.withValues(
                                          alpha: 0.78,
                                        ),
                                      ),
                                    ),
                                  for (final theme in comic.themes.take(3))
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(
                                          alpha: 0.10,
                                        ),
                                        borderRadius: AppRadius.xsR,
                                      ),
                                      child: Text(
                                        theme.name,
                                        style: tt.labelSmall?.copyWith(
                                          color: Colors.white.withValues(
                                            alpha: 0.85,
                                          ),
                                          fontSize: 11,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const Spacer(),
                              // 底部行动按钮 + 分页指示器
                              Row(
                                children: [
                                  StudioPressScale(
                                    child: FilledButton.icon(
                                      onPressed: () =>
                                          widget.onOpenComic(comic),
                                      style: FilledButton.styleFrom(
                                        backgroundColor: cs.primary,
                                        foregroundColor: Colors.white,
                                        shape: const StadiumBorder(),
                                        elevation: 0,
                                        padding: EdgeInsets.symmetric(
                                          horizontal: wide ? 20 : 16,
                                          vertical: wide ? 12 : 9,
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.play_arrow_rounded,
                                        size: 18,
                                      ),
                                      label: Text(
                                        widget.ctaLabel,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  if (list.length > 1) ...[
                                    _HeroPagerButton(
                                      icon: Icons.chevron_left_rounded,
                                      onTap: () => _step(-1),
                                    ),
                                    const SizedBox(width: 6),
                                    _HeroPagerButton(
                                      icon: Icons.chevron_right_rounded,
                                      onTap: () => _step(1),
                                    ),
                                    if (wide) ...[
                                      const SizedBox(width: 14),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          for (int i = 0; i < list.length; i++)
                                            GestureDetector(
                                              onTap: () =>
                                                  setState(() => _index = i),
                                              child: AnimatedContainer(
                                                duration: const Duration(
                                                  milliseconds: 200,
                                                ),
                                                margin: const EdgeInsets.only(
                                                  right: 5,
                                                ),
                                                width: i == _index ? 18 : 6,
                                                height: 5,
                                                decoration: BoxDecoration(
                                                  color: i == _index
                                                      ? Colors.white
                                                      : Colors.white.withValues(
                                                          alpha: 0.32,
                                                        ),
                                                  borderRadius: AppRadius.fullR,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(width: wide ? 28 : 14),
                      // 右侧高清立体封面海报
                      GestureDetector(
                        onTap: () => widget.onOpenComic(comic),
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: AnimatedSwitcher(
                            duration: adaptiveDuration(
                              context,
                              const Duration(milliseconds: 280),
                            ),
                            child: Container(
                              key: ValueKey('hero-poster-${comic.pathWord}'),
                              width: coverW,
                              height: coverH,
                              decoration: BoxDecoration(
                                borderRadius: AppRadius.mdR,
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.55),
                                    blurRadius: 24,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: AppRadius.mdR,
                                child: CoverBrightnessFilter(
                                  child: CoverImage(
                                    url: comic.cover,
                                    width: coverW,
                                    height: coverH,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HeroPagerButton extends StatelessWidget {
  const _HeroPagerButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.14),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 34,
          height: 34,
          child: Icon(icon, size: 19, color: Colors.white),
        ),
      ),
    );
  }
}

/// 桌面端与手机端统一的页面转场动画：
/// 与桌面端工作台切页保持一致的柔和淡入 + 轻微位移 + 0.985→1.0 缩放。
class StudioPageTransitionsBuilder extends PageTransitionsBuilder {
  const StudioPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (prefersReducedMotion(context)) return child;
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    final slide = Tween<Offset>(
      begin: const Offset(0, 0.024),
      end: Offset.zero,
    ).animate(curved);
    final scale = Tween<double>(begin: 0.985, end: 1.0).animate(curved);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: slide,
        child: ScaleTransition(scale: scale, child: child),
      ),
    );
  }
}
