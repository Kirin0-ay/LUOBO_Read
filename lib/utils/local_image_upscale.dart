import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app_logger.dart';
import 'comic_archive_source.dart';
import 'manga_watermark_removal.dart';
import 'remote_library_endpoints.dart';
import 'upscale_engine.dart';
import 'upscale_service.dart';

typedef LocalUpscaler =
    Future<Uint8List?> Function(Uint8List bytes, String contentType);

/// 本地漫画超分会话代次：打开新漫画会开启新代次，旧漫画的预取队列与
/// 尚未开始的任务据此停止，不会继续占用新漫画的超分处理。
abstract final class LocalUpscaleSession {
  static int _generation = 0;

  static int get activeToken => _generation;

  static int begin() {
    final previous = _generation;
    if (previous > 0) _markCancelled(previous);
    _generation++;
    _clearFlag(_generation);
    return _generation;
  }

  static bool isActive(int token) => token == _generation;

  static void cancel(int token) {
    if (token <= 0) return;
    _markCancelled(token);
    if (token == _generation) _generation++;
  }

  static void _markCancelled(int token) {
    try {
      final flag = File(upscaleCancelFlagPath(token));
      if (!flag.existsSync()) flag.writeAsStringSync('cancel');
    } catch (_) {}
  }

  static void _clearFlag(int token) {
    try {
      final flag = File(upscaleCancelFlagPath(token));
      if (flag.existsSync()) flag.deleteSync();
    } catch (_) {}
  }
}

String _sourceFilePath(String source) {
  final archive = ComicArchiveSource.decode(source);
  if (archive != null) return archive.zipPath;
  final localFile = ComicFileSource.decode(source);
  if (localFile != null) return localFile;
  return source;
}

String _cacheKeyFor(String source, {bool removeWatermark = false}) {
  final file = File(_sourceFilePath(source));
  var stamp = '';
  try {
    final stat = file.statSync();
    stamp = '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
  } catch (_) {}
  final wmTag = removeWatermark ? '|rmwm1' : '';
  return sha1.convert(utf8.encode('$source|$stamp$wmTag')).toString();
}

String _mimeTypeOfBytes(Uint8List bytes) {
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return 'image/webp';
  }
  if (bytes.length >= 4 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return 'image/png';
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return 'image/jpeg';
  }
  if (bytes.length >= 4 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38) {
    return 'image/gif';
  }
  return 'application/octet-stream';
}

Future<Directory> _defaultCacheDirectory() async {
  final base = await getTemporaryDirectory();
  final dir = Directory(p.join(base.path, 'local_upscale_cache_v1'));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

Future<File> _cacheFileFor(
  String source, {
  bool removeWatermark = false,
  Directory? cacheDirectory,
}) async {
  final dir = cacheDirectory ?? await _defaultCacheDirectory();
  if (!await dir.exists()) await dir.create(recursive: true);
  return File(
    p.join(
      dir.path,
      '${_cacheKeyFor(source, removeWatermark: removeWatermark)}.img',
    ),
  );
}

const _maxLocalUpscaleCachePages = 100;

Future<void> _pruneCacheDirectory(Directory directory, File keep) async {
  try {
    final files = <File>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.img')) continue;
      files.add(entity);
    }
    if (files.length <= _maxLocalUpscaleCachePages) return;
    final entries = <({File file, DateTime modified})>[];
    for (final file in files) {
      try {
        final stat = await file.stat();
        entries.add((file: file, modified: stat.modified));
      } catch (_) {}
    }
    if (entries.length <= _maxLocalUpscaleCachePages) return;
    entries.sort((a, b) => b.modified.compareTo(a.modified));
    for (final entry in entries.skip(_maxLocalUpscaleCachePages)) {
      if (entry.file.path == keep.path) continue;
      try {
        await entry.file.delete();
      } catch (_) {}
    }
  } catch (error, stack) {
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'local_upscale.prune_cache',
      ),
    );
  }
}

