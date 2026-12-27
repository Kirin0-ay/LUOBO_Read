import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:image/image.dart' as img;

/// 从真实在线漫画缓存原图提取的右下角「熱辣漫畫」双精度模板：
/// - 小字号像素模板（56×14）：覆盖 ~728~860px 宽度的原图及其超分图；
/// - 高清抗锯齿模板（110×27）：覆盖 ~900~1600px+ 宽度按页宽 ~7.32% 动态渲染的水印（如 1138×1600 的 83×20、1500×2357 的 110×27）及其超分图。
const int _kSmallW = 56;
const int _kSmallH = 14;
const int _kLargeW = 110;
const int _kLargeH = 27;

/// 56×14 灰度水印模板（784 字节）。
const String _kSmallStampBase64 =
    'yc/Q/pnQzND+mc7S1M/S/pmGh8nc3f+Z3t/c3Nj+mNv//v3//v//md/i3d/i5OTi/prf4+Pm5eTS'
    '/v7+/v6Zzv6Z1dbT1NGZ/pmIzt3d/5re4ODZ2Jj/mf6a/pmamP+Z4N/d3/7//v7+/f7//pnk6Nea'
    'mf6Ymcv+/v79/pnU/v7+/v7+/v7+/v7+/pfY25jd/pia/P6Z/5nh4N3fmJiZmP6XmZn9mOPo/v7+'
    '/v7+/pn+mZn+mc3+mpmZ/pqYmv6YmpmZ2P6Y297+//7+////mePh//z//v3+/v7///7+/5mZmv6Z'
    'mf6Zz/6Zzf6Zzpn+mP6Z/v3+/v7+/pjYmv6Z3ZiZmJmZmZng4eKZmZmZmpn+mJiZ/pmY4ND+mf6Y'
    'mf3+/pnT/pnP0/6a/pn+mZf+mZn+mdrbmdz+/v7+/v79/v6Z39ve/v7///7+//7+meLi/pnS/pjN'
    'mZn+mdX+mdP+/v7+/v6a2v6Z3P6Z2dnd//+YmP6Z/piZ/prd2tuamZiY/piamZnj4+KZ/v7+/v6Z'
    '/pn+mP6ZzpmZ/pqY/v7+//7+/pjb3P6Y//7+/f7//v7+md7c/f/+/v/+/v///v6Y3tGZmf6Zmf6Z'
    'y5nK/v6Z/v7+/v6Zmf7//5mZ39v+/pmZmJmamZeYmZrf3d6Z/pqamP2Ympj+mOXj0P7+/v7+mczO'
    'ztCZ/ZiZmf6Ymcz+mf6a/pnc3pn+meL//v7+/v6a4uHg3N/+/v7+/v7+/v+a6Oba/pmZ/pnM/pnQ'
    '/piZ0c/W/piI/pnf/pma//6Z4f6Y5Jr/mJj/meHj4uHc2f6ZmZj+mZuZ/pfm59b+mdOZ/pmZ/pmZ'
    '/pnR1f2ai/6Y3Nz/mOH+meHf/pni4Jj+/5nh5OTj4t/d//7+//////7/mubm/pnRztH+mcv+mc3+'
    'mc/+mrmOmsve3f6Z35nf3uD+/v7+/pmZ/v7///6a/v7//////v7//////pmZzczOy5jCxpnGy5rM'
    'yJrQtoaEytrcmdnW2dfV2JmZmZmY39+ZmZiZmd+ZmZmZmZmZmZmZmZma4g==';

/// 56×14 核心水印二值掩膜（784 字节，559 个前景像素为 1）。
const String _kSmallMaskBase64 =
    'AAAAAQEAAAABAQAAAAAAAQEAAAAAAAEBAAAAAAABAQABAQEBAQEBAQAAAAAAAAAAAQEAAAAAAAAA'
    'AQEBAQEBAAEBAAAAAAABAQEAAAAAAQEAAAAAAAEBAQEBAQEBAQEBAAAAAAEBAQEBAQEBAQEAAAAB'
    'AQEBAQABAQEBAQEAAQEBAQEBAQEBAQEBAQEAAAEAAQEBAQEBAQEAAAAAAQEBAQEBAQEBAQAAAQEB'
    'AQEBAQEBAQEBAQABAQEBAQEBAQEBAQEBAAEBAAABAQEBAQEBAQAAAQEBAQEBAQEBAQEBAQEBAQEB'
    'AQEBAAEBAAEBAAEBAQEBAQEBAQEBAQEAAQEBAAEBAQEBAQEAAAABAQEBAQEBAQEBAQEBAAABAQEB'
    'AQEBAQEAAQEAAAEBAQEBAQEBAQEBAQAAAQABAQEBAQEBAQEBAAAAAQEBAQEBAQEBAQAAAQEAAQEA'
    'AQEBAQABAQABAQEBAQEBAAEBAAEBAAAAAQEBAQEBAQEBAQEAAAABAQEBAQEBAQEAAAABAQEBAQEB'
    'AQEBAQEBAAEBAQEBAQEBAQEBAQEAAAEBAQEBAQEBAQEBAQAAAQEBAQEBAQEBAQEBAAABAQEBAQEB'
    'AAEAAQEBAQEBAQEBAQEBAQEBAAABAQEBAQEBAQEBAQEAAAABAQEBAQEBAQEBAQAAAAEBAQEBAQAA'
    'AAABAQEBAQEBAQABAQEBAQEAAAEBAQABAQEBAQEBAAAAAAABAQEBAQEBAQEBAAAAAQEBAQEAAQEA'
    'AQEBAAAAAQEAAQEAAQEBAQEBAAEBAAEBAQEBAQAAAAAAAAEBAQEBAQEBAQEAAAABAQABAQEBAQEB'
    'AQEAAAEBAAEBAAABAQABAQAAAQEAAAEBAQEAAAAAAAAAAQEBAQEBAQEBAQAAAQEAAAABAQABAQAB'
    'AQABAQAAAQAAAAEBAAEAAAABAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAAAAAAEAAAEAAAEA'
    'AAEAAAAAAAAAAQAAAAAAAAEBAQEBAAABAQEBAQABAQEBAQEBAQEBAQEBAA==';

