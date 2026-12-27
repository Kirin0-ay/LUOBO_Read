import 'dart:math' as math;
import 'dart:ui' show ImageFilter;
import 'dart:ui' as ui show FragmentProgram, Image, ImageFilter, PictureRecorder, lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../theme/liquid_glass_tokens.dart';
import '../utils/adaptive_motion.dart';
import 'liquid_glass_kit.dart';
import 'liquid_glass_lens_shader.dart';

/// LiquidUI `GlassSegmented`：
/// 同心圆角玻璃轨道 + 可水平拖拽抬升的清透折射透镜滑块（支持点击与拖动手势）。
class LiquidGlassSegmentedItem<T> {
  const LiquidGlassSegmentedItem({
    required this.value,
    required this.label,
    this.icon,
    this.enabled = true,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool enabled;
}

class LiquidGlassSegmented<T> extends StatefulWidget {
  const LiquidGlassSegmented({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
    this.height = 40,
    this.outerRadius = LiquidGlassTokens.radiusFull,
    this.padding = 3.0,
    this.expand = false,
  });

  final List<LiquidGlassSegmentedItem<T>> items;
  final T value;
  final ValueChanged<T> onChanged;
  final double height;
  final double outerRadius;
  final double padding;
  final bool expand;

  @override
  State<LiquidGlassSegmented<T>> createState() =>
      _LiquidGlassSegmentedState<T>();
}

class _LiquidGlassSegmentedState<T> extends State<LiquidGlassSegmented<T>>
    with TickerProviderStateMixin {
  late final AnimationController _posController;
  late final AnimationController _liftController;

  ui.FragmentProgram? _program;
  ui.Image? _accentTextImage;
  String? _accentTextCacheKey;

  bool _dragging = false;
  bool _inTapFlight = false;
  double _targetFrac = 0.0;
  double _lastPos = 0.0;
  int _lastTickUs = 0;
  double _smoothedVelocity = 0.0;

  static const SpringDescription _spring = SpringDescription(
    mass: 1.0,
    stiffness: 320.0,
    damping: 23.0,
  );

  int get _selectedIndex {
    final idx = widget.items.indexWhere((e) => e.value == widget.value);
    return idx < 0 ? 0 : idx;
  }

  double _fractionForIndex(int idx) {
    final count = widget.items.length;
    if (count <= 1) return 0.0;
    return (idx / (count - 1)).clamp(0.0, 1.0);
  }

  double _rubberBand(double raw) {
    if (raw < 0.0) {
      final d = -raw;
      return -(d / (1.0 + d * 3.5)) * 0.24;
    }
    if (raw > 1.0) {
      final d = raw - 1.0;
      return 1.0 + (d / (1.0 + d * 3.5)) * 0.24;
    }
    return raw;
  }

  @override
  void initState() {
    super.initState();
    _targetFrac = _fractionForIndex(_selectedIndex);
    _lastPos = _targetFrac;
    _posController = AnimationController.unbounded(
      vsync: this,
      value: _targetFrac,
    )..addListener(_onPosTick);
    _liftController = AnimationController(
      vsync: this,
      value: 0.0,
      duration: const Duration(milliseconds: 145),
    );
    _program = LiquidGlassLensShaderCache.program;
    if (_program == null) {
      LiquidGlassLensShaderCache.load().then((p) {
        if (mounted && p != null) {
          setState(() => _program = p);
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant LiquidGlassSegmented<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newIdx = _selectedIndex;
    final newFrac = _fractionForIndex(newIdx);
    if (!_dragging && (newFrac - _targetFrac).abs() > 0.001) {
      _animateToFraction(newFrac, withFlightLift: true);
    }
  }

  void _onPosTick() {
    final nowUs = DateTime.now().microsecondsSinceEpoch;
    final pos = _posController.value;
    if (_lastTickUs > 0) {
      final dt = ((nowUs - _lastTickUs) / 1e6).clamp(0.004, 0.05);
      final instVel = ((pos - _lastPos) / dt).clamp(-6.0, 6.0) / 6.0;
      _smoothedVelocity = _smoothedVelocity * 0.72 + instVel * 0.28;
    }
    _lastPos = pos;
    _lastTickUs = nowUs;

    if (_inTapFlight &&
        !_dragging &&
        (pos - _targetFrac).abs() < 0.055 &&
        _smoothedVelocity.abs() < 0.14) {
      _inTapFlight = false;
      _liftController.animateTo(
        0.0,
        duration: const Duration(milliseconds: 175),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _animateToFraction(
    double targetFrac, {
    double initialVelocity = 0.0,
    bool withFlightLift = false,
  }) {
    _targetFrac = targetFrac;
    final reduced = prefersReducedMotion(context);
    if (reduced) {
      _inTapFlight = false;
      _posController.value = targetFrac;
      _liftController.value = 0.0;
      _smoothedVelocity = 0.0;
      return;
    }
    if (withFlightLift && (targetFrac - _posController.value).abs() > 0.05) {
      _inTapFlight = true;
      _liftController.animateTo(
        1.0,
        duration: const Duration(milliseconds: 105),
        curve: Curves.easeOutCubic,
      );
    }
    final sim = SpringSimulation(
      _spring,
      _posController.value,
      targetFrac,
      initialVelocity.clamp(-5.0, 5.0),
    );
    _posController.animateWith(sim).whenComplete(() {
      if (!mounted || _dragging) return;
      _smoothedVelocity = 0.0;
      if (_inTapFlight || _liftController.value > 0.01) {
        _inTapFlight = false;
        _liftController.animateTo(
          0.0,
          duration: const Duration(milliseconds: 165),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  void _updateDragFromLocalX(double localX, double innerW) {
    final count = widget.items.length;
    if (count <= 1 || innerW <= 0) return;
    final segW = innerW / count;
    final travel = innerW - segW;
    if (travel <= 0) return;
    final raw = (localX - segW / 2) / travel;
    final banded = _rubberBand(raw);
    if (!_dragging) {
      _dragging = true;
      _inTapFlight = false;
      _liftController.animateTo(
        1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
      );
    }
    _posController.value = banded;
  }

  void _commitDrag(double velocityPxPerSec, double innerW) {
    final count = widget.items.length;
    if (count == 0) return;
    _dragging = false;
    final currentFrac = _posController.value;
    final rawTargetIdx = count > 1
        ? (currentFrac * (count - 1)).round().clamp(0, count - 1)
        : 0;
    final targetIdx = widget.items[rawTargetIdx].enabled
        ? rawTargetIdx
        : _selectedIndex;
    final targetFrac = _fractionForIndex(targetIdx);

    if (widget.items[targetIdx].enabled &&
        widget.items[targetIdx].value != widget.value) {
      HapticFeedback.selectionClick();
      widget.onChanged(widget.items[targetIdx].value);
    }

    final segW = innerW / count;
    final travel = (innerW - segW).clamp(1.0, double.infinity);
    final normVel = (velocityPxPerSec / travel).clamp(-4.5, 4.5);
    _inTapFlight = true;
    _animateToFraction(targetFrac, initialVelocity: normVel);
  }

  ui.Image? _ensureAccentTextImage({
    required Size trackSize,
    required double dpr,
    required TextStyle baseStyle,
    required Color accentColor,
    required bool isDark,
    required TextDirection textDirection,
  }) {
    if (trackSize.width <= 1 || trackSize.height <= 1) return null;
    final key =
        '${trackSize.width.toStringAsFixed(1)}x${trackSize.height.toStringAsFixed(1)}'
        '@${dpr.toStringAsFixed(2)}|${accentColor.toARGB32()}|$isDark|'
        '${widget.padding}|${widget.items.map((e) => '${e.label}:${e.icon?.codePoint ?? 0}').join(',')}';
    if (_accentTextCacheKey == key && _accentTextImage != null) {
      return _accentTextImage;
    }

    final count = widget.items.length;
    final innerW =
        (trackSize.width - widget.padding * 2).clamp(0.0, double.infinity);
    final innerH =
        (trackSize.height - widget.padding * 2).clamp(0.0, double.infinity);
    final segW = count > 0 ? innerW / count : 0.0;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(dpr, dpr);

    final style = baseStyle.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: accentColor,
      shadows: isDark
          ? [
              Shadow(
                color: accentColor.withValues(alpha: 0.34),
                blurRadius: 6,
              ),
            ]
          : null,
    );

    for (int i = 0; i < count; i++) {
      final item = widget.items[i];
      final segLeft = widget.padding + i * segW;
      final segCenterY = widget.padding + innerH / 2;

      TextPainter? iconPainter;
      if (item.icon != null) {
        iconPainter = TextPainter(
          text: TextSpan(
            text: String.fromCharCode(item.icon!.codePoint),
            style: TextStyle(
              fontSize: 14,
              fontFamily: item.icon!.fontFamily,
              package: item.icon!.fontPackage,
              color: accentColor,
            ),
          ),
          textDirection: textDirection,
        )..layout();
      }

      final hasLabel = item.label.isNotEmpty;
      final iconSpace = iconPainter != null
          ? iconPainter.width + (hasLabel ? 4.0 : 0.0)
          : 0.0;
      TextPainter? textPainter;
      if (hasLabel) {
        final maxTextW = (segW - 8.0 - iconSpace).clamp(8.0, segW);
        textPainter = TextPainter(
          text: TextSpan(text: item.label, style: style),
          maxLines: 1,
          ellipsis: '…',
          textDirection: textDirection,
        )..layout(maxWidth: maxTextW);
      }

      final contentW = iconSpace + (textPainter?.width ?? 0.0);
      var dx = segLeft + (segW - contentW) / 2;
      if (iconPainter != null) {
        iconPainter.paint(
          canvas,
          Offset(dx, segCenterY - iconPainter.height / 2),
        );
        dx += iconSpace;
      }
      if (textPainter != null) {
        textPainter.paint(
          canvas,
          Offset(dx, segCenterY - textPainter.height / 2),
        );
      }
    }

    final picture = recorder.endRecording();
    final imgW = math.max(1, (trackSize.width * dpr).round());
    final imgH = math.max(1, (trackSize.height * dpr).round());
    final nextImage = picture.toImageSync(imgW, imgH);
    picture.dispose();

    _accentTextImage?.dispose();
    _accentTextImage = nextImage;
    _accentTextCacheKey = key;
    return _accentTextImage;
  }

  @override
  void dispose() {
    _posController.dispose();
    _liftController.dispose();
    _accentTextImage?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.items.length;
    if (count == 0) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final reduced = prefersReducedMotion(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final textDir = Directionality.of(context);
    final baseTextStyle =
        Theme.of(context).textTheme.labelMedium ?? const TextStyle(fontSize: 13);
    final outerBr = BorderRadius.circular(widget.outerRadius);

    Widget buildTrack() {
      return LayoutBuilder(
        builder: (context, constraints) {
          final totalW = constraints.maxWidth;
          final trackSize = Size(totalW, widget.height);
          final innerW =
              (totalW - widget.padding * 2).clamp(0.0, double.infinity);
          final segW = count > 0 ? innerW / count : 0.0;
          final baseLensH =
              (widget.height - widget.padding * 2).clamp(1.0, widget.height);

          final accentImage = _ensureAccentTextImage(
            trackSize: trackSize,
            dpr: dpr,
            baseStyle: baseTextStyle,
            accentColor: cs.primary,
            isDark: isDark,
            textDirection: textDir,
          );

          final trackBody = DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: outerBr,
              color: isDark
                  ? Colors.white.withValues(alpha: reduced ? 0.18 : 0.14)
                  : Colors.white.withValues(alpha: reduced ? 0.85 : 0.56),
              gradient: reduced
                  ? null
                  : LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.0, 0.5, 1.0],
                      colors: isDark
                          ? [
                              Colors.white.withValues(alpha: 0.18),
                              Colors.white.withValues(alpha: 0.12),
                              Colors.white.withValues(alpha: 0.15),
                            ]
                          : [
                              Colors.white.withValues(alpha: 0.72),
                              Colors.white.withValues(alpha: 0.46),
                              Colors.white.withValues(alpha: 0.60),
                            ],
                    ),
            ),
            child: CustomPaint(
              foregroundPainter: LiquidGlassOuterBevelPainter(
                borderRadius: outerBr,
                isDark: isDark,
              ),
              child: SizedBox(height: widget.height, width: totalW),
            ),
          );

          final unselectedLabels = Padding(
            padding: EdgeInsets.all(widget.padding),
            child: Row(
              children: [
                for (int i = 0; i < count; i++)
                  Expanded(
                    child: Center(
                      child: DefaultTextStyle(
                        style: baseTextStyle.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.90)
                              : cs.onSurface.withValues(alpha: 0.82),
                          shadows: isDark
                              ? [
                                  Shadow(
                                    color: Colors.black.withValues(alpha: 0.30),
                                    blurRadius: 2,
                                  ),
                                ]
                              : null,
                        ),
                        child: Opacity(
                          opacity: widget.items[i].enabled ? 1.0 : 0.36,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (widget.items[i].icon != null) ...[
                                Icon(
                                  widget.items[i].icon,
                                  size: widget.items[i].label.isEmpty ? 16 : 14,
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.88)
                                      : cs.onSurfaceVariant,
                                ),
                                if (widget.items[i].label.isNotEmpty)
                                  const SizedBox(width: 4),
                              ],
                              if (widget.items[i].label.isNotEmpty)
                                Flexible(
                                  child: Text(
                                    widget.items[i].label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );

          final staticTrackLayer = RepaintBoundary(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: outerBr,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.26 : 0.10),
                    blurRadius: 16,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: outerBr,
                child: reduced
                    ? trackBody
                    : BackdropFilter(
                        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                        child: trackBody,
                      ),
              ),
            ),
          );

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (d) =>
                _updateDragFromLocalX(d.localPosition.dx - widget.padding, innerW),
            onHorizontalDragUpdate: (d) =>
                _updateDragFromLocalX(d.localPosition.dx - widget.padding, innerW),
            onHorizontalDragEnd: (d) =>
                _commitDrag(d.velocity.pixelsPerSecond.dx, innerW),
            onHorizontalDragCancel: () => _commitDrag(0.0, innerW),
            child: RepaintBoundary(
              child: AnimatedBuilder(
              animation: Listenable.merge([_posController, _liftController]),
              child: staticTrackLayer,
              builder: (context, trackChild) {
                final frac = _posController.value;
                final lift = reduced ? 0.0 : _liftController.value;
                final vel = reduced ? 0.0 : _smoothedVelocity;
                final velMag = vel.abs().clamp(0.0, 1.0);

                // 果冻体积守恒拉伸 + 抬升突破外轨膨胀
                final stretchX = 1.0 + velMag * 0.13 * (0.35 + 0.65 * lift);
                final stretchY = 1.0 / math.sqrt(stretchX);
                final lensW = (segW + 8.0 * lift) * stretchX;
                final lensH = (baseLensH + 10.0 * lift) * stretchY;
                final lensRadius = lensH * 0.5;

                final baseCenterX =
                    widget.padding +
                    segW * 0.5 +
                    (count > 1 ? frac * (innerW - segW) : 0.0);
                final lensRect = Rect.fromCenter(
                  center: Offset(baseCenterX, widget.height * 0.5),
                  width: lensW,
                  height: lensH,
                );

                final hasShader = _program != null && accentImage != null;

                return SizedBox(
                  height: widget.height,
                  width: totalW,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // 1. 外层清透磨砂玻璃槽（通过 AnimatedBuilder.child 缓存，动画期间不重建 BackdropFilter）
                      Positioned.fill(child: trackChild!),

                      // 2. 底层未选中文字（在透镜胶囊区域精准挖空，实现跨界单字双色分割无重影）
                      Positioned.fill(
                        child: hasShader
                            ? ClipPath(
                                clipper: TrackMinusLensClipper(
                                  lensRect: lensRect,
                                  lensRadius: lensRadius,
                                ),
                                child: unselectedLabels,
                              )
                            : unselectedLabels,
                      ),

                      // 3. 抬升折射液态玻璃透镜（突破外轨 + 中空外投影 + 真实 GLSL 曲面折射/菲涅耳高光）
                      Positioned.fromRect(
                        rect: lensRect,
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: HollowCapsuleShadowPainter(
                              radius: lensRadius,
                              color: Colors.black.withValues(
                                alpha: ui.lerpDouble(
                                  0.0,
                                  isDark ? 0.34 : 0.16,
                                  lift,
                                )!,
                              ),
                              blurRadius: ui.lerpDouble(4, 16, lift)!,
                              offset: Offset(0, ui.lerpDouble(0, 4, lift)!),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(lensRadius),
                              child: RepaintBoundary(
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (hasShader)
                                      CustomPaint(
                                        painter: LiquidGlassLensPainter(
                                          program: _program!,
                                          textImage: accentImage,
                                          trackSize: trackSize,
                                          lensRect: lensRect,
                                          lift: lift,
                                          velocity: vel,
                                          isDark: isDark,
                                          accentColor: cs.primary,
                                        ),
                                      )
                                    else
                                      DecoratedBox(
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            lensRadius,
                                          ),
                                          color: isDark
                                              ? Colors.black.withValues(
                                                  alpha: 0.26,
                                                )
                                              : Colors.white.withValues(
                                                  alpha: 0.86,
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

                      // 4. 顶层点击热区（点击任意段会抬升清透透镜飞跃文字并弹性落定）
                      Positioned.fill(
                        child: Padding(
                          padding: EdgeInsets.all(widget.padding),
                          child: Row(
                            children: [
                              for (int i = 0; i < count; i++)
                                Expanded(
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.translucent,
                                    onTapDown: widget.items[i].enabled
                                        ? (_) {
                                            if (!reduced && !_dragging) {
                                              _liftController.animateTo(
                                                0.65,
                                                duration: const Duration(
                                                  milliseconds: 90,
                                                ),
                                                curve: Curves.easeOutCubic,
                                              );
                                            }
                                          }
                                        : null,
                                    onTapCancel: () {
                                      if (!_dragging && !_inTapFlight) {
                                        _liftController.animateTo(
                                          0.0,
                                          duration: const Duration(
                                            milliseconds: 140,
                                          ),
                                          curve: Curves.easeOutCubic,
                                        );
                                      }
                                    },
                                    onTap: widget.items[i].enabled
                                        ? () {
                                            final targetFrac =
                                                _fractionForIndex(i);
                                            if (widget.items[i].value !=
                                                widget.value) {
                                              HapticFeedback.selectionClick();
                                              _animateToFraction(
                                                targetFrac,
                                                withFlightLift: true,
                                        );
                                        widget.onChanged(
                                          widget.items[i].value,
                                        );
                                      } else {
                                        _liftController.animateTo(
                                          0.0,
                                          duration: const Duration(
                                            milliseconds: 140,
                                          ),
                                            curve: Curves.easeOutCubic,
                                          );
                                        }
                                      }
                                    : null,
                                    child: const SizedBox.expand(),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            ),
          );
        },
      );
    }

    if (widget.expand) {
      return buildTrack();
    }
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: count * 68.0,
        maxWidth: count * 84.0,
      ),
      child: buildTrack(),
    );
  }
}

/// LiquidUI `GlassTabBar` 条目定义
class LiquidGlassTabItem {
  const LiquidGlassTabItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    this.badgeCount = 0,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final int badgeCount;
}

/// LiquidUI `GlassTabBar`：
/// 手机端悬浮清透液态玻璃底栏，支持横向拖拽选中透镜跨标签滑动，松手落位并触发轻触觉反馈。
class LiquidGlassTabBar extends StatefulWidget {
  const LiquidGlassTabBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.height = 60,
  });

  final List<LiquidGlassTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final double height;

  @override
  State<LiquidGlassTabBar> createState() => _LiquidGlassTabBarState();
}

class _LiquidGlassTabBarState extends State<LiquidGlassTabBar> {
  double? _dragFraction;
  bool _dragging = false;

  void _updateDrag(double localX, double trackWidth) {
    final count = widget.items.length;
    if (count <= 1 || trackWidth <= 0) return;
    final segW = trackWidth / count;
    final raw = ((localX - segW / 2) / (trackWidth - segW)).clamp(0.0, 1.0);
    setState(() {
      _dragging = true;
      _dragFraction = raw;
    });
  }

  void _finishDrag() {
    final count = widget.items.length;
    final frac = _dragFraction;
    setState(() {
      _dragging = false;
      _dragFraction = null;
    });
    if (frac != null && count > 1) {
      final idx = (frac * (count - 1)).round().clamp(0, count - 1);
      if (idx != widget.selectedIndex) {
        HapticFeedback.selectionClick();
        widget.onSelected(idx);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.items.length;
    if (count == 0) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final reduced = prefersReducedMotion(context);
    const pad = 5.0;
    const outerRadius = 30.0;
    final innerRadius = LiquidGlassTokens.concentricRadius(outerRadius, pad);
    final outerBr = BorderRadius.circular(outerRadius);
    final innerBr = BorderRadius.circular(innerRadius);

    final activeIdx = widget.selectedIndex.clamp(0, count - 1);
    final fraction =
        _dragFraction ?? (count > 1 ? activeIdx / (count - 1) : 0.0);
    final previewIdx = _dragFraction != null && count > 1
        ? (_dragFraction! * (count - 1)).round().clamp(0, count - 1)
        : activeIdx;

    return LiquidGlassContainer(
      borderRadius: outerBr,
      sigma: 16,
      enableFeatheredScrim: true,
      tintOpacity: 0.24,
      edgeDarkening: 0.14,
      tint: isDark
          ? Colors.white.withValues(alpha: 0.07)
          : Colors.white.withValues(alpha: 0.72),
      child: SizedBox(
        height: widget.height,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final innerW =
                (constraints.maxWidth - pad * 2).clamp(0.0, double.infinity);
            final segW = innerW / count;
            final thumbLeft =
                pad + (count > 1 ? fraction * (innerW - segW) : 0.0);

            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (d) =>
                  _updateDrag(d.localPosition.dx - pad, innerW),
              onHorizontalDragUpdate: (d) =>
                  _updateDrag(d.localPosition.dx - pad, innerW),
              onHorizontalDragEnd: (_) => _finishDrag(),
              onHorizontalDragCancel: _finishDrag,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // 拖拽时抬升放大的液态玻璃透镜胶囊
                  AnimatedPositioned(
                    duration: (_dragging || reduced)
                        ? Duration.zero
                        : const Duration(milliseconds: 240),
                    curve: LiquidGlassTokens.disclosureCurve,
                    left: thumbLeft,
                    top: pad,
                    bottom: pad,
                    width: segW,
                    child: AnimatedScale(
                      scale: (_dragging && !reduced) ? 1.06 : 1.0,
                      duration: const Duration(milliseconds: 130),
                      curve: Curves.easeOutCubic,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: innerBr,
                          color: isDark
                              ? cs.primary.withValues(
                                  alpha: _dragging ? 0.34 : 0.26,
                                )
                              : cs.primary.withValues(
                                  alpha: _dragging ? 0.20 : 0.14,
                                ),
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.white.withValues(
                                alpha: isDark
                                    ? (_dragging ? 0.28 : 0.18)
                                    : 0.75,
                              ),
                              Colors.white.withValues(alpha: 0.02),
                            ],
                          ),
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(
                                    alpha: _dragging ? 0.52 : 0.34,
                                  )
                                : cs.primary.withValues(alpha: 0.32),
                            width: _dragging ? 1.0 : 0.75,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: cs.primary.withValues(
                                alpha: isDark
                                    ? (_dragging ? 0.32 : 0.18)
                                    : 0.16,
                              ),
                              blurRadius: _dragging ? 16 : 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // 标签图标与文案
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: pad),
                    child: Row(
                      children: [
                        for (int i = 0; i < count; i++)
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                if (i != widget.selectedIndex) {
                                  HapticFeedback.selectionClick();
                                  widget.onSelected(i);
                                }
                              },
                              child: AnimatedScale(
                                scale: (i == previewIdx && _dragging && !reduced)
                                    ? 1.08
                                    : 1.0,
                                duration: const Duration(milliseconds: 120),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        Icon(
                                          i == previewIdx
                                              ? widget.items[i].activeIcon
                                              : widget.items[i].icon,
                                          size: 21,
                                          color: i == previewIdx
                                              ? (isDark
                                                    ? Colors.white
                                                    : cs.primary)
                                              : cs.onSurfaceVariant,
                                        ),
                                        if (widget.items[i].badgeCount > 0)
                                          Positioned(
                                            right: -8,
                                            top: -4,
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 4,
                                                    vertical: 1,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: cs.primary,
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                              ),
                                              child: Text(
                                                widget.items[i].badgeCount > 99
                                                    ? '99+'
                                                    : '${widget.items[i].badgeCount}',
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 9,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      widget.items[i].label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: i == previewIdx
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: i == previewIdx
                                            ? (isDark
                                                  ? Colors.white
                                                  : cs.primary)
                                            : cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// LiquidUI `GlassSlider`：
/// 轨道以原版主题强调色（珊瑚粉）填充，拖拽时滑块抬升并膨胀为清透折射玻璃透镜（Lens）。
class LiquidGlassSlider extends StatefulWidget {
  const LiquidGlassSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
    this.activeColor,
    this.inactiveColor,
  });

  final double value;
  final double min;
  final double max;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;
  final Color? activeColor;
  final Color? inactiveColor;

  @override
  State<LiquidGlassSlider> createState() => _LiquidGlassSliderState();
}

class _LiquidGlassSliderState extends State<LiquidGlassSlider> {
  bool _dragging = false;

  double get _fraction {
    final span = widget.max - widget.min;
    if (span <= 0) return 0.0;
    return ((widget.value - widget.min) / span).clamp(0.0, 1.0);
  }

  double _valueFromDx(double dx, double width) {
    if (width <= 0) return widget.min;
    final t = (dx / width).clamp(0.0, 1.0);
    return widget.min + t * (widget.max - widget.min);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final reduced = prefersReducedMotion(context);
    final enabled = widget.onChanged != null;
    final active = widget.activeColor ?? cs.primary;
    final inactive =
        widget.inactiveColor ??
        (isDark
            ? Colors.white.withValues(alpha: 0.16)
            : Colors.black.withValues(alpha: 0.12));

    const thumbRestW = 24.0;
    const thumbRestH = 16.0;
    const thumbLiftW = 34.0;
    const thumbLiftH = 22.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalW = constraints.maxWidth;
        final trackW = (totalW - thumbLiftW).clamp(1.0, double.infinity);
        final centerX = thumbLiftW / 2 + _fraction * trackW;

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: !enabled
              ? null
              : (d) {
                  setState(() => _dragging = true);
                  final v = _valueFromDx(
                    d.localPosition.dx - thumbLiftW / 2,
                    trackW,
                  );
                  widget.onChangeStart?.call(v);
                  widget.onChanged?.call(v);
                },
          onHorizontalDragUpdate: !enabled
              ? null
              : (d) {
                  final v = _valueFromDx(
                    d.localPosition.dx - thumbLiftW / 2,
                    trackW,
                  );
                  widget.onChanged?.call(v);
                },
          onHorizontalDragEnd: !enabled
              ? null
              : (_) {
                  setState(() => _dragging = false);
                  widget.onChangeEnd?.call(widget.value);
                },
          onHorizontalDragCancel: !enabled
              ? null
              : () {
                  setState(() => _dragging = false);
                  widget.onChangeEnd?.call(widget.value);
                },
          onTapDown: !enabled
              ? null
              : (d) {
                  final v = _valueFromDx(
                    d.localPosition.dx - thumbLiftW / 2,
                    trackW,
                  );
                  widget.onChangeStart?.call(v);
                  widget.onChanged?.call(v);
                  widget.onChangeEnd?.call(v);
                },
          child: SizedBox(
            height: 36,
            width: totalW,
            child: Stack(
              alignment: Alignment.centerLeft,
              clipBehavior: Clip.none,
              children: [
                // 轨道背景与已填充进度
                Positioned(
                  left: thumbLiftW / 2,
                  right: thumbLiftW / 2,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: SizedBox(
                      height: _dragging ? 6 : 4.5,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: ColoredBox(color: inactive),
                          ),
                          FractionallySizedBox(
                            widthFactor: _fraction,
                            heightFactor: 1.0,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: active,
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // 拖拽时抬升为清透折射透镜的滑块
                Positioned(
                  left: centerX - (_dragging ? thumbLiftW : thumbRestW) / 2,
                  child: AnimatedContainer(
                    duration: reduced
                        ? Duration.zero
                        : const Duration(milliseconds: 140),
                    curve: Curves.easeOutCubic,
                    width: _dragging ? thumbLiftW : thumbRestW,
                    height: _dragging ? thumbLiftH : thumbRestH,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: _dragging ? 0.42 : 0.28,
                          ),
                          blurRadius: _dragging ? 16 : 6,
                          offset: Offset(0, _dragging ? 4 : 2),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(
                          sigmaX: _dragging ? 6 : 0.1,
                          sigmaY: _dragging ? 6 : 0.1,
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            color: _dragging
                                ? Colors.white.withValues(
                                    alpha: isDark ? 0.20 : 0.46,
                                  )
                                : Colors.white.withValues(alpha: 0.96),
                            gradient: _dragging
                                ? LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.white.withValues(alpha: 0.48),
                                      Colors.white.withValues(alpha: 0.08),
                                      Colors.white.withValues(alpha: 0.20),
                                    ],
                                  )
                                : null,
                            border: Border.all(
                              color: Colors.white.withValues(
                                alpha: _dragging ? 0.72 : 0.85,
                              ),
                              width: _dragging ? 1.15 : 0.75,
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
        );
      },
    );
  }
}

/// LiquidUI `GlassSwitch`：
/// 58×28 胶囊轨道 + 34×24 长胶囊纯白滑块（开启态使用原版主题强调色）；
/// 按住、拖拽或切换飞跃时滑块膨胀突破轨道边界并化作清透液态玻璃透镜（带中空外阴影与菲涅耳高光），
/// 支持点击、跟手拖拽、两端橡皮筋回弹以及桌面端 Space / Enter 切换。
class LiquidGlassSwitch extends StatefulWidget {
  const LiquidGlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor,
    this.autofocus = false,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeColor;
  final bool autofocus;

  @override
  State<LiquidGlassSwitch> createState() => _LiquidGlassSwitchState();
}

class _LiquidGlassSwitchState extends State<LiquidGlassSwitch>
    with TickerProviderStateMixin {
  late final AnimationController _posController;
  late final AnimationController _liftController;
  late final Listenable _repaintListenable;

  bool _dragging = false;
  bool _inTapFlight = false;
  double _targetPos = 0.0;
  double _lastPos = 0.0;
  int _lastTickUs = 0;
  double _smoothedVelocity = 0.0;

  static const double _trackW = 58.0;
  static const double _trackH = 28.0;
  static const double _pad = 2.0;
  static const double _restThumbW = 34.0;
  static const double _travel = _trackW - _pad * 2 - _restThumbW;

  static const SpringDescription _spring = SpringDescription(
    mass: 1.0,
    stiffness: 420.0,
    damping: 26.0,
  );

  double _rubberBand(double raw) {
    if (raw < 0.0) {
      final d = -raw;
      return -(d / (1.0 + d * 4.0)) * 0.18;
    }
    if (raw > 1.0) {
      final d = raw - 1.0;
      return 1.0 + (d / (1.0 + d * 4.0)) * 0.18;
    }
    return raw;
  }

  @override
  void initState() {
    super.initState();
    _targetPos = widget.value ? 1.0 : 0.0;
    _lastPos = _targetPos;
    _posController = AnimationController.unbounded(
      vsync: this,
      value: _targetPos,
    )..addListener(_onPosTick);
    _liftController = AnimationController(
      vsync: this,
      value: 0.0,
      duration: const Duration(milliseconds: 120),
    );
    _repaintListenable = Listenable.merge([_posController, _liftController]);
  }

  @override
  void didUpdateWidget(covariant LiquidGlassSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextPos = widget.value ? 1.0 : 0.0;
    if (!_dragging && (nextPos - _targetPos).abs() > 0.001) {
      _animateToPos(nextPos, withFlightLift: true);
    }
  }

  void _onPosTick() {
    final nowUs = DateTime.now().microsecondsSinceEpoch;
    final pos = _posController.value;
    if (_lastTickUs > 0) {
      final dt = ((nowUs - _lastTickUs) / 1e6).clamp(0.004, 0.05);
      final instVel = ((pos - _lastPos) / dt).clamp(-8.0, 8.0) / 8.0;
      _smoothedVelocity = _smoothedVelocity * 0.70 + instVel * 0.30;
    }
    _lastPos = pos;
    _lastTickUs = nowUs;

    if (_inTapFlight &&
        !_dragging &&
        (pos - _targetPos).abs() < 0.06 &&
        _smoothedVelocity.abs() < 0.14) {
      _inTapFlight = false;
      _liftController.animateTo(
        0.0,
        duration: const Duration(milliseconds: 145),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _animateToPos(
    double target, {
    double initialVelocity = 0.0,
    bool withFlightLift = false,
  }) {
    _targetPos = target;
    final reduced = prefersReducedMotion(context);
    if (reduced) {
      _inTapFlight = false;
      _posController.value = target;
      _liftController.value = 0.0;
      _smoothedVelocity = 0.0;
      return;
    }
    if (withFlightLift) {
      _inTapFlight = true;
      _liftController.animateTo(
        1.0,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOutCubic,
      );
    }
    final sim = SpringSimulation(
      _spring,
      _posController.value,
      target,
      initialVelocity.clamp(-6.0, 6.0),
    );
    _posController.animateWith(sim).whenComplete(() {
      if (!mounted || _dragging) return;
      _smoothedVelocity = 0.0;
      if (_inTapFlight || _liftController.value > 0.01) {
        _inTapFlight = false;
        _liftController.animateTo(
          0.0,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  void _toggle() {
    if (widget.onChanged == null) return;
    HapticFeedback.lightImpact();
    final next = !widget.value;
    final target = next ? 1.0 : 0.0;
    // 先锁定目标并启动弹簧，避免 onChanged 同步重建触发 didUpdateWidget 二次重启弹簧
    _animateToPos(target, withFlightLift: true);
    widget.onChanged!(next);
  }

  void _updateDrag(double localX) {
    final raw = (localX - _pad - _restThumbW * 0.5) / _travel;
    if (!_dragging) {
      _dragging = true;
      _inTapFlight = false;
      _liftController.animateTo(
        1.0,
        duration: const Duration(milliseconds: 105),
        curve: Curves.easeOutCubic,
      );
    }
    _posController.value = _rubberBand(raw);
  }

  void _endDrag(double velocityPxPerSec) {
    _dragging = false;
    final v = velocityPxPerSec;
    final bool nextValue;
    if (v.abs() > 140) {
      nextValue = v > 0;
    } else {
      nextValue = _posController.value >= 0.5;
    }
    final normVel = (v / _travel).clamp(-5.0, 5.0);
    _inTapFlight = true;
    _animateToPos(nextValue ? 1.0 : 0.0, initialVelocity: normVel);
    if (nextValue != widget.value) {
      HapticFeedback.lightImpact();
      widget.onChanged?.call(nextValue);
    }
  }

  @override
  void dispose() {
    _posController.dispose();
    _liftController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final reduced = prefersReducedMotion(context);
    final enabled = widget.onChanged != null;
    final activeTrack = widget.activeColor ?? cs.primary;
    final inactiveTrack = isDark
        ? Colors.white.withValues(alpha: 0.18)
        : Colors.black.withValues(alpha: 0.14);

    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      child: FocusableActionDetector(
        enabled: enabled,
        autofocus: widget.autofocus,
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _toggle();
              return null;
            },
          ),
        },
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: Opacity(
            opacity: enabled ? 1.0 : 0.45,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: enabled ? _toggle : null,
              onTapDown: enabled
                  ? (_) {
                      if (!reduced) {
                        _liftController.animateTo(
                          1.0,
                          duration: const Duration(milliseconds: 105),
                          curve: Curves.easeOutCubic,
                        );
                      }
                    }
                  : null,
              onTapCancel: enabled
                  ? () {
                      if (!_dragging && !_inTapFlight) {
                        _liftController.animateTo(
                          0.0,
                          duration: const Duration(milliseconds: 135),
                          curve: Curves.easeOutCubic,
                        );
                      }
                    }
                  : null,
              onHorizontalDragStart: enabled
                  ? (d) => _updateDrag(d.localPosition.dx)
                  : null,
              onHorizontalDragUpdate: enabled
                  ? (d) => _updateDrag(d.localPosition.dx)
                  : null,
              onHorizontalDragEnd: enabled
                  ? (d) => _endDrag(d.velocity.pixelsPerSecond.dx)
                  : null,
              onHorizontalDragCancel: enabled ? () => _endDrag(0.0) : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                child: RepaintBoundary(
                  child: CustomPaint(
                    size: const Size(_trackW, _trackH),
                    painter: _LiquidSwitchPainter(
                      repaint: _repaintListenable,
                      posController: _posController,
                      liftController: _liftController,
                      getVelocity: () => _smoothedVelocity,
                      activeTrack: activeTrack,
                      inactiveTrack: inactiveTrack,
                      darkThumbColor: Color.alphaBlend(
                        cs.primary.withValues(alpha: 0.08),
                        Color.lerp(
                          cs.surfaceContainerHighest,
                          Colors.white,
                          0.06,
                        )!,
                      ),
                      isDark: isDark,
                      reduced: reduced,
                    ),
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

/// 单通道零重建开关绘制器：
/// 直接由 AnimationController 驱动 Canvas 重绘，完全绕开逐帧 Widget 重建与 Path.combine 布尔开销，
/// 保持静止 34×24 纯白长胶囊 + 按住/拖动 42×32 清透液态玻璃透镜的完整视觉表现。
class _LiquidSwitchPainter extends CustomPainter {
  _LiquidSwitchPainter({
    required super.repaint,
    required this.posController,
    required this.liftController,
    required this.getVelocity,
    required this.activeTrack,
    required this.inactiveTrack,
    required this.darkThumbColor,
    required this.isDark,
    required this.reduced,
  });

  final AnimationController posController;
  final AnimationController liftController;
  final double Function() getVelocity;
  final Color activeTrack;
  final Color inactiveTrack;
  final Color darkThumbColor;
  final bool isDark;
  final bool reduced;

  static const double _pad = 2.0;
  static const double _restThumbW = 34.0;
  static const double _restThumbH = 24.0;

  @override
  void paint(Canvas canvas, Size size) {
    final pos = posController.value;
    final colorT = pos.clamp(0.0, 1.0);
    final lift = reduced ? 0.0 : liftController.value;
    final vel = reduced ? 0.0 : getVelocity();
    final velMag = vel.abs().clamp(0.0, 1.0);

    final trackRect = Offset.zero & size;
    final trackRRect = RRect.fromRectAndRadius(
      trackRect,
      Radius.circular(size.height * 0.5),
    );

    // 1. 胶囊轨道（原版主题强调色 + 柔和内凹纵深 + 无模糊轻量柔光倒角）
    final trackColor = Color.lerp(inactiveTrack, activeTrack, colorT)!;
    final trackPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.lerp(trackColor, Colors.black, isDark ? 0.14 : 0.06)!,
          trackColor,
          Color.lerp(trackColor, Colors.white, isDark ? 0.08 : 0.12)!,
        ],
      ).createShader(trackRect);
    canvas.drawRRect(trackRRect, trackPaint);

    // 轨道内柔光倒角（双层轻量描边，避免每帧 MaskFilter.blur）
    final innerBevelPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.48, 1.0],
        colors: isDark
            ? [
                Colors.white.withValues(alpha: 0.22),
                Colors.white.withValues(alpha: 0.04),
                Colors.white.withValues(alpha: 0.16),
              ]
            : [
                Colors.white.withValues(alpha: 0.78),
                Colors.white.withValues(alpha: 0.18),
                Colors.white.withValues(alpha: 0.58),
              ],
      ).createShader(trackRect);
    canvas.drawRRect(trackRRect.deflate(1.1), innerBevelPaint);

    final outerEdgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75
      ..color = Colors.black.withValues(alpha: isDark ? 0.22 : 0.08);
    canvas.drawRRect(trackRRect.deflate(0.35), outerEdgePaint);

    // 2. 长胶囊滑块几何（静息 34×24 -> 按住/拖动突破轨道膨胀至 42×32 + 果冻体积守恒拉伸）
    final travel = size.width - _pad * 2 - _restThumbW;
    final stretchX = 1.0 + velMag * 0.10 * (0.4 + 0.6 * lift);
    final stretchY = 1.0 / math.sqrt(stretchX);
    final thumbW = (_restThumbW + 8.0 * lift) * stretchX;
    final thumbH = (_restThumbH + 8.0 * lift) * stretchY;
    final thumbRadius = thumbH * 0.5;
    final centerX = _pad + _restThumbW * 0.5 + pos * travel;

    final thumbRect = Rect.fromCenter(
      center: Offset(centerX, size.height * 0.5),
      width: thumbW,
      height: thumbH,
    );
    final thumbRRect = RRect.fromRectAndRadius(
      thumbRect,
      Radius.circular(thumbRadius),
    );

    // 3. 轻量纯外投影（BlurStyle.outer 原生镂空，零 Path.combine、零 clipPath）
    final shadowAlpha = ui.lerpDouble(0.20, 0.30, lift)!;
    final shadowSigma = ui.lerpDouble(2.2, 5.5, lift)!;
    final shadowDy = ui.lerpDouble(1.2, 2.8, lift)!;
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: shadowAlpha)
      ..maskFilter = MaskFilter.blur(BlurStyle.outer, shadowSigma);
    canvas.drawRRect(thumbRRect.shift(Offset(0, shadowDy)), shadowPaint);

    // 4. 滑块芯体：浅色模式保持纯白，深色模式为贴近背景卡片色调的柔光深灰玻璃，按住/拖动平滑化作清透液态玻璃透镜
    final bodyAlpha = ui.lerpDouble(0.96, 0.10, lift)!;
    final thumbTop = isDark
        ? Color.lerp(darkThumbColor, Colors.white, 0.16)!
        : Colors.white;
    final thumbMid = isDark ? darkThumbColor : Colors.white;
    final thumbBottom = isDark
        ? Color.lerp(darkThumbColor, Colors.white, 0.04)!
        : Colors.white;
    final bodyPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.48, 1.0],
        colors: [
          thumbTop.withValues(alpha: ui.lerpDouble(0.98, 0.26, lift)!),
          thumbMid.withValues(alpha: bodyAlpha),
          thumbBottom.withValues(alpha: ui.lerpDouble(0.95, 0.18, lift)!),
        ],
      ).createShader(thumbRect);
    canvas.drawRRect(thumbRRect, bodyPaint);

    if (isDark && lift <= 0.01) {
      // 深色模式下给滑块加一圈柔和的液态玻璃高光边，呈现立体质感
      final restRimPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.28),
            Colors.white.withValues(alpha: 0.10),
            Colors.white.withValues(alpha: 0.14),
          ],
        ).createShader(thumbRect);
      canvas.drawRRect(thumbRRect.deflate(0.5), restRimPaint);
    }

    if (lift <= 0.01) return;

    // 5. 抬起态菲涅耳弯月面柔光（无模糊双层渐进高光边，极速 GPU 渲染）
    final meniscusPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6 * lift
      ..shader = LinearGradient(
        begin: Alignment(-0.35 + vel * 0.35, -1.0),
        end: Alignment(0.35 - vel * 0.35, 1.0),
        stops: const [0.0, 0.5, 1.0],
        colors: [
          Colors.white.withValues(alpha: 0.52 * lift),
          Colors.white.withValues(alpha: 0.10 * lift),
          Colors.white.withValues(alpha: 0.36 * lift),
        ],
      ).createShader(thumbRect);
    canvas.drawRRect(thumbRRect.deflate(1.6), meniscusPaint);

    // 6. 锐利双角度镜面高光外沿
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = LinearGradient(
        begin: Alignment(-0.4 + vel * 0.3, -1.0),
        end: Alignment(0.4 - vel * 0.3, 1.0),
        stops: const [0.0, 0.45, 1.0],
        colors: [
          Colors.white.withValues(alpha: 0.94 * lift),
          Colors.white.withValues(alpha: 0.26 * lift),
          Colors.white.withValues(alpha: 0.70 * lift),
        ],
      ).createShader(thumbRect);
    canvas.drawRRect(thumbRRect.deflate(0.5), rimPaint);
  }

  @override
  bool shouldRepaint(covariant _LiquidSwitchPainter oldDelegate) {
    return oldDelegate.activeTrack != activeTrack ||
        oldDelegate.inactiveTrack != inactiveTrack ||
        oldDelegate.darkThumbColor != darkThumbColor ||
        oldDelegate.isDark != isDark ||
        oldDelegate.reduced != reduced;
  }
}

/// 兼容 `SwitchListTile` 全部常用参数的液态玻璃开关列表项，
/// 让全项目所有设置项一键升级为 LiquidUI `GlassSwitch`。
class LiquidGlassSwitchListTile extends StatelessWidget {
  const LiquidGlassSwitchListTile({
    super.key,
    required this.value,
    required this.onChanged,
    this.title,
    this.subtitle,
    this.secondary,
    this.isThreeLine = false,
    this.dense,
    this.contentPadding,
    this.selected = false,
    this.autofocus = false,
    this.controlAffinity = ListTileControlAffinity.platform,
    this.shape,
    this.tileColor,
    this.activeColor,
    this.activeThumbColor,
    this.visualDensity,
    this.enableFeedback,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? title;
  final Widget? subtitle;
  final Widget? secondary;
  final bool isThreeLine;
  final bool? dense;
  final EdgeInsetsGeometry? contentPadding;
  final bool selected;
  final bool autofocus;
  final ListTileControlAffinity controlAffinity;
  final ShapeBorder? shape;
  final Color? tileColor;
  final Color? activeColor;
  final Color? activeThumbColor;
  final VisualDensity? visualDensity;
  final bool? enableFeedback;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    final control = LiquidGlassSwitch(
      value: value,
      onChanged: onChanged,
      activeColor: activeColor ?? activeThumbColor,
      autofocus: autofocus,
    );

    final isLeading = controlAffinity == ListTileControlAffinity.leading;
    return ListTile(
      leading: isLeading ? control : secondary,
      trailing: isLeading ? secondary : control,
      title: title,
      subtitle: subtitle,
      isThreeLine: isThreeLine,
      dense: dense,
      contentPadding: contentPadding,
      enabled: enabled,
      selected: selected,
      shape: shape,
      tileColor: tileColor,
      visualDensity: visualDensity,
      enableFeedback: enableFeedback,
      onTap: enabled
          ? () {
              HapticFeedback.lightImpact();
              onChanged!(!value);
            }
          : null,
    );
  }
}

/// LiquidUI `GlassButton`：
/// 复刻 LiquidUI 液态玻璃胶囊按钮（柔光倒角玻璃体 + 按压弹性膨胀 + 触点光学泛光与菲涅耳高光），
/// 采用 `RepaintBoundary` + 单通道 `CustomPaint`（无逐格 BackdropFilter），在百格话数网格中仍保持高帧率。
class LiquidGlassButton extends StatefulWidget {
  const LiquidGlassButton({
    super.key,
    required this.onPressed,
    this.onLongPress,
    required this.child,
    this.prominent = false,
    this.selected = false,
    this.tint,
    this.foregroundColor,
    this.highlightBorderColor,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    this.radius = LiquidGlassTokens.radiusFull,
    this.pressedScale = 1.07,
    this.minWidth,
    this.minHeight,
    this.alignment = Alignment.center,
  });

  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final Widget child;
  final bool prominent;
  final bool selected;
  final Color? tint;
  final Color? foregroundColor;
  final Color? highlightBorderColor;
  final EdgeInsetsGeometry padding;
  final double radius;
  final double pressedScale;
  final double? minWidth;
  final double? minHeight;
  final AlignmentGeometry alignment;

  @override
  State<LiquidGlassButton> createState() => _LiquidGlassButtonState();
}

class _LiquidGlassButtonState extends State<LiquidGlassButton>
    with TickerProviderStateMixin {
  late final AnimationController _scaleController;
  late final AnimationController _glowController;
  late final AnimationController _hoverController;
  final ValueNotifier<Offset?> _tapOrigin = ValueNotifier<Offset?>(null);
  late final Listenable _paintListenable;

  static const SpringDescription _releaseSpring = SpringDescription(
    mass: 1.0,
    stiffness: 420.0,
    damping: 22.0,
  );

  @override
  void initState() {
    super.initState();
    _scaleController = AnimationController.unbounded(vsync: this, value: 1.0);
    _glowController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 110),
      reverseDuration: const Duration(milliseconds: 220),
      value: 0.0,
    );
    _hoverController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
      value: 0.0,
    );
    _paintListenable = Listenable.merge([
      _glowController,
      _hoverController,
      _tapOrigin,
    ]);
  }

  @override
  void dispose() {
    _scaleController.dispose();
    _glowController.dispose();
    _hoverController.dispose();
    _tapOrigin.dispose();
    super.dispose();
  }

  bool get _enabled => widget.onPressed != null || widget.onLongPress != null;

  void _pressDown(Offset localPosition) {
    if (!_enabled) return;
    _tapOrigin.value = localPosition;
    final reduced = prefersReducedMotion(context);
    if (reduced) return;
    _glowController.animateTo(
      1.0,
      duration: const Duration(milliseconds: 95),
      curve: Curves.easeOutCubic,
    );
    _scaleController.animateTo(
      widget.pressedScale,
      duration: const Duration(milliseconds: 105),
      curve: Curves.easeOutCubic,
    );
  }

  void _release() {
    final reduced = prefersReducedMotion(context);
    if (reduced) {
      _scaleController.value = 1.0;
      _glowController.value = 0.0;
      return;
    }
    _glowController.animateTo(
      0.0,
      duration: const Duration(milliseconds: 230),
      curve: Curves.easeOutCubic,
    );
    _scaleController.animateWith(
      SpringSimulation(_releaseSpring, _scaleController.value, 1.0, -1.6),
    );
  }

  void _handleTap() {
    if (widget.onPressed == null) return;
    HapticFeedback.selectionClick();
    // 轻点也能看到完整的液态玻璃泛光膨胀回弹
    if (!prefersReducedMotion(context) && _glowController.value < 0.45) {
      _glowController.value = 0.85;
      _scaleController.value = math.max(
        _scaleController.value,
        1.0 + (widget.pressedScale - 1.0) * 0.72,
      );
      _release();
    }
    widget.onPressed!();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final reduced = prefersReducedMotion(context);
    final enabled = _enabled;
    final isAccent = widget.prominent || widget.selected;

    final Color baseFill;
    if (widget.tint != null) {
      final raw = widget.tint!;
      if (raw.a >= 0.99) {
        // 传入不透明主题色（如 cs.primary）时自动转为半透明液态玻璃染色，避免实心色块遮盖文字。
        final targetAlpha = widget.prominent
            ? (isDark ? 0.30 : 0.22)
            : (widget.selected
                  ? (isDark ? 0.24 : 0.16)
                  : (isDark ? 0.18 : 0.14));
        baseFill = raw.withValues(alpha: targetAlpha);
      } else {
        baseFill = raw;
      }
    } else if (widget.prominent) {
      baseFill = cs.primary.withValues(alpha: isDark ? 0.30 : 0.22);
    } else if (widget.selected) {
      baseFill = cs.primary.withValues(alpha: isDark ? 0.24 : 0.16);
    } else {
      baseFill = isDark
          ? Colors.white.withValues(alpha: 0.105)
          : Colors.white.withValues(alpha: 0.64);
    }

    final fgColor =
        widget.foregroundColor ?? (isAccent ? cs.primary : cs.onSurface);

    Widget content = Padding(
      padding: widget.padding,
      child: DefaultTextStyle.merge(
        style: TextStyle(color: fgColor, fontWeight: FontWeight.w600),
        child: IconTheme.merge(
          data: IconThemeData(color: fgColor),
          child: widget.child,
        ),
      ),
    );

    if (widget.minWidth != null || widget.minHeight != null) {
      content = ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: widget.minWidth ?? 0,
          minHeight: widget.minHeight ?? 0,
        ),
        child: Align(
          alignment: widget.alignment,
          widthFactor: widget.minWidth != null ? null : 1.0,
          heightFactor: widget.minHeight != null ? null : 1.0,
          child: content,
        ),
      );
    }

    final painted = RepaintBoundary(
      child: CustomPaint(
        painter: _LiquidGlassButtonPainter(
          repaint: _paintListenable,
          glowController: _glowController,
          hoverController: _hoverController,
          tapOrigin: _tapOrigin,
          radius: widget.radius,
          baseFill: baseFill,
          accentColor: cs.primary,
          highlightBorderColor: widget.highlightBorderColor,
          isDark: isDark,
          isAccent: isAccent,
          reduced: reduced,
        ),
        child: content,
      ),
    );

    return Opacity(
      opacity: enabled ? 1.0 : 0.44,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: enabled && !reduced ? (_) => _hoverController.forward() : null,
        onExit: enabled && !reduced ? (_) => _hoverController.reverse() : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed != null ? _handleTap : null,
          onLongPress: widget.onLongPress,
          onTapDown: enabled ? (d) => _pressDown(d.localPosition) : null,
          onTapUp: enabled ? (_) => _release() : null,
          onTapCancel: enabled ? _release : null,
          child: AnimatedBuilder(
            animation: _scaleController,
            child: painted,
            builder: (context, child) {
              final s = reduced ? 1.0 : _scaleController.value;
              if ((s - 1.0).abs() < 0.0005) return child!;
              return Transform.scale(scale: s, child: child);
            },
          ),
        ),
      ),
    );
  }
}

class _LiquidGlassButtonPainter extends CustomPainter {
  _LiquidGlassButtonPainter({
    required super.repaint,
    required this.glowController,
    required this.hoverController,
    required this.tapOrigin,
    required this.radius,
    required this.baseFill,
    required this.accentColor,
    required this.highlightBorderColor,
    required this.isDark,
    required this.isAccent,
    required this.reduced,
  });

  final AnimationController glowController;
  final AnimationController hoverController;
  final ValueNotifier<Offset?> tapOrigin;
  final double radius;
  final Color baseFill;
  final Color accentColor;
  final Color? highlightBorderColor;
  final bool isDark;
  final bool isAccent;
  final bool reduced;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final clampedR = math.min(radius, math.min(size.width, size.height) * 0.5);
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(clampedR));

    final glow = reduced ? 0.0 : glowController.value;
    final hover = reduced ? 0.0 : hoverController.value;

    // 1. 柔光半透明玻璃主体（p2 风格：无生硬白框，自带上下柔光体积）
    final bodyPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.52, 1.0],
        colors: [
          Color.lerp(
            baseFill,
            Colors.white,
            (isDark ? 0.08 : 0.22) + hover * 0.06 + glow * 0.16,
          )!,
          Color.lerp(baseFill, Colors.white, hover * 0.04 + glow * 0.10)!,
          Color.lerp(
            baseFill,
            isDark ? Colors.black : Colors.white,
            isDark ? (0.08 * (1.0 - glow)) : (0.08 + glow * 0.10),
          )!,
        ],
      ).createShader(rect);
    canvas.drawRRect(rrect, bodyPaint);

    // 2. 按压/悬停触点光学泛光（复刻视频中点击 Cut / Copy 时内部液态玻璃瞬间透亮的效果）
    if (glow > 0.005 || hover > 0.01) {
      canvas.save();
      canvas.clipRRect(rrect);
      final origin = tapOrigin.value ?? rect.center;
      final bloomRadius = math.max(size.width, size.height) * (0.72 + 0.35 * glow);
      final bloomAlpha =
          (isDark ? 0.26 : 0.42) * glow + (isDark ? 0.06 : 0.14) * hover;
      final bloomPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: bloomAlpha.clamp(0.0, 0.65)),
            Colors.white.withValues(alpha: (bloomAlpha * 0.32).clamp(0.0, 0.35)),
            Colors.white.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.48, 1.0],
        ).createShader(Rect.fromCircle(center: origin, radius: bloomRadius));
      canvas.drawRect(rect, bloomPaint);
      canvas.restore();
    }

    // 3. p2 风格柔和内倒角玻璃厚度发光（替代生硬细线框，按压时菲涅耳边缘增亮）
    final bevelAlphaTop =
        (isDark ? 0.24 : 0.82) + hover * 0.08 + glow * (isDark ? 0.34 : 0.16);
    final bevelAlphaBot =
        (isDark ? 0.14 : 0.56) + hover * 0.06 + glow * (isDark ? 0.24 : 0.16);
    final bevelPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ui.lerpDouble(1.9, 2.5, glow)!
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.48, 1.0],
        colors: [
          (isAccent ? Color.lerp(Colors.white, accentColor, 0.22)! : Colors.white)
              .withValues(alpha: bevelAlphaTop.clamp(0.0, 0.96)),
          Colors.white.withValues(alpha: (0.04 + glow * 0.14).clamp(0.0, 0.4)),
          Colors.white.withValues(alpha: bevelAlphaBot.clamp(0.0, 0.85)),
        ],
      ).createShader(rect);
    canvas.drawRRect(rrect.deflate(0.95), bevelPaint);

    // 4. 极轻外沿玻璃暗边（建立微弱厚度层次）或定位高亮边
    if (highlightBorderColor != null) {
      final hiPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = highlightBorderColor!;
      canvas.drawRRect(rrect.deflate(1.0), hiPaint);
    } else {
      final edgePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = Colors.black.withValues(alpha: isDark ? 0.24 : 0.08);
      canvas.drawRRect(rrect.deflate(0.35), edgePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassButtonPainter oldDelegate) {
    return oldDelegate.radius != radius ||
        oldDelegate.baseFill != baseFill ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.highlightBorderColor != highlightBorderColor ||
        oldDelegate.isDark != isDark ||
        oldDelegate.isAccent != isAccent ||
        oldDelegate.reduced != reduced;
  }
}

/// LiquidUI `GlassToolbar`：将一组工具按钮承载于同一块清透玻璃胶囊中。
class LiquidGlassToolbar extends StatelessWidget {
  const LiquidGlassToolbar({
    super.key,
    required this.children,
    this.padding = const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return LiquidGlassPill(
      sigma: 16,
      child: Padding(
        padding: padding,
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      ),
    );
  }
}

/// LiquidUI `GlassColorPicker`：
/// 圆形色相 + 饱和度液态玻璃色轮，支持点击与拖拽实时取色（`onValueChange` 拖拽中回调，
/// `onValueCommit` 松手提交），按住时取色环平滑膨胀为清透玻璃放大镜。
/// 采用 `RepaintBoundary` + 单通道 `CustomPaint`，拖拽期间 0 次 Widget 重建。
class LiquidGlassColorPicker extends StatefulWidget {
  const LiquidGlassColorPicker({
    super.key,
    required this.value,
    this.onValueChange,
    this.onValueCommit,
    this.size = 220,
    this.semanticLabel,
  });

  final Color value;
  final ValueChanged<Color>? onValueChange;
  final ValueChanged<Color>? onValueCommit;
  final double size;
  final String? semanticLabel;

  @override
  State<LiquidGlassColorPicker> createState() => _LiquidGlassColorPickerState();
}

class _LiquidGlassColorPickerState extends State<LiquidGlassColorPicker>
    with SingleTickerProviderStateMixin {
  late final ValueNotifier<HSVColor> _hsvNotifier;
  late final AnimationController _liftController;
  late final Listenable _paintListenable;
  bool _dragging = false;

  static HSVColor _toWheelHsv(Color c) {
    final hsv = HSVColor.fromColor(c);
    // 保持满明度色轮（Hue + Saturation）映射，确保取色环精确落于圆盘内。
    return HSVColor.fromAHSV(1.0, hsv.hue, hsv.saturation, 1.0);
  }

  @override
  void initState() {
    super.initState();
    _hsvNotifier = ValueNotifier<HSVColor>(_toWheelHsv(widget.value));
    _liftController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
      value: 0.0,
    );
    _paintListenable = Listenable.merge([_hsvNotifier, _liftController]);
  }

  @override
  void didUpdateWidget(covariant LiquidGlassColorPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dragging && oldWidget.value != widget.value) {
      _hsvNotifier.value = _toWheelHsv(widget.value);
    }
  }

  @override
  void dispose() {
    _hsvNotifier.dispose();
    _liftController.dispose();
    super.dispose();
  }

  Color _updateFromOffset(Offset localPosition) {
    final r = widget.size * 0.5;
    final dx = localPosition.dx - r;
    final dy = localPosition.dy - r;
    final dist = math.sqrt(dx * dx + dy * dy);
    final sat = (dist / r).clamp(0.0, 1.0);
    var hue = math.atan2(dy, dx) * 180.0 / math.pi;
    if (hue < 0) hue += 360.0;
    final nextHsv = HSVColor.fromAHSV(1.0, hue, sat, 1.0);
    _hsvNotifier.value = nextHsv;
    final color = nextHsv.toColor();
    widget.onValueChange?.call(color);
    return color;
  }

  void _handleStart(Offset localPosition) {
    _dragging = true;
    final reduced = prefersReducedMotion(context);
    if (!reduced) {
      _liftController.animateTo(
        1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
      );
    }
    _updateFromOffset(localPosition);
  }

  void _handleUpdate(Offset localPosition) {
    if (!_dragging) {
      _dragging = true;
    }
    _updateFromOffset(localPosition);
  }

  void _handleEnd() {
    if (!_dragging) return;
    _dragging = false;
    _liftController.animateTo(
      0.0,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
    );
    HapticFeedback.selectionClick();
    widget.onValueCommit?.call(_hsvNotifier.value.toColor());
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduced = prefersReducedMotion(context);

    return Semantics(
      label: widget.semanticLabel,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanDown: (d) => _handleStart(d.localPosition),
          onPanUpdate: (d) => _handleUpdate(d.localPosition),
          onPanEnd: (_) => _handleEnd(),
          onPanCancel: _handleEnd,
          onTapUp: (_) => _handleEnd(),
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size.square(widget.size),
                painter: _LiquidGlassColorWheelPainter(
                  repaint: _paintListenable,
                  hsvNotifier: _hsvNotifier,
                  liftController: _liftController,
                  isDark: isDark,
                  reduced: reduced,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LiquidGlassColorWheelPainter extends CustomPainter {
  _LiquidGlassColorWheelPainter({
    required super.repaint,
    required this.hsvNotifier,
    required this.liftController,
    required this.isDark,
    required this.reduced,
  });

  final ValueNotifier<HSVColor> hsvNotifier;
  final AnimationController liftController;
  final bool isDark;
  final bool reduced;

  static const List<Color> _hueColors = [
    Color(0xFFFF0000),
    Color(0xFFFFFF00),
    Color(0xFF00FF00),
    Color(0xFF00FFFF),
    Color(0xFF0000FF),
    Color(0xFFFF00FF),
    Color(0xFFFF0000),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final radius = math.min(size.width, size.height) * 0.5;
    final wheelRect = Rect.fromCircle(center: center, radius: radius);

    // 1. 圆盘外柔光投影（原生 BlurStyle.outer）
    final wheelShadow = Paint()
      ..color = Colors.black.withValues(alpha: isDark ? 0.34 : 0.14)
      ..maskFilter = const MaskFilter.blur(BlurStyle.outer, 14);
    canvas.drawCircle(center.translate(0, 4), radius, wheelShadow);

    // 2. HSV 色相环 + 中心白色饱和度渐变
    final huePaint = Paint()
      ..shader = const SweepGradient(colors: _hueColors).createShader(wheelRect);
    canvas.drawCircle(center, radius, huePaint);

    final satPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          Colors.white,
          Colors.white.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 1.0],
      ).createShader(wheelRect);
    canvas.drawCircle(center, radius, satPaint);

    // 3. 圆形玻璃柔光倒角外环
    final bevelPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.5, 1.0],
        colors: [
          Colors.white.withValues(alpha: isDark ? 0.42 : 0.85),
          Colors.white.withValues(alpha: 0.08),
          Colors.white.withValues(alpha: isDark ? 0.24 : 0.55),
        ],
      ).createShader(wheelRect);
    canvas.drawCircle(center, radius - 1.0, bevelPaint);

    // 4. 悬浮液态玻璃取色环（静息 10px 清透白环 -> 按住/拖拽膨胀为 17px 液态玻璃放大环）
    final hsv = hsvNotifier.value;
    final lift = reduced ? 0.0 : liftController.value;
    final angleRad = hsv.hue * math.pi / 180.0;
    final thumbRadius = ui.lerpDouble(10.0, 17.0, lift)!;
    final maxTrackR = (radius - 10.0).clamp(1.0, radius);
    final thumbDist = hsv.saturation.clamp(0.0, 1.0) * maxTrackR;
    final thumbCenter = Offset(
      center.dx + math.cos(angleRad) * thumbDist,
      center.dy + math.sin(angleRad) * thumbDist,
    );
    final thumbRect = Rect.fromCircle(center: thumbCenter, radius: thumbRadius);

    // 取色环中空外阴影
    final thumbShadow = Paint()
      ..color = Colors.black.withValues(alpha: ui.lerpDouble(0.28, 0.40, lift)!)
      ..maskFilter = MaskFilter.blur(
        BlurStyle.outer,
        ui.lerpDouble(3.0, 7.0, lift)!,
      );
    canvas.drawCircle(
      thumbCenter.translate(0, ui.lerpDouble(1.0, 2.5, lift)!),
      thumbRadius,
      thumbShadow,
    );

    // 内部清透玻璃微光泽（保留下方真实色轮透色）
    final glassFill = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: ui.lerpDouble(0.18, 0.30, lift)!),
          Colors.white.withValues(alpha: ui.lerpDouble(0.03, 0.06, lift)!),
          Colors.white.withValues(alpha: ui.lerpDouble(0.12, 0.22, lift)!),
        ],
      ).createShader(thumbRect);
    canvas.drawCircle(thumbCenter, thumbRadius, glassFill);

    // 菲涅耳内晕（仅抬起态增强）
    if (lift > 0.02) {
      final innerHalo = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4 * lift
        ..color = Colors.white.withValues(alpha: 0.32 * lift);
      canvas.drawCircle(thumbCenter, thumbRadius - 1.8, innerHalo);
    }

    // 锐利纯白光学镜面外环
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ui.lerpDouble(2.0, 2.4, lift)!
      ..color = Colors.white.withValues(alpha: ui.lerpDouble(0.92, 0.98, lift)!);
    canvas.drawCircle(thumbCenter, thumbRadius - 0.8, rimPaint);
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassColorWheelPainter oldDelegate) {
    return oldDelegate.isDark != isDark || oldDelegate.reduced != reduced;
  }
}
