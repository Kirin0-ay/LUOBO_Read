import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/utils/manga_page_crop.dart';

Uint8List _page(
  int width,
  int height, {
  required int background,
  List<({int left, int top, int right, int bottom, int luma})> shapes =
      const [],
}) {
  final bytes = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
    final offset = i * 4;
    bytes[offset] = background;
    bytes[offset + 1] = background;
    bytes[offset + 2] = background;
    bytes[offset + 3] = 255;
  }
  for (final shape in shapes) {
    for (var y = shape.top; y < shape.bottom; y++) {
      for (var x = shape.left; x < shape.right; x++) {
        final offset = (y * width + x) * 4;
        bytes[offset] = shape.luma;
        bytes[offset + 1] = shape.luma;
        bytes[offset + 2] = shape.luma;
      }
    }
  }
  return bytes;
}

void main() {
  test('白底页面识别内容区，按 contain 视口保留部分白边且不超出屏幕', () {
    const width = 200;
    const height = 300;
    final rgba = _page(
      width,
      height,
      background: 250,
      shapes: const [(left: 45, top: 10, right: 155, bottom: 290, luma: 20)],
    );
    final bounds = computeMangaCropBounds(
      rgba: rgba,
      width: width,
      height: height,
      sourceWidth: width,
      sourceHeight: height,
      viewportWidth: 360,
      viewportHeight: 640,
      mode: MangaCropViewportMode.contain,
    );
    expect(bounds, isNotNull);
    final [l, t, r, b] = bounds!;
    // 内容左右边距 45px，但视口只允许保留约 26px，因此保留部分白边；
    // 上下边距约 10px，高度吃满只保留最小安全边距。
    expect(l, closeTo(45 - 26, 2));
    expect(r, closeTo(155 + 26, 2));
    expect(t, closeTo(10 - 4, 2));
    expect(b, closeTo(290 + 4, 2));
    expect(l, greaterThan(0));
    expect(t, greaterThan(0));

    final croppedWidth = r - l;
    final croppedHeight = b - t;
    final scale = math.min(360 / croppedWidth, 640 / croppedHeight);
    expect(croppedWidth * scale, lessThanOrEqualTo(360.5));
    expect(croppedHeight * scale, lessThanOrEqualTo(640.5));
  });

  test('内容本身适配屏幕时保留完整白边（不裁切）', () {
    const width = 200;
    const height = 300;
    final rgba = _page(
      width,
      height,
      background: 250,
      shapes: const [(left: 2, top: 100, right: 198, bottom: 200, luma: 20)],
    );
    final bounds = computeMangaCropBounds(
      rgba: rgba,
      width: width,
      height: height,
      sourceWidth: width,
      sourceHeight: height,
      viewportWidth: 360,
      viewportHeight: 640,
      mode: MangaCropViewportMode.contain,
    );
    // 内容宽度几乎占满，缩放后整页高度也在屏幕内，保留全部白边即返回 null。
    expect(bounds, isNull);
  });

  test('黑底页面同样识别黑边并裁剪，页面内部黑色区域不被误判为外沿背景', () {
    const width = 160;
    const height = 240;
    final rgba = _page(
      width,
      height,
      background: 5,
      shapes: const [
        (left: 20, top: 10, right: 140, bottom: 230, luma: 200),
        // 内部黑色区域与边框颜色一致，但与外沿不连通。
        (left: 50, top: 70, right: 110, bottom: 130, luma: 5),
      ],
    );
    final bounds = computeMangaCropBounds(
      rgba: rgba,
      width: width,
      height: height,
      sourceWidth: width,
      sourceHeight: height,
      viewportWidth: 360,
      viewportHeight: 640,
      mode: MangaCropViewportMode.fitWidth,
    );
    expect(bounds, isNotNull);
    final [l, t, r, b] = bounds!;
    expect(l, lessThanOrEqualTo(20));
    expect(r, greaterThanOrEqualTo(140));
    expect(t, lessThanOrEqualTo(10));
    expect(b, greaterThanOrEqualTo(230));
  });

  test('fitWidth 模式下保留侧边可容纳的边距并裁掉上下多余黑边', () {
    const width = 200;
    const height = 300;
    final rgba = _page(
      width,
      height,
      background: 250,
      shapes: const [(left: 50, top: 10, right: 150, bottom: 290, luma: 20)],
    );
    final bounds = computeMangaCropBounds(
      rgba: rgba,
      width: width,
      height: height,
      sourceWidth: width,
      sourceHeight: height,
      viewportWidth: 360,
      viewportHeight: 640,
      mode: MangaCropViewportMode.fitWidth,
    );
    expect(bounds, isNotNull);
    final [l, t, r, b] = bounds!;
    // 宽度贴合屏幕，左右只保留最小安全边距。
    expect(r - l, closeTo(103, 3));
    // 上下按屏幕高度预算裁剪，长页在滚动模式下可继续向下滚动。
    expect(b - t, lessThan(height));
  });

  test('只有左侧白边、其余三边是内容时也能裁掉左侧白边', () {
    const width = 200;
    const height = 300;
    final rgba = _page(width, height, background: 250);
    // 右侧 165px 是交错深浅的内容并一直贴到上下右三边，仅左侧 35px 留白。
    for (var y = 0; y < height; y++) {
      for (var x = 35; x < width; x++) {
        final luma = (x + y).isEven ? 60 : 170;
        final offset = (y * width + x) * 4;
        rgba[offset] = luma;
        rgba[offset + 1] = luma;
        rgba[offset + 2] = luma;
      }
    }
    final bounds = computeMangaCropBounds(
      rgba: rgba,
      width: width,
      height: height,
      sourceWidth: width,
      sourceHeight: height,
      viewportWidth: 360,
      viewportHeight: 640,
      mode: MangaCropViewportMode.fitWidth,
    );
    expect(bounds, isNotNull);
    final [l, t, r, b] = bounds!;
    expect(l, closeTo(33, 3));
    expect(r, closeTo(200, 1));
    expect(t, closeTo(0, 1));
    expect(b, closeTo(300, 1));
  });

  test('灰色边框、空白页与检测异常大裁剪均回退不裁剪', () {
    final grayBorder = _page(
      100,
      100,
      background: 128,
      shapes: const [(left: 20, top: 20, right: 80, bottom: 80, luma: 20)],
    );
    expect(
      computeMangaCropBounds(
        rgba: grayBorder,
        width: 100,
        height: 100,
        sourceWidth: 100,
        sourceHeight: 100,
        viewportWidth: 360,
        viewportHeight: 640,
        mode: MangaCropViewportMode.contain,
      ),
      isNull,
    );

    final blank = _page(100, 100, background: 250);
    expect(
      computeMangaCropBounds(
        rgba: blank,
        width: 100,
        height: 100,
        sourceWidth: 100,
        sourceHeight: 100,
        viewportWidth: 360,
        viewportHeight: 640,
        mode: MangaCropViewportMode.contain,
      ),
      isNull,
    );

    // 内容过小（不足 15%）视为检测异常。
    final tiny = _page(
      100,
      100,
      background: 250,
      shapes: const [(left: 48, top: 48, right: 52, bottom: 52, luma: 0)],
    );
    expect(
      computeMangaCropBounds(
        rgba: tiny,
        width: 100,
        height: 100,
        sourceWidth: 100,
        sourceHeight: 100,
        viewportWidth: 360,
        viewportHeight: 640,
        mode: MangaCropViewportMode.contain,
      ),
      isNull,
    );
  });
}