/// 110×27 高清抗锯齿灰度水印模板（2970 字节，提取自 1500×2357 白边原图）。
const String _kLargeStampBase64 =
    '////////8+H4/v7///3/+/Pr//3////////////////2+f///v///v7+/v7+1eT+////+v/////+'
    '/f72/////v3/+v7///////39/vv///////////////7/+v///fv/yO/9/v/5//v////+/v//////'
    '++7/5bj6//3//f/2/ty+////////////+//98Pu/4/79//v+//7+/v32uOr///////////7+//XE'
    '8f/++P/v3fb29vb49fX/zOH//////////////v/+/f3///r3q/n7//r//v///v//////////6/+w'
    '5P7////+/u7/oPn////////////7//3w5/ql+f/9//7+/v7+89DC+v////7+//////7W8Pu36v3/'
    '7P3M4eHh4ePk4vrrtPv//////////////fv5///99s3B/v////3n3P///f/////////q/q3p+t3Q'
    '///96P+i//7////////////////U/7Ho/9zw+v7+/v7yzM75+//75//+//////3G//Cr///l/aXO'
    'zs7O0NPQ8sbQ+/////////////vi5Ork5ez27N7l6enl9v+05/n//////f7g6Of+3OLe2s3o///r'
    '/6H//v/Q/fv/////+Orq5+Xszu//8rjy6evu7/Pb0u/q8P/Mzv3////7/+7i8Kr//er7x+Lq6Ojp'
    '6uf5yNP+/////////vrotMXMy8jGzPPTr8jIy8bp4a//+9X6//33tsDJ0P2susDB6v/63uj/0Ofw'
    '/uK6///////r09DZx7na1LGx4uzX2dzd+tnH4d3HutLj//79/vr//sW56///6P6x0tvZ19fT1fLI'
    '0/7///////355eDn6OTn6+Pp9ujU6+Ln5/Lv2/H/4bv6///////q/6zv///k3r3Ey/mex9b/qev/'
    '/////93s4d7v7vD7u9v3097h4+Xzzr/h5Ong3fj//vv+//3/9e/65fDn/6jn8O7s7vHs+cjT/v//'
    '////8N7HycvOz8zJzc7z17bMz8vJ5+Kvt5679f768efl4uf/2uLr+v+24v/q/p3/6fie////////'
    '+uj7qvj+8f/Swfn9+/3///XU0v////D////+//fM9/v///G/+uf/1OHp5+fn5OT+yNP+///////+'
    '6e769vf17/Ly8v3WzPX19fLs57v5/fn//+PTxNnIsprL07idnOX7/+n2pP/o9qP//f//////8fLj'
    'u/715aT6+//h3unp+d3O5+/708z///333vu/2//+5MX+5+eqxcjMyMbMyd2+4vr9+//////9//b3'
    '3Ofk4+Pg+OXS4+Lp4vXbu/3/////+Or9/fuy7PLy+M7S+f//6PCp/+n5ov//////////5/ue+v23'
    '4v7+6e693Nrz08Ld2f/Qzf3+///W5f264P3W6+PUs/X7/v/+////u+778dn6///////96L7P0NbU'
    'z9P41bDNzs3Osc/h8/3///////frqeLy3MTS+uS7+eH13b//5/md/v////////3h6qv756z/+vXq'
    '5bDu6PDNwufk+6rs+f3///7H+97E9bPy9dPp5fXh3OLo9tvo5PX/suf7//r/+//78+Xp5+Tq6v/r'
    '3Ofq5Ofj+fO3+f/////4zqPu7v/gudPV+53k/f/J2f3k+Zn5///////7+9S58vK65/v6tOTosv3/'
    '8NDO/fL5r+/9/v///u/oyNnvsOTuo8fJ98e3ydD7qMXH3uyk///////+/u7MvsfIxcbM79Cxx8jG'
    'xsedqfP5/////7q/+/7p/6vq/8W54unO/++/5ef/re/7+f///vjk2+Hv+tTi2sve5+it///vzNL/'
    '9f6o6f/////+/rPa+tPP6O6s+/3zxtD77/+m9vvp8aT/////+v/47+Px8fHx7/D22czx8vXz8Ovz'
    '+8Xa///C4/jz8ef9v+T44rj6/vXZ4fm42fjGz///6f/wusfOy9L/mszMz9fp78zq6vre1ujk/rPn'
    '/////v7////5v+nk7qz7/vbI1P/s/6L1/uruqv/////9+/LX2t7h4Nri3MzO4OHd4uDg4dq+2dz/'
    '//fx8drZ3f/J18TL4O//+KW39fGj4+iz/fbE///+////6vmi+v//+u7qsdX9/++w1df/tOj/////'
    '//////io/ejzy+fj+Nzd6eX9zd7l7PKo///////4xdXczdnb2dbX2tnU2dbZ1dvlv9vZ+v///urG'
    '1tfa/63S3tny///A0vq+/aHS/qrz5cH//v7///3s8ab//+L74cjQ8/7+87ng5brO///////9/v/2'
    '3cL76e+r1deqwdfOx6jT1dLe67D///////v68f7X3eXp4+fx5+Pn6Ovn8P/axP////////7//u/+'
    'tuzw69v4zrb7/+ey6eLz69vTzf7+/ff38uXut/b74L/G2/720/XT67j54f////7//////fq+2/7V'
    'uOfx9fbv8fLx9ff1wcKy//////////7x/bm9ycnHxvXOscfIycfV/6L1//////3/9vLy8u/a0L/N'
    '88m0/fn//uz/+sb9/8LP///169zl9+PM2cLM2ez/+/uk78nn0+D6/v7///7/8eL1/6L6/+P56urj'
    '5OTn5OXl9v3dtv3//////////vH/vd3///7/9dLG/v/+/ef+mv/+/v///vv/9tC2o7/d+vW2wv7/'
    '//////7+477/x8///9TFz9X6xbrU1tTq///6t93yzbv6sPL///v/++vJ5//sqP/9/su+zOSxxcnI'
    'xtf66bPr///////////+8f/i4+no5+j/7tnq5ejn7P+X//39///4xr6i0uL////jtun//+P4/f3/'
    '/9r32qrQ9v////////2j+f7/+//9/c3E/vHQwufxt/X///v///PF+d25/f3//f7v0vG////++++l'
    '6P/7/v////////7x/bm2ycfLyfbSr8nFycbU/5v//v7////W1v/s1P7/+snc+//p+rf1//ri/rbv'
    '9/b///7////627v///3///vSrf7/78nQwvfyuvD+/v/////53rn9/v////7e1fe69/7ppPL/////'
    '//////////P9u9z9/f/+8tbL///+/en+m/r+//3///v/+b7h///E/rPn/eni87L2/+XV+LHu////'
    '///7+vqs8///////0q3+/v/1z9T1vfn6ztL6+f////3avf////v////Sz/765KXz+v////7+////'
    '///+8f/e4+jk6OXc1+fl5Ojk6/+e9f7//////v77ov///uzu+aj+/87/0sf5/8359ar9/f////37'
    'vs3/+///+8a6/f7///jNzf/kxPv41sH//f/x/+C5/f7////9//7x+PXrztv7/////v////////7x'
    '8LPByMbHxsXGyMXIxcXCt9z9+8f9///+/9DA+///+9f9qPP/7Ojevv7/993/rPj7///++c24///5'
    '//Ws0P/////99sjQ/f/buqq9///9/uv+4bn9/v/7+v/2/8yjqtX3+ODU3u74//////f29eiz5fby'
    '9vX19/f18vPy8eXd8/r/28D9/f/xpP/////+1dy6+/7/ycHl/v370uiv//3///3Cvf39/f/hsvD+'
    '/v/////3zdL////i6//////947vF5f////bx5MCizfX/y6vL8//9/fPTzvv58eHg2+Li4uPj4+Pk'
    '5OLi5OTk4uPhzsfS3vDaxqb1///////wu//////g8vr//f/ouPn//v/6utD/+v/+8en///n/////'
    '/96+8P/////9//////3+6OL/6+zcxqy34P7////9+tSkrMzlpM3//+rFz9bU1NTU1dXV1dbW1NTW'
    '1tbU1dTV1dLw+fjV+v//////+//////+/v///v///f/+/f/+/9Py/////f/5///++///////wPD/'
    '/////f/////////7/+DUyc3q///9//7+/////fvny7T4//v+/v3+/f39/f3+/v7+///9/f////3+'
    '/v3+//7/';

Uint8List? _smallStampBytes;
Uint8List? _smallMaskBytes;
Uint8List? _largeStampBytes;

Uint8List _smallStamp() =>
    _smallStampBytes ??= base64Decode(_kSmallStampBase64);
Uint8List _smallMask() => _smallMaskBytes ??= base64Decode(_kSmallMaskBase64);
Uint8List _largeStamp() =>
    _largeStampBytes ??= base64Decode(_kLargeStampBase64);

/// 计算只需回读到 CPU 的右下角小区域（ROI）。
///
/// 按原图宽度的 ~7.32% 估算水印尺寸，预留足够留白与边距余量，自动兼容各类页宽及 2x/4x 超分图。
Rect? computeWatermarkRoiRect(int sourceWidth, int sourceHeight) {
  if (sourceWidth < 260 || sourceHeight < 260) return null;
  final estW = math.max(56, (sourceWidth * 0.0732).round());
  final estH = math.max(14, (estW / 4.07).round());
  final roiW = (estW * 2.6).round().clamp(160, 600).clamp(1, sourceWidth);
  final roiH = (estH * 4.2).round().clamp(72, 300).clamp(1, sourceHeight);
  final left = (sourceWidth - roiW).toDouble();
  final top = (sourceHeight - roiH).toDouble();
  return Rect.fromLTWH(left, top, roiW.toDouble(), roiH.toDouble());
}

class _QuarterTemplate {
  _QuarterTemplate({
    required this.width,
    required this.height,
    required this.gray,
    required this.qStart,
    required this.qEnd,
    required this.qZeroMean,
    required this.qNorm,
    required this.isSmallExact,
    required this.isSmallBased,
  });

  final int width;
  final int height;
  final Float32List gray;
  final List<int> qStart;
  final List<int> qEnd;
  final List<Float32List> qZeroMean;
  final Float32List qNorm;
  final bool isSmallExact;
  final bool isSmallBased;

  List<Float32List>? _qHpZeroMean;
  Float32List? _qHpNorm;

