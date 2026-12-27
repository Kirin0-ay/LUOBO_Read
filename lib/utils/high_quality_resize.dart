import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'app_platform.dart';
import 'manga_page_crop.dart';
import 'manga_watermark_removal.dart';

/// 纯算法：把 RGBA 像素按面积平均（box filter）缩放到目标尺寸。
///
/// 相比 GPU 双线性/双三次直接缩小，面积平均会覆盖每个输出像素对应的完整
/// 源像素区域，能避免漫画网点纸、细线条在缩放时出现的摩尔纹与锯齿。
Uint8List resizeRgbaArea(
  Uint8List src,
  int srcWidth,
  int srcHeight,
  int dstWidth,
  int dstHeight,
) {
  if (dstWidth <= 0 || dstHeight <= 0) return Uint8List(0);
  if (srcWidth == dstWidth && srcHeight == dstHeight) {
    return Uint8List.fromList(src);
  }
  final out = Uint8List(dstWidth * dstHeight * 4);
  final scaleX = srcWidth / dstWidth;
  final scaleY = srcHeight / dstHeight;
  for (var y = 0; y < dstHeight; y++) {
    final y0 = y * scaleY;
    final y1 = y0 + scaleY;
    final iy0 = y0.floor();
    final iy1 = math.min(srcHeight, y1.ceil());
    for (var x = 0; x < dstWidth; x++) {
      final x0 = x * scaleX;
      final x1 = x0 + scaleX;
      final ix0 = x0.floor();
      final ix1 = math.min(srcWidth, x1.ceil());
      var r = 0.0;
      var g = 0.0;
      var b = 0.0;
      var a = 0.0;
      var weightSum = 0.0;
      for (var sy = iy0; sy < iy1; sy++) {
        final top = sy > y0 ? sy.toDouble() : y0;
        final bottom = sy + 1 < y1 ? (sy + 1).toDouble() : y1;
        final wy = bottom - top;
        if (wy <= 0) continue;
        final rowOffset = sy * srcWidth * 4;
        for (var sx = ix0; sx < ix1; sx++) {
          final left = sx > x0 ? sx.toDouble() : x0;
          final right = sx + 1 < x1 ? (sx + 1).toDouble() : x1;
          final wx = right - left;
          if (wx <= 0) continue;
          final weight = wx * wy;
          final offset = rowOffset + sx * 4;
          r += src[offset] * weight;
          g += src[offset + 1] * weight;
          b += src[offset + 2] * weight;
          a += src[offset + 3] * weight;
          weightSum += weight;
        }
      }
      final offset = (y * dstWidth + x) * 4;
      if (weightSum > 0) {
        out[offset] = (r / weightSum).round().clamp(0, 255);
        out[offset + 1] = (g / weightSum).round().clamp(0, 255);
        out[offset + 2] = (b / weightSum).round().clamp(0, 255);
        out[offset + 3] = (a / weightSum).round().clamp(0, 255);
      }
    }
  }
  return out;
}

