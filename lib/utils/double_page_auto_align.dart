import 'dart:math' as math;
import 'dart:typed_data';

import 'double_page_layout.dart';

/// 双页模式「首页单独显示」策略。
enum DoublePageCoverMode {
  /// 自动检测每一话的装订中缝留白、跨页连续性与首页特征。
  auto('auto'),

  /// 强制每话第一页单独成页。
  always('on'),

  /// 强制每话从第一页起两两配对。
  never('off');

  const DoublePageCoverMode(this.storageValue);

  final String storageValue;

  static DoublePageCoverMode fromStorage(String? raw, {bool? legacyBool}) {
    switch (raw?.trim().toLowerCase()) {
      case 'auto':
        return DoublePageCoverMode.auto;
      case 'on':
      case 'always':
      case 'true':
        return DoublePageCoverMode.always;
      case 'off':
      case 'never':
      case 'false':
        return DoublePageCoverMode.never;
      default:
        // 新版默认启用自动检测；若未写入新键，直接走 auto。
        return DoublePageCoverMode.auto;
    }
  }
}

/// 单页的轻量边缘特征采样（用于整章双页奇偶对齐投票）。
class DoublePageEdgeSample {
  const DoublePageEdgeSample({
    required this.leftWhiteRatio,
    required this.rightWhiteRatio,
    required this.leftMarginDepth,
    required this.rightMarginDepth,
    required this.isColor,
    required this.isWide,
    required this.leftStripLuma,
    required this.rightStripLuma,
  });

  /// 最左边缘条带（约 7% 宽度）内纯色边距（近白或纯黑页的近黑）像素占比（0..1）。
  final double leftWhiteRatio;

  /// 最右边缘条带（约 7% 宽度）内纯色边距（近白或纯黑页的近黑）像素占比（0..1）。
  final double rightWhiteRatio;

  /// 从左边缘向内扫描到首个非边距像素的平均归一化深度（0..0.14）。
  final double leftMarginDepth;

  /// 从右边缘向内扫描到首个非边距像素的平均归一化深度（0..0.14）。
  final double rightMarginDepth;

  /// 是否彩页（用于首页彩图弱先验）。
  final bool isColor;

  /// 是否横向跨页大图（宽/高 >= 1.2）。
  final bool isWide;

  /// 最左 2 列的垂直亮度轮廓（64 点），用于跨页中缝连续性检测。
  final Uint8List leftStripLuma;

  /// 最右 2 列的垂直亮度轮廓（64 点），用于跨页中缝连续性检测。
  final Uint8List rightStripLuma;

  /// 有符号留白偏向：
  /// - `> 0` 表示左侧留白更宽/更白（右到左阅读时偏向右页，中缝在左）；
  /// - `< 0` 表示右侧留白更宽/更白（右到左阅读时偏向左页，中缝在右）。
  double get marginBias =>
      (leftMarginDepth - rightMarginDepth) * 6.0 +
      (leftWhiteRatio - rightWhiteRatio);

