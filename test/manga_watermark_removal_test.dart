import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/utils/manga_watermark_removal.dart';

const int _kSmallW = 56;
const int _kSmallH = 14;
const int _kLargeW = 110;
const int _kLargeH = 27;

const String _kSmallStampB64 =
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

const String _kSmallMaskB64 =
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

const String _kLargeStampB64 =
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

Uint8List _stampSmall({
  required Uint8List baseRgba,
  required int roiW,
  required int roiH,
  int scale = 1,
}) {
  final out = Uint8List.fromList(baseRgba);
  final mean = base64Decode(_kSmallStampB64);
  final mask = base64Decode(_kSmallMaskB64);
  final ox = roiW - (10 + _kSmallW) * scale;
  final oy = roiH - (10 + _kSmallH) * scale;

  for (var y = 0; y < _kSmallH; y++) {
    for (var x = 0; x < _kSmallW; x++) {
      final idx = y * _kSmallW + x;
      if (mask[idx] == 0) continue;
      final v = mean[idx];
      for (var dy = 0; dy < scale; dy++) {
        for (var dx = 0; dx < scale; dx++) {
          final px = ox + x * scale + dx;
          final py = oy + y * scale + dy;
          final p = (py * roiW + px) * 4;
          out[p] = v;
          out[p + 1] = v;
          out[p + 2] = v;
        }
      }
    }
  }
  return out;
}

Uint8List _stampLargeResized({
  required Uint8List baseRgba,
  required int roiW,
  required int roiH,
  required int dstW,
  required int dstH,
  int rightMargin = 10,
  int bottomMargin = 10,
  double alphaScale = 1.0,
  double stampTone = 185.0,
}) {
  final out = Uint8List.fromList(baseRgba);
  final src = base64Decode(_kLargeStampB64);
  final ox = roiW - rightMargin - dstW;
  final oy = roiH - bottomMargin - dstH;

  for (var y = 0; y < dstH; y++) {
    final sy = ((y + 0.5) * _kLargeH / dstH - 0.5).clamp(
      0.0,
      (_kLargeH - 1).toDouble(),
    );
    final y0 = sy.floor();
    final y1 = math.min(_kLargeH - 1, y0 + 1);
    final fy = sy - y0;
    for (var x = 0; x < dstW; x++) {
      final sx = ((x + 0.5) * _kLargeW / dstW - 0.5).clamp(
        0.0,
        (_kLargeW - 1).toDouble(),
      );
      final x0 = sx.floor();
      final x1 = math.min(_kLargeW - 1, x0 + 1);
      final fx = sx - x0;
      final top =
          src[y0 * _kLargeW + x0] * (1 - fx) + src[y0 * _kLargeW + x1] * fx;
      final bot =
          src[y1 * _kLargeW + x0] * (1 - fx) + src[y1 * _kLargeW + x1] * fx;
      final v = (top * (1 - fy) + bot * fy).round();
      if (v >= 250) continue;
      // 模拟半透明灰色/白色叠加：白底变灰，黑底变亮
      final alpha = (((255 - v) / 95.0).clamp(0.0, 0.72) * alphaScale).clamp(
        0.0,
        0.95,
      );
      final p = ((oy + y) * roiW + (ox + x)) * 4;
      for (var c = 0; c < 3; c++) {
        out[p + c] = (alpha * stampTone + (1.0 - alpha) * out[p + c])
            .round()
            .clamp(0, 255);
      }
    }
  }
  return out;
}

