import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// 页面适配手机视口的方式：
/// - [contain]：同时受屏幕宽度与高度限制（单页/双页翻页）
/// - [fitWidth]：优先贴合屏幕宽度（上下滚动）
/// - [fitHeight]：优先贴合屏幕高度（左右滚动）
enum MangaCropViewportMode { contain, fitWidth, fitHeight }

/// 纯算法：从缩放后的 RGBA 像素识别白边/黑边内容区，并按手机视口预算裁剪。
///
/// 返回 [left, top, right, bottom]（原图像素坐标）；null 表示无需裁剪或检测不可靠。
List<double>? computeMangaCropBounds({
  required Uint8List rgba,
  required int width,
  required int height,
  required int sourceWidth,
  required int sourceHeight,
  required double viewportWidth,
  required double viewportHeight,
  required MangaCropViewportMode mode,
  double minPaddingRatio = 0.015,
  int tolerance = 28,
  double maxSideCropFraction = 0.45,
  double minContentFraction = 0.15,
}) {
  if (width < 4 ||
      height < 4 ||
      sourceWidth < 4 ||
      sourceHeight < 4 ||
      viewportWidth <= 0 ||
      viewportHeight <= 0 ||
      rgba.length < width * height * 4) {
    return null;
  }

  final pixelCount = width * height;
  final luma = Uint8List(pixelCount);
  for (var i = 0; i < pixelCount; i++) {
    final offset = i * 4;
    luma[i] =
        (rgba[offset] * 299 +
            rgba[offset + 1] * 587 +
            rgba[offset + 2] * 114) ~/
        1000;
  }

  // 采样四条外沿像素，确定背景是白色还是黑色。
  List<int> histogramFor(Iterable<int> indices) {
    final histogram = List<int>.filled(256, 0);
    for (final index in indices) {
      histogram[luma[index]]++;
    }
    return histogram;
  }

  int medianOf(List<int> histogram, int total) {
    var cumulative = 0;
    final half = total ~/ 2;
    for (var value = 0; value < 256; value++) {
      cumulative += histogram[value];
      if (cumulative > half) return value;
    }
    return 0;
  }

  int closeCount(List<int> histogram, int center) {
    var close = 0;
    for (var value = 0; value < 256; value++) {
      if ((value - center).abs() <= tolerance) close += histogram[value];
    }
    return close;
  }

  bool isBackgroundExtreme(int value) => value >= 205 || value <= 45;

  final topEdge = <int>[for (var x = 0; x < width; x++) x];
  final bottomEdge = <int>[
    for (var x = 0; x < width; x++) (height - 1) * width + x,
  ];
  final leftEdge = <int>[for (var y = 1; y < height - 1; y++) y * width];
  final rightEdge = <int>[
    for (var y = 1; y < height - 1; y++) y * width + width - 1,
  ];
  final allBorder = <int>[...topEdge, ...bottomEdge, ...leftEdge, ...rightEdge];

  // 常规情况：四条外沿中多数像素是同一白/黑底色（标准四周留白/留黑扫描页）。
  final globalHistogram = histogramFor(allBorder);
  final borderSamples = allBorder.length;
  final globalMedian = medianOf(globalHistogram, borderSamples);
  final globalClose = closeCount(globalHistogram, globalMedian);
  final globalOk =
      borderSamples > 0 &&
      isBackgroundExtreme(globalMedian) &&
      globalClose / borderSamples >= 0.65;

  // 兜底：只有某一侧有白边/黑边（如裁切过的扫描页只在左边留白），
  // 整体四边统计的中位数不再落在白/黑底色，改为按单条边分别检测。
  final eligibleSides = <(List<int> edge, int median)>[];
  if (!globalOk) {
    for (final edge in [leftEdge, rightEdge, topEdge, bottomEdge]) {
      if (edge.isEmpty) continue;
      final histogram = histogramFor(edge);
      final median = medianOf(histogram, edge.length);
      if (!isBackgroundExtreme(median)) continue;
      if (closeCount(histogram, median) / edge.length < 0.85) continue;
      eligibleSides.add((edge, median));
    }
    if (eligibleSides.isEmpty) return null;
  }

  // 只把与图片外沿连通的近背景色区域当作可裁剪边，避免误裁页面内部
  // 的黑色夜景或白色气泡。
  final background = Uint8List(pixelCount);
  final stack = <int>[];
  final backgroundColors = globalOk
      ? <int>[globalMedian]
      : {for (final side in eligibleSides) side.$2}.toList();

  void seedAgainst(int index, List<int> colors) {
    if (background[index] != 0) return;
    final lumaValue = luma[index];
    var matches = false;
    for (final color in colors) {
      if ((lumaValue - color).abs() <= tolerance) {
        matches = true;
        break;
      }
    }
    if (!matches) return;
    background[index] = 1;
    stack.add(index);
  }

  if (globalOk) {
    for (final index in allBorder) {
      seedAgainst(index, backgroundColors);
    }
  } else {
    for (final side in eligibleSides) {
      final colors = <int>[side.$2];
      for (final index in side.$1) {
        seedAgainst(index, colors);
      }
    }
  }
  while (stack.isNotEmpty) {
    final index = stack.removeLast();
    final x = index % width;
    final y = index ~/ width;
    if (x > 0) seedAgainst(index - 1, backgroundColors);
    if (x < width - 1) seedAgainst(index + 1, backgroundColors);
    if (y > 0) seedAgainst(index - width, backgroundColors);
    if (y < height - 1) seedAgainst(index + width, backgroundColors);
  }

  // 忽略漂浮在右下角留白/留黑里的孤立水印或小页码（完全位于右下角 15%×6.5% 内且不与主画面相连），
  // 避免在线超分锐化后的半透明水印把右侧与底边真实白边/黑边死死卡住，同时对满出血画格零误裁。
  final wmX0 = (width * 0.85).floor();
  final wmY0 = (height * 0.935).floor();
  if (wmX0 > 0 && wmY0 > 0 && wmX0 < width && wmY0 < height) {
    final connectedToMain = Uint8List(pixelCount);
    final fgStack = <int>[];
    // 从小盒上边界（wmY0）和左边界（wmX0）中紧邻盒外主画面的前景像素出发做连通标记。
    for (var x = wmX0; x < width; x++) {
      final idx = wmY0 * width + x;
      if (background[idx] == 0 && background[idx - width] == 0) {
        connectedToMain[idx] = 1;
        fgStack.add(idx);
      }
    }
    for (var y = wmY0; y < height; y++) {
      final idx = y * width + wmX0;
      if (background[idx] == 0 &&
          background[idx - 1] == 0 &&
          connectedToMain[idx] == 0) {
        connectedToMain[idx] = 1;
        fgStack.add(idx);
      }
    }
    while (fgStack.isNotEmpty) {
      final idx = fgStack.removeLast();
      final x = idx % width;
      final y = idx ~/ width;
      if (x > wmX0 &&
          background[idx - 1] == 0 &&
          connectedToMain[idx - 1] == 0) {
        connectedToMain[idx - 1] = 1;
        fgStack.add(idx - 1);
      }
      if (x + 1 < width &&
          background[idx + 1] == 0 &&
          connectedToMain[idx + 1] == 0) {
        connectedToMain[idx + 1] = 1;
        fgStack.add(idx + 1);
      }
      if (y > wmY0 &&
          background[idx - width] == 0 &&
          connectedToMain[idx - width] == 0) {
        connectedToMain[idx - width] = 1;
        fgStack.add(idx - width);
      }
      if (y + 1 < height &&
          background[idx + width] == 0 &&
          connectedToMain[idx + width] == 0) {
        connectedToMain[idx + width] = 1;
        fgStack.add(idx + width);
      }
    }
    for (var y = wmY0; y < height; y++) {
      final rowOffset = y * width;
      for (var x = wmX0; x < width; x++) {
        final idx = rowOffset + x;
        if (background[idx] == 0 && connectedToMain[idx] == 0) {
          background[idx] = 1;
        }
      }
    }
  }

  final rowCount = List<int>.filled(height, 0);
  final colCount = List<int>.filled(width, 0);
  for (var y = 0; y < height; y++) {
    final rowOffset = y * width;
    for (var x = 0; x < width; x++) {
      if (background[rowOffset + x] != 0) continue;
      rowCount[y]++;
      colCount[x]++;
    }
  }
  final rowThreshold = math.max(2, (width * 0.0015).round());
  final colThreshold = math.max(2, (height * 0.0015).round());
  var xMin = width;
  var xMax = -1;
  var yMin = height;
  var yMax = -1;
  for (var y = 0; y < height; y++) {
    if (rowCount[y] < rowThreshold) continue;
    if (y < yMin) yMin = y;
    if (y > yMax) yMax = y;
  }
  for (var x = 0; x < width; x++) {
    if (colCount[x] < colThreshold) continue;
    if (x < xMin) xMin = x;
    if (x > xMax) xMax = x;
  }
  if (xMax < xMin || yMax < yMin) return null;

  final scaleX = sourceWidth / width;
  final scaleY = sourceHeight / height;
  final contentLeft = xMin * scaleX;
  final contentTop = yMin * scaleY;
  final contentRight = (xMax + 1) * scaleX;
  final contentBottom = (yMax + 1) * scaleY;
  final contentWidth = contentRight - contentLeft;
  final contentHeight = contentBottom - contentTop;
  if (contentWidth <= 0 || contentHeight <= 0) return null;
  if (contentWidth / sourceWidth < minContentFraction ||
      contentHeight / sourceHeight < minContentFraction) {
    return null;
  }

  final padX = math.max(1.5, contentWidth * minPaddingRatio);
  final padY = math.max(1.5, contentHeight * minPaddingRatio);

  // 直接按内容外接框 + 安全边距裁剪四边白边/黑边：
  // 之前按视口长宽比余量放大 allowX/allowY，在 9:19.5 手机竖屏下会把
  // 上下高达 30%~35% 的白边/黑边全部保留不裁（在深色模式、黑边页与竖向
  // 滚动模式下肉眼看起来就像裁边完全未生效）。
  final marginLeft = contentLeft;
  final marginTop = contentTop;
  final marginRight = sourceWidth - contentRight;
  final marginBottom = sourceHeight - contentBottom;
  final keepLeft = math.min(marginLeft, padX);
  final keepTop = math.min(marginTop, padY);
  final keepRight = math.min(marginRight, padX);
  final keepBottom = math.min(marginBottom, padY);

  final cropLeft = (contentLeft - keepLeft).clamp(0.0, sourceWidth.toDouble());
  final cropTop = (contentTop - keepTop).clamp(0.0, sourceHeight.toDouble());
  final cropRight = (contentRight + keepRight).clamp(
    0.0,
    sourceWidth.toDouble(),
  );
  final cropBottom = (contentBottom + keepBottom).clamp(
    0.0,
    sourceHeight.toDouble(),
  );
  if (cropRight <= cropLeft || cropBottom <= cropTop) return null;

  final cropLeftAmount = cropLeft;
  final cropRightAmount = sourceWidth - cropRight;
  final cropTopAmount = cropTop;
  final cropBottomAmount = sourceHeight - cropBottom;
  if (cropLeftAmount / sourceWidth > maxSideCropFraction ||
      cropRightAmount / sourceWidth > maxSideCropFraction ||
      cropTopAmount / sourceHeight > maxSideCropFraction ||
      cropBottomAmount / sourceHeight > maxSideCropFraction) {
    return null;
  }

  final l = cropLeft.floor().clamp(0, sourceWidth - 1).toDouble();
  final t = cropTop.floor().clamp(0, sourceHeight - 1).toDouble();
  final r = cropRight.ceil().clamp(l + 1, sourceWidth.toDouble()).toDouble();
  final b = cropBottom.ceil().clamp(t + 1, sourceHeight.toDouble()).toDouble();
  if ((r - l) >= sourceWidth - 0.5 && (b - t) >= sourceHeight - 0.5) {
    return null;
  }
  return [l, t, r, b];
}