  /// 从已解码的 RGBA 字节（建议已降采样到 ~96x128）提取边缘特征。
  static DoublePageEdgeSample fromRgba(
    Uint8List rgba,
    int width,
    int height, {
    int? naturalWidth,
    int? naturalHeight,
  }) {
    final nw = naturalWidth ?? width;
    final nh = naturalHeight ?? height;
    final isWide =
        nw > 0 && nh > 0 && (nw / nh) >= DoublePageLayout.wideAspectThreshold;
    if (width < 8 || height < 8 || rgba.length < width * height * 4) {
      return DoublePageEdgeSample(
        leftWhiteRatio: 0,
        rightWhiteRatio: 0,
        leftMarginDepth: 0,
        rightMarginDepth: 0,
        isColor: false,
        isWide: isWide,
        leftStripLuma: Uint8List(64),
        rightStripLuma: Uint8List(64),
      );
    }

    const whiteLumaThreshold = 236;
    const blackLumaThreshold = 28;
    const maxDepthRatio = 0.14;
    final stripWidth = math.max(2, (width * 0.07).round());
    final maxScan = math.max(stripWidth, (width * maxDepthRatio).round());
    final yStart = (height * 0.06).floor();
    final yEnd = math.max(yStart + 1, (height * 0.94).ceil());
    final rowCount = yEnd - yStart;

    int lumaAt(int x, int y) {
      final o = (y * width + x) * 4;
      final r = rgba[o];
      final g = rgba[o + 1];
      final b = rgba[o + 2];
      return (r * 77 + g * 150 + b * 29) >> 8;
    }

    var leftWhiteCount = 0;
    var rightWhiteCount = 0;
    var leftBlackCount = 0;
    var rightBlackCount = 0;
    var leftEdgeWhiteRows = 0;
    var rightEdgeWhiteRows = 0;
    var leftEdgeBlackRows = 0;
    var rightEdgeBlackRows = 0;
    final stripTotal = rowCount * stripWidth;
    var leftWhiteDepthSum = 0.0;
    var rightWhiteDepthSum = 0.0;
    var leftBlackDepthSum = 0.0;
    var rightBlackDepthSum = 0.0;

    for (var y = yStart; y < yEnd; y++) {
      // 左侧条带白度/黑度 + 向内深度
      var leftWhiteDepth = maxScan;
      var leftBlackDepth = maxScan;
      var leftEdgeIsWhite = false;
      var leftEdgeIsBlack = false;
      for (var dx = 0; dx < maxScan; dx++) {
        final luma = lumaAt(dx, y);
        final isWhite = luma >= whiteLumaThreshold;
        final isBlack = luma <= blackLumaThreshold;
        if (dx < 2) {
          if (isWhite) leftEdgeIsWhite = true;
          if (isBlack) leftEdgeIsBlack = true;
        }
        if (dx < stripWidth) {
          if (isWhite) leftWhiteCount++;
          if (isBlack) leftBlackCount++;
        }
        if (leftWhiteDepth == maxScan && !isWhite) {
          leftWhiteDepth = dx;
        }
        if (leftBlackDepth == maxScan && !isBlack) {
          leftBlackDepth = dx;
        }
      }
      if (leftEdgeIsWhite) leftEdgeWhiteRows++;
      if (leftEdgeIsBlack) leftEdgeBlackRows++;
      leftWhiteDepthSum += leftWhiteDepth / width;
      leftBlackDepthSum += leftBlackDepth / width;

      // 右侧条带白度/黑度 + 向内深度
      var rightWhiteDepth = maxScan;
      var rightBlackDepth = maxScan;
      var rightEdgeIsWhite = false;
      var rightEdgeIsBlack = false;
      for (var dx = 0; dx < maxScan; dx++) {
        final x = width - 1 - dx;
        final luma = lumaAt(x, y);
        final isWhite = luma >= whiteLumaThreshold;
        final isBlack = luma <= blackLumaThreshold;
        if (dx < 2) {
          if (isWhite) rightEdgeIsWhite = true;
          if (isBlack) rightEdgeIsBlack = true;
        }
        if (dx < stripWidth) {
          if (isWhite) rightWhiteCount++;
          if (isBlack) rightBlackCount++;
        }
        if (rightWhiteDepth == maxScan && !isWhite) {
          rightWhiteDepth = dx;
        }
        if (rightBlackDepth == maxScan && !isBlack) {
          rightBlackDepth = dx;
        }
      }
      if (rightEdgeIsWhite) rightEdgeWhiteRows++;
      if (rightEdgeIsBlack) rightEdgeBlackRows++;
      rightWhiteDepthSum += rightWhiteDepth / width;
      rightBlackDepthSum += rightBlackDepth / width;
    }

    final leftWhiteRatio = stripTotal > 0 ? leftWhiteCount / stripTotal : 0.0;
    final rightWhiteRatio = stripTotal > 0 ? rightWhiteCount / stripTotal : 0.0;
    final leftBlackRatio = stripTotal > 0 ? leftBlackCount / stripTotal : 0.0;
    final rightBlackRatio = stripTotal > 0 ? rightBlackCount / stripTotal : 0.0;
    final leftWhiteDepth = rowCount > 0 ? leftWhiteDepthSum / rowCount : 0.0;
    final rightWhiteDepth = rowCount > 0 ? rightWhiteDepthSum / rowCount : 0.0;
    final leftBlackDepth = rowCount > 0 ? leftBlackDepthSum / rowCount : 0.0;
    final rightBlackDepth = rowCount > 0 ? rightBlackDepthSum / rowCount : 0.0;
    final leftEdgeWhite = rowCount > 0 ? leftEdgeWhiteRows / rowCount : 0.0;
    final rightEdgeWhite = rowCount > 0 ? rightEdgeWhiteRows / rowCount : 0.0;
    final leftEdgeBlack = rowCount > 0 ? leftEdgeBlackRows / rowCount : 0.0;
    final rightEdgeBlack = rowCount > 0 ? rightEdgeBlackRows / rowCount : 0.0;

    // 兼容回忆/夜戏等纯黑背景漫画页：若存在纵向贯通的纯黑边距且页面不是白边页，
    // 按黑边度量装订边距，避免把纯黑装订边误判为画面、把画面侧白缝误判为边距。
    final hasStrongWhiteMargin =
        (leftEdgeWhite >= 0.85 && leftWhiteRatio >= 0.72) ||
        (rightEdgeWhite >= 0.85 && rightWhiteRatio >= 0.72);
    final hasStrongBlackMargin =
        (leftEdgeBlack >= 0.85 && leftBlackRatio >= 0.70) ||
        (rightEdgeBlack >= 0.85 && rightBlackRatio >= 0.70);

    var useBlackMargin = false;
    if (hasStrongBlackMargin) {
      if (!hasStrongWhiteMargin) {
        useBlackMargin = true;
      } else {
        // 一侧强白边、另一侧强黑边时，用上下 4% 边带底色裁决该页主背景。
        final tbHeight = math.max(1, (height * 0.04).round());
        final tbStepX = math.max(1, width ~/ 24);
        var tbBlack = 0;
        var tbWhite = 0;
        for (var y = 0; y < tbHeight; y++) {
          for (var x = 0; x < width; x += tbStepX) {
            final lt = lumaAt(x, y);
            if (lt <= blackLumaThreshold) tbBlack++;
            if (lt >= whiteLumaThreshold) tbWhite++;
            final lb = lumaAt(x, height - 1 - y);
            if (lb <= blackLumaThreshold) tbBlack++;
            if (lb >= whiteLumaThreshold) tbWhite++;
          }
        }
        useBlackMargin = tbBlack > tbWhite;
      }
    }

    final effectiveLeftRatio = useBlackMargin ? leftBlackRatio : leftWhiteRatio;
    final effectiveRightRatio = useBlackMargin
        ? rightBlackRatio
        : rightWhiteRatio;
    final effectiveLeftDepth = useBlackMargin ? leftBlackDepth : leftWhiteDepth;
    final effectiveRightDepth = useBlackMargin
        ? rightBlackDepth
        : rightWhiteDepth;

    // 抽样判断彩页（高饱和像素占比 >= 8%）
    var colorPixels = 0;
    var colorSamples = 0;
    final stepX = math.max(1, width ~/ 24);
    final stepY = math.max(1, height ~/ 32);
    for (var y = yStart; y < yEnd; y += stepY) {
      for (var x = 0; x < width; x += stepX) {
        final o = (y * width + x) * 4;
        final r = rgba[o];
        final g = rgba[o + 1];
        final b = rgba[o + 2];
        final maxC = math.max(r, math.max(g, b));
        final minC = math.min(r, math.min(g, b));
        if (maxC - minC > 28) colorPixels++;
        colorSamples++;
      }
    }

    // 64 点中缝边缘亮度轮廓（最左/最右 2 列均值）
    const profileLen = 64;
    final leftProfile = Uint8List(profileLen);
    final rightProfile = Uint8List(profileLen);
    for (var i = 0; i < profileLen; i++) {
      final y = (yStart + (i * (rowCount - 1)) ~/ (profileLen - 1)).clamp(
        0,
        height - 1,
      );
      leftProfile[i] = (lumaAt(0, y) + lumaAt(1, y)) >> 1;
      rightProfile[i] = (lumaAt(width - 1, y) + lumaAt(width - 2, y)) >> 1;
    }

    return DoublePageEdgeSample(
      leftWhiteRatio: effectiveLeftRatio,
      rightWhiteRatio: effectiveRightRatio,
      leftMarginDepth: effectiveLeftDepth,
      rightMarginDepth: effectiveRightDepth,
      isColor: colorSamples > 0 && (colorPixels / colorSamples) >= 0.08,
      isWide: isWide,
      leftStripLuma: leftProfile,
      rightStripLuma: rightProfile,
    );
  }
}