void main() {
  test('computeWatermarkRoiRect adapts to all common manga resolutions', () {
    final roi764 = computeWatermarkRoiRect(764, 1200);
    expect(roi764, isNotNull);
    expect(roi764!.right, 764);
    expect(roi764.bottom, 1200);

    final roi1138 = computeWatermarkRoiRect(1138, 1600);
    expect(roi1138, isNotNull);
    expect(roi1138!.width, greaterThanOrEqualTo(180));

    final roi1500 = computeWatermarkRoiRect(1500, 2357);
    expect(roi1500, isNotNull);
    expect(roi1500!.width, greaterThanOrEqualTo(240));

    expect(computeWatermarkRoiRect(200, 200), isNull);
  });

  test('removes 56x14 watermark on 764x1200 white margin cleanly', () {
    const srcW = 764;
    const srcH = 1200;
    final roi = computeWatermarkRoiRect(srcW, srcH)!;
    final roiW = roi.width.round();
    final roiH = roi.height.round();

    final white = Uint8List(roiW * roiH * 4)
      ..fillRange(0, roiW * roiH * 4, 255);
    final stamped = _stampSmall(baseRgba: white, roiW: roiW, roiH: roiH);

    final cleaned = removeBottomRightWatermarkRgba(
      roiRgba: stamped,
      roiWidth: roiW,
      roiHeight: roiH,
      sourceWidth: srcW,
      sourceHeight: srcH,
    );
    expect(cleaned, isNotNull);
    for (var i = 0; i < cleaned!.length; i += 4) {
      expect((255 - cleaned[i]).abs(), lessThanOrEqualTo(2));
    }
  });

  test('removes 83x20 watermark on 1138x1600 white and split panel pages', () {
    const srcW = 1138;
    const srcH = 1600;
    final roi = computeWatermarkRoiRect(srcW, srcH)!;
    final roiW = roi.width.round();
    final roiH = roi.height.round();

    // 1. 纯白留白页（类似用户反馈的 1138x1600 截图）
    final white = Uint8List(roiW * roiH * 4)
      ..fillRange(0, roiW * roiH * 4, 255);
    final stampedWhite = _stampLargeResized(
      baseRgba: white,
      roiW: roiW,
      roiH: roiH,
      dstW: 83,
      dstH: 20,
      bottomMargin: 9,
    );
    final cleanedWhite = removeBottomRightWatermarkRgba(
      roiRgba: stampedWhite,
      roiWidth: roiW,
      roiHeight: roiH,
      sourceWidth: srcW,
      sourceHeight: srcH,
    );
    expect(cleanedWhite, isNotNull);
    for (var i = 0; i < cleanedWhite!.length; i += 4) {
      expect((255 - cleanedWhite[i]).abs(), lessThanOrEqualTo(2));
    }

    // 2. 左黑右白画格分界页
    final split = Uint8List(roiW * roiH * 4);
    final splitX = roiW - 52;
    for (var y = 0; y < roiH; y++) {
      for (var x = 0; x < roiW; x++) {
        final v = x < splitX ? 20 : 255;
        final p = (y * roiW + x) * 4;
        split[p] = v;
        split[p + 1] = v;
        split[p + 2] = v;
        split[p + 3] = 255;
      }
    }
    final stampedSplit = _stampLargeResized(
      baseRgba: split,
      roiW: roiW,
      roiH: roiH,
      dstW: 83,
      dstH: 20,
      bottomMargin: 9,
    );
    final cleanedSplit = removeBottomRightWatermarkRgba(
      roiRgba: stampedSplit,
      roiWidth: roiW,
      roiHeight: roiH,
      sourceWidth: srcW,
      sourceHeight: srcH,
    );
    expect(cleanedSplit, isNotNull);
  });

  test(
    'reconnects vertical black panel border sharply without mosaic blur',
    () {
      const srcW = 764;
      const srcH = 1200;
      final roi = computeWatermarkRoiRect(srcW, srcH)!;
      final roiW = roi.width.round();
      final roiH = roi.height.round();

      final base = Uint8List(roiW * roiH * 4)
        ..fillRange(0, roiW * roiH * 4, 255);
      final lineX = roiW - 36;
      for (var y = 0; y < roiH; y++) {
        for (var dx = 0; dx < 3; dx++) {
          final p = (y * roiW + (lineX + dx)) * 4;
          base[p] = 10;
          base[p + 1] = 10;
          base[p + 2] = 10;
        }
      }

      final stamped = _stampSmall(baseRgba: base, roiW: roiW, roiH: roiH);
      final cleaned = removeBottomRightWatermarkRgba(
        roiRgba: stamped,
        roiWidth: roiW,
        roiHeight: roiH,
        sourceWidth: srcW,
        sourceHeight: srcH,
      );
      expect(cleaned, isNotNull);

      final oy = roiH - 24;
      var maxLineVal = 0;
      for (var y = oy; y < oy + _kSmallH; y++) {
        final p = (y * roiW + (lineX + 1)) * 4;
        if (cleaned![p] > maxLineVal) maxLineVal = cleaned[p];
      }
      expect(maxLineVal, lessThan(30));
    },
  );

  test('removes 110x27 watermark on 1500x2357 page', () {
    const srcW = 1500;
    const srcH = 2357;
    final roi = computeWatermarkRoiRect(srcW, srcH)!;
    final roiW = roi.width.round();
    final roiH = roi.height.round();

    final white = Uint8List(roiW * roiH * 4)
      ..fillRange(0, roiW * roiH * 4, 255);
    final stamped = _stampLargeResized(
      baseRgba: white,
      roiW: roiW,
      roiH: roiH,
      dstW: 110,
      dstH: 27,
    );
    final cleaned = removeBottomRightWatermarkRgba(
      roiRgba: stamped,
      roiWidth: roiW,
      roiHeight: roiH,
      sourceWidth: srcW,
      sourceHeight: srcH,
    );
    expect(cleaned, isNotNull);
    for (var i = 0; i < cleaned!.length; i += 4) {
      expect((255 - cleaned[i]).abs(), lessThanOrEqualTo(2));
    }
  });

  test('skips clean pages without watermark (no false positive)', () {
    const srcW = 1138;
    const srcH = 1600;
    final roi = computeWatermarkRoiRect(srcW, srcH)!;
    final roiW = roi.width.round();
    final roiH = roi.height.round();

    final white = Uint8List(roiW * roiH * 4)
      ..fillRange(0, roiW * roiH * 4, 255);
    expect(
      removeBottomRightWatermarkRgba(
        roiRgba: white,
        roiWidth: roiW,
        roiHeight: roiH,
        sourceWidth: srcW,
        sourceHeight: srcH,
      ),
      isNull,
    );

    final hatched = Uint8List(roiW * roiH * 4);
    for (var y = 0; y < roiH; y++) {
      for (var x = 0; x < roiW; x++) {
        final v = ((x + y) % 7 == 0) ? 40 : 245;
        final p = (y * roiW + x) * 4;
        hatched[p] = v;
        hatched[p + 1] = v;
        hatched[p + 2] = v;
        hatched[p + 3] = 255;
      }
    }
    expect(
      removeBottomRightWatermarkRgba(
        roiRgba: hatched,
        roiWidth: roiW,
        roiHeight: roiH,
        sourceWidth: srcW,
        sourceHeight: srcH,
      ),
      isNull,
    );
  });

  test('removes 2x upscaled 112x28 small-font watermark on 1528x2400 page', () {
    const srcW = 1528;
    const srcH = 2400;
    final roi = computeWatermarkRoiRect(srcW, srcH)!;
    final roiW = roi.width.round();
    final roiH = roi.height.round();

    final white = Uint8List(roiW * roiH * 4)
      ..fillRange(0, roiW * roiH * 4, 255);
    final stamped = _stampSmall(
      baseRgba: white,
      roiW: roiW,
      roiH: roiH,
      scale: 2,
    );
    final cleaned = removeBottomRightWatermarkRgba(
      roiRgba: stamped,
      roiWidth: roiW,
      roiHeight: roiH,
      sourceWidth: srcW,
      sourceHeight: srcH,
    );
    expect(cleaned, isNotNull);
    for (var i = 0; i < cleaned!.length; i += 4) {
      expect((255 - cleaned[i]).abs(), lessThanOrEqualTo(2));
    }
  });

  test('removes white watermark on pure black border background', () {
    const srcW = 1125;
    const srcH = 1600;
    final roi = computeWatermarkRoiRect(srcW, srcH)!;
    final roiW = roi.width.round();
    final roiH = roi.height.round();

    final black = Uint8List(roiW * roiH * 4);
    for (var i = 0; i < black.length; i += 4) {
      black[i] = 12;
      black[i + 1] = 12;
      black[i + 2] = 12;
      black[i + 3] = 255;
    }
    final stamped = _stampLargeResized(
      baseRgba: black,
      roiW: roiW,
      roiH: roiH,
      dstW: 82,
      dstH: 20,
      bottomMargin: 9,
    );
    final cleaned = removeBottomRightWatermarkRgba(
      roiRgba: stamped,
      roiWidth: roiW,
      roiHeight: roiH,
      sourceWidth: srcW,
      sourceHeight: srcH,
    );
    expect(cleaned, isNotNull);
    for (var i = 0; i < cleaned!.length; i += 4) {
      expect((12 - cleaned[i]).abs(), lessThanOrEqualTo(4));
    }
  });

  test('removes anti-aliased 8.5% watermark on <820px page (764x1200)', () {
    const srcW = 764;
    const srcH = 1200;
    final roi = computeWatermarkRoiRect(srcW, srcH)!;
    final roiW = roi.width.round();
    final roiH = roi.height.round();

    final white = Uint8List(roiW * roiH * 4)
      ..fillRange(0, roiW * roiH * 4, 255);
    final stamped = _stampLargeResized(
      baseRgba: white,
      roiW: roiW,
      roiH: roiH,
      dstW: 65,
      dstH: 16,
      bottomMargin: 8,
    );
    final cleaned = removeBottomRightWatermarkRgba(
      roiRgba: stamped,
      roiWidth: roiW,
      roiHeight: roiH,
      sourceWidth: srcW,
      sourceHeight: srcH,
    );
    expect(cleaned, isNotNull);
    for (var i = 0; i < cleaned!.length; i += 4) {
      expect((255 - cleaned[i]).abs(), lessThanOrEqualTo(2));
    }
  });

  test('removes tight-corner (1px margin) and wide-ratio (9.4%) watermark', () {
    const srcW = 1000;
    const srcH = 1500;
    final roi = computeWatermarkRoiRect(srcW, srcH)!;
    final roiW = roi.width.round();
    final roiH = roi.height.round();

    final dark = Uint8List(roiW * roiH * 4);
    for (var i = 0; i < dark.length; i += 4) {
      dark[i] = 18;
      dark[i + 1] = 18;
      dark[i + 2] = 18;
      dark[i + 3] = 255;
    }
    final stamped = _stampLargeResized(
      baseRgba: dark,
      roiW: roiW,
      roiH: roiH,
      dstW: 94,
      dstH: 23,
      rightMargin: 1,
      bottomMargin: 2,
      stampTone: 245.0,
    );
    final cleaned = removeBottomRightWatermarkRgba(
      roiRgba: stamped,
      roiWidth: roiW,
      roiHeight: roiH,
      sourceWidth: srcW,
      sourceHeight: srcH,
    );
    expect(cleaned, isNotNull);
    for (var i = 0; i < cleaned!.length; i += 4) {
      expect((18 - cleaned[i]).abs(), lessThanOrEqualTo(5));
    }
  });

  test('removes wide-margin (34px) watermark on 1528x2400 upscaled page', () {
    const srcW = 1528;
    const srcH = 2400;
    final roi = computeWatermarkRoiRect(srcW, srcH)!;
    final roiW = roi.width.round();
    final roiH = roi.height.round();

    final white = Uint8List(roiW * roiH * 4)
      ..fillRange(0, roiW * roiH * 4, 255);
    final stamped = _stampLargeResized(
      baseRgba: white,
      roiW: roiW,
      roiH: roiH,
      dstW: 112,
      dstH: 27,
      rightMargin: 34,
      bottomMargin: 30,
    );
    final cleaned = removeBottomRightWatermarkRgba(
      roiRgba: stamped,
      roiWidth: roiW,
      roiHeight: roiH,
      sourceWidth: srcW,
      sourceHeight: srcH,
    );
    expect(cleaned, isNotNull);
    for (var i = 0; i < cleaned!.length; i += 4) {
      expect((255 - cleaned[i]).abs(), lessThanOrEqualTo(2));
    }
  });

  test('removes ultra-faint light-gray watermark on pure white margin', () {
    const srcW = 1138;
    const srcH = 1600;
    final roi = computeWatermarkRoiRect(srcW, srcH)!;
    final roiW = roi.width.round();
    final roiH = roi.height.round();

    final white = Uint8List(roiW * roiH * 4)
      ..fillRange(0, roiW * roiH * 4, 255);
    final stamped = _stampLargeResized(
      baseRgba: white,
      roiW: roiW,
      roiH: roiH,
      dstW: 96,
      dstH: 24,
      rightMargin: 14,
      bottomMargin: 12,
      alphaScale: 0.16,
    );
    final cleaned = removeBottomRightWatermarkRgba(
      roiRgba: stamped,
      roiWidth: roiW,
      roiHeight: roiH,
      sourceWidth: srcW,
      sourceHeight: srcH,
    );
    expect(cleaned, isNotNull);
    for (var i = 0; i < cleaned!.length; i += 4) {
      expect((255 - cleaned[i]).abs(), lessThanOrEqualTo(2));
    }
  });

  test(
    'removes bright white watermark on dark corner with 4th-char white occlusion',
    () {
      const srcW = 1000;
      const srcH = 1600;
      final roi = computeWatermarkRoiRect(srcW, srcH)!;
      final roiW = roi.width.round();
      final roiH = roi.height.round();

      // 模拟图一：深黑背景 + 右侧浅灰链条遮住第 4 字 + 左上斜向高光线穿过第 1 字
      final bg = Uint8List(roiW * roiH * 4);
      final whiteChainX = roiW - 24;
      for (var y = 0; y < roiH; y++) {
        for (var x = 0; x < roiW; x++) {
          var v = x >= whiteChainX ? 242 : 14;
          if ((x - (roiW - 92) + (y - (roiH - 28))).abs() <= 1) {
            v = 235;
          }
          final p = (y * roiW + x) * 4;
          bg[p] = v;
          bg[p + 1] = v;
          bg[p + 2] = v;
          bg[p + 3] = 255;
        }
      }
      final stamped = _stampLargeResized(
        baseRgba: bg,
        roiW: roiW,
        roiH: roiH,
        dstW: 80,
        dstH: 20,
        rightMargin: 3,
        bottomMargin: 3,
        stampTone: 245.0,
      );
      final cleaned = removeBottomRightWatermarkRgba(
        roiRgba: stamped,
        roiWidth: roiW,
        roiHeight: roiH,
        sourceWidth: srcW,
        sourceHeight: srcH,
      );
      expect(cleaned, isNotNull);
    },
  );

  test(
    'removes faint gray watermark bisected by vertical panel border line',
    () {
      const srcW = 1068;
      const srcH = 1640;
      final roi = computeWatermarkRoiRect(srcW, srcH)!;
      final roiW = roi.width.round();
      final roiH = roi.height.round();

      // 模拟图二左页：白边上有 4px 宽深灰竖向画格边框直线穿过水印中间
      final bg = Uint8List(roiW * roiH * 4)..fillRange(0, roiW * roiH * 4, 250);
      final borderX = roiW - 56;
      for (var y = 0; y < roiH; y++) {
        for (var dx = 0; dx < 4; dx++) {
          final p = (y * roiW + borderX + dx) * 4;
          bg[p] = 75;
          bg[p + 1] = 75;
          bg[p + 2] = 75;
        }
      }
      final stamped = _stampLargeResized(
        baseRgba: bg,
        roiW: roiW,
        roiH: roiH,
        dstW: 90,
        dstH: 22,
        rightMargin: 15,
        bottomMargin: 14,
        alphaScale: 0.7,
      );
      final cleaned = removeBottomRightWatermarkRgba(
        roiRgba: stamped,
        roiWidth: roiW,
        roiHeight: roiH,
        sourceWidth: srcW,
        sourceHeight: srcH,
      );
      expect(cleaned, isNotNull);
    },
  );

  test(
    'zero false positives on screentone, L-shaped panel frame, and faint noise',
    () {
      const srcW = 1000;
      const srcH = 1500;
      final roi = computeWatermarkRoiRect(srcW, srcH)!;
      final roiW = roi.width.round();
      final roiH = roi.height.round();

      // 1. 精细网点
      final screentone = Uint8List(roiW * roiH * 4);
      for (var y = 0; y < roiH; y++) {
        for (var x = 0; x < roiW; x++) {
          final v = ((x % 4) < 2 && (y % 4) < 2) ? 40 : 245;
          final p = (y * roiW + x) * 4;
          screentone[p] = v;
          screentone[p + 1] = v;
          screentone[p + 2] = v;
          screentone[p + 3] = 255;
        }
      }
      expect(
        removeBottomRightWatermarkRgba(
          roiRgba: screentone,
          roiWidth: roiW,
          roiHeight: roiH,
          sourceWidth: srcW,
          sourceHeight: srcH,
        ),
        isNull,
      );

      // 2. L 形画格黑框转角（1D 水平/竖直线条）
      final frame = Uint8List(roiW * roiH * 4)
        ..fillRange(0, roiW * roiH * 4, 255);
      final fx = roiW - 40;
      final fy = roiH - 30;
      for (var y = 0; y < fy + 4; y++) {
        for (var dx = 0; dx < 4; dx++) {
          final p = (y * roiW + fx + dx) * 4;
          frame[p] = 20;
          frame[p + 1] = 20;
          frame[p + 2] = 20;
        }
      }
      for (var x = 0; x < fx + 4; x++) {
        for (var dy = 0; dy < 4; dy++) {
          final p = ((fy + dy) * roiW + x) * 4;
          frame[p] = 20;
          frame[p + 1] = 20;
          frame[p + 2] = 20;
        }
      }
      expect(
        removeBottomRightWatermarkRgba(
          roiRgba: frame,
          roiWidth: roiW,
          roiHeight: roiH,
          sourceWidth: srcW,
          sourceHeight: srcH,
        ),
        isNull,
      );

      // 3. 低幅随机白底噪点（std ~ 1.8）
      final rng = math.Random(42);
      final noise = Uint8List(roiW * roiH * 4);
      for (var i = 0; i < noise.length; i += 4) {
        final v = (250 + rng.nextInt(5) - 2).clamp(0, 255);
        noise[i] = v;
        noise[i + 1] = v;
        noise[i + 2] = v;
        noise[i + 3] = 255;
      }
      expect(
        removeBottomRightWatermarkRgba(
          roiRgba: noise,
          roiWidth: roiW,
          roiHeight: roiH,
          sourceWidth: srcW,
          sourceHeight: srcH,
        ),
        isNull,
      );
    },
  );
}