  void _ensureHp() {
    if (_qHpZeroMean != null) return;
    final hp = _highPass5x5(gray, width, height, clampAbs: 0.0);
    final qZm = List<Float32List>.generate(4, (_) => Float32List(0));
    final qN = Float32List(4);
    for (var q = 0; q < 4; q++) {
      final x0 = qStart[q];
      final x1 = qEnd[q];
      final cnt = (x1 - x0) * height;
      if (cnt <= 0) continue;
      var sum = 0.0;
      for (var y = 0; y < height; y++) {
        final row = y * width;
        for (var x = x0; x < x1; x++) {
          sum += hp[row + x];
        }
      }
      final mean = sum / cnt;
      final zm = Float32List(cnt);
      var sq = 0.0;
      var k = 0;
      for (var y = 0; y < height; y++) {
        final row = y * width;
        for (var x = x0; x < x1; x++) {
          final d = hp[row + x] - mean;
          zm[k++] = d;
          sq += d * d;
        }
      }
      qZm[q] = zm;
      qN[q] = math.sqrt(sq);
    }
    _qHpZeroMean = qZm;
    _qHpNorm = qN;
  }

  List<Float32List> get qHpZeroMean {
    _ensureHp();
    return _qHpZeroMean!;
  }

  Float32List get qHpNorm {
    _ensureHp();
    return _qHpNorm!;
  }

  static _QuarterTemplate build({
    required Float32List gray,
    required int w,
    required int h,
    required bool isSmallExact,
    bool isSmallBased = false,
  }) {
    final qStart = List<int>.filled(4, 0);
    final qEnd = List<int>.filled(4, 0);
    final qZm = List<Float32List>.generate(4, (_) => Float32List(0));
    final qNorm = Float32List(4);
    for (var q = 0; q < 4; q++) {
      final x0 = (w * q) ~/ 4;
      final x1 = (w * (q + 1)) ~/ 4;
      qStart[q] = x0;
      qEnd[q] = x1;
      final cnt = (x1 - x0) * h;
      if (cnt <= 0) continue;
      var sum = 0.0;
      for (var y = 0; y < h; y++) {
        final row = y * w;
        for (var x = x0; x < x1; x++) {
          sum += gray[row + x];
        }
      }
      final mean = sum / cnt;
      final zm = Float32List(cnt);
      var sq = 0.0;
      var k = 0;
      for (var y = 0; y < h; y++) {
        final row = y * w;
        for (var x = x0; x < x1; x++) {
          final d = gray[row + x] - mean;
          zm[k++] = d;
          sq += d * d;
        }
      }
      qZm[q] = zm;
      qNorm[q] = math.sqrt(sq);
    }
    return _QuarterTemplate(
      width: w,
      height: h,
      gray: gray,
      qStart: qStart,
      qEnd: qEnd,
      qZeroMean: qZm,
      qNorm: qNorm,
      isSmallExact: isSmallExact,
      isSmallBased: isSmallBased || isSmallExact,
    );
  }
}

class _CoarsePeak {
  _CoarsePeak(this.tmpl, this.x, this.y, this.hint);
  final _QuarterTemplate tmpl;
  final int x;
  final int y;
  final double hint;
}