/// 对任意 [ImageProvider] 应用按视口预算的自动裁边。
///
/// 保留原始 provider 的加载/缓存/超分链路，只在图片解码完成后检测并裁剪；
/// 检测失败或无需裁剪时原样返回图片。
class AutoCropImageProvider extends ImageProvider<AutoCropImageProvider> {
  const AutoCropImageProvider({
    required this.inner,
    required this.analysisKey,
    required this.viewportSize,
    required this.mode,
    this.minPaddingRatio = 0.015,
    this.tolerance = 28,
  });

  final ImageProvider<Object> inner;

  /// 源图标识（含源地址、刷新版本、超分开关等），用于缓存检测结果。
  final String analysisKey;
  final Size viewportSize;
  final MangaCropViewportMode mode;
  final double minPaddingRatio;
  final int tolerance;

  static final Map<String, Future<Rect?>> _cropRectCache = {};

  static void clearCropCache() => _cropRectCache.clear();

  @override
  Future<AutoCropImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<AutoCropImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    AutoCropImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(_load(key));
  }

  Future<ImageInfo> _load(AutoCropImageProvider key) async {
    final source = await _resolveInnerImage(key.inner);
    try {
      final rect = await _cropRectFor(key, source);
      if (rect == null) return ImageInfo(image: source);
      final cropped = await _cropImage(source, rect);
      if (cropped == null) return ImageInfo(image: source);
      source.dispose();
      return ImageInfo(image: cropped);
    } catch (error, stack) {
      unawaited(_logCropError(error, stack));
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

  static Future<Rect?> _cropRectFor(
    AutoCropImageProvider key,
    ui.Image source,
  ) {
    final cacheKey =
        '${key.analysisKey}|${source.width}x${source.height}|'
        '${key.viewportSize.width.round()}x'
        '${key.viewportSize.height.round()}|${key.mode.name}|'
        '${key.minPaddingRatio}|${key.tolerance}';
    final cached = _cropRectCache[cacheKey];
    if (cached != null) return cached;
    late final Future<Rect?> future;
    future = _analyzeCropRect(key, source).catchError((
      Object error,
      StackTrace stack,
    ) {
      if (identical(_cropRectCache[cacheKey], future)) {
        _cropRectCache.remove(cacheKey);
      }
      Error.throwWithStackTrace(error, stack);
    });
    _cropRectCache[cacheKey] = future;
    if (_cropRectCache.length > 160) {
      _cropRectCache.remove(_cropRectCache.keys.first);
    }
    return future;
  }

  static Future<Rect?> _analyzeCropRect(
    AutoCropImageProvider key,
    ui.Image source,
  ) async {
    final sourceWidth = source.width;
    final sourceHeight = source.height;
    if (sourceWidth < 4 || sourceHeight < 4) return null;
    const maxDim = 512;
    final scale = math.min(1.0, maxDim / math.max(sourceWidth, sourceHeight));
    final width = math.max(1, (sourceWidth * scale).round());
    final height = math.max(1, (sourceHeight * scale).round());
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
      source,
      Rect.fromLTWH(0, 0, sourceWidth.toDouble(), sourceHeight.toDouble()),
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    final small = await picture.toImage(width, height);
    picture.dispose();
    try {
      final data = await small.toByteData();
      if (data == null) return null;
      final rgba = Uint8List.fromList(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      final bounds = await _computeBoundsInIsolate(
        rgba: rgba,
        width: width,
        height: height,
        sourceWidth: sourceWidth,
        sourceHeight: sourceHeight,
        viewportWidth: key.viewportSize.width,
        viewportHeight: key.viewportSize.height,
        mode: key.mode,
        minPaddingRatio: key.minPaddingRatio,
        tolerance: key.tolerance,
      );
      if (bounds == null) return null;
      return Rect.fromLTRB(bounds[0], bounds[1], bounds[2], bounds[3]);
    } finally {
      small.dispose();
    }
  }

  /// 独立静态方法执行 Isolate.run，确保闭包只捕获可跨 Isolate 传递的原始值，
  /// 绝不捕获含 CachedNetworkImageProvider / CacheManager 句柄的 [AutoCropImageProvider]
  /// 或 [ui.Image]（否则在线阅读会在 Isolate.run 抛出 unsendable 异常并静默回退原图）。
  static Future<List<double>?> _computeBoundsInIsolate({
    required Uint8List rgba,
    required int width,
    required int height,
    required int sourceWidth,
    required int sourceHeight,
    required double viewportWidth,
    required double viewportHeight,
    required MangaCropViewportMode mode,
    required double minPaddingRatio,
    required int tolerance,
  }) {
    return Isolate.run(
      () => computeMangaCropBounds(
        rgba: rgba,
        width: width,
        height: height,
        sourceWidth: sourceWidth,
        sourceHeight: sourceHeight,
        viewportWidth: viewportWidth,
        viewportHeight: viewportHeight,
        mode: mode,
        minPaddingRatio: minPaddingRatio,
        tolerance: tolerance,
      ),
    );
  }

  static const int _maxCroppedTextureDim = 3840;

  static Future<ui.Image?> _cropImage(ui.Image source, Rect rect) async {
    final rawWidth = rect.width.round();
    final rawHeight = rect.height.round();
    if (rawWidth < 1 || rawHeight < 1) return null;
    final maxSide = math.max(rawWidth, rawHeight);
    final scale = maxSide > _maxCroppedTextureDim
        ? _maxCroppedTextureDim / maxSide
        : 1.0;
    final width = math.max(1, (rawWidth * scale).round());
    final height = math.max(1, (rawHeight * scale).round());
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
      source,
      rect,
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(width, height);
      return image;
    } finally {
      picture.dispose();
    }
  }

  static Future<void> _logCropError(Object error, StackTrace stack) async {
    // 裁边失败只回退原图，不打断阅读；避免引入额外日志依赖。
    debugPrint('[manga_page_crop] $error');
  }

  @override
  bool operator ==(Object other) =>
      other is AutoCropImageProvider &&
      other.inner == inner &&
      other.analysisKey == analysisKey &&
      other.viewportSize == viewportSize &&
      other.mode == mode &&
      other.minPaddingRatio == minPaddingRatio &&
      other.tolerance == tolerance;

  @override
  int get hashCode => Object.hash(
    inner,
    analysisKey,
    viewportSize,
    mode,
    minPaddingRatio,
    tolerance,
  );

  @override
  String toString() => 'AutoCropImageProvider($analysisKey)';
}