Future<void> _writeCacheFile(File file, Uint8List bytes) async {
  await file.parent.create(recursive: true);
  final temp = File(
    '${file.path}.tmp.${DateTime.now().microsecondsSinceEpoch}',
  );
  try {
    await temp.writeAsBytes(bytes);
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
  await _pruneCacheDirectory(file.parent, file);
}

final Map<String, Future<Uint8List>> _inflightLocalLoads = {};

/// 读取本地漫画页面字节；开启实时超分时调用超分服务并缓存结果，
/// 超分失败则回退原图，保证仍可正常阅读。
Future<Uint8List> loadLocalPageBytes(
  String source, {
  required bool upscale,
  bool lowPriority = false,
  bool removeWatermark = false,
  LocalUpscaler? upscaler,
  Directory? cacheDirectory,
}) {
  if (!upscale) return _loadLocalPageBytesImpl(source, upscale: false);
  final key =
      '${cacheDirectory?.path ?? ''}|${_cacheKeyFor(source, removeWatermark: removeWatermark)}'
      '|${LocalUpscaleSession.activeToken}';
  final existing = _inflightLocalLoads[key];
  if (existing != null) return existing;
  final future = _loadLocalPageBytesImpl(
    source,
    upscale: true,
    lowPriority: lowPriority,
    removeWatermark: removeWatermark,
    upscaler: upscaler,
    cacheDirectory: cacheDirectory,
  );
  late final Future<Uint8List> tracked;
  tracked = future.whenComplete(() {
    if (identical(_inflightLocalLoads[key], tracked)) {
      _inflightLocalLoads.remove(key);
    }
  });
  _inflightLocalLoads[key] = tracked;
  return tracked;
}

Future<Uint8List> _loadLocalPageBytesImpl(
  String source, {
  required bool upscale,
  bool lowPriority = false,
  bool removeWatermark = false,
  LocalUpscaler? upscaler,
  Directory? cacheDirectory,
}) async {
  if (!upscale) return LocalImageSource.readBytes(source);

  File? cacheFile;
  try {
    cacheFile = await _cacheFileFor(
      source,
      removeWatermark: removeWatermark,
      cacheDirectory: cacheDirectory,
    );
    if (await cacheFile.exists()) {
      final cached = await cacheFile.readAsBytes();
      if (cached.isNotEmpty) {
        unawaited(
          cacheFile
              .setLastModified(DateTime.now())
              .then<void>((_) {}, onError: (Object _) {}),
        );
        return cached;
      }
    }
  } catch (error, stack) {
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'local_upscale.read_cache',
      ),
    );
  }

  var original = await LocalImageSource.readBytes(source);
  if (removeWatermark) {
    final cleaned = await Isolate.run(
      () => removeBottomRightWatermarkFromImageBytes(original),
    );
    if (cleaned != null && cleaned.isNotEmpty) original = cleaned;
  }
  try {
    final contentType = _mimeTypeOfBytes(original);
    final token = LocalUpscaleSession.activeToken;
    final upscaled = upscaler != null
        ? await upscaler(original, contentType)
        : await UpscaleService.upscale(
            original,
            contentType: contentType,
            cancelToken: token > 0 ? token : null,
            lowPriority: lowPriority,
          );
    if (upscaled != null && upscaled.isNotEmpty) {
      final file = cacheFile;
      if (file != null) {
        try {
          await _writeCacheFile(file, upscaled);
        } catch (error, stack) {
          unawaited(
            AppLogger.instance.recordWarning(
              error,
              stackTrace: stack,
              source: 'local_upscale.write_cache',
            ),
          );
        }
      }
      return upscaled;
    }
  } catch (error, stack) {
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'local_upscale.upscale',
      ),
    );
  }
  return original;
}