/// 在右下角 ROI 的 RGBA 像素中检测并去除「熱辣漫畫」水印。
///
/// - 自动适配不同页宽（728/764/1138/1500px 等）与 2x/4x 超分分辨率；
/// - 4 字分区 `|NCC|` 联合匹配，同时兼容白底、黑底、网点与画格黑白分界；
/// - 纯色/白底走极速填色，复杂纹理/黑线走 Criminisi 纹理块复制补全，无马赛克。
/// - 未检测到匹配水印时返回 `null`（原图不修改）。
Uint8List? removeBottomRightWatermarkRgba({
  required Uint8List roiRgba,
  required int roiWidth,
  required int roiHeight,
  required int sourceWidth,
  required int sourceHeight,
}) {
  if (roiWidth < 68 || roiHeight < 26) return null;
  if (roiRgba.length < roiWidth * roiHeight * 4) return null;

  final estW = math.max(56, (sourceWidth * 0.0732).round());
  // 原图（宽度 <= 1650px，estW <= 120）在 1:1 网格上直接处理；
  // 2x / 4x 超分图在 1/2 或 1/4 网格上寻优，复制时整块拷贝原分辨率像素以保持锐度。
  final int workDiv;
  if (estW > 240) {
    workDiv = 4;
  } else if (estW > 120) {
    workDiv = 2;
  } else {
    workDiv = 1;
  }

  final workW = roiWidth ~/ workDiv;
  final workH = roiHeight ~/ workDiv;
  if (workW < 68 || workH < 26) return null;

  final roiOffsetX = roiWidth - workW * workDiv;
  final roiOffsetY = roiHeight - workH * workDiv;
  final n = workW * workH;
  final workR = Uint8List(n);
  final workG = Uint8List(n);
  final workB = Uint8List(n);
  final workGray = Float32List(n);

  if (workDiv == 1) {
    for (var y = 0; y < workH; y++) {
      final srcRow = (roiOffsetY + y) * roiWidth + roiOffsetX;
      final dstRow = y * workW;
      for (var x = 0; x < workW; x++) {
        final p = (srcRow + x) * 4;
        final r = roiRgba[p];
        final g = roiRgba[p + 1];
        final b = roiRgba[p + 2];
        final idx = dstRow + x;
        workR[idx] = r;
        workG[idx] = g;
        workB[idx] = b;
        workGray[idx] = 0.299 * r + 0.587 * g + 0.114 * b;
      }
    }
  } else {
    final invArea = 1.0 / (workDiv * workDiv);
    for (var y = 0; y < workH; y++) {
      final sy0 = roiOffsetY + y * workDiv;
      final dstRow = y * workW;
      for (var x = 0; x < workW; x++) {
        final sx0 = roiOffsetX + x * workDiv;
        var sr = 0;
        var sg = 0;
        var sb = 0;
        for (var dy = 0; dy < workDiv; dy++) {
          final row = (sy0 + dy) * roiWidth + sx0;
          for (var dx = 0; dx < workDiv; dx++) {
            final p = (row + dx) * 4;
            sr += roiRgba[p];
            sg += roiRgba[p + 1];
            sb += roiRgba[p + 2];
          }
        }
        final r = (sr * invArea).round();
        final g = (sg * invArea).round();
        final b = (sb * invArea).round();
        final idx = dstRow + x;
        workR[idx] = r;
        workG[idx] = g;
        workB[idx] = b;
        workGray[idx] = 0.299 * r + 0.587 * g + 0.114 * b;
      }
    }
  }

  // 构建候选模板：
  // 1) 全分辨率均覆盖高清抗锯齿模板（宽度占页宽 5.6%–10.6%），消除 <820px 与 >8.3% 断层；
  // 2) 兼容 56×14 像素字原图及其 1.5x/2x/4x 超分图。
  final estWorkW = (estW / workDiv).round();
  final templates = <_QuarterTemplate>[];
  final smallBytes = _smallStamp();
  final largeBytes = _largeStamp();
  final largeFloat = _bytesToFloat(largeBytes);

  if (sourceWidth < 1050 || (workDiv >= 2 && estWorkW <= 92)) {
    templates.add(
      _QuarterTemplate.build(
        gray: _bytesToFloat(smallBytes),
        w: _kSmallW,
        h: _kSmallH,
        isSmallExact: true,
        isSmallBased: true,
      ),
    );
  }

  // 兼容 728~860px 原图被 1.5x/2x 超分后的 1100~1920px 图（workDiv == 1）。
  if (workDiv == 1 && sourceWidth >= 1100 && sourceWidth <= 1920) {
    final smallFloat = _bytesToFloat(smallBytes);
    final smallCandWidths = <int>{
      estWorkW - 4,
      estWorkW - 2,
      estWorkW,
      estWorkW + 2,
      estWorkW + 4,
      (sourceWidth * 0.0769).round(),
    }.where((w) => w >= 80 && w < workW - 4).toList()..sort();
    for (final cw in smallCandWidths) {
      final ch = (cw * _kSmallH / _kSmallW).round().clamp(14, workH - 4);
      templates.add(
        _QuarterTemplate.build(
          gray: _resampleFloat(smallFloat, _kSmallW, _kSmallH, cw, ch),
          w: cw,
          h: ch,
          isSmallExact: false,
          isSmallBased: true,
        ),
      );
    }
  }

  // 全分辨率覆盖高清抗锯齿模板：宽度 5.6%–10.6%，粗扫步长 3px + 估算宽度。
  final minCandW = ((sourceWidth * 0.056) / workDiv).floor();
  final maxCandW = ((sourceWidth * 0.106) / workDiv).ceil();
  final candWidths = <int>{
    for (var w = minCandW; w <= maxCandW; w += 3) w,
    estWorkW,
    (sourceWidth * 0.084 / workDiv).round(),
  }.where((w) => w >= 36 && w < workW - 4).toList()..sort();
  for (final cw in candWidths) {
    final ch = (cw * _kLargeH / _kLargeW).round().clamp(9, workH - 4);
    final resampled = (cw == _kLargeW && ch == _kLargeH)
        ? largeFloat
        : _resampleFloat(largeFloat, _kLargeW, _kLargeH, cw, ch);
    templates.add(
      _QuarterTemplate.build(
        gray: resampled,
        w: cw,
        h: ch,
        isSmallExact: false,
      ),
    );
  }

  if (templates.isEmpty) return null;

  // 搜索右下角边距范围：支持紧贴边缘（0px）到高分/超分大留白（最高 56px）。
  final maxRightMargin = math.max(28, (estWorkW * 0.48).round()).clamp(28, 56);
  final maxBottomMargin = math.max(28, (estWorkW * 0.42).round()).clamp(28, 48);
  const minMargin = 0;

  var bestScore = 0.0;
  var bestOx = 0;
  var bestOy = 0;
  _QuarterTemplate? bestTmpl;

  // 阶段 1：粗扫定位候选峰值（smallExact 用步长 1 精扫，其余模板步长 2 粗扫）
  final peaks = <_CoarsePeak>[];
  void recordPeak(_QuarterTemplate tmpl, int x, int y, double hint) {
    if (hint < 0.24) return;
    if (peaks.length < 8) {
      peaks.add(_CoarsePeak(tmpl, x, y, hint));
      peaks.sort((a, b) => b.hint.compareTo(a.hint));
      return;
    }
    if (hint > peaks.last.hint) {
      peaks[peaks.length - 1] = _CoarsePeak(tmpl, x, y, hint);
      peaks.sort((a, b) => b.hint.compareTo(a.hint));
    }
  }

  for (final tmpl in templates) {
    final tw = tmpl.width;
    final th = tmpl.height;
    final minX = math.max(0, workW - tw - maxRightMargin);
    final maxX = math.max(0, workW - tw - minMargin);
    final minY = math.max(0, workH - th - maxBottomMargin);
    final maxY = math.max(0, workH - th - minMargin);
    if (minX > maxX || minY > maxY) continue;

    final step = tmpl.isSmallExact ? 1 : 2;
    for (var y = minY; y <= maxY; y += step) {
      for (var x = minX; x <= maxX; x += step) {
        final s = _quarterMatchScore(
          workGray,
          workW,
          x,
          y,
          tmpl,
          useHighPass: false,
        );
        if (s > bestScore) {
          bestScore = s;
          bestOx = x;
          bestOy = y;
          bestTmpl = tmpl;
        }
        if (!tmpl.isSmallExact) {
          final hint = s > 0
              ? s
              : _quarterHintScore(workGray, workW, x, y, tmpl);
          recordPeak(tmpl, x, y, hint);
        }
      }
    }
    if (bestScore >= 0.88) break;
  }

  // 阶段 2：在粗扫峰值附近步长 1 精扫，并对最佳尺度做 ±1~2px 宽高微调
  if (bestScore < 0.88 && peaks.isNotEmpty) {
    final refinedSet = <String>{};
    for (final peak in peaks) {
      final tmpl = peak.tmpl;
      final tw = tmpl.width;
      final th = tmpl.height;
      final y0 = math.max(0, peak.y - 2);
      final y1 = math.min(workH - th, peak.y + 2);
      final x0 = math.max(0, peak.x - 2);
      final x1 = math.min(workW - tw, peak.x + 2);
      for (var y = y0; y <= y1; y++) {
        for (var x = x0; x <= x1; x++) {
          final s = _quarterMatchScore(
            workGray,
            workW,
            x,
            y,
            tmpl,
            useHighPass: false,
          );
          if (s > bestScore) {
            bestScore = s;
            bestOx = x;
            bestOy = y;
            bestTmpl = tmpl;
          }
        }
      }
      // 对前 3 个非小字峰值尝试 ±1px 宽度 / ±1px 高度微调，适配不同字重/宽高比
      if (!tmpl.isSmallBased && refinedSet.length < 3) {
        final key = '${tw}x$th';
        if (refinedSet.add(key)) {
          for (final dw in const [-1, 1, 2]) {
            final cw = tw + dw;
            if (cw < 36 || cw >= workW - 2) continue;
            final ch = (cw * _kLargeH / _kLargeW).round().clamp(9, workH - 2);
            final fineTmpl = _QuarterTemplate.build(
              gray: _resampleFloat(largeFloat, _kLargeW, _kLargeH, cw, ch),
              w: cw,
              h: ch,
              isSmallExact: false,
            );
            final fy0 = math.max(0, peak.y - 2);
            final fy1 = math.min(workH - ch, peak.y + 2);
            final fx0 = math.max(0, peak.x - 2);
            final fx1 = math.min(workW - cw, peak.x + 2);
            for (var y = fy0; y <= fy1; y++) {
              for (var x = fx0; x <= fx1; x++) {
                final s = _quarterMatchScore(
                  workGray,
                  workW,
                  x,
                  y,
                  fineTmpl,
                  useHighPass: false,
                );
                if (s > bestScore) {
                  bestScore = s;
                  bestOx = x;
                  bestOy = y;
                  bestTmpl = fineTmpl;
                }
              }
            }
          }
        }
      }
    }
  }

  // 阶段 3：抗背景边缘高通回退（仅当原始灰度得分 < 0.56 时触发，专克画格黑线切字与强明暗边界）
  if (bestScore < 0.56) {
    final workHp = _highPass5x5(workGray, workW, workH, clampAbs: 42.0);
    // 先在粗扫峰值附近精扫高通，若无明显峰值则对候选模板做步长 2 高通粗扫
    final hpCandidates = <_CoarsePeak>[];
    if (peaks.isNotEmpty) {
      hpCandidates.addAll(peaks.take(5));
    }
    for (final peak in hpCandidates) {
      final tmpl = peak.tmpl;
      final tw = tmpl.width;
      final th = tmpl.height;
      final y0 = math.max(0, peak.y - 3);
      final y1 = math.min(workH - th, peak.y + 3);
      final x0 = math.max(0, peak.x - 3);
      final x1 = math.min(workW - tw, peak.x + 3);
      for (var y = y0; y <= y1; y++) {
        for (var x = x0; x <= x1; x++) {
          final s = _quarterMatchScore(
            workHp,
            workW,
            x,
            y,
            tmpl,
            useHighPass: true,
          );
          if (s > bestScore) {
            bestScore = s;
            bestOx = x;
            bestOy = y;
            bestTmpl = tmpl;
          }
        }
      }
    }
    if (bestScore < 0.46) {
      var hpBestHint = 0.0;
      _QuarterTemplate? hpPeakTmpl;
      var hpPeakX = 0;
      var hpPeakY = 0;
      for (final tmpl in templates) {
        final tw = tmpl.width;
        final th = tmpl.height;
        final minX = math.max(0, workW - tw - maxRightMargin);
        final maxX = math.max(0, workW - tw - minMargin);
        final minY = math.max(0, workH - th - maxBottomMargin);
        final maxY = math.max(0, workH - th - minMargin);
        if (minX > maxX || minY > maxY) continue;
        for (var y = minY; y <= maxY; y += 2) {
          for (var x = minX; x <= maxX; x += 2) {
            final s = _quarterMatchScore(
              workHp,
              workW,
              x,
              y,
              tmpl,
              useHighPass: true,
            );
            if (s > hpBestHint) {
              hpBestHint = s;
              hpPeakTmpl = tmpl;
              hpPeakX = x;
              hpPeakY = y;
            }
          }
        }
      }
      if (hpPeakTmpl != null && hpBestHint >= 0.38) {
        final tw = hpPeakTmpl.width;
        final th = hpPeakTmpl.height;
        final y0 = math.max(0, hpPeakY - 2);
        final y1 = math.min(workH - th, hpPeakY + 2);
        final x0 = math.max(0, hpPeakX - 2);
        final x1 = math.min(workW - tw, hpPeakX + 2);
        for (var y = y0; y <= y1; y++) {
          for (var x = x0; x <= x1; x++) {
            final s = _quarterMatchScore(
              workHp,
              workW,
              x,
              y,
              hpPeakTmpl,
              useHighPass: true,
            );
            if (s > bestScore) {
              bestScore = s;
              bestOx = x;
              bestOy = y;
              bestTmpl = hpPeakTmpl;
            }
          }
        }
      }
    }
  }

  if (bestTmpl == null || bestScore < 0.46) return null;

  final out = Uint8List.fromList(roiRgba);
  _inpaintExemplar(
    outRgba: out,
    roiWidth: roiWidth,
    roiHeight: roiHeight,
    workW: workW,
    workH: workH,
    workDiv: workDiv,
    roiOffsetX: roiOffsetX,
    roiOffsetY: roiOffsetY,
    workR: workR,
    workG: workG,
    workB: workB,
    ox: bestOx,
    oy: bestOy,
    tmpl: bestTmpl,
  );
  return out;
}

