import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/utils/high_quality_resize.dart';
import 'package:luobo_read/utils/manga_page_crop.dart';

Uint8List _checkerRgba(int size) {
  final bytes = Uint8List(size * size * 4);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final value = (x + y).isEven ? 0 : 255;
      final offset = (y * size + x) * 4;
      bytes[offset] = value;
      bytes[offset + 1] = value;
      bytes[offset + 2] = value;
      bytes[offset + 3] = 255;
    }
  }
  return bytes;
}

Future<ImageInfo> _resolve(ImageProvider provider) {
  final completer = Completer<ImageInfo>();
  final stream = provider.resolve(const ImageConfiguration());
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      stream.removeListener(listener);
      completer.complete(info);
    },
    onError: (Object error, StackTrace? stack) {
      stream.removeListener(listener);
      completer.completeError(error, stack ?? StackTrace.current);
    },
  );
  stream.addListener(listener);
  return completer.future.timeout(const Duration(seconds: 20));
}

void main() {
  test('面积平均缩放把棋盘格均匀混合，不产生最近邻锯齿', () {
    final src = _checkerRgba(4);
    final out = resizeRgbaArea(src, 4, 4, 2, 2);
    for (var i = 0; i < 4; i++) {
      final offset = i * 4;
      expect(out[offset], closeTo(127, 2));
      expect(out[offset + 1], closeTo(127, 2));
      expect(out[offset + 2], closeTo(127, 2));
      expect(out[offset + 3], 255);
    }
  });

  testWidgets('HighQualityResizeImageProvider 按视口像素尺寸平滑缩放图片', (tester) async {
    await tester.runAsync(() async {
      final src = _checkerRgba(40);
      final completer = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        src,
        40,
        40,
        ui.PixelFormat.rgba8888,
        completer.complete,
      );
      final image = await completer.future;
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();

      final provider = HighQualityResizeImageProvider(
        inner: MemoryImage(png!.buffer.asUint8List()),
        analysisKey: 'checker',
        viewportSize: const Size(20, 20),
        mode: MangaCropViewportMode.contain,
        devicePixelRatio: 1,
      );
      final info = await _resolve(provider);
      expect(info.image.width, 20);
      expect(info.image.height, 20);
      final data = await info.image.toByteData();
      final bytes = data!.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      // 缩放后应混合成中灰，而不是残留纯黑/纯白高频像素。
      expect(bytes[0], closeTo(127, 8));
      expect(bytes[1], closeTo(127, 8));
      expect(bytes[2], closeTo(127, 8));
      info.dispose();
    });
  });
}
