import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/utils/double_page_auto_align.dart';
import 'package:luobo_read/utils/double_page_layout.dart';

/// 构造一张合成 RGBA 页面：默认深灰底，可在左侧或右侧铺设指定宽度的白色或黑色边距。
Uint8List _makeSyntheticPage({
  int width = 96,
  int height = 128,
  int leftWhitePx = 0,
  int rightWhitePx = 0,
  int leftBlackPx = 0,
  int rightBlackPx = 0,
  int? topBottomBorderLuma,
  bool color = false,
  int baseLuma = 90,
  Uint8List? leftEdgeLuma,
  Uint8List? rightEdgeLuma,
}) {
  final rgba = Uint8List(width * height * 4);
  final tbH = (height * 0.05).round();
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final o = (y * width + x) * 4;
      int r;
      int g;
      int b;
      if (topBottomBorderLuma != null && (y < tbH || y >= height - tbH)) {
        r = topBottomBorderLuma;
        g = topBottomBorderLuma;
        b = topBottomBorderLuma;
      } else if (x < leftBlackPx || x >= width - rightBlackPx) {
        r = 6;
        g = 6;
        b = 6;
      } else if (x < leftWhitePx || x >= width - rightWhitePx) {
        r = 252;
        g = 252;
        b = 252;
      } else if (x < 2 && leftEdgeLuma != null) {
        final v = leftEdgeLuma[(y * leftEdgeLuma.length ~/ height).clamp(0, leftEdgeLuma.length - 1)];
        r = v;
        g = v;
        b = v;
      } else if (x >= width - 2 && rightEdgeLuma != null) {
        final v = rightEdgeLuma[(y * rightEdgeLuma.length ~/ height).clamp(0, rightEdgeLuma.length - 1)];
        r = v;
        g = v;
        b = v;
      } else if (color) {
        r = 220;
        g = 90;
        b = 60;
      } else {
        r = baseLuma;
        g = baseLuma;
        b = baseLuma;
      }
      rgba[o] = r;
      rgba[o + 1] = g;
      rgba[o + 2] = b;
      rgba[o + 3] = 255;
    }
  }
  return rgba;
}

DoublePageEdgeSample _sampleFrom({
  int leftWhitePx = 0,
  int rightWhitePx = 0,
  int leftBlackPx = 0,
  int rightBlackPx = 0,
  int? topBottomBorderLuma,
  bool color = false,
  int naturalWidth = 900,
  int naturalHeight = 1280,
  Uint8List? leftEdgeLuma,
  Uint8List? rightEdgeLuma,
}) {
  final rgba = _makeSyntheticPage(
    leftWhitePx: leftWhitePx,
    rightWhitePx: rightWhitePx,
    leftBlackPx: leftBlackPx,
    rightBlackPx: rightBlackPx,
    topBottomBorderLuma: topBottomBorderLuma,
    color: color,
    leftEdgeLuma: leftEdgeLuma,
    rightEdgeLuma: rightEdgeLuma,
  );
  return DoublePageEdgeSample.fromRgba(
    rgba,
    96,
    128,
    naturalWidth: naturalWidth,
    naturalHeight: naturalHeight,
  );
}

