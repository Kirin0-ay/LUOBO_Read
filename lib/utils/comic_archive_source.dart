import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:charset/charset.dart' show gbk;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'endpoint_auto_switcher.dart';
import 'remote_library_endpoints.dart';
import 'remote_library_http.dart';

/// 直接引用原始 ZIP/CBZ 内图片的虚拟来源。
///
/// 存储格式：`comiczip://?zip=<压缩包绝对路径>&entry=<压缩包内条目名>`。
/// 导入时不复制图片，阅读与封面展示时按需从原压缩包读取对应条目。
abstract final class ComicArchiveSource {
  static const scheme = 'comiczip';

  static String encode(String zipPath, String entry) =>
      '$scheme://?zip=${Uri.encodeQueryComponent(zipPath)}'
      '&entry=${Uri.encodeQueryComponent(entry)}';

  static ({String zipPath, String entry})? decode(String source) {
    if (!isArchive(source)) return null;
    final uri = Uri.tryParse(source);
    if (uri == null || uri.scheme != scheme) return null;
    final zipPath = uri.queryParameters['zip'];
    final entry = uri.queryParameters['entry'];
    if (zipPath == null || zipPath.isEmpty) return null;
    if (entry == null || entry.isEmpty) return null;
    return (zipPath: zipPath, entry: entry);
  }

  static bool isArchive(String source) => source.startsWith('$scheme://');

  static bool existsSync(String source) {
    final decoded = decode(source);
    if (decoded == null) return false;
    return File(decoded.zipPath).existsSync();
  }

  static Future<Uint8List?> readBytes(String source) async {
    final decoded = decode(source);
    if (decoded == null) return null;
    if (!await File(decoded.zipPath).exists()) return null;
    final zipPath = decoded.zipPath;
    final entry = decoded.entry;
    return Isolate.run(() => _readArchiveEntry(zipPath, entry));
  }
}

String _normalizeArchiveEntryPath(String name) {
  var normalized = name.replaceAll('\\', '/');
  while (normalized.startsWith('/')) {
    normalized = normalized.substring(1);
  }
  return normalized;
}

String _asciiPathSkeleton(String path) {
  final normalized = _normalizeArchiveEntryPath(path);
  final buffer = StringBuffer();
  var inWild = false;
  for (final unit in normalized.codeUnits) {
    if (unit >= 0x20 && unit <= 0x7E) {
      buffer.writeCharCode(unit);
      inWild = false;
    } else if (!inWild) {
      buffer.write('*');
      inWild = true;
    }
  }
  return buffer.toString();
}

Iterable<String> _archiveEntryNameVariants(String rawName) sync* {
  final normalized = _normalizeArchiveEntryPath(rawName);
  yield normalized;
  if (normalized.codeUnits.every((c) => c <= 0xFF)) {
    final rawBytes = Uint8List.fromList(normalized.codeUnits);
    try {
      final decodedGbk = _normalizeArchiveEntryPath(
        gbk.decode(rawBytes, allowMalformed: true),
      );
      if (decodedGbk != normalized) yield decodedGbk;
    } catch (_) {}
    try {
      final decodedUtf8 = _normalizeArchiveEntryPath(
        utf8.decode(rawBytes, allowMalformed: true),
      );
      if (decodedUtf8 != normalized) yield decodedUtf8;
    } catch (_) {}
  }
}

Uint8List? _readArchiveEntry(String zipPath, String entryName) {
  final input = InputFileStream(zipPath);
  try {
    final archive = ZipDecoder().decodeStream(input);
    final files = <ArchiveFile>[];
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      if (entry.name == entryName) {
        return entry.readBytes();
      }
      files.add(entry);
    }
    final targetVariants = _archiveEntryNameVariants(entryName).toSet();
    for (final entry in files) {
      for (final variant in _archiveEntryNameVariants(entry.name)) {
        if (targetVariants.contains(variant)) {
          return entry.readBytes();
        }
      }
    }
    // 兜底处理 GBK/CP936 压缩包经 URI 编解码后出现的替换字符：仅当 ASCII 骨架唯一匹配时返回。
    final targetSkeleton = _asciiPathSkeleton(entryName);
    if (targetSkeleton.contains('*')) {
      ArchiveFile? matched;
      var count = 0;
      for (final entry in files) {
        if (_asciiPathSkeleton(entry.name) == targetSkeleton) {
          matched = entry;
          count++;
          if (count > 1) break;
        }
      }
      if (count == 1 && matched != null) {
        return matched.readBytes();
      }
    }
    return null;
  } finally {
    input.closeSync();
  }
}

/// 直接引用原始图片文件的虚拟来源（来自文件夹图片漫画）。
///
/// 存储格式：`comicfile://?path=<图片绝对路径>`。
abstract final class ComicFileSource {
  static const scheme = 'comicfile';

  static String encode(String path) =>
      '$scheme://?path=${Uri.encodeQueryComponent(path)}';

  static String? decode(String source) {
    if (!isLocalFile(source)) return null;
    final uri = Uri.tryParse(source);
    if (uri == null || uri.scheme != scheme) return null;
    final path = uri.queryParameters['path'];
    if (path == null || path.isEmpty) return null;
    return path;
  }

  static bool isLocalFile(String source) => source.startsWith('$scheme://');

  static bool existsSync(String source) {
    final path = decode(source);
    if (path == null) return false;
    return File(path).existsSync();
  }
}

/// 通过电脑端书库 HTTP 服务直接引用的远程图片地址。
///
/// 与本地文件/压缩包来源统一走 [LocalImageSource]，阅读器无需区分本地页或
/// 电脑书库页；手机开启超分时仍按现有链路读取字节后交给超分服务。
abstract final class RemoteComicSource {
  static const pathWordPrefix = 'remote_';

