import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// 双页跨页图的哪一半：右半是阅读顺序的第一页，左半是第二页。
enum WideSpreadHalf { right, left }

/// 把一张横向双页跨页图按左右裁成单页图片的 [ImageProvider]。
///
/// 包装原有的加载/缓存/超分 provider，只改变最终显示区域；加载失败时
/// 回退原图，不阻断阅读。
class WideHalfImageProvider extends ImageProvider<WideHalfImageProvider> {
  const WideHalfImageProvider({
    required this.inner,
    required this.half,
    required this.analysisKey,
  });

  final ImageProvider<Object> inner;
  final WideSpreadHalf half;
  final String analysisKey;

  @override
  Future<WideHalfImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<WideHalfImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    WideHalfImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(_load(key));
  }

  Future<ImageInfo> _load(WideHalfImageProvider key) async {
    final source = await _resolveInnerImage(key.inner);
    try {
      final width = source.width;
      final height = source.height;
      if (width < 2 || height < 1) return ImageInfo(image: source);
      final mid = width ~/ 2;
      if (mid < 1 || width - mid < 1) return ImageInfo(image: source);
      final crop = key.half == WideSpreadHalf.right
          ? Rect.fromLTWH(
              mid.toDouble(),
              0,
              (width - mid).toDouble(),
              height.toDouble(),
            )
          : Rect.fromLTWH(0, 0, mid.toDouble(), height.toDouble());
      final outWidth = key.half == WideSpreadHalf.right ? width - mid : mid;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        source,
        crop,
        Rect.fromLTWH(0, 0, outWidth.toDouble(), height.toDouble()),
        Paint()..filterQuality = ui.FilterQuality.medium,
      );
      final picture = recorder.endRecording();
      try {
        final cropped = await picture.toImage(outWidth, height);
        source.dispose();
        return ImageInfo(image: cropped);
      } finally {
        picture.dispose();
      }
    } catch (error) {
      debugPrint('[wide_spread_split] $error');
      return ImageInfo(image: source);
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

  @override
  bool operator ==(Object other) =>
      other is WideHalfImageProvider &&
      other.inner == inner &&
      other.half == half &&
      other.analysisKey == analysisKey;

  @override
  int get hashCode => Object.hash(inner, half, analysisKey);

  @override
  String toString() => 'WideHalfImageProvider($half, $analysisKey)';
}