/// 粗扫阶段轻量提示分：即使主评分未过阈值，仍返回同极性四字均值供阶段 2 精扫聚焦。
double _quarterHintScore(
  Float32List gray,
  int stride,
  int ox,
  int oy,
  _QuarterTemplate tmpl,
) {
  final h = tmpl.height;
  var posSum = 0.0;
  var negSum = 0.0;
  for (var q = 0; q < 4; q++) {
    final x0 = tmpl.qStart[q];
    final x1 = tmpl.qEnd[q];
    final tZm = tmpl.qZeroMean[q];
    final tNorm = tmpl.qNorm[q];
    final cnt = tZm.length;
    if (cnt <= 0 || tNorm <= 1e-3) continue;
    var sumG = 0.0;
    for (var y = 0; y < h; y++) {
      final row = (oy + y) * stride + ox;
      for (var x = x0; x < x1; x++) {
        sumG += gray[row + x];
      }
    }
    final meanG = sumG / cnt;
    var dot = 0.0;
    var sq = 0.0;
    var k = 0;
    for (var y = 0; y < h; y++) {
      final row = (oy + y) * stride + ox;
      for (var x = x0; x < x1; x++) {
        final dg = gray[row + x] - meanG;
        dot += dg * tZm[k++];
        sq += dg * dg;
      }
    }
    if (sq > 1e-2 && math.sqrt(sq / cnt) >= 1.35) {
      final signed = dot / (math.sqrt(sq) * tNorm);
      if (signed > 0) {
        posSum += signed;
      } else {
        negSum -= signed;
      }
    }
  }
  return math.max(posSum, negSum) * 0.25;
}

/// 5×5 局部均值高通残差（可选 Winsorize 截幅），抑制画格黑线与大面积明暗渐变干扰。
Float32List _highPass5x5(
  Float32List src,
  int w,
  int h, {
  required double clampAbs,
}) {
  final out = Float32List(w * h);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      var sum = 0.0;
      for (var dy = -2; dy <= 2; dy++) {
        final sy = (y + dy).clamp(0, h - 1);
        final sRow = sy * w;
        for (var dx = -2; dx <= 2; dx++) {
          final sx = (x + dx).clamp(0, w - 1);
          sum += src[sRow + sx];
        }
      }
      var diff = src[row + x] - sum * 0.04;
      if (clampAbs > 0.0) {
        if (diff > clampAbs) {
          diff = clampAbs;
        } else if (diff < -clampAbs) {
          diff = -clampAbs;
        }
      }
      out[row + x] = diff;
    }
  }
  return out;
}

/// 检查有符号四字分数在强响应区是否极性连贯（最多允许 1 次左右单调翻转，防随机纹理交替误报）。
bool _isPolarityCoherent(List<double> signed, double threshold) {
  var prevSign = 0;
  var flips = 0;
  for (var i = 0; i < 4; i++) {
    final s = signed[i];
    if (s.abs() < threshold) continue;
    final sign = s > 0 ? 1 : -1;
    if (prevSign != 0 && sign != prevSign) {
      flips++;
      if (flips > 1) return false;
    }
    prevSign = sign;
  }
  return true;
}

/// 校验区域内具备真实二维笔画水平梯度（防止纯 1D 水平画格黑框线误匹配）。
bool _hasHorizontalStrokeEnergy(
  Float32List gray,
  int stride,
  int ox,
  int oy,
  int tw,
  int th,
) {
  var dxSum = 0.0;
  var dySum = 0.0;
  for (var y = 0; y < th - 1; y++) {
    final r0 = (oy + y) * stride + ox;
    final r1 = (oy + y + 1) * stride + ox;
    for (var x = 0; x < tw - 1; x++) {
      final c = gray[r0 + x];
      dxSum += (gray[r0 + x + 1] - c).abs();
      dySum += (gray[r1 + x] - c).abs();
    }
  }
  if (dxSum <= 1e-3) return false;
  return dxSum >= dySum * 0.28;
}

/// 4 字分区 `|NCC|` 联合评分（带极性连贯校验、低对比度白边保护、抗遮挡双字/三字路径与水平笔画校验）。
double _quarterMatchScore(
  Float32List gray,
  int stride,
  int ox,
  int oy,
  _QuarterTemplate tmpl, {
  required bool useHighPass,
}) {
  final h = tmpl.height;
  final qZmList = useHighPass ? tmpl.qHpZeroMean : tmpl.qZeroMean;
  final qNormList = useHighPass ? tmpl.qHpNorm : tmpl.qNorm;
  final minStd = useHighPass ? 1.5 : 1.35;

  final signed = List<double>.filled(4, 0.0);
  final absS = List<double>.filled(4, 0.0);
  final stds = List<double>.filled(4, 0.0);

  var posAll = 0;
  var negAll = 0;
  var lowContrastHits = 0;

  for (var q = 0; q < 4; q++) {
    final x0 = tmpl.qStart[q];
    final x1 = tmpl.qEnd[q];
    final tZm = qZmList[q];
    final tNorm = qNormList[q];
    final cnt = tZm.length;
    if (cnt > 0 && tNorm > 1e-3) {
      var sumG = 0.0;
      for (var y = 0; y < h; y++) {
        final row = (oy + y) * stride + ox;
        for (var x = x0; x < x1; x++) {
          sumG += gray[row + x];
        }
      }
      final meanG = sumG / cnt;
      var dot = 0.0;
      var sq = 0.0;
      var k = 0;
      for (var y = 0; y < h; y++) {
        final row = (oy + y) * stride + ox;
        for (var x = x0; x < x1; x++) {
          final dg = gray[row + x] - meanG;
          dot += dg * tZm[k++];
          sq += dg * dg;
        }
      }
      final pStd = math.sqrt(sq / cnt);
      stds[q] = pStd;
      if (sq > 1e-2 && pStd >= minStd) {
        final s = dot / (math.sqrt(sq) * tNorm);
        signed[q] = s;
        absS[q] = s.abs();
        if (s > 0) {
          posAll++;
        } else if (s < 0) {
          negAll++;
        }
        if (pStd < 2.2 && absS[q] >= 0.25) {
          lowContrastHits++;
        }
      }
    }
  }

  final posStrong = <double>[];
  final negStrong = <double>[];
  final allStrong = <double>[];
  for (var q = 0; q < 4; q++) {
    final s = signed[q];
    if (s >= 0.34) posStrong.add(s);
    if (s <= -0.34) negStrong.add(-s);
    if (absS[q] >= 0.34) allStrong.add(absS[q]);
  }
  final hpScale = useHighPass ? 0.92 : 1.0;

  // 路径 1：>= 3 个同极性强匹配字（最稳健，且严防随机纹理交替极性误报）
  final sameStrong = posStrong.length >= negStrong.length
      ? posStrong
      : negStrong;
  if (sameStrong.length >= 3) {
    sameStrong.sort((a, b) => b.compareTo(a));
    if (lowContrastHits > 0) {
      // 若至少 3 个字具备常规对比度（>= 2.2），正常通过
      final wantPos = posStrong.length >= negStrong.length;
      final normalSame = <double>[];
      for (var q = 0; q < 4; q++) {
        if (stds[q] < 2.2) continue;
        final s = wantPos ? signed[q] : -signed[q];
        if (s >= 0.34) normalSame.add(s);
      }
      if (normalSame.length >= 3) {
        normalSame.sort((a, b) => b.compareTo(a));
        return ((normalSame[0] + normalSame[1] + normalSame[2]) / 3.0) *
            hpScale;
      }
      // 超低对比度白边浅灰水印保护：需 4 字同极性且整体相关度高，并排除 1D 横线
      final minAbs = math.min(
        math.min(absS[0], absS[1]),
        math.min(absS[2], absS[3]),
      );
      final avg4 = (absS[0] + absS[1] + absS[2] + absS[3]) * 0.25;
      if ((posAll == 4 || negAll == 4) &&
          minAbs >= 0.30 &&
          avg4 >= 0.42 &&
          _hasHorizontalStrokeEnergy(gray, stride, ox, oy, tmpl.width, h)) {
        return (avg4 + 0.08).clamp(0.0, 1.0) * hpScale;
      }
      return 0.0;
    }
    return ((sameStrong[0] + sameStrong[1] + sameStrong[2]) / 3.0) * hpScale;
  }

  // 路径 2：画格黑白分界（>= 3 个强字，且左右极性最多翻转 1 次）
  if (allStrong.length >= 3 &&
      lowContrastHits == 0 &&
      _isPolarityCoherent(signed, 0.34)) {
    allStrong.sort((a, b) => b.compareTo(a));
    final top3 = (allStrong[0] + allStrong[1] + allStrong[2]) / 3.0;
    if (top3 >= (useHighPass ? 0.54 : 0.48)) {
      return top3 * (useHighPass ? 0.88 : 0.96);
    }
  }

  // 路径 3：局部遮挡/竖线切字（2 个同极性强字，或 2 强 + 第 3 字同极性辅助）
  if (lowContrastHits == 0) {
    final posVals = <double>[
      for (var q = 0; q < 4; q++)
        if (signed[q] > 0) signed[q],
    ]..sort((a, b) => b.compareTo(a));
    final negVals = <double>[
      for (var q = 0; q < 4; q++)
        if (signed[q] < 0) -signed[q],
    ]..sort((a, b) => b.compareTo(a));
    final posTop2Sum = posVals.length >= 2 ? posVals[0] + posVals[1] : -1.0;
    final negTop2Sum = negVals.length >= 2 ? negVals[0] + negVals[1] : -1.0;
    final bestSame = posTop2Sum >= negTop2Sum ? posVals : negVals;
    if (bestSame.length >= 2) {
      final m1 = bestSame[0];
      final m2 = bestSame[1];
      final top2Avg = (m1 + m2) * 0.5;
      final m3 = bestSame.length >= 3 ? bestSame[2] : 0.0;
      if (m2 >= 0.62 && top2Avg >= 0.68) {
        return top2Avg * (useHighPass ? 0.84 : 0.90);
      }
      if (!useHighPass &&
          m2 >= 0.52 &&
          top2Avg >= 0.58 &&
          m3 >= 0.24 &&
          _hasHorizontalStrokeEnergy(gray, stride, ox, oy, tmpl.width, h)) {
        return top2Avg * 0.86;
      }
    }
  }

  // 路径 4：全四字同极性低对比度路径（带最小单字门限与水平笔画校验，杜绝横框误报）
  if (posAll == 4 || negAll == 4) {
    final minAbs = math.min(
      math.min(absS[0], absS[1]),
      math.min(absS[2], absS[3]),
    );
    final avg4 = (absS[0] + absS[1] + absS[2] + absS[3]) * 0.25;
    if (minAbs >= 0.30 &&
        avg4 >= (lowContrastHits > 0 ? 0.40 : 0.38) &&
        _hasHorizontalStrokeEnergy(gray, stride, ox, oy, tmpl.width, h)) {
      return (avg4 + 0.10).clamp(0.0, 1.0) * (useHighPass ? 0.90 : 1.0);
    }
  }
  return 0.0;
}