/// 自动奇偶对齐评估结果。
class DoublePageAutoAlignResult {
  const DoublePageAutoAlignResult({
    required this.coverAlone,
    required this.confidence,
    required this.decided,
    required this.scoreTrue,
    required this.scoreFalse,
  });

  /// 推荐的「首页单独显示」开关值。
  final bool coverAlone;

  /// 胜出方案与另一方案的得分差（绝对值越大越确信）。
  final double confidence;

  /// 是否达到高置信度阈值（未达到时保持默认，不乱切换）。
  final bool decided;

  final double scoreTrue;
  final double scoreFalse;
}

/// 基于三信号多页投票的双页奇偶自动对齐算法。
class DoublePageAutoAlign {
  DoublePageAutoAlign._();

  /// 每章最多采样页数上限（仅作安全上限；一旦高置信判定即刻锁定停止采样）。
  static const int maxSamplePages = 64;

  /// 至少需要的有效采样页数（单页留白或跨页中缝累计）。
  static const int minSamplesToDecide = 2;

  /// 单页被视为“有明确留白偏向”的最小 |marginBias|，避免满出血/对称页稀释有效信号。
  static const double minInformativeMarginBias = 0.14;

  /// 判定锁定所需的最小置信分差。
  static const double minConfidence = 0.35;