/// 在最终显示前用高质量面积平均缩放到视口所需像素尺寸的 [ImageProvider]。
///
/// 内层 provider 应提供约 2 倍显示尺寸的解码结果；本 provider 再按
/// [viewportSize] 与 [mode] 算出实际显示像素尺寸并平滑缩小，最终图片
/// 以 1:1 像素交给 GPU 绘制，避免窗口化/全屏切换时由 GPU 强行缩放产生的
/// 锯齿与摩尔纹。
class HighQualityResizeImageProvider
    extends ImageProvider<HighQualityResizeImageProvider> {
  const HighQualityResizeImageProvider({
    required this.inner,
    required this.analysisKey,
    required this.viewportSize,
    required this.mode,
    required this.devicePixelRatio,
  });

  final ImageProvider<Object> inner;
  final String analysisKey;
  final Size viewportSize;
  final MangaCropViewportMode mode;
  final double devicePixelRatio;

  @override
  Future<HighQualityResizeImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture<HighQualityResizeImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    HighQualityResizeImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(_load(key));
  }

  Future<ImageInfo> _load(HighQualityResizeImageProvider key) async {
    final source = await _resolveInnerImage(key.inner);
    try {
      final width = source.width;
      final height = source.height;
      if (width <= 0 || height <= 0) return ImageInfo(image: source);
      final double logicalWidth;
      final double logicalHeight;
      switch (key.mode) {
        case MangaCropViewportMode.contain:
          final fitted = applyBoxFit(
            BoxFit.contain,
            Size(width.toDouble(), height.toDouble()),
            key.viewportSize,
          ).destination;
          logicalWidth = fitted.width;
          logicalHeight = fitted.height;
        case MangaCropViewportMode.fitWidth:
          logicalWidth = key.viewportSize.width;
          logicalHeight = height * logicalWidth / width;
        case MangaCropViewportMode.fitHeight:
          logicalHeight = key.viewportSize.height;
          logicalWidth = width * logicalHeight / height;
      }
      if (logicalWidth <= 0 || logicalHeight <= 0) {
        return ImageInfo(image: source);
      }
      final targetWidth = math.min(
        width,
        math.max(1, (logicalWidth * key.devicePixelRatio).round()),
      );
      final targetHeight = math.min(
        height,
        math.max(1, (logicalHeight * key.devicePixelRatio).round()),
      );
      if (width <= targetWidth + 1 || height <= targetHeight + 1) {
        return ImageInfo(image: source);
      }

      if (AppPlatform.isAndroid || AppPlatform.isIOS) {
        // 手机端逐页把整张图拷进 Isolate 做纯 Dart 面积平均非常耗时，
        // 改用引擎绘制（mipmap + 线性采样）直接缩到目标像素尺寸，
        // 同样能抑制大倍率缩小时的摩尔纹，同时速度提升一个数量级。
        final scaled = await _scaleWithMipmap(
          source,
          targetWidth,
          targetHeight,
        );
        if (scaled != null) {
          source.dispose();
          _evictInnerProvider(key.inner);
          return ImageInfo(image: scaled);
        }
      }
      final data = await source.toByteData();
      if (data == null) return ImageInfo(image: source);
      final rgba = Uint8List.fromList(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      final resized = await Isolate.run(
        () => resizeRgbaArea(rgba, width, height, targetWidth, targetHeight),
      );
      final completer = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        resized,
        targetWidth,
        targetHeight,
        ui.PixelFormat.rgba8888,
        completer.complete,
      );
      final output = await completer.future;
      source.dispose();
      _evictInnerProvider(key.inner);
      return ImageInfo(image: output);
    } catch (error) {
      debugPrint('[high_quality_resize] $error');
      return ImageInfo(image: source);
    }
  }

  static Future<ui.Image?> _scaleWithMipmap(
    ui.Image source,
    int targetWidth,
    int targetHeight,
  ) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
      source,
      Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
      Rect.fromLTWH(0, 0, targetWidth.toDouble(), targetHeight.toDouble()),
      Paint()
        ..filterQuality = ui.FilterQuality.medium
        ..isAntiAlias = false,
    );
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(targetWidth, targetHeight);
    } catch (error) {
      debugPrint('[high_quality_resize] native scale failed: $error');
      return null;
    } finally {
      picture.dispose();
    }
  }

  /// 释放内层高分辨率中间解码图，避免 4096px 原图长期占满 ImageCache
  /// 挤掉已预取的显示尺寸页面。
  static void _evictInnerProvider(ImageProvider<Object> inner) {
    scheduleMicrotask(() async {
      try {
        ImageProvider<Object>? current = inner;
        while (current != null) {
          final key = await current.obtainKey(ImageConfiguration.empty);
          PaintingBinding.instance.imageCache.evict(key);
          if (current is AutoCropImageProvider) {
            current = current.inner;
          } else if (current is WatermarkRemovalImageProvider) {
            current = current.inner;
          } else {
            current = null;
          }
        }
      } catch (_) {}
    });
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
      other is HighQualityResizeImageProvider &&
      other.inner == inner &&
      other.analysisKey == analysisKey &&
      other.viewportSize == viewportSize &&
      other.mode == mode &&
      other.devicePixelRatio == devicePixelRatio;

  @override
  int get hashCode =>
      Object.hash(inner, analysisKey, viewportSize, mode, devicePixelRatio);

  @override
  String toString() => 'HighQualityResizeImageProvider($analysisKey)';
}