void main() {
  group('DoublePageCoverMode', () {
    test('fromStorage parses values and defaults to auto', () {
      expect(DoublePageCoverMode.fromStorage('auto'), DoublePageCoverMode.auto);
      expect(DoublePageCoverMode.fromStorage('on'), DoublePageCoverMode.always);
      expect(DoublePageCoverMode.fromStorage('always'), DoublePageCoverMode.always);
      expect(DoublePageCoverMode.fromStorage('off'), DoublePageCoverMode.never);
      expect(DoublePageCoverMode.fromStorage('never'), DoublePageCoverMode.never);
      expect(DoublePageCoverMode.fromStorage(null), DoublePageCoverMode.auto);
      expect(DoublePageCoverMode.fromStorage('unknown'), DoublePageCoverMode.auto);
    });
  });

  group('DoublePageAutoAlign', () {
    test('RTL detects coverAlone = true when page 0 is cover and pairs (1,2), (3,4) have inner gutter margins', () {
      // RTL: pair (first, second) -> right = first (gutter on LEFT), left = second (gutter on RIGHT).
      final samples = <int, DoublePageEdgeSample>{
        0: _sampleFrom(leftWhitePx: 2, rightWhitePx: 2, color: true),
        1: _sampleFrom(leftWhitePx: 11, rightWhitePx: 2), // 右页：左侧留白宽
        2: _sampleFrom(leftWhitePx: 2, rightWhitePx: 11), // 左页：右侧留白宽
        3: _sampleFrom(leftWhitePx: 11, rightWhitePx: 2),
        4: _sampleFrom(leftWhitePx: 2, rightWhitePx: 11),
        5: _sampleFrom(leftWhitePx: 11, rightWhitePx: 2),
      };

      final result = DoublePageAutoAlign.evaluate(
        samples,
        rtl: true,
        pageCount: 20,
      );

      expect(result.decided, isTrue);
      expect(result.coverAlone, isTrue);
      expect(result.scoreTrue, greaterThan(result.scoreFalse));
      expect(result.confidence, greaterThanOrEqualTo(DoublePageAutoAlign.minConfidence));
    });

    test('RTL detects coverAlone = false when page 0 starts a regular spread (0,1), (2,3), (4,5)', () {
      // RTL: pair (0,1) -> 0 on right (left gutter), 1 on left (right gutter).
      final samples = <int, DoublePageEdgeSample>{
        0: _sampleFrom(leftWhitePx: 11, rightWhitePx: 2),
        1: _sampleFrom(leftWhitePx: 2, rightWhitePx: 11),
        2: _sampleFrom(leftWhitePx: 11, rightWhitePx: 2),
        3: _sampleFrom(leftWhitePx: 2, rightWhitePx: 11),
        4: _sampleFrom(leftWhitePx: 11, rightWhitePx: 2),
        5: _sampleFrom(leftWhitePx: 2, rightWhitePx: 11),
      };

      final result = DoublePageAutoAlign.evaluate(
        samples,
        rtl: true,
        pageCount: 20,
      );

      expect(result.decided, isTrue);
      expect(result.coverAlone, isFalse);
      expect(result.scoreFalse, greaterThan(result.scoreTrue));
    });

    test('LTR detects mirrored gutter polarity accurately', () {
      // LTR: pair (first, second) -> left = first (gutter on RIGHT), right = second (gutter on LEFT).
      final samples = <int, DoublePageEdgeSample>{
        0: _sampleFrom(leftWhitePx: 2, rightWhitePx: 2),
        1: _sampleFrom(leftWhitePx: 2, rightWhitePx: 11), // 左页：右侧留白宽
        2: _sampleFrom(leftWhitePx: 11, rightWhitePx: 2), // 右页：左侧留白宽
        3: _sampleFrom(leftWhitePx: 2, rightWhitePx: 11),
        4: _sampleFrom(leftWhitePx: 11, rightWhitePx: 2),
      };

      final result = DoublePageAutoAlign.evaluate(
        samples,
        rtl: false,
        pageCount: 16,
      );

      expect(result.decided, isTrue);
      expect(result.coverAlone, isTrue);
    });

    test('Full-bleed split-spread seam continuity resolves parity when white margins are absent', () {
      final seamA = Uint8List.fromList(List<int>.generate(64, (i) => (i * 3 + 20) % 200));
      final seamB = Uint8List.fromList(List<int>.generate(64, (i) => ((63 - i) * 3 + 15) % 200));
      final outer0 = Uint8List.fromList(List<int>.generate(64, (i) => 20));
      final outer1 = Uint8List.fromList(List<int>.generate(64, (i) => 180));
      final outer2 = Uint8List.fromList(List<int>.generate(64, (i) => 45));
      final outer3 = Uint8List.fromList(List<int>.generate(64, (i) => 210));

      // RTL with coverAlone = false: pair (0,1) matches 0.left == 1.right == seamA;
      // pair (2,3) matches 2.left == 3.right == seamB. Outer edges are distinct.
      final samples = <int, DoublePageEdgeSample>{
        0: _sampleFrom(leftEdgeLuma: seamA, rightEdgeLuma: outer0),
        1: _sampleFrom(leftEdgeLuma: outer1, rightEdgeLuma: seamA),
        2: _sampleFrom(leftEdgeLuma: seamB, rightEdgeLuma: outer2),
        3: _sampleFrom(leftEdgeLuma: outer3, rightEdgeLuma: seamB),
      };

      final result = DoublePageAutoAlign.evaluate(
        samples,
        rtl: true,
        pageCount: 12,
      );

      expect(result.decided, isTrue);
      expect(result.coverAlone, isFalse);
      expect(result.scoreFalse, greaterThan(result.scoreTrue));
    });

    test('Ambiguous neutral pages stay undecided and preserve defaultCoverAlone', () {
      final samples = <int, DoublePageEdgeSample>{
        0: _sampleFrom(leftWhitePx: 4, rightWhitePx: 4),
        1: _sampleFrom(leftWhitePx: 4, rightWhitePx: 4),
        2: _sampleFrom(leftWhitePx: 4, rightWhitePx: 4),
        3: _sampleFrom(leftWhitePx: 4, rightWhitePx: 4),
      };

      final result = DoublePageAutoAlign.evaluate(
        samples,
        rtl: true,
        pageCount: 12,
      );

      expect(result.decided, isFalse);
      expect(result.coverAlone, isTrue);
    });

    test('Color/full-bleed intro pages do not lock falsely; later B&W pages resolve parity accurately', () {
      // 前 6 页为彩页封面 + 全出血无白边彩扉，不能靠弱先验提前误锁。
      final samples = <int, DoublePageEdgeSample>{
        0: _sampleFrom(color: true),
        1: _sampleFrom(),
        2: _sampleFrom(),
        3: _sampleFrom(),
        4: _sampleFrom(),
        5: _sampleFrom(),
      };

      final early = DoublePageAutoAlign.evaluate(
        samples,
        rtl: true,
        pageCount: 36,
      );
      expect(early.decided, isFalse);

      // 翻到第 6、7 页出现常规黑白页装订中缝（RTL 下 (6,7) 成对 -> coverAlone=false）。
      samples[6] = _sampleFrom(leftWhitePx: 10, rightWhitePx: 1);
      samples[7] = _sampleFrom(leftWhitePx: 1, rightWhitePx: 10);

      final later = DoublePageAutoAlign.evaluate(
        samples,
        rtl: true,
        pageCount: 36,
      );
      expect(later.decided, isTrue);
      expect(later.coverAlone, isFalse);
    });

    test('Late-chapter samples alone (e.g. pages 34-35) resolve parity and respect widePageIndices', () {
      // 无宽图时：RTL 下 (34,35) 成对 -> 34 在右(左白)、35 在左(右白) => coverAlone=false。
      final lateSamples = <int, DoublePageEdgeSample>{
        34: _sampleFrom(leftWhitePx: 10, rightWhitePx: 1),
        35: _sampleFrom(leftWhitePx: 1, rightWhitePx: 10),
      };

      final noWide = DoublePageAutoAlign.evaluate(
        lateSamples,
        rtl: true,
        pageCount: 36,
      );
      expect(noWide.decided, isTrue);
      expect(noWide.coverAlone, isFalse);

      // 若前面第 2 页为横向跨页大图，则第 2 页之后的奇偶已被宽图重置，
      // 34~35 页与首页单页无关，算法应保持 undecided 而不乱改首页设置。
      final withWide = DoublePageAutoAlign.evaluate(
        lateSamples,
        rtl: true,
        pageCount: 36,
        widePageIndices: const {2},
      );
      expect(withWide.decided, isFalse);
    });

    test('RTL detects coverAlone = true when pages 2..5 have solid black margins', () {
      // 第 1 页（idx 0）为白底右装订边，第 2~5 页（idx 1..4）为回忆/黑底黑边页，
      // 且画面侧可能带少量白缝（2px）；算法应识别黑边并正确判定首页单页。
      final samples = <int, DoublePageEdgeSample>{
        0: _sampleFrom(leftWhitePx: 1, rightWhitePx: 10), // 扉页：右侧白边
        1: _sampleFrom(leftBlackPx: 10, rightWhitePx: 2), // 第 2 页（右页）：左侧黑边
        2: _sampleFrom(leftWhitePx: 2, rightBlackPx: 10), // 第 3 页（左页）：右侧黑边
        3: _sampleFrom(leftBlackPx: 10, rightWhitePx: 2), // 第 4 页（右页）：左侧黑边
        4: _sampleFrom(leftWhitePx: 2, rightBlackPx: 10), // 第 5 页（左页）：右侧黑边
      };

      expect(samples[1]!.marginBias, greaterThan(0.5));
      expect(samples[2]!.marginBias, lessThan(-0.5));

      final result = DoublePageAutoAlign.evaluate(
        samples,
        rtl: true,
        pageCount: 20,
        defaultCoverAlone: false,
      );

      expect(result.decided, isTrue);
      expect(result.coverAlone, isTrue);
      expect(result.scoreTrue, greaterThan(result.scoreFalse));
    });

    test('Top/bottom background tie-breaks when one edge is solid white and the other is solid black', () {
      // 白底页：右侧白边 + 左侧通高黑底分镜 -> 上下边带为白色，应按白边判向（marginBias < 0）。
      final whiteBgPage = _sampleFrom(
        leftBlackPx: 12,
        rightWhitePx: 9,
        topBottomBorderLuma: 252,
      );
      expect(whiteBgPage.marginBias, lessThan(-0.5));

      // 黑底页：左侧黑边 + 右侧通高白底区域 -> 上下边带为黑色，应按黑边判向（marginBias > 0）。
      final blackBgPage = _sampleFrom(
        leftBlackPx: 9,
        rightWhitePx: 12,
        topBottomBorderLuma: 6,
      );
      expect(blackBgPage.marginBias, greaterThan(0.5));
    });
  });

  group('DoublePageLayout per-chapter coverAlone overrides', () {
    test('supports different coverAlone per chapter', () {
      final layout = DoublePageLayout.fromPageCounts(
        const [5, 4],
        chapterCoverAloneOverrides: const {0: true, 1: false},
      );

      expect(layout.isCoverAloneForChapter(0), isTrue);
      expect(layout.isCoverAloneForChapter(1), isFalse);

      // Chapter 0 (5 pages, coverAlone=true): [0], [1,2], [3,4] -> 3 spreads
      // Chapter 1 (4 pages, coverAlone=false): [0,1], [2,3] -> 2 spreads
      expect(layout.spreadCount, 5);
      expect(layout.pagesInSpread(0), [(chapterIndex: 0, imageIndex: 0)]);
      expect(layout.pagesInSpread(1), [
        (chapterIndex: 0, imageIndex: 1),
        (chapterIndex: 0, imageIndex: 2),
      ]);
      expect(layout.pagesInSpread(3), [
        (chapterIndex: 1, imageIndex: 0),
        (chapterIndex: 1, imageIndex: 1),
      ]);
      expect(layout.pagesInSpread(4), [
        (chapterIndex: 1, imageIndex: 2),
        (chapterIndex: 1, imageIndex: 3),
      ]);
    });

    test('cascades coverAlone to first pairable segment when page 1 is a wide spread', () {
      // 第 0 页单页，第 1 页为原生跨页大图，第 2~6 页为常规单页。
      final layoutOn = DoublePageLayout.fromPageCounts(
        const [7],
        widePages: const {(0, 1)},
      );
      expect(layoutOn.isLeadingSoloPage(0, 2), isTrue);
      expect(layoutOn.spreadCount, 5);
      expect(layoutOn.pagesInSpread(0), [(chapterIndex: 0, imageIndex: 0)]);
      expect(layoutOn.pagesInSpread(1), [(chapterIndex: 0, imageIndex: 1)]);
      expect(layoutOn.pagesInSpread(2), [(chapterIndex: 0, imageIndex: 2)]);
      expect(layoutOn.pagesInSpread(3), [
        (chapterIndex: 0, imageIndex: 3),
        (chapterIndex: 0, imageIndex: 4),
      ]);
      expect(layoutOn.pagesInSpread(4), [
        (chapterIndex: 0, imageIndex: 5),
        (chapterIndex: 0, imageIndex: 6),
      ]);

      final layoutOff = DoublePageLayout.fromPageCounts(
        const [7],
        coverAlone: false,
        widePages: const {(0, 1)},
      );
      expect(layoutOff.spreadCount, 5);
      expect(layoutOff.pagesInSpread(2), [
        (chapterIndex: 0, imageIndex: 2),
        (chapterIndex: 0, imageIndex: 3),
      ]);
      expect(layoutOff.pagesInSpread(3), [
        (chapterIndex: 0, imageIndex: 4),
        (chapterIndex: 0, imageIndex: 5),
      ]);
      expect(layoutOff.pagesInSpread(4), [(chapterIndex: 0, imageIndex: 6)]);
    });

    test('evaluateSegments detects solo page 2 after wide page 1 in RTL manga', () {
      // 第 0 页单页，第 1 页宽图，第 2 页应单独成页，(3,4)、(5,6) 才是真正装订跨页。
      final samples = <int, DoublePageEdgeSample>{
        0: _sampleFrom(color: true),
        1: _sampleFrom(naturalWidth: 1800),
        2: _sampleFrom(leftWhitePx: 1, rightWhitePx: 10),
        3: _sampleFrom(leftWhitePx: 10, rightWhitePx: 1), // 右页：左侧中缝白边
        4: _sampleFrom(leftWhitePx: 1, rightWhitePx: 10), // 左页：右侧中缝白边
        5: _sampleFrom(leftWhitePx: 10, rightWhitePx: 1),
        6: _sampleFrom(leftWhitePx: 1, rightWhitePx: 10),
      };

      final segResults = DoublePageAutoAlign.evaluateSegments(
        samples,
        rtl: true,
        pageCount: 36,
        widePageIndices: const {1},
      );

      expect(segResults.containsKey(2), isTrue);
      expect(segResults[2]!.decided, isTrue);
      expect(segResults[2]!.coverAlone, isTrue);
    });
  });
}