Float32List _bytesToFloat(Uint8List bytes) {
  final out = Float32List(bytes.length);
  for (var i = 0; i < bytes.length; i++) {
    out[i] = bytes[i].toDouble();
  }
  return out;
}

Float32List _resampleFloat(
  Float32List src,
  int srcW,
  int srcH,
  int dstW,
  int dstH,
) {
  final dst = Float32List(dstW * dstH);
  final scaleX = srcW / dstW;
  final scaleY = srcH / dstH;
  for (var y = 0; y < dstH; y++) {
    final sy = ((y + 0.5) * scaleY - 0.5).clamp(0.0, (srcH - 1).toDouble());
    final y0 = sy.floor();
    final y1 = math.min(srcH - 1, y0 + 1);
    final fy = sy - y0;
    final row0 = y0 * srcW;
    final row1 = y1 * srcW;
    final dstRow = y * dstW;
    for (var x = 0; x < dstW; x++) {
      final sx = ((x + 0.5) * scaleX - 0.5).clamp(0.0, (srcW - 1).toDouble());
      final x0 = sx.floor();
      final x1 = math.min(srcW - 1, x0 + 1);
      final fx = sx - x0;
      final top = src[row0 + x0] * (1.0 - fx) + src[row0 + x1] * fx;
      final bot = src[row1 + x0] * (1.0 - fx) + src[row1 + x1] * fx;
      dst[dstRow + x] = top * (1.0 - fy) + bot * fy;
    }
  }
  return dst;
}