  /// 将章节按横向跨页大图拆分成若干连续非宽图段落（只返回长度 >= 2 的可成对段落）。
  static List<({int start, int end})> pairableSegments({
    required int pageCount,
    Set<int> widePageIndices = const {},
  }) {
    final segments = <({int start, int end})>[];
    var i = 0;
    while (i < pageCount) {
      if (widePageIndices.contains(i)) {
        i++;
        continue;
      }
      final start = i;
      while (i < pageCount && !widePageIndices.contains(i)) {
        i++;
      }
      if (i - start >= 2) {
        segments.add((start: start, end: i));
      }
    }
    return segments;
  }

  /// 对整章中每个被横向大图隔开的连续非宽图段落分别评估奇偶对齐。
  ///
  /// 返回 `{segmentStart: result}`，其中 `result.coverAlone == true` 表示该段落首图
  /// `segmentStart` 应单独成页（例如第 1 页单页 + 第 2 页原生宽图时，自动顺延到第 3 页单页）。
  static Map<int, DoublePageAutoAlignResult> evaluateSegments(
    Map<int, DoublePageEdgeSample> samples, {
    required bool rtl,
    required int pageCount,
    Set<int> widePageIndices = const {},
    bool defaultFirstSegmentAlone = true,
  }) {
    final allWide = <int>{...widePageIndices};
    for (final entry in samples.entries) {
      if (entry.value.isWide) allWide.add(entry.key);
    }
    final segments = pairableSegments(
      pageCount: pageCount,
      widePageIndices: allWide,
    );
    final results = <int, DoublePageAutoAlignResult>{};
    for (var sIdx = 0; sIdx < segments.length; sIdx++) {
      final seg = segments[sIdx];
      final localSamples = <int, DoublePageEdgeSample>{};
      for (final entry in samples.entries) {
        if (entry.key >= seg.start && entry.key < seg.end) {
          localSamples[entry.key - seg.start] = entry.value;
        }
      }
      if (localSamples.length < minSamplesToDecide) continue;
      final segDefault = sIdx == 0 ? defaultFirstSegmentAlone : false;
      results[seg.start] = evaluate(
        localSamples,
        rtl: rtl,
        pageCount: seg.end - seg.start,
        defaultCoverAlone: segDefault,
      );
    }
    return results;
  }

  static DoublePageAutoAlignResult evaluate(
    Map<int, DoublePageEdgeSample> samples, {
    required bool rtl,
    required int pageCount,
    Set<int> widePageIndices = const {},
    bool defaultCoverAlone = true,
  }) {
    if (pageCount < 2 || samples.length < minSamplesToDecide) {
      return DoublePageAutoAlignResult(
        coverAlone: defaultCoverAlone,
        confidence: 0,
        decided: false,
        scoreTrue: 0,
        scoreFalse: 0,
      );
    }

    var maxSampledIndex = 0;
    for (final idx in samples.keys) {
      if (idx > maxSampledIndex) maxSampledIndex = idx;
    }
    final limit = math.min(
      pageCount,
      math.max(maxSampledIndex + 1, minSamplesToDecide),
    );
    final resFalse = _scoreCandidate(
      samples,
      limit: limit,
      coverAlone: false,
      rtl: rtl,
      widePageIndices: widePageIndices,
    );
    final resTrue = _scoreCandidate(
      samples,
      limit: limit,
      coverAlone: true,
      rtl: rtl,
      widePageIndices: widePageIndices,
    );

    final maxInformative = math.max(
      resTrue.informativeCount,
      resFalse.informativeCount,
    );
    // 两侧使用相同的稳定度缩放因子，避免纯因配对数量差 1 造成人为偏置。
    final stability = math.min(1.0, maxInformative / 3.0);
    final scoreFalse = resFalse.meanScore * stability;
    var scoreTrue = resTrue.meanScore * stability;

    // 弱先验：第 0 页为彩页而第 1~3 页至少有 2 页为黑白页时，仅作轻量平局加权
    // （+0.12 远低于 minConfidence=0.35，绝不会在缺乏留白/中缝证据时单独误锁）。
    final p0 = samples[0];
    if (p0 != null && !p0.isWide && p0.isColor) {
      var grayFollows = 0;
      for (var i = 1; i <= 3 && i < limit; i++) {
        final pi = samples[i];
        if (pi != null && !pi.isWide && !pi.isColor) {
          grayFollows++;
        }
      }
      if (grayFollows >= 2) {
        scoreTrue += 0.12;
      }
    }

    final diff = scoreTrue - scoreFalse;
    final confidence = diff.abs();
    if (maxInformative < 2 || confidence < minConfidence) {
      return DoublePageAutoAlignResult(
        coverAlone: defaultCoverAlone,
        confidence: confidence,
        decided: false,
        scoreTrue: scoreTrue,
        scoreFalse: scoreFalse,
      );
    }
    return DoublePageAutoAlignResult(
      coverAlone: diff > 0,
      confidence: confidence,
      decided: true,
      scoreTrue: scoreTrue,
      scoreFalse: scoreFalse,
    );
  }

