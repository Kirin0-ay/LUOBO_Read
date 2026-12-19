import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'comic_archive_source.dart';

/// 电脑书库发给手机前的本地页面压缩：
/// PNG 或体积较大的 JPEG 转成质量 90 的 WebP，并缓存到本机磁盘。
///
/// 本地漫画大量是 2–4MB 的 PNG，直接经 Tailscale/外网传给手机很慢；
/// 转成 WebP 后通常降到 0.3–0.8MB，同时保持接近原图的清晰度。
class LocalPageTranscoder {
  LocalPageTranscoder._();

  static const int maxCacheFiles = 100;
  static const int quality = 90;
  static const int _minPngBytes = 8 * 1024;
  static const int _minNonPngBytes = 512 * 1024;
  static const String _cacheDirName = 'local_library_webp_cache_v1';
  static const String _cacheVersion = 'v1';

  static final Map<String, Future<Uint8List>> _inflight = {};
  static Future<void> _cacheQueue = Future<void>.value();

  static Future<Uint8List> optimize(String source, Uint8List bytes) async {
    if (!_shouldTranscode(bytes)) return bytes;
    try {
      final dir = await _cacheDirectory();
      if (dir == null) return bytes;
      final cacheFile = File(p.join(dir.path, '${_cacheKey(source)}.webp'));
      final cached = await _readCache(cacheFile);
      if (cached != null) return cached;
      final existing = _inflight[cacheFile.path];
      if (existing != null) return await existing;
      final future = _transcodeAndStore(bytes, cacheFile);
      _inflight[cacheFile.path] = future;
      try {
        return await future;
      } finally {
        if (identical(_inflight[cacheFile.path], future)) {
          final removed = _inflight.remove(cacheFile.path);
          if (removed != null) {
            unawaited(removed.then<void>((_) {}, onError: (Object _) {}));
          }
        }
      }
    } catch (_) {
      return bytes;
    }
  }

  static bool _shouldTranscode(Uint8List bytes) {
    if (_isPng(bytes)) return bytes.length >= _minPngBytes;
    if (_isJpeg(bytes)) return bytes.length >= _minNonPngBytes;
    return false;
  }

  static bool _isPng(Uint8List bytes) =>
      bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A;

  static bool _isJpeg(Uint8List bytes) =>
      bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF;

  static Future<Directory?> _cacheDirectory() async {
    try {
      final base = await getTemporaryDirectory();
      final dir = Directory(p.join(base.path, _cacheDirName));
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    } catch (_) {
      return null;
    }
  }

  static String _cacheKey(String source) {
    var filePath = source;
    final archive = ComicArchiveSource.decode(source);
    if (archive != null) {
      filePath = archive.zipPath;
    } else {
      final localFile = ComicFileSource.decode(source);
      if (localFile != null) filePath = localFile;
    }
    var stamp = '';
    try {
      final stat = File(filePath).statSync();
      stamp = '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
    } catch (_) {}
    return sha1
        .convert(utf8.encode('$source|$stamp|q$quality|$_cacheVersion'))
        .toString();
  }

  static Future<Uint8List?> _readCache(File file) async {
    try {
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      unawaited(
        file
            .setLastModified(DateTime.now())
            .then<void>((_) {}, onError: (Object _) {}),
      );
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List> _transcodeAndStore(
    Uint8List bytes,
    File cacheFile,
  ) async {
    final encoded = await Isolate.run(() => _encodeWebp(bytes));
    if (encoded == null || encoded.isEmpty || encoded.length >= bytes.length) {
      return bytes;
    }
    await _cacheWrite(cacheFile, encoded);
    return encoded;
  }

  static Future<void> _cacheWrite(File file, Uint8List bytes) {
    final next = _cacheQueue
        .then((_) async {
          await file.parent.create(recursive: true);
          final temp = File(
            '${file.path}.tmp.${DateTime.now().microsecondsSinceEpoch}',
          );
          try {
            await temp.writeAsBytes(bytes, flush: true);
            try {
              await temp.rename(file.path);
            } on FileSystemException {
              if (await file.exists()) await file.delete();
              await temp.rename(file.path);
            }
          } finally {
            try {
              if (await temp.exists()) await temp.delete();
            } catch (_) {}
          }
          await _pruneCache(file.parent, file);
        })
        .catchError((Object _) {});
    _cacheQueue = next;
    return next;
  }

  static Future<void> _pruneCache(Directory directory, File keep) async {
    try {
      final entries = <({File file, DateTime modified})>[];
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.webp')) continue;
        try {
          final stat = await entity.stat();
          entries.add((file: entity, modified: stat.modified));
        } catch (_) {}
      }
      if (entries.length <= maxCacheFiles) return;
      entries.sort((a, b) => b.modified.compareTo(a.modified));
      for (final entry in entries.skip(maxCacheFiles)) {
        if (entry.file.path == keep.path) continue;
        try {
          await entry.file.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }
}

Uint8List? _encodeWebp(Uint8List bytes) {
  try {
    final image = img.decodeImage(bytes);
    if (image == null) return null;
    return img.encodeWebP(
      image,
      lossless: false,
      quality: LocalPageTranscoder.quality,
      method: 2,
    );
  } catch (_) {
    return null;
  }
}