/// 基于结构优先级的 Criminisi 纹理块补全（Exemplar-based Inpainting）。
void _inpaintExemplar({
  required Uint8List outRgba,
  required int roiWidth,
  required int roiHeight,
  required int workW,
  required int workH,
  required int workDiv,
  required int roiOffsetX,
  required int roiOffsetY,
  required Uint8List workR,
  required Uint8List workG,
  required Uint8List workB,
  required int ox,
  required int oy,
  required _QuarterTemplate tmpl,
}) {
  final rw = workW;
  final rh = workH;
  final tw = tmpl.width;
  final th = tmpl.height;

  // 构建精确空洞掩膜：小字模板膨胀 1px；高清抗锯齿模板膨胀 2px 以完全吞掉淡灰投影边。
  final hole = Uint8List(rw * rh);
  final dilate = tmpl.isSmallExact ? 1 : 2;
  var remaining = 0;

  if (tmpl.isSmallExact) {
    final coreMask = _smallMask();
    for (var y = 0; y < th; y++) {
      final mRow = y * tw;
      for (var x = 0; x < tw; x++) {
        if (coreMask[mRow + x] == 0) continue;
        for (var dy = -dilate; dy <= dilate; dy++) {
          final ny = oy + y + dy;
          if (ny < 0 || ny >= rh) continue;
          final row = ny * rw;
          for (var dx = -dilate; dx <= dilate; dx++) {
            final nx = ox + x + dx;
            if (nx < 0 || nx >= rw) continue;
            final idx = row + nx;
            if (hole[idx] == 0) {
              hole[idx] = 1;
              remaining++;
            }
          }
        }
      }
    }
  } else if (tmpl.isSmallBased) {
    final resampledMask = _resampleFloat(
      _bytesToFloat(_smallMask()),
      _kSmallW,
      _kSmallH,
      tw,
      th,
    );
    for (var y = 0; y < th; y++) {
      final mRow = y * tw;
      for (var x = 0; x < tw; x++) {
        if (resampledMask[mRow + x] < 0.35) continue;
        for (var dy = -dilate; dy <= dilate; dy++) {
          final ny = oy + y + dy;
          if (ny < 0 || ny >= rh) continue;
          final row = ny * rw;
          for (var dx = -dilate; dx <= dilate; dx++) {
            final nx = ox + x + dx;
            if (nx < 0 || nx >= rw) continue;
            final idx = row + nx;
            if (hole[idx] == 0) {
              hole[idx] = 1;
              remaining++;
            }
          }
        }
      }
    }
  } else {
    final g = tmpl.gray;
    for (var y = 0; y < th; y++) {
      final mRow = y * tw;
      for (var x = 0; x < tw; x++) {
        if (g[mRow + x] >= 244.0) continue;
        for (var dy = -dilate; dy <= dilate; dy++) {
          final ny = oy + y + dy;
          if (ny < 0 || ny >= rh) continue;
          final row = ny * rw;
          for (var dx = -dilate; dx <= dilate; dx++) {
            final nx = ox + x + dx;
            if (nx < 0 || nx >= rw) continue;
            final idx = row + nx;
            if (hole[idx] == 0) {
              hole[idx] = 1;
              remaining++;
            }
          }
        }
      }
    }
  }
  if (remaining == 0) return;

  // 快速路径：外围 3px 环带若几乎纯色（如白底留白或纯黑底），直接填均值（< 0.1ms）。
  var minR = 255, maxR = 0, sumR = 0;
  var minG = 255, maxG = 0, sumG = 0;
  var minB = 255, maxB = 0, sumB = 0;
  var ringCount = 0;
  final rx0 = math.max(0, ox - dilate - 3);
  final ry0 = math.max(0, oy - dilate - 3);
  final rx1 = math.min(rw - 1, ox + tw + dilate + 2);
  final ry1 = math.min(rh - 1, oy + th + dilate + 2);
  for (var y = ry0; y <= ry1; y++) {
    final row = y * rw;
    for (var x = rx0; x <= rx1; x++) {
      final idx = row + x;
      if (hole[idx] != 0) continue;
      final r = workR[idx];
      final g = workG[idx];
      final b = workB[idx];
      if (r < minR) minR = r;
      if (r > maxR) maxR = r;
      if (g < minG) minG = g;
      if (g > maxG) maxG = g;
      if (b < minB) minB = b;
      if (b > maxB) maxB = b;
      sumR += r;
      sumG += g;
      sumB += b;
      ringCount++;
    }
  }

  if (ringCount > 0 &&
      (maxR - minR) <= 14 &&
      (maxG - minG) <= 14 &&
      (maxB - minB) <= 14) {
    final fillR = (sumR / ringCount).round().clamp(0, 255);
    final fillG = (sumG / ringCount).round().clamp(0, 255);
    final fillB = (sumB / ringCount).round().clamp(0, 255);
    final fy0 = math.max(0, oy - dilate);
    final fy1 = math.min(rh - 1, oy + th + dilate - 1);
    final fx0 = math.max(0, ox - dilate);
    final fx1 = math.min(rw - 1, ox + tw + dilate - 1);
    for (var y = fy0; y <= fy1; y++) {
      final row = y * rw;
      for (var x = fx0; x <= fx1; x++) {
        if (hole[row + x] == 0) continue;
        _fillScaledPixel(
          outRgba: outRgba,
          roiWidth: roiWidth,
          roiHeight: roiHeight,
          dstX: roiOffsetX + x * workDiv,
          dstY: roiOffsetY + y * workDiv,
          scale: workDiv,
          r: fillR,
          g: fillG,
          b: fillB,
        );
      }
    }
    return;
  }

  // Criminisi 纹理块补全（小字 7×7，大字 9×9）。
  final pr = tw >= 76 ? 4 : 3;
  final patchArea = (2 * pr + 1) * (2 * pr + 1);
  final origHole = Uint8List.fromList(hole);
  final conf = Float32List(rw * rh);
  for (var i = 0; i < conf.length; i++) {
    conf[i] = hole[i] == 0 ? 1.0 : 0.0;
  }

  final validSrcX = <int>[];
  final validSrcY = <int>[];
  for (var sy = pr; sy < rh - pr; sy++) {
    for (var sx = pr; sx < rw - pr; sx++) {
      var ok = true;
      for (var dy = -pr; dy <= pr; dy++) {
        final row = (sy + dy) * rw;
        for (var dx = -pr; dx <= pr; dx++) {
          if (origHole[row + sx + dx] != 0) {
            ok = false;
            break;
          }
        }
        if (!ok) break;
      }
      if (ok) {
        validSrcX.add(sx);
        validSrcY.add(sy);
      }
    }
  }
  if (validSrcX.isEmpty) return;

  final scanY0 = math.max(pr, oy - dilate - 1);
  final scanY1 = math.min(rh - pr - 1, oy + th + dilate);
  final scanX0 = math.max(pr, ox - dilate - 1);
  final scanX1 = math.min(rw - pr - 1, ox + tw + dilate);

  final knownDx = Int32List(patchArea);
  final knownDy = Int32List(patchArea);
  final knownR = Int32List(patchArea);
  final knownG = Int32List(patchArea);
  final knownB = Int32List(patchArea);

  final searchRx = math.max(40, (tw * 0.65).round());
  final searchRy = math.max(26, (th * 1.6).round());
  final srcCount = validSrcX.length;
  var guard = remaining + 16;

  while (remaining > 0 && guard-- > 0) {
    var bestPrio = -1.0;
    var bestConf = 0.5;
    var tx = -1;
    var ty = -1;

    for (var y = scanY0; y <= scanY1; y++) {
      final row = y * rw;
      for (var x = scanX0; x <= scanX1; x++) {
        final idx = row + x;
        if (hole[idx] == 0) continue;
        if (hole[idx - 1] != 0 &&
            hole[idx + 1] != 0 &&
            hole[idx - rw] != 0 &&
            hole[idx + rw] != 0) {
          continue;
        }
        var cSum = 0.0;
        for (var dy = -pr; dy <= pr; dy++) {
          final r2 = (y + dy) * rw;
          for (var dx = -pr; dx <= pr; dx++) {
            cSum += conf[r2 + x + dx];
          }
        }
        final cVal = cSum / patchArea;

        var maxGrad = 0;
        for (var dy = -2; dy <= 2; dy++) {
          final r2 = (y + dy) * rw;
          for (var dx = -2; dx <= 2; dx++) {
            final i2 = r2 + x + dx;
            if (hole[i2] == 0 &&
                hole[i2 - 1] == 0 &&
                hole[i2 + 1] == 0 &&
                hole[i2 - rw] == 0 &&
                hole[i2 + rw] == 0) {
              final g =
                  (workR[i2 + 1] - workR[i2 - 1]).abs() +
                  (workR[i2 + rw] - workR[i2 - rw]).abs();
              if (g > maxGrad) maxGrad = g;
            }
          }
        }
        final prio = cVal * (1.0 + maxGrad / 64.0);
        if (prio > bestPrio) {
          bestPrio = prio;
          bestConf = cVal;
          tx = x;
          ty = y;
        }
      }
    }
    if (tx < 0) break;

    var knownCount = 0;
    for (var dy = -pr; dy <= pr; dy++) {
      final r2 = (ty + dy) * rw;
      for (var dx = -pr; dx <= pr; dx++) {
        final i2 = r2 + tx + dx;
        if (hole[i2] == 0) {
          knownDx[knownCount] = dx;
          knownDy[knownCount] = dy;
          knownR[knownCount] = workR[i2];
          knownG[knownCount] = workG[i2];
          knownB[knownCount] = workB[i2];
          knownCount++;
        }
      }
    }

    var bestCost = 1e18;
    var bestSx = validSrcX[0];
    var bestSy = validSrcY[0];
    for (var s = 0; s < srcCount; s++) {
      final sx = validSrcX[s];
      final adx = (sx - tx).abs();
      if (adx > searchRx) continue;
      final sy = validSrcY[s];
      final ady = (sy - ty).abs();
      if (ady > searchRy) continue;

      var cost = (adx * adx + ady * ady) * 1.0;
      if (cost >= bestCost) continue;
      var pruned = false;
      for (var k = 0; k < knownCount; k++) {
        final si = (sy + knownDy[k]) * rw + (sx + knownDx[k]);
        final dr = workR[si] - knownR[k];
        final dg = workG[si] - knownG[k];
        final db = workB[si] - knownB[k];
        cost += dr * dr + dg * dg + db * db;
        if (cost >= bestCost) {
          pruned = true;
          break;
        }
      }
      if (!pruned && cost < bestCost) {
        bestCost = cost;
        bestSx = sx;
        bestSy = sy;
      }
    }

    final cNew = bestConf.clamp(0.05, 1.0);
    for (var dy = -pr; dy <= pr; dy++) {
      final tRow = (ty + dy) * rw;
      final sRow = (bestSy + dy) * rw;
      for (var dx = -pr; dx <= pr; dx++) {
        final ti = tRow + tx + dx;
        if (hole[ti] == 0) continue;
        final si = sRow + bestSx + dx;
        workR[ti] = workR[si];
        workG[ti] = workG[si];
        workB[ti] = workB[si];
        hole[ti] = 0;
        conf[ti] = cNew;
        remaining--;

        _copyScaledPixel(
          outRgba: outRgba,
          roiWidth: roiWidth,
          roiHeight: roiHeight,
          srcX: roiOffsetX + (bestSx + dx) * workDiv,
          srcY: roiOffsetY + (bestSy + dy) * workDiv,
          dstX: roiOffsetX + (tx + dx) * workDiv,
          dstY: roiOffsetY + (ty + dy) * workDiv,
          scale: workDiv,
        );
      }
    }
  }
}

