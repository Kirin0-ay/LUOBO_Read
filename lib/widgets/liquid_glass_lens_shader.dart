import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 全局缓存的液态玻璃透镜 GLSL FragmentProgram 加载器。
class LiquidGlassLensShaderCache {
  LiquidGlassLensShaderCache._();

  static ui.FragmentProgram? _program;
  static Future<ui.FragmentProgram?>? _loading;

  static ui.FragmentProgram? get program => _program;

  static Future<ui.FragmentProgram?> load() {
    if (_program != null) return Future.value(_program);
    return _loading ??= ui.FragmentProgram.fromAsset(
      'shaders/liquid_glass_lens.frag',
    ).then<ui.FragmentProgram?>((p) {
      _program = p;
      return p;
    }).catchError((_) => null);
  }
}

/// 将液态玻璃透镜 GLSL 着色器绘制到胶囊区域，采样预渲染的强调色文字纹理并实时折射。
class LiquidGlassLensPainter extends CustomPainter {
  const LiquidGlassLensPainter({
    required this.program,
    required this.textImage,
    required this.trackSize,
    required this.lensRect,
    required this.lift,
    required this.velocity,
    required this.isDark,
    required this.accentColor,
  });

  final ui.FragmentProgram program;
  final ui.Image textImage;
  final Size trackSize;
  final Rect lensRect;
  final double lift;
  final double velocity;
  final bool isDark;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final shader = program.fragmentShader();
    // uSize (0, 1)
    shader.setFloat(0, size.width);
    shader.setFloat(1, size.height);
    // uTrackSize (2, 3)
    shader.setFloat(2, trackSize.width);
    shader.setFloat(3, trackSize.height);
    // uLensRect (4, 5, 6, 7)
    shader.setFloat(4, lensRect.left);
    shader.setFloat(5, lensRect.top);
    shader.setFloat(6, lensRect.width);
    shader.setFloat(7, lensRect.height);
    // uLift (8), uVelocity (9), uIsDark (10)
    shader.setFloat(8, lift.clamp(0.0, 1.0));
    shader.setFloat(9, velocity.clamp(-1.0, 1.0));
    shader.setFloat(10, isDark ? 1.0 : 0.0);
    // uAccent (11, 12, 13)
    shader.setFloat(11, accentColor.r);
    shader.setFloat(12, accentColor.g);
    shader.setFloat(13, accentColor.b);
    // uTextTex (sampler 0)
    shader.setImageSampler(0, textImage);

    final paint = Paint()..shader = shader;
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(covariant LiquidGlassLensPainter oldDelegate) {
    return oldDelegate.program != program ||
        oldDelegate.textImage != textImage ||
        oldDelegate.trackSize != trackSize ||
        oldDelegate.lensRect != lensRect ||
        oldDelegate.lift != lift ||
        oldDelegate.velocity != velocity ||
        oldDelegate.isDark != isDark ||
        oldDelegate.accentColor != accentColor;
  }
}

/// 反向挖空裁切器：在底层未选中文字层中精确挖出透镜胶囊位置，避免与透镜内折射文字重影。
class TrackMinusLensClipper extends CustomClipper<Path> {
  const TrackMinusLensClipper({
    required this.lensRect,
    required this.lensRadius,
  });

  final Rect lensRect;
  final double lensRadius;

  @override
  Path getClip(Size size) {
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(
        RRect.fromRectAndRadius(lensRect, Radius.circular(lensRadius)),
      );
  }

  @override
  bool shouldReclip(covariant TrackMinusLensClipper oldClipper) {
    return oldClipper.lensRect != lensRect ||
        oldClipper.lensRadius != lensRadius;
  }
}

/// 仅在胶囊外围绘制柔和投影（内部镂空），防止 BoxShadow 透过清透液态玻璃中心把内部染暗。
class HollowCapsuleShadowPainter extends CustomPainter {
  const HollowCapsuleShadowPainter({
    required this.radius,
    required this.color,
    required this.blurRadius,
    required this.offset,
  });

  final double radius;
  final Color color;
  final double blurRadius;
  final Offset offset;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final outerBounds = Rect.fromLTWH(
      -blurRadius * 2.5 - offset.dx.abs(),
      -blurRadius * 2.5 - offset.dy.abs(),
      size.width + blurRadius * 5 + offset.dx.abs() * 2,
      size.height + blurRadius * 5 + offset.dy.abs() * 2,
    );
    final outsidePath = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(outerBounds)
      ..addRRect(rrect);
    canvas.save();
    canvas.clipPath(outsidePath);
    final paint = Paint()
      ..color = color
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, blurRadius * 0.5);
    canvas.drawRRect(rrect.shift(offset), paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant HollowCapsuleShadowPainter oldDelegate) {
    return oldDelegate.radius != radius ||
        oldDelegate.color != color ||
        oldDelegate.blurRadius != blurRadius ||
        oldDelegate.offset != offset;
  }
}

/// P1 风格液态玻璃外框柔光倒角绘制器：
/// 用柔和内发光厚度边缘替代生硬的细白线框，模拟真实厚玻璃胶囊的漫反射边缘光泽。
class LiquidGlassOuterBevelPainter extends CustomPainter {
  const LiquidGlassOuterBevelPainter({
    required this.borderRadius,
    required this.isDark,
  });

  final BorderRadius borderRadius;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = borderRadius.toRRect(rect);

    canvas.save();
    canvas.clipRRect(rrect);

    // 1. 柔和厚玻璃内倒角发光（约 2.6px 柔焦漫反射，无硬细线）
    final bevelPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.4)
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.48, 1.0],
        colors: isDark
            ? [
                Colors.white.withValues(alpha: 0.30),
                Colors.white.withValues(alpha: 0.06),
                Colors.white.withValues(alpha: 0.22),
              ]
            : [
                Colors.white.withValues(alpha: 0.92),
                Colors.white.withValues(alpha: 0.25),
                Colors.white.withValues(alpha: 0.72),
              ],
      ).createShader(rect);
    canvas.drawRRect(rrect.deflate(0.8), bevelPaint);

    // 2. 极轻微外侧玻璃厚度暗边（仅在最外沿 0.6px 处提供层次，不形成白线框）
    final edgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = Colors.black.withValues(alpha: isDark ? 0.24 : 0.08);
    canvas.drawRRect(rrect.deflate(0.4), edgePaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant LiquidGlassOuterBevelPainter oldDelegate) {
    return oldDelegate.borderRadius != borderRadius ||
        oldDelegate.isDark != isDark;
  }
}