Future<Directory> _defaultRemotePageCacheDirectory() async {
  final base = await getTemporaryDirectory();
  final dir = Directory(p.join(base.path, 'remote_page_cache_v1'));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

/// 电脑书库磁盘缓存键与主机无关：局域网与 Tailscale 切换时复用同一份手机缓存。
String _remoteCacheKeyFor(String url) {
  if (looksLikeRemoteLibraryUrl(url)) {
    final uri = Uri.tryParse(url);
    if (uri != null && uri.pathSegments.length >= 3) {
      return uri.pathSegments.join('/');
    }
  }
  return url;
}

Future<File> _remotePageCacheFileFor(
  String url, {
  Directory? cacheDirectory,
}) async {
  final dir = cacheDirectory ?? await _defaultRemotePageCacheDirectory();
  if (!await dir.exists()) await dir.create(recursive: true);
  final hash = sha1.convert(utf8.encode(_remoteCacheKeyFor(url))).toString();
  return File(p.join(dir.path, '$hash.img'));
}

final Map<String, Future<Uint8List>> _inflightRemotePageLoads = {};

/// 读取电脑书库页面原图字节，并按 URL 缓存到临时目录。
///
/// 与本地超分预取相同：顺序预取后续页时只落盘字节、不解码成图片，
/// 阅读到该页时直接命中磁盘缓存，最多保留 100 页。
Future<Uint8List> loadRemotePageBytes(String url, {Directory? cacheDirectory}) {
  final key = '${cacheDirectory?.path ?? ''}|$url';
  final existing = _inflightRemotePageLoads[key];
  if (existing != null) return existing;
  final future = _loadRemotePageBytesImpl(url, cacheDirectory: cacheDirectory);
  late final Future<Uint8List> tracked;
  tracked = future.whenComplete(() {
    if (identical(_inflightRemotePageLoads[key], tracked)) {
      _inflightRemotePageLoads.remove(key);
    }
  });
  _inflightRemotePageLoads[key] = tracked;
  return tracked;
}

Future<Uint8List> _loadRemotePageBytesImpl(
  String url, {
  Directory? cacheDirectory,
}) async {
  File? cacheFile;
  try {
    cacheFile = await _remotePageCacheFileFor(
      url,
      cacheDirectory: cacheDirectory,
    );
    if (await cacheFile.exists()) {
      final cached = await cacheFile.readAsBytes();
      if (cached.isNotEmpty) {
        unawaited(
          cacheFile
              .setLastModified(DateTime.now())
              .then<void>((_) {}, onError: (Object _) {}),
        );
        return cached;
      }
    }
  } catch (error, stack) {
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'remote_page.read_cache',
      ),
    );
  }

  final original = await RemoteComicSource.readBytes(url);
  final file = cacheFile;
  if (original.isNotEmpty && file != null) {
    try {
      await _writeCacheFile(file, original);
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'remote_page.write_cache',
        ),
      );
    }
  }
  return original;
}

/// 把电脑书库页面地址改写成电脑端“读取并超分”接口地址。
///
/// 原地址：`/t/<token>/page/<pathWord>/<chapterUuid>/<index>`
/// 新地址：`/t/<token>/upscaled/<pathWord>/<chapterUuid>/<index>`
/// 由电脑直接用本地原图超分，手机只下载超分后的 WebP，不再把原图传回电脑。
String? remoteLibraryUpscaledPageUrl(String source) {
  final uri = Uri.tryParse(source);
  if (uri == null) return null;
  final segments = uri.pathSegments;
  if (segments.length < 6 ||
      segments[0] != 't' ||
      segments[2] != 'page' ||
      segments.length != 6) {
    return null;
  }
  final rewritten = List<String>.from(segments)..[2] = 'upscaled';
  return uri.replace(pathSegments: rewritten).toString();
}