void _fillScaledPixel({
  required Uint8List outRgba,
  required int roiWidth,
  required int roiHeight,
  required int dstX,
  required int dstY,
  required int scale,
  required int r,
  required int g,
  required int b,
}) {
  for (var dy = 0; dy < scale; dy++) {
    final y = dstY + dy;
    if (y < 0 || y >= roiHeight) continue;
    final row = y * roiWidth;
    for (var dx = 0; dx < scale; dx++) {
      final x = dstX + dx;
      if (x < 0 || x >= roiWidth) continue;
      final p = (row + x) * 4;
      outRgba[p] = r;
      outRgba[p + 1] = g;
      outRgba[p + 2] = b;
    }
  }
}

void _copyScaledPixel({
  required Uint8List outRgba,
  required int roiWidth,
  required int roiHeight,
  required int srcX,
  required int srcY,
  required int dstX,
  required int dstY,
  required int scale,
}) {
  for (var dy = 0; dy < scale; dy++) {
    final sy = srcY + dy;
    final y = dstY + dy;
    if (sy < 0 || sy >= roiHeight || y < 0 || y >= roiHeight) continue;
    final sRow = sy * roiWidth;
    final dRow = y * roiWidth;
    for (var dx = 0; dx < scale; dx++) {
      final sx = srcX + dx;
      final x = dstX + dx;
      if (sx < 0 || sx >= roiWidth || x < 0 || x >= roiWidth) continue;
      final sp = (sRow + sx) * 4;
      final dp = (dRow + x) * 4;
      outRgba[dp] = outRgba[sp];
      outRgba[dp + 1] = outRgba[sp + 1];
      outRgba[dp + 2] = outRgba[sp + 2];
    }
  }
}

/// 对任意 [ImageProvider] 应用轻量级右下角水印实时去除。
///
/// 仅抽取并回读右下角极小 ROI 到后台 Isolate 检测和修复，未命中水印时直接透传原图。
class WatermarkRemovalImageProvider
    extends ImageProvider<WatermarkRemovalImageProvider> {
  const WatermarkRemovalImageProvider({
    required this.inner,
    required this.analysisKey,
  });

  final ImageProvider<Object> inner;
  final String analysisKey;

  /// 记录已确认无水印的页面 key，避免重复抽取与匹配。
  static final Map<String, bool> _noWatermarkCache = {};

  /// 清除已确认无水印的缓存（开关切换后确保重新检测）。
  static void clearCache() => _noWatermarkCache.clear();

  @override
  Future<WatermarkRemovalImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture<WatermarkRemovalImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    WatermarkRemovalImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(_load(key));
  }

  Future<ImageInfo> _load(WatermarkRemovalImageProvider key) async {
    final source = await _resolveInnerImage(key.inner);
    try {
      final cacheKey = '${key.analysisKey}|${source.width}x${source.height}';
      if (_noWatermarkCache[cacheKey] == true) {
        return ImageInfo(image: source);
      }
      final roiRect = computeWatermarkRoiRect(source.width, source.height);
      if (roiRect == null) return ImageInfo(image: source);

      final roiW = roiRect.width.round();
      final roiH = roiRect.height.round();
      final roiImage = await _extractRoi(source, roiRect, roiW, roiH);
      if (roiImage == null) return ImageInfo(image: source);

      Uint8List? cleanedRgba;
      try {
        final data = await roiImage.toByteData();
        if (data == null) return ImageInfo(image: source);
        final roiBytes = Uint8List.fromList(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        final srcW = source.width;
        final srcH = source.height;
        cleanedRgba = await Isolate.run(
          () => removeBottomRightWatermarkRgba(
            roiRgba: roiBytes,
            roiWidth: roiW,
            roiHeight: roiH,
            sourceWidth: srcW,
            sourceHeight: srcH,
          ),
        );
      } finally {
        roiImage.dispose();
      }

      if (cleanedRgba == null) {
        _rememberNoWatermark(cacheKey);
        return ImageInfo(image: source);
      }

      final cleanRoiImage = await _decodeRgbaImage(cleanedRgba, roiW, roiH);
      try {
        final composited = await _compositeRoi(
          source,
          cleanRoiImage,
          roiRect.topLeft,
        );
        if (composited == null) return ImageInfo(image: source);
        source.dispose();
        return ImageInfo(image: composited);
      } finally {
        cleanRoiImage.dispose();
      }
    } catch (error) {
      debugPrint('[manga_watermark_removal] $error');
      return ImageInfo(image: source);
    }
  }

  static void _rememberNoWatermark(String key) {
    _noWatermarkCache[key] = true;
    if (_noWatermarkCache.length > 200) {
      _noWatermarkCache.remove(_noWatermarkCache.keys.first);
    }
  }

  static Future<ui.Image> _resolveInnerImage(ImageProvider<Object> provider) {
    final completer = Completer<ui.Image>();
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        final image = info.image.clone();
        info.dispose();
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.complete(image);
      },
      onError: (Object error, StackTrace? stack) {
        stream.removeListener(listener);
        if (!completer.isCompleted) {
          completer.completeError(error, stack ?? StackTrace.current);
        }
      },
    );
    stream.addListener(listener);
    return completer.future;
  }

  static Future<ui.Image?> _extractRoi(
    ui.Image source,
    Rect roiRect,
    int roiW,
    int roiH,
  ) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
      source,
      roiRect,
      Rect.fromLTWH(0, 0, roiW.toDouble(), roiH.toDouble()),
      Paint()..filterQuality = ui.FilterQuality.none,
    );
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(roiW, roiH);
    } finally {
      picture.dispose();
    }
  }

  static Future<ui.Image> _decodeRgbaImage(
    Uint8List rgba,
    int width,
    int height,
  ) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      width,
      height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  static Future<ui.Image?> _compositeRoi(
    ui.Image source,
    ui.Image cleanRoi,
    Offset offset,
  ) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final paint = Paint()..filterQuality = ui.FilterQuality.none;
    canvas.drawImage(source, Offset.zero, paint);
    canvas.drawImage(cleanRoi, offset, paint);
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(source.width, source.height);
    } finally {
      picture.dispose();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is WatermarkRemovalImageProvider &&
      other.inner == inner &&
      other.analysisKey == analysisKey;

  @override
  int get hashCode => Object.hash(inner, analysisKey);

  @override
  String toString() => 'WatermarkRemovalImageProvider($analysisKey)';
}

/// 在原始编码图片字节（PNG/JPEG/WebP）上直接检测并去除右下角水印。
///
/// 供电脑端在送入 MangaJaNai 超分引擎前调用，避免超分模型放大并锐化半透明水印。
/// 未检测到水印或解码失败时返回 null（调用方保留原图）。
Uint8List? removeBottomRightWatermarkFromImageBytes(Uint8List bytes) {
  if (bytes.length < 256) return null;
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    final roiRect = computeWatermarkRoiRect(decoded.width, decoded.height);
    if (roiRect == null) return null;
    final ox = roiRect.left.round();
    final oy = roiRect.top.round();
    final roiW = roiRect.width.round();
    final roiH = roiRect.height.round();
    final roiRgba = Uint8List(roiW * roiH * 4);
    var k = 0;
    for (var y = 0; y < roiH; y++) {
      final py = oy + y;
      for (var x = 0; x < roiW; x++) {
        final px = ox + x;
        final p = decoded.getPixel(px, py);
        roiRgba[k++] = p.r.toInt();
        roiRgba[k++] = p.g.toInt();
        roiRgba[k++] = p.b.toInt();
        roiRgba[k++] = p.a.toInt();
      }
    }
    final cleaned = removeBottomRightWatermarkRgba(
      roiRgba: roiRgba,
      roiWidth: roiW,
      roiHeight: roiH,
      sourceWidth: decoded.width,
      sourceHeight: decoded.height,
    );
    if (cleaned == null) return null;
    var idx = 0;
    for (var y = 0; y < roiH; y++) {
      final py = oy + y;
      for (var x = 0; x < roiW; x++) {
        final px = ox + x;
        final r = cleaned[idx++];
        final g = cleaned[idx++];
        final b = cleaned[idx++];
        final a = cleaned[idx++];
        decoded.setPixelRgba(px, py, r, g, b, a);
      }
    }
    final isJpeg = bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8;
    if (isJpeg) {
      return Uint8List.fromList(img.encodeJpg(decoded, quality: 94));
    }
    return Uint8List.fromList(img.encodePng(decoded));
  } catch (_) {
    return null;
  }
}