  static ({double meanScore, int informativeCount}) _scoreCandidate(
    Map<int, DoublePageEdgeSample> samples, {
    required int limit,
    required bool coverAlone,
    required bool rtl,
    required Set<int> widePageIndices,
  }) {
    bool isWideAt(int index) {
      if (widePageIndices.contains(index)) return true;
      final s = samples[index];
      return s != null && s.isWide;
    }

    final pairs = <(int, int)>[];
    var i = 0;
    while (i < limit) {
      if ((coverAlone && i == 0) || isWideAt(i)) {
        i++;
        continue;
      }
      final next = i + 1;
      if (next < limit) {
        if (isWideAt(next)) {
          i++;
          continue;
        }
        pairs.add((i, next));
        i += 2;
      } else {
        i++;
      }
    }

    if (pairs.isEmpty) return (meanScore: 0, informativeCount: 0);

    // RTL 时 [first, second] 呈现为 [左=second, 右=first]：
    //   first 在右 -> 中缝在其左侧 -> 期望 marginBias > 0
    //   second 在左 -> 中缝在其右侧 -> 期望 marginBias < 0
    // LTR 时相反。
    final sign = rtl ? 1.0 : -1.0;
    var total = 0.0;
    var informative = 0;

    for (final (first, second) in pairs) {
      final sf = samples[first];
      final ss = samples[second];

      // 信号 1：单页装订中缝留白方向投票（仅统计留白偏向明显的页面，不被满出血/彩页稀释）
      if (sf != null && !sf.isWide) {
        final v = sign * sf.marginBias;
        if (v.abs() >= minInformativeMarginBias) {
          total += v;
          informative++;
        }
      }
      if (ss != null && !ss.isWide) {
        final v = -sign * ss.marginBias;
        if (v.abs() >= minInformativeMarginBias) {
          total += v;
          informative++;
        }
      }

      // 信号 2：满出血跨页中缝连续性（仅当两侧内边都非纯白且具备实际画面明暗起伏时计入，
      // 避免把纯色边或白边误当连续跨页画面）
      if (sf != null && ss != null && !sf.isWide && !ss.isWide) {
        final firstInnerWhite = rtl ? sf.leftWhiteRatio : sf.rightWhiteRatio;
        final secondInnerWhite = rtl ? ss.rightWhiteRatio : ss.leftWhiteRatio;
        if (firstInnerWhite < 0.72 && secondInnerWhite < 0.72) {
          final stripA = rtl ? sf.leftStripLuma : sf.rightStripLuma;
          final stripB = rtl ? ss.rightStripLuma : ss.leftStripLuma;
          if (_stripContrast(stripA) >= 18 && _stripContrast(stripB) >= 18) {
            final seamDiff = _stripMeanDiff(stripA, stripB);
            if (seamDiff < 24.0) {
              total += ((24.0 - seamDiff) / 24.0) * 1.1;
              informative++;
            }
          }
        }
      }
    }

    if (informative == 0) return (meanScore: 0, informativeCount: 0);
    return (
      meanScore: total / informative,
      informativeCount: informative,
    );
  }

  static int _stripContrast(Uint8List strip) {
    if (strip.isEmpty) return 0;
    var minV = 255;
    var maxV = 0;
    for (final v in strip) {
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }
    return maxV - minV;
  }

  static double _stripMeanDiff(Uint8List a, Uint8List b) {
    final len = math.min(a.length, b.length);
    if (len == 0) return 255.0;
    var sum = 0;
    for (var i = 0; i < len; i++) {
      sum += (a[i] - b[i]).abs();
    }
    return sum / len;
  }
}