Future<Directory> _defaultRemoteUpscaledCacheDirectory() async {
  final base = await getTemporaryDirectory();
  final dir = Directory(p.join(base.path, 'remote_upscaled_cache_v1'));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

Future<File> _remoteUpscaledCacheFileFor(
  String source, {
  bool removeWatermark = false,
  Directory? cacheDirectory,
}) async {
  final dir = cacheDirectory ?? await _defaultRemoteUpscaledCacheDirectory();
  if (!await dir.exists()) await dir.create(recursive: true);
  final wmTag = removeWatermark ? '|rmwm1' : '';
  final hash = sha1
      .convert(utf8.encode('${_remoteCacheKeyFor(source)}$wmTag'))
      .toString();
  return File(p.join(dir.path, '$hash.img'));
}

final Map<String, Future<Uint8List>> _inflightRemoteUpscaledLoads = {};

/// 从电脑书库获取超分后的页面字节并按页面地址缓存到临时目录。
/// 电脑端不认识该接口（旧版本）时回退到原来的本地读取+超分流程。
Future<Uint8List> loadRemoteUpscaledPageBytes(
  String source, {
  bool lowPriority = false,
  bool? removeWatermark,
  Directory? cacheDirectory,
}) {
  final rmwm = removeWatermark ?? RemoteLibraryEndpoints.removeWatermarkEnabled;
  final key = '${cacheDirectory?.path ?? ''}|$source|${rmwm ? 1 : 0}';
  final existing = _inflightRemoteUpscaledLoads[key];
  if (existing != null) return existing;
  final future = _loadRemoteUpscaledPageBytesImpl(
    source,
    lowPriority: lowPriority,
    removeWatermark: rmwm,
    cacheDirectory: cacheDirectory,
  );
  late final Future<Uint8List> tracked;
  tracked = future.whenComplete(() {
    if (identical(_inflightRemoteUpscaledLoads[key], tracked)) {
      _inflightRemoteUpscaledLoads.remove(key);
    }
  });
  _inflightRemoteUpscaledLoads[key] = tracked;
  return tracked;
}

Future<Uint8List> _loadRemoteUpscaledPageBytesImpl(
  String source, {
  required bool lowPriority,
  required bool removeWatermark,
  Directory? cacheDirectory,
}) async {
  File? cacheFile;
  try {
    cacheFile = await _remoteUpscaledCacheFileFor(
      source,
      removeWatermark: removeWatermark,
      cacheDirectory: cacheDirectory,
    );
    if (await cacheFile.exists()) {
      final cached = await cacheFile.readAsBytes();
      if (cached.isNotEmpty) {
        unawaited(
          cacheFile
              .setLastModified(DateTime.now())
              .then<void>((_) {}, onError: (Object _) {}),
        );
        return cached;
      }
    }
  } catch (error, stack) {
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'remote_upscaled.read_cache',
      ),
    );
  }

  Uint8List? result;
  final endpoint = remoteLibraryUpscaledPageUrl(source);
  if (endpoint != null) {
    try {
      final url = Uri.parse(endpoint)
          .replace(
            queryParameters: lowPriority ? const {'priority': '1'} : null,
          )
          .toString();
      // 电脑端超分需要等待 GPU 队列，给足响应头等待时间，避免误失败。
      final bytes = await RemoteComicSource.readBytes(
        url,
        headerTimeout: const Duration(seconds: 75),
      );
      if (bytes.isNotEmpty) result = bytes;
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'remote_upscaled.endpoint',
        ),
      );
    }
  }
  if (result == null) {
    // 电脑端 /upscaled 失败时只回退电脑原图 /page；
    // 不再下载原图到手机后再上传回电脑超分（三次跨网传输）。
    try {
      final bytes = await RemoteComicSource.readBytes(source);
      if (bytes.isNotEmpty) result = bytes;
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'remote_upscaled.fallback_page',
        ),
      );
      rethrow;
    }
  }
  final output = result;
  if (output == null || output.isEmpty) {
    throw StateError('电脑书库页面为空: $source');
  }
  final file = cacheFile;
  if (file != null) {
    try {
      await _writeCacheFile(file, output);
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'remote_upscaled.write_cache',
        ),
      );
    }
  }
  return output;
}

