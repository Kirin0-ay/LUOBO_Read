import 'dart:math' as math;
import 'dart:ui' as ui
    show FragmentProgram, Image, ImageFilter, PictureRecorder, lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/app_icons.dart';
import '../theme/app_spacing.dart';
import '../theme/liquid_glass_tokens.dart';
import '../utils/adaptive_motion.dart';
import 'liquid_glass_lens_shader.dart';

/// 底部导航栏单项数据（用于液态玻璃折射胶囊导航栏）。
class LiquidGlassNavItem {
  const LiquidGlassNavItem({
    required this.iconPath,
    required this.selectedIconPath,
    required this.label,
    this.badgeOverlay,
  });

  final String iconPath;
  final String selectedIconPath;
  final String label;
  final Widget Function(Widget child)? badgeOverlay;
}

class _TabSlotGeom {
  const _TabSlotGeom({
    required this.left,
    required this.width,
    required this.expandT,
    required this.labelWidth,
  });

  final double left;
  final double width;
  final double expandT;
  final double labelWidth;

  double get centerX => left + width * 0.5;
}

/// 保留原版 GNav 形式（仅激活项横向展开「图标 + 文案」，未选中仅显示图标，
/// 切换时图标自然左右滑动移位）+ 同款 LiquidUI 液态玻璃光学折射透镜动效：
/// 复用 `shaders/liquid_glass_lens.frag` 实现 SVG 图标与文案的实时曲面折射、
/// 反向挖空跨界双色分割、中空外投影清透膨胀气泡、点击飞跃与拖拽果冻橡皮筋回弹。
class LiquidGlassNavBar extends StatefulWidget {
  const LiquidGlassNavBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelect,
    this.showLabels = true,
    this.floating = true,
  });

  final List<LiquidGlassNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final bool showLabels;
  final bool floating;

  @override
  State<LiquidGlassNavBar> createState() => _LiquidGlassNavBarState();
}

