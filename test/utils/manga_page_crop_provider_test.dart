import 'dart:async';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/utils/high_quality_resize.dart';
import 'package:luobo_read/utils/manga_page_crop.dart';

/// 模拟 CachedNetworkImageProvider(cacheManager: ...) 持有不可跨 Isolate 传递对象
/// （如 ReceivePort / StreamController / CacheStore）的场景。
class _UnsendableMemoryImage extends ImageProvider<_UnsendableMemoryImage> {
  _UnsendableMemoryImage(this.bytes) : _unsendableHandle = ReceivePort();

  final Uint8List bytes;
  final ReceivePort _unsendableHandle;

  void dispose() => _unsendableHandle.close();

  @override
  Future<_UnsendableMemoryImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_UnsendableMemoryImage>(this);

  @override
  ImageStreamCompleter loadImage(
    _UnsendableMemoryImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _decode(key, decode),
      scale: 1.0,
    );
  }

  Future<ui.Codec> _decode(
    _UnsendableMemoryImage key,
    ImageDecoderCallback decode,
  ) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(key.bytes);
    return decode(buffer);
  }
}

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

  testWidgets('单次解码 Image 管线在开启/关闭自动裁剪切换时立即生效', (tester) async {
    late Uint8List png;
    await tester.runAsync(() async {
      png = await _pngPage();
    });
    const viewport = Size(360, 640);
    ImageProvider<Object> buildProvider(bool autoCrop) {
      ImageProvider<Object> base = ResizeImage.resizeIfNeeded(
        200,
        null,
        MemoryImage(png),
      );
      final key =
          'online-page|0|0|0|${autoCrop ? 1 : 0}|360x640|${MangaCropViewportMode.contain.name}';
      if (autoCrop) {
        base = AutoCropImageProvider(
          inner: base,
          analysisKey: key,
          viewportSize: viewport,
          mode: MangaCropViewportMode.contain,
        );
      }
      return HighQualityResizeImageProvider(
        inner: base,
        analysisKey: key,
        viewportSize: viewport,
        mode: MangaCropViewportMode.contain,
        devicePixelRatio: 1.0,
      );
    }

    Widget buildHost(bool autoCrop) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: Image(
            key: ValueKey('online-0-0-$autoCrop'),
            image: buildProvider(autoCrop),
            fit: BoxFit.contain,
          ),
        ),
      ),
    );

    Future<RawImage> waitForImage() async {
      for (var i = 0; i < 100; i++) {
        await tester.pump();
        final rawImage = tester.widget<RawImage>(find.byType(RawImage));
        if (rawImage.image != null) return rawImage;
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
      }
      await tester.pump();
      return tester.widget<RawImage>(find.byType(RawImage));
    }

    await tester.pumpWidget(buildHost(false));
    final rawImageBefore = await waitForImage();
    expect(rawImageBefore.image, isNotNull);
    expect(rawImageBefore.image!.width, 200);
    expect(rawImageBefore.image!.height, 300);

    await tester.pumpWidget(buildHost(true));
    final rawImageAfter = await waitForImage();
    expect(rawImageAfter.image, isNotNull);
    expect(rawImageAfter.image!.width, lessThan(200));
    expect(rawImageAfter.image!.width, greaterThan(110));
    expect(rawImageAfter.image!.height, lessThan(300));
    expect(rawImageAfter.image!.height, greaterThan(280));
  });

  testWidgets('内层 ImageProvider 含不可跨 Isolate 对象时仍能正常裁剪（模拟在线阅读）', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final png = await _pngPage();
      final unsendableInner = _UnsendableMemoryImage(png);
      try {
        final provider = AutoCropImageProvider(
          inner: unsendableInner,
          analysisKey: 'online-unsendable-test',
          viewportSize: const Size(390, 844),
          mode: MangaCropViewportMode.contain,
        );
        final info = await _resolve(provider);
        expect(info.image.width, lessThan(200));
        expect(info.image.width, greaterThan(110));
        expect(info.image.height, lessThan(300));
        expect(info.image.height, greaterThan(280));
        info.dispose();
      } finally {
        unsendableInner.dispose();
      }
    });
  });
}
