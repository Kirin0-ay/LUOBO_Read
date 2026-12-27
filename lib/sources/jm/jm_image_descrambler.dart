import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'jm_crypto.dart';

/// JMComic 漫画章节图片反混淆（切片重组）算法。
///
/// 根据章节 ID 与图片文件名（不含扩展名）计算水平切片段数，将倒序切片
/// 按原始顺序拼回完整图像；适合放在 `Isolate.run` 中执行。
class JmImageDescrambler {
  JmImageDescrambler._();

  static const int defaultScrambleId = 220980;
  static const int scrambleThreshold268850 = 268850;
  static const int scrambleThreshold421926 = 421926;

  static final RegExp _photoPathRegex = RegExp(
    r'/media/photos/(\d+)/([^/?#]+)$',
    caseSensitive: false,
  );

  /// 解析 JMComic 章节图片 URL 中的 `(photoId, filenameWithoutExt, ext)`。
  ///
  /// 非 JM 章节图片 URL 返回 null。
  static ({int photoId, String nameWithoutExt, String ext})? parsePhotoUrl(
    String url,
  ) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final match = _photoPathRegex.firstMatch(uri.path);
    if (match == null) return null;
    final photoId = int.tryParse(match.group(1) ?? '');
    final filename = match.group(2) ?? '';
    if (photoId == null || filename.isEmpty) return null;
    final dot = filename.lastIndexOf('.');
    final nameWithoutExt = dot > 0 ? filename.substring(0, dot) : filename;
    final ext = dot > 0 ? filename.substring(dot + 1).toLowerCase() : '';
    return (photoId: photoId, nameWithoutExt: nameWithoutExt, ext: ext);
  }

  /// 计算指定图片的水平切片数；返回 0 表示无需反混淆。
  static int getSegmentationNum(
    int photoId,
    String filenameWithoutExt, {
    int scrambleId = defaultScrambleId,
  }) {
    if (photoId < scrambleId) return 0;
    if (photoId < scrambleThreshold268850) return 10;
    final hash = JmCrypto.md5Hex('$photoId$filenameWithoutExt');
    final lastCode = hash.codeUnitAt(hash.length - 1);
    final mod = photoId < scrambleThreshold421926 ? 10 : 8;
    return (lastCode % mod) * 2 + 2;
  }

  /// 对单张 JM 章节图片字节进行反混淆，返回重编码后的 JPEG/PNG 字节。
  ///
  /// 若无需反混淆、属于 GIF 动图或解码失败，返回原字节。
  static Uint8List descrambleBytes(
    Uint8List bytes, {
    required int photoId,
    required String filenameWithoutExt,
    String ext = '',
    int scrambleId = defaultScrambleId,
  }) {
    if (bytes.isEmpty || ext.toLowerCase() == 'gif') return bytes;
    final num = getSegmentationNum(
      photoId,
      filenameWithoutExt,
      scrambleId: scrambleId,
    );
    if (num <= 1) return bytes;

    final decoded = img.decodeImage(bytes);
    if (decoded == null || decoded.height < num) return bytes;

    final result = descrambleImage(decoded, num);
    if (ext.toLowerCase() == 'png') {
      return Uint8List.fromList(img.encodePng(result));
    }
    return Uint8List.fromList(img.encodeJpg(result, quality: 92));
  }

  /// 对已解码的 [img.Image] 按切片数 [num] 还原。
  static img.Image descrambleImage(img.Image src, int num) {
    if (num <= 1 || src.height < num) return src;
    final w = src.width;
    final h = src.height;
    final over = h % num;
    final base = h ~/ num;
    final dst = img.Image(width: w, height: h, numChannels: src.numChannels);

    for (var i = 0; i < num; i++) {
      final stripHeight = i == 0 ? base + over : base;
      final srcY = h - (base * (i + 1)) - over;
      final dstY = i == 0 ? 0 : base * i + over;
      for (var row = 0; row < stripHeight; row++) {
        for (var x = 0; x < w; x++) {
          dst.setPixel(x, dstY + row, src.getPixel(x, srcY + row));
        }
      }
    }
    return dst;
  }

  /// 正向切片混淆（供单元测试验证往返一致）。
  static img.Image scrambleImage(img.Image original, int num) {
    if (num <= 1 || original.height < num) return original;
    final w = original.width;
    final h = original.height;
    final over = h % num;
    final base = h ~/ num;
    final dst = img.Image(
      width: w,
      height: h,
      numChannels: original.numChannels,
    );

    for (var i = 0; i < num; i++) {
      final stripHeight = i == 0 ? base + over : base;
      final origY = i == 0 ? 0 : base * i + over;
      final scrambledY = h - (base * (i + 1)) - over;
      for (var row = 0; row < stripHeight; row++) {
        for (var x = 0; x < w; x++) {
          dst.setPixel(x, scrambledY + row, original.getPixel(x, origY + row));
        }
      }
    }
    return dst;
  }
}

/// 供 `Isolate.run` 调用的顶层函数：自动识别 URL 并在需要时反混淆 JM 章节图片。
Uint8List descrambleJmImageIfNeeded(Uint8List bytes, String url) {
  final parsed = JmImageDescrambler.parsePhotoUrl(url);
  if (parsed == null) return bytes;
  return JmImageDescrambler.descrambleBytes(
    bytes,
    photoId: parsed.photoId,
    filenameWithoutExt: parsed.nameWithoutExt,
    ext: parsed.ext,
  );
}