class _LiquidGlassNavBarState extends State<LiquidGlassNavBar>
    with TickerProviderStateMixin {
  // 透镜中心 X 归一化位置（0.0 ~ 1.0 对应最左槽中心到最右槽中心，允许越界橡皮筋）
  late final AnimationController _posController;
  // 透镜抬升程度（0.0 静息烟熏胶囊 -> 1.0 突破外轨清透折射气泡）
  late final AnimationController _liftController;
  // 每项的横向展开动画控制器（0.0 仅图标 -> 1.0 横向展开图标+文字）
  late List<AnimationController> _expandControllers;

  ui.FragmentProgram? _program;
  final Map<String, PictureInfo> _svgCache = {};
  ui.Image? _accentContentImage;
  String? _accentCacheKey;

  int _activeVisualIndex = 0;
  bool _dragging = false;
  bool _inTapFlight = false;
  double _targetFrac = 0.0;
  double _lastPos = 0.0;
  int _lastTickUs = 0;
  double _smoothedVelocity = 0.0;

  static const double _barHeight = 62.0;
  static const double _barPadding = 6.0;
  static const double _iconSize = 22.0;
  static const double _iconLabelGap = 8.0;
  static const double _pillHPad = 14.0;

  static const SpringDescription _spring = SpringDescription(
    mass: 1.0,
    stiffness: 300.0,
    damping: 22.0,
  );

  double _fractionForIndex(int idx) {
    final count = widget.items.length;
    if (count <= 1) return 0.0;
    return (idx.clamp(0, count - 1) / (count - 1)).clamp(0.0, 1.0);
  }

  double _rubberBand(double raw) {
    if (raw < 0.0) {
      final d = -raw;
      return -(d / (1.0 + d * 3.5)) * 0.20;
    }
    if (raw > 1.0) {
      final d = raw - 1.0;
      return 1.0 + (d / (1.0 + d * 3.5)) * 0.20;
    }
    return raw;
  }

  void _initExpandControllers() {
    _expandControllers = [
      for (int i = 0; i < widget.items.length; i++)
        AnimationController(
          vsync: this,
          value: i == _activeVisualIndex ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 240),
        ),
    ];
  }

  void _setActiveVisualIndex(int idx, {bool instant = false}) {
    final clamped = idx.clamp(0, math.max(0, widget.items.length - 1)).toInt();
    if (clamped == _activeVisualIndex && !instant) return;
    _activeVisualIndex = clamped;
    for (int i = 0; i < _expandControllers.length; i++) {
      final target = i == clamped ? 1.0 : 0.0;
      if (instant) {
        _expandControllers[i].value = target;
      } else {
        _expandControllers[i].animateTo(
          target,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _activeVisualIndex = widget.selectedIndex
        .clamp(0, math.max(0, widget.items.length - 1))
        .toInt();
    _targetFrac = _fractionForIndex(_activeVisualIndex);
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
    _initExpandControllers();
    _program = LiquidGlassLensShaderCache.program;
    if (_program == null) {
      LiquidGlassLensShaderCache.load().then((p) {
        if (mounted && p != null) {
          setState(() => _program = p);
        }
      });
    }
    _preloadSvgs();
  }

  @override
  void didUpdateWidget(covariant LiquidGlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items.length != widget.items.length) {
      for (final c in _expandControllers) {
        c.dispose();
      }
      _activeVisualIndex = widget.selectedIndex
          .clamp(0, math.max(0, widget.items.length - 1))
          .toInt();
      _initExpandControllers();
    }
    _preloadSvgs();
    if (!_dragging) {
      final newIdx = widget.selectedIndex
          .clamp(0, math.max(0, widget.items.length - 1))
          .toInt();
      final newFrac = _fractionForIndex(newIdx);
      if (newIdx != _activeVisualIndex) {
        _setActiveVisualIndex(newIdx, instant: prefersReducedMotion(context));
      }
      if ((newFrac - _targetFrac).abs() > 0.001) {
        _animateToFraction(newFrac, withFlightLift: true);
      }
    }
  }

  Future<void> _preloadSvgs() async {
    var changed = false;
    for (final item in widget.items) {
      for (final path in [item.iconPath, item.selectedIconPath]) {
        if (_svgCache.containsKey(path)) continue;
        try {
          final info = await vg.loadPicture(SvgAssetLoader(path), null);
          if (!mounted) {
            info.picture.dispose();
            return;
          }
          _svgCache[path] = info;
          changed = true;
        } catch (_) {
          // Ignore single icon load failure; fallback renders widget icons.
        }
      }
    }
    if (changed && mounted) {
      _accentCacheKey = null;
      setState(() {});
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

  /// 计算当前帧每个 Tab 槽位的精确水平坐标与宽度（保持原版仅激活项展开、其余图标左右自然移位）。
  List<_TabSlotGeom> _computeSlotGeometries({
    required double totalW,
    required TextStyle labelStyle,
    required TextDirection textDirection,
  }) {
    final count = widget.items.length;
    if (count == 0) return const [];
    final innerW = (totalW - _barPadding * 2).clamp(1.0, double.infinity);

    final labelWidths = <double>[];
    final desiredWidths = <double>[];
    var sumDesired = 0.0;

    for (int i = 0; i < count; i++) {
      final item = widget.items[i];
      var lw = 0.0;
      if (widget.showLabels && item.label.isNotEmpty) {
        final tp = TextPainter(
          text: TextSpan(text: item.label, style: labelStyle),
          maxLines: 1,
          textDirection: textDirection,
        )..layout();
        lw = tp.width;
      }
      labelWidths.add(lw);

      final expandT = _expandControllers[i].value.clamp(0.0, 1.0);
      const collapsedW = _iconSize + _pillHPad * 2;
      final expandedW = widget.showLabels && lw > 0
          ? _iconSize + _iconLabelGap + lw + _pillHPad * 2 + 4.0
          : collapsedW;
      final w = ui.lerpDouble(collapsedW, expandedW, expandT)!;
      desiredWidths.add(w);
      sumDesired += w;
    }

    // 剩余水平空间按 GNav spaceAround 方式均分到各槽位四周，切换时未选中图标自然左右滑移
    final scale = sumDesired > innerW ? innerW / sumDesired : 1.0;
    final scaledSum = sumDesired * scale;
    final extraPerSlot = math.max(0.0, (innerW - scaledSum) / count);

    final result = <_TabSlotGeom>[];
    var cursor = _barPadding + extraPerSlot * 0.5;
    for (int i = 0; i < count; i++) {
      final w = desiredWidths[i] * scale;
      result.add(
        _TabSlotGeom(
          left: cursor,
          width: w,
          expandT: _expandControllers[i].value.clamp(0.0, 1.0),
          labelWidth: labelWidths[i],
        ),
      );
      cursor += w + extraPerSlot;
    }
    return result;
  }

  /// 根据归一化位置 frac（支持越界橡皮筋）插值出当前透镜的中心 X 与目标胶囊宽度。
  (double centerX, double pillW) _lensMetricsForFrac(
    double frac,
    List<_TabSlotGeom> slots,
  ) {
    if (slots.isEmpty) return (0.0, 0.0);
    if (slots.length == 1) return (slots[0].centerX, slots[0].width);

    final maxIdx = slots.length - 1;
    final scaled = frac * maxIdx;
    if (scaled <= 0.0) {
      final span = slots[1].centerX - slots[0].centerX;
      return (slots[0].centerX + scaled * span, slots[0].width);
    }
    if (scaled >= maxIdx) {
      final span = slots[maxIdx].centerX - slots[maxIdx - 1].centerX;
      return (
        slots[maxIdx].centerX + (scaled - maxIdx) * span,
        slots[maxIdx].width,
      );
    }
    final lo = scaled.floor().clamp(0, maxIdx - 1);
    final hi = lo + 1;
    final t = scaled - lo;
    final cx = ui.lerpDouble(slots[lo].centerX, slots[hi].centerX, t)!;
    final pw = ui.lerpDouble(slots[lo].width, slots[hi].width, t)!;
    return (cx, pw);
  }

  void _updateDragFromLocalX(double localX, List<_TabSlotGeom> slots) {
    final count = slots.length;
    if (count <= 1) return;
    final firstCx = slots.first.centerX;
    final lastCx = slots.last.centerX;
    final travel = (lastCx - firstCx).clamp(1.0, double.infinity);
    final raw = (localX - firstCx) / travel;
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

    // 拖拽经过不同槽位时实时展开悬停项并收起旧项，保持原版图标左右跳动感
    final hoveredIdx = (banded * (count - 1)).round().clamp(0, count - 1);
    if (hoveredIdx != _activeVisualIndex) {
      HapticFeedback.selectionClick();
      _setActiveVisualIndex(hoveredIdx, instant: prefersReducedMotion(context));
    }
  }

  void _commitDrag(double velocityPxPerSec, List<_TabSlotGeom> slots) {
    final count = slots.length;
    if (count == 0) return;
    _dragging = false;
    final currentFrac = _posController.value;
    final targetIdx = count > 1
        ? (currentFrac * (count - 1)).round().clamp(0, count - 1)
        : 0;
    final targetFrac = _fractionForIndex(targetIdx);

    _setActiveVisualIndex(targetIdx, instant: prefersReducedMotion(context));
    if (targetIdx != widget.selectedIndex) {
      HapticFeedback.selectionClick();
      widget.onSelect(targetIdx);
    }

    final travel = count > 1
        ? (slots.last.centerX - slots.first.centerX).clamp(1.0, double.infinity)
        : 1.0;
    final normVel = (velocityPxPerSec / travel).clamp(-4.5, 4.5);
    _inTapFlight = true;
    _animateToFraction(targetFrac, initialVelocity: normVel);
  }

  ui.Image? _ensureAccentContentImage({
    required Size trackSize,
    required double dpr,
    required List<_TabSlotGeom> slots,
    required TextStyle labelStyle,
    required Color accentColor,
    required bool isDark,
    required TextDirection textDirection,
  }) {
    if (trackSize.width <= 1 || trackSize.height <= 1) return null;
    final allIconsReady = widget.items.every(
      (e) => _svgCache.containsKey(e.selectedIconPath),
    );
    if (!allIconsReady) return null;

    final geomSig = slots
        .map(
          (s) =>
              '${s.left.toStringAsFixed(1)}:${s.width.toStringAsFixed(1)}:${s.expandT.toStringAsFixed(2)}',
        )
        .join('|');
    final key =
        '${trackSize.width.toStringAsFixed(1)}@${dpr.toStringAsFixed(2)}|'
        '${accentColor.toARGB32()}|$isDark|${widget.showLabels}|$geomSig';
    if (_accentCacheKey == key && _accentContentImage != null) {
      return _accentContentImage;
    }

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(dpr, dpr);

    final accentTextStyle = labelStyle.copyWith(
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

    final centerY = trackSize.height * 0.5;

    for (int i = 0; i < widget.items.length; i++) {
      final item = widget.items[i];
      final slot = slots[i];
      final info = _svgCache[item.selectedIconPath]!;
      final expandT = slot.expandT;

      final showLabel = widget.showLabels && item.label.isNotEmpty && expandT > 0.02;
      final labelBoxW = showLabel ? (_iconLabelGap + slot.labelWidth) * expandT : 0.0;
      final contentW = _iconSize + labelBoxW;
      final startX = slot.centerX - contentW * 0.5;

      // 绘制着色后的选中态矢量 SVG 图标
      final svgW = info.size.width > 0 ? info.size.width : 24.0;
      final svgH = info.size.height > 0 ? info.size.height : 24.0;
      final scale = math.min(_iconSize / svgW, _iconSize / svgH);
      final drawW = svgW * scale;
      final drawH = svgH * scale;
      final iconLeft = startX + (_iconSize - drawW) * 0.5;
      final iconTop = centerY - drawH * 0.5;

      final iconRect = Rect.fromLTWH(iconLeft, iconTop, drawW, drawH);
      canvas.saveLayer(
        iconRect.inflate(2),
        Paint()..colorFilter = ColorFilter.mode(accentColor, BlendMode.srcIn),
      );
      canvas.translate(iconLeft, iconTop);
      canvas.scale(scale, scale);
      canvas.drawPicture(info.picture);
      canvas.restore();

      if (showLabel) {
        final alpha = ((expandT - 0.12) / 0.88).clamp(0.0, 1.0);
        if (alpha > 0.01) {
          final tp = TextPainter(
            text: TextSpan(
              text: item.label,
              style: accentTextStyle.copyWith(
                color: accentColor.withValues(alpha: alpha),
              ),
            ),
            maxLines: 1,
            textDirection: textDirection,
          )..layout();
          canvas.save();
          canvas.clipRect(
            Rect.fromLTWH(
              startX + _iconSize,
              0,
              labelBoxW + 2.0,
              trackSize.height,
            ),
          );
          tp.paint(
            canvas,
            Offset(
              startX + _iconSize + _iconLabelGap * expandT,
              centerY - tp.height * 0.5,
            ),
          );
          canvas.restore();
        }
      }
    }

    final picture = recorder.endRecording();
    final imgW = math.max(1, (trackSize.width * dpr).round());
    final imgH = math.max(1, (trackSize.height * dpr).round());
    final nextImage = picture.toImageSync(imgW, imgH);
    picture.dispose();

    _accentContentImage?.dispose();
    _accentContentImage = nextImage;
    _accentCacheKey = key;
    return _accentContentImage;
  }

  @override
  void dispose() {
    _posController.dispose();
    _liftController.dispose();
    for (final c in _expandControllers) {
      c.dispose();
    }
    _accentContentImage?.dispose();
    for (final info in _svgCache.values) {
      info.picture.dispose();
    }
    _svgCache.clear();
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
    final labelStyle =
        (Theme.of(context).textTheme.labelMedium ?? const TextStyle(fontSize: 13))
            .copyWith(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              height: 1.15,
            );

    final outerRadius = widget.floating ? LiquidGlassTokens.radiusFull : 24.0;
    final outerBr = BorderRadius.circular(outerRadius);
    final mergedListenable = Listenable.merge([
      _posController,
      _liftController,
      ..._expandControllers,
    ]);

    final content = LayoutBuilder(
      builder: (context, constraints) {
        final totalW = constraints.maxWidth;
        final trackSize = Size(totalW, _barHeight);
        const baseLensH = _barHeight - _barPadding * 2;

        final trackBody = DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: outerBr,
            color: isDark
                ? Colors.white.withValues(alpha: reduced ? 0.18 : 0.14)
                : Colors.white.withValues(alpha: reduced ? 0.88 : 0.64),
            gradient: reduced
                ? null
                : LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.5, 1.0],
                    colors: isDark
                        ? [
                            Colors.white.withValues(alpha: 0.18),
                            Colors.white.withValues(alpha: 0.11),
                            Colors.white.withValues(alpha: 0.14),
                          ]
                        : [
                            Colors.white.withValues(alpha: 0.80),
                            Colors.white.withValues(alpha: 0.52),
                            Colors.white.withValues(alpha: 0.68),
                          ],
                  ),
          ),
          child: CustomPaint(
            foregroundPainter: LiquidGlassOuterBevelPainter(
              borderRadius: outerBr,
              isDark: isDark,
            ),
            child: SizedBox(height: _barHeight, width: totalW),
          ),
        );

        return AnimatedBuilder(
          animation: mergedListenable,
          builder: (context, _) {
            final slots = _computeSlotGeometries(
              totalW: totalW,
              labelStyle: labelStyle,
              textDirection: textDir,
            );
            final accentImage = _ensureAccentContentImage(
              trackSize: trackSize,
              dpr: dpr,
              slots: slots,
              labelStyle: labelStyle,
              accentColor: cs.primary,
              isDark: isDark,
              textDirection: textDir,
            );

            final frac = _posController.value;
            final lift = reduced ? 0.0 : _liftController.value;
            final vel = reduced ? 0.0 : _smoothedVelocity;
            final velMag = vel.abs().clamp(0.0, 1.0);

            final (lensCenterX, baseLensW) = _lensMetricsForFrac(frac, slots);

            // 果冻体积守恒拉伸 + 抬升突破外轨膨胀
            final stretchX = 1.0 + velMag * 0.13 * (0.35 + 0.65 * lift);
            final stretchY = 1.0 / math.sqrt(stretchX);
            final lensW = (baseLensW + 10.0 * lift) * stretchX;
            final lensH = (baseLensH + 12.0 * lift) * stretchY;
            final lensRadius = lensH * 0.5;

            final lensRect = Rect.fromCenter(
              center: Offset(lensCenterX, _barHeight * 0.5),
              width: lensW,
              height: lensH,
            );

            final hasShader = _program != null && accentImage != null;

            // 底层未选中图标 + 动态展开文案（坐标与 slots 完全像素级一致）
            final unselectedLayer = SizedBox(
              width: totalW,
              height: _barHeight,
              child: Stack(
                children: [
                  for (int i = 0; i < count; i++)
                    Positioned(
                      left: slots[i].left,
                      top: 0,
                      width: slots[i].width,
                      height: _barHeight,
                      child: Center(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            AppSvgIcon(
                              widget.items[i].iconPath,
                              size: _iconSize,
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.86)
                                  : cs.onSurface.withValues(alpha: 0.72),
                            ),
                            if (widget.showLabels &&
                                widget.items[i].label.isNotEmpty &&
                                slots[i].expandT > 0.02)
                              ClipRect(
                                child: SizedBox(
                                  width:
                                      (_iconLabelGap + slots[i].labelWidth) *
                                      slots[i].expandT,
                                  child: Opacity(
                                    opacity:
                                        ((slots[i].expandT - 0.12) / 0.88)
                                            .clamp(0.0, 1.0),
                                    child: Padding(
                                      padding: EdgeInsets.only(
                                        left: _iconLabelGap * slots[i].expandT,
                                      ),
                                      child: Text(
                                        widget.items[i].label,
                                        maxLines: 1,
                                        softWrap: false,
                                        overflow: TextOverflow.clip,
                                        style: labelStyle.copyWith(
                                          color: isDark
                                              ? Colors.white.withValues(
                                                  alpha: 0.90,
                                                )
                                              : cs.onSurface.withValues(
                                                  alpha: 0.82,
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
                    ),
                ],
              ),
            );

            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (d) =>
                  _updateDragFromLocalX(d.localPosition.dx, slots),
              onHorizontalDragUpdate: (d) =>
                  _updateDragFromLocalX(d.localPosition.dx, slots),
              onHorizontalDragEnd: (d) =>
                  _commitDrag(d.velocity.pixelsPerSecond.dx, slots),
              onHorizontalDragCancel: () => _commitDrag(0.0, slots),
              child: SizedBox(
                height: _barHeight,
                width: totalW,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // 1. 外层清透液态玻璃浮岛槽
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: outerBr,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: isDark ? 0.38 : 0.12,
                              ),
                              blurRadius: 22,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: outerBr,
                          child: reduced
                              ? trackBody
                              : BackdropFilter(
                                  filter: ui.ImageFilter.blur(
                                    sigmaX: 18,
                                    sigmaY: 18,
                                  ),
                                  child: trackBody,
                                ),
                        ),
                      ),
                    ),

                    // 2. 底层未选中图标与展开文案（透镜区域精准挖空，跨界双色分割无重影）
                    Positioned.fill(
                      child: hasShader
                          ? ClipPath(
                              clipper: TrackMinusLensClipper(
                                lensRect: lensRect,
                                lensRadius: lensRadius,
                              ),
                              child: unselectedLayer,
                            )
                          : unselectedLayer,
                    ),

                    // 3. 抬升折射液态玻璃透镜（动态宽度随激活项伸缩 + 突破外轨 + 中空外投影 + GLSL 折射）
                    Positioned.fromRect(
                      rect: lensRect,
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: HollowCapsuleShadowPainter(
                            radius: lensRadius,
                            color: Colors.black.withValues(
                              alpha: ui.lerpDouble(
                                0.0,
                                isDark ? 0.36 : 0.16,
                                lift,
                              )!,
                            ),
                            blurRadius: ui.lerpDouble(4, 18, lift)!,
                            offset: Offset(0, ui.lerpDouble(0, 5, lift)!),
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

                    // 4. 通知徽章叠加层（如「我的」未读红点，跟随图标左右移动）
                    for (int i = 0; i < count; i++)
                      if (widget.items[i].badgeOverlay != null)
                        Positioned(
                          left: slots[i].left,
                          top: 0,
                          width: slots[i].width,
                          height: _barHeight,
                          child: IgnorePointer(
                            child: Center(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  widget.items[i].badgeOverlay!(
                                    const SizedBox(
                                      width: _iconSize,
                                      height: _iconSize,
                                    ),
                                  ),
                                  if (widget.showLabels &&
                                      widget.items[i].label.isNotEmpty &&
                                      slots[i].expandT > 0.02)
                                    SizedBox(
                                      width:
                                          (_iconLabelGap +
                                              slots[i].labelWidth) *
                                          slots[i].expandT,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),

                    // 5. 顶层点击热区（点击任意 Tab 触发展开跳动 + 透镜抬升飞跃）
                    for (int i = 0; i < count; i++)
                      Positioned(
                        left: slots[i].left,
                        top: 0,
                        width: slots[i].width,
                        height: _barHeight,
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTapDown: (_) {
                            if (!reduced && !_dragging) {
                              _liftController.animateTo(
                                0.65,
                                duration: const Duration(milliseconds: 90),
                                curve: Curves.easeOutCubic,
                              );
                            }
                          },
                          onTapCancel: () {
                            if (!_dragging && !_inTapFlight) {
                              _liftController.animateTo(
                                0.0,
                                duration: const Duration(milliseconds: 140),
                                curve: Curves.easeOutCubic,
                              );
                            }
                          },
                          onTap: () {
                            final targetFrac = _fractionForIndex(i);
                            HapticFeedback.selectionClick();
                            _setActiveVisualIndex(i, instant: reduced);
                            widget.onSelect(i);
                            if (i != widget.selectedIndex) {
                              _animateToFraction(
                                targetFrac,
                                withFlightLift: true,
                              );
                            } else {
                              _liftController.animateTo(
                                0.0,
                                duration: const Duration(milliseconds: 140),
                                curve: Curves.easeOutCubic,
                              );
                            }
                          },
                          child: const SizedBox.expand(),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (!widget.floating) {
      return Material(
        color: cs.surfaceContainer,
        elevation: 3,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs,
            ),
            child: content,
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.sm,
        ),
        child: content,
      ),
    );
  }
}