  static bool isRemotePathWord(String pathWord) =>
      pathWord.startsWith(pathWordPrefix);

  static bool isRemote(String source) =>
      source.startsWith('http://') || source.startsWith('https://');

  static Future<Uint8List> readBytes(
    String url, {
    Duration headerTimeout = const Duration(seconds: 20),
    Duration streamTimeout = const Duration(seconds: 30),
    int maxAttempts = 2,
  }) async {
    final libraryUrl = looksLikeRemoteLibraryUrl(url);
    var targetUrl = url;
    var activeBase = '';
    if (libraryUrl) {
      activeBase = await RemoteLibraryEndpoints.resolve();
      if (activeBase.isNotEmpty) {
        targetUrl = rewriteRemoteLibraryUrl(url, activeBase);
      }
      targetUrl = RemoteLibraryEndpoints.decorateDeliveryUrl(targetUrl);
    }

    Future<Uint8List> perform(String target, int attempts) async {
      final uri = Uri.parse(target);
      final response = await RemoteLibraryHttp.get(
        target,
        headerTimeout: headerTimeout,
        streamTimeout: streamTimeout,
        maxAttempts: attempts,
      );
      if (response.statusCode != HttpStatus.ok) {
        throw _RemoteImageStatusException(response.statusCode, uri);
      }
      return response.bytes;
    }

    Future<Uint8List> rethrowStatus(Object error) async {
      if (error is _RemoteImageStatusException) {
        throw HttpException(
          'Remote image HTTP ${error.statusCode}',
          uri: error.uri,
        );
      }
      throw error;
    }

    try {
      return await perform(targetUrl, maxAttempts);
    } catch (error) {
      if (error is _RemoteImageStatusException) {
        return rethrowStatus(error);
      }
      if (!libraryUrl || !EndpointAutoSwitcher.isTransportFailure(error)) {
        rethrow;
      }
      final failedBase = activeBase.isNotEmpty ? activeBase : targetUrl;
      final next = await RemoteLibraryEndpoints.onRequestFailed(failedBase);
      if (next.isEmpty) rethrow;
      final retryUrl = RemoteLibraryEndpoints.decorateDeliveryUrl(
        rewriteRemoteLibraryUrl(url, next),
      );
      if (retryUrl == targetUrl) rethrow;
      try {
        return await perform(retryUrl, 1);
      } catch (retryError) {
        if (retryError is _RemoteImageStatusException) {
          return rethrowStatus(retryError);
        }
        rethrow;
      }
    }
  }
}

class _RemoteImageStatusException implements Exception {
  const _RemoteImageStatusException(this.statusCode, this.uri);

  final int statusCode;
  final Uri uri;
}

class RemoteComicImageProvider extends ImageProvider<RemoteComicImageProvider> {
  const RemoteComicImageProvider(this.source);

  final String source;

  @override
  Future<RemoteComicImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    RemoteComicImageProvider key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _loadAsync(key, decode),
    scale: 1,
    debugLabel: 'RemoteComicImage(${key.source})',
  );

  Future<ui.Codec> _loadAsync(
    RemoteComicImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    final bytes = await RemoteComicSource.readBytes(key.source);
    if (bytes.isEmpty) {
      throw StateError('Remote image not found: ${key.source}');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is RemoteComicImageProvider && other.source == source;

  @override
  int get hashCode => Object.hash(source, 'remote_comic_image');

  @override
  String toString() => 'RemoteComicImageProvider($source)';
}

ImageProvider<Object> localImageProvider(String source) {
  if (ComicArchiveSource.isArchive(source)) {
    return ComicArchiveImageProvider(source);
  }
  if (RemoteComicSource.isRemote(source)) {
    return RemoteComicImageProvider(source);
  }
  final filePath = ComicFileSource.decode(source);
  if (filePath != null) return FileImage(File(filePath));
  return FileImage(File(source));
}

abstract final class LocalImageSource {
  static bool exists(String source) {
    if (ComicArchiveSource.isArchive(source)) {
      return ComicArchiveSource.existsSync(source);
    }
    if (RemoteComicSource.isRemote(source)) return true;
    final filePath = ComicFileSource.decode(source);
    if (filePath != null) return File(filePath).existsSync();
    return File(source).existsSync();
  }

  static ImageProvider<Object> provider(String source) =>
      localImageProvider(source);

  static Future<Uint8List> readBytes(String source) async {
    if (ComicArchiveSource.isArchive(source)) {
      final bytes = await ComicArchiveSource.readBytes(source);
      if (bytes == null) {
        throw FileSystemException('Archive entry not found', source);
      }
      return bytes;
    }
    if (RemoteComicSource.isRemote(source)) {
      return RemoteComicSource.readBytes(source);
    }
    final filePath = ComicFileSource.decode(source);
    if (filePath != null) return File(filePath).readAsBytes();
    return File(source).readAsBytes();
  }
}

class ComicArchiveImageProvider
    extends ImageProvider<ComicArchiveImageProvider> {
  const ComicArchiveImageProvider(this.source);

  final String source;

  @override
  Future<ComicArchiveImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    ComicArchiveImageProvider key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _loadAsync(key, decode),
    scale: 1,
    debugLabel: 'ComicArchiveImage(${key.source})',
  );

  Future<ui.Codec> _loadAsync(
    ComicArchiveImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    final bytes = await ComicArchiveSource.readBytes(key.source);
    if (bytes == null || bytes.isEmpty) {
      throw StateError('Archive image not found: ${key.source}');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is ComicArchiveImageProvider && other.source == source;

  @override
  int get hashCode => source.hashCode;

  @override
  String toString() => 'ComicArchiveImageProvider($source)';
}
