import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/utils/wide_spread_split.dart';

Future<Uint8List> _spreadPng() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  // 左半红色、右半蓝色（右半为第一页）。
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 100, 100),
    Paint()..color = Colors.red,
  );
  canvas.drawRect(
    const Rect.fromLTWH(100, 0, 100, 100),
    Paint()..color = Colors.blue,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(200, 100);
  picture.dispose();
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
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

Future<int> _centerBlue(ImageInfo info) async {
  final data = await info.image.toByteData();
  final bytes = data!.buffer.asUint8List(
    data.offsetInBytes,
    data.lengthInBytes,
  );
  final x = info.image.width ~/ 2;
  final y = info.image.height ~/ 2;
  final offset = (y * info.image.width + x) * 4;
  return bytes[offset + 2];
}

void main() {
  testWidgets('双页图拆分：右半为第一页，左半为第二页', (tester) async {
    await tester.runAsync(() async {
      final png = await _spreadPng();
      final right = WideHalfImageProvider(
        inner: MemoryImage(png),
        half: WideSpreadHalf.right,
        analysisKey: 'spread',
      );
      final rightInfo = await _resolve(right);
      expect(rightInfo.image.width, 100);
      expect(rightInfo.image.height, 100);
      expect(await _centerBlue(rightInfo), greaterThan(200));
      rightInfo.dispose();

      final left = WideHalfImageProvider(
        inner: MemoryImage(png),
        half: WideSpreadHalf.left,
        analysisKey: 'spread',
      );
      final leftInfo = await _resolve(left);
      expect(leftInfo.image.width, 100);
      expect(await _centerBlue(leftInfo), lessThan(100));
      leftInfo.dispose();
    });
  });
}
