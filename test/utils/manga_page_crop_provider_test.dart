import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/utils/manga_page_crop.dart';

Future<Uint8List> _pngPage() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 200, 300),
    Paint()..color = Colors.white,
  );
  canvas.drawRect(
    const Rect.fromLTWH(45, 10, 110, 280),
    Paint()..color = Colors.black,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(200, 300);
  picture.dispose();
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Future<ImageInfo> _resolve(AutoCropImageProvider provider) {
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
  testWidgets('AutoCropImageProvider 输出按视口预算裁剪后的白边页面', (tester) async {
    await tester.runAsync(() async {
      final png = await _pngPage();
      final provider = AutoCropImageProvider(
        inner: MemoryImage(png),
        analysisKey: 'test-page',
        viewportSize: const Size(360, 640),
        mode: MangaCropViewportMode.contain,
      );
      final info = await _resolve(provider);
      expect(info.image.width, lessThan(200));
      expect(info.image.width, greaterThan(110));
      expect(info.image.height, lessThan(300));
      expect(info.image.height, greaterThan(280));
      info.dispose();
    });
  });
}