/// 本地漫画阅读图片：开启实时超分时先读取原图字节超分并缓存；
/// 未开启时直接使用原始本地来源，电脑书库页面走磁盘字节缓存。
ImageProvider<Object> localReaderImageProvider(
  String source, {
  required bool upscale,
  bool lowPriority = false,
}) {
  if (!upscale) {
    if (RemoteComicSource.isRemote(source)) {
      return RemoteCachedPageImageProvider(source);
    }
    return LocalImageSource.provider(source);
  }
  if (RemoteComicSource.isRemote(source) &&
      remoteLibraryUpscaledPageUrl(source) != null) {
    return RemoteLibraryUpscaledPageImageProvider(
      source,
      lowPriority: lowPriority,
    );
  }
  return LocalUpscaledImageProvider(source, lowPriority: lowPriority);
}

class RemoteLibraryUpscaledPageImageProvider
    extends ImageProvider<RemoteLibraryUpscaledPageImageProvider> {
  const RemoteLibraryUpscaledPageImageProvider(
    this.source, {
    this.lowPriority = false,
  });

  final String source;
  final bool lowPriority;

  @override
  Future<RemoteLibraryUpscaledPageImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    RemoteLibraryUpscaledPageImageProvider key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _loadAsync(key, decode),
    scale: 1,
    debugLabel: 'RemoteLibraryUpscaledPageImage(${key.source})',
  );

  Future<ui.Codec> _loadAsync(
    RemoteLibraryUpscaledPageImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    final bytes = await loadRemoteUpscaledPageBytes(
      key.source,
      lowPriority: key.lowPriority,
      removeWatermark: RemoteLibraryEndpoints.removeWatermarkEnabled,
    );
    if (bytes.isEmpty) {
      throw StateError('Remote upscaled image not found: ${key.source}');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is RemoteLibraryUpscaledPageImageProvider && other.source == source;

  @override
  int get hashCode => Object.hash(source, 'remote_library_upscaled');

  @override
  String toString() => 'RemoteLibraryUpscaledPageImageProvider($source)';
}

class RemoteCachedPageImageProvider
    extends ImageProvider<RemoteCachedPageImageProvider> {
  const RemoteCachedPageImageProvider(this.url);

  final String url;

  @override
  Future<RemoteCachedPageImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    RemoteCachedPageImageProvider key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _loadAsync(key, decode),
    scale: 1,
    debugLabel: 'RemoteCachedPageImage(${key.url})',
  );

  Future<ui.Codec> _loadAsync(
    RemoteCachedPageImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    final bytes = await loadRemotePageBytes(key.url);
    if (bytes.isEmpty) {
      throw StateError('Remote image not found: ${key.url}');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is RemoteCachedPageImageProvider && other.url == url;

  @override
  int get hashCode => Object.hash(url, 'remote_page');

  @override
  String toString() => 'RemoteCachedPageImageProvider($url)';
}

class LocalUpscaledImageProvider
    extends ImageProvider<LocalUpscaledImageProvider> {
  const LocalUpscaledImageProvider(this.source, {this.lowPriority = false});

  final String source;
  final bool lowPriority;

  @override
  Future<LocalUpscaledImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    LocalUpscaledImageProvider key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _loadAsync(key, decode),
    scale: 1,
    debugLabel: 'LocalUpscaledImage(${key.source})',
  );

  Future<ui.Codec> _loadAsync(
    LocalUpscaledImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    final bytes = await loadLocalPageBytes(
      key.source,
      upscale: true,
      lowPriority: key.lowPriority,
    );
    if (bytes.isEmpty) {
      throw StateError('Local image not found: ${key.source}');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is LocalUpscaledImageProvider && other.source == source;

  @override
  int get hashCode => Object.hash(source, 'local_upscale');

  @override
  String toString() => 'LocalUpscaledImageProvider($source)';
}
