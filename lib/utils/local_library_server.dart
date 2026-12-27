import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_logger.dart';
import 'comic_archive_source.dart';
import 'comic_folder_store.dart';
import 'device_sync_service.dart';
import 'download_manager.dart';
import 'local_image_upscale.dart';
import 'local_page_transcode.dart';
import 'upscale_service.dart';

/// 电脑端内置的本地漫画书库 HTTP 服务。
///
/// 手机与电脑在同一局域网（或同一个 Tailscale 网络）时，手机访问
/// `http://<电脑IP>:<端口>/t/<token>/...` 即可列出电脑本地漫画并逐页读取原图，
/// 无需把漫画复制到手机。
class LocalLibraryServer extends ChangeNotifier {
  LocalLibraryServer._({DownloadManager? downloads})
    : _downloadsOverride = downloads;

  @visibleForTesting
  factory LocalLibraryServer.forTesting(DownloadManager downloads) =>
      LocalLibraryServer._(downloads: downloads);

  static final LocalLibraryServer _instance = LocalLibraryServer._();
  factory LocalLibraryServer() => _instance;

  final DownloadManager? _downloadsOverride;

  DownloadManager get _downloads => _downloadsOverride ?? DownloadManager();

  static const int defaultPort = 8766;
  static const String tokenStorageKey = 'local_library_token_v1';
  static const int _maxPrefetchItems = 50;
  static const int _webpPrefetchConcurrency = 3;

  HttpServer? _server;
  String _token = '';
  int? _port;
  List<String> _urls = const <String>[];
  Future<void>? _starting;
  List<_LocalPrefetchTarget> _prefetchTargets = const <_LocalPrefetchTarget>[];
  final Set<String> _prefetchDone = <String>{};
  bool _prefetchUpscale = false;
  int? _prefetchMaxWidth;
  bool _prefetchRaw = false;
  bool _prefetchRemoveWatermark = false;
  int _prefetchWorkers = 0;
  String _prefetchComicPathWord = '';
  int _prefetchGeneration = 0;

  /// 判断来访客户端地址是否属于局域网/本机回环（排除 Tailscale 100.64.0.0/10 与公网）。
  @visibleForTesting
  static bool isLanRemoteAddress(InternetAddress? address) {
    if (address == null) return false;
    if (address.isLoopback) return true;
    if (address.type == InternetAddressType.IPv4) {
      final ip = address.rawAddress;
      if (ip.length == 4) {
        if (ip[0] == 10) return true;
        if (ip[0] == 192 && ip[1] == 168) return true;
        if (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31) return true;
      }
    }
    return false;
  }

  bool get running => _server != null;
  int? get port => _port;
  String get token => _token;
  List<String> get urls => _urls;
  String get primaryUrl => _urls.isEmpty ? '' : _urls.first;

  Future<void> start() {
    if (_server != null) return Future.value();
    return _starting ??= _start().whenComplete(() => _starting = null);
  }

  Future<void> _start() async {
    final prefs = await SharedPreferences.getInstance();
    var token = prefs.getString(tokenStorageKey) ?? '';
    if (token.isEmpty) {
      token = _randomToken();
      await prefs.setString(tokenStorageKey, token);
    }
    _token = token;

    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, defaultPort);
    } on SocketException {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _server = server;
    _port = server.port;
    server.listen(
      (request) => unawaited(_handle(request)),
      onError: (Object error, StackTrace stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'local_library_server.listen',
          ),
        );
      },
      cancelOnError: false,
    );
    await refreshUrls();
    notifyListeners();
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _port = null;
    _urls = const <String>[];
    _prefetchTargets = const <_LocalPrefetchTarget>[];
    _prefetchDone.clear();
    if (server != null) {
      await server.close(force: true);
    }
    notifyListeners();
  }

  Future<void> refreshUrls() async {
    if (!running || _port == null) {
      _urls = const <String>[];
      return;
    }
    final addresses = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      for (final interface in interfaces) {
        for (final address in interface.addresses) {
          if (!address.isLoopback && !address.isLinkLocal) {
            addresses.add(address.address);
          }
        }
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'local_library_server.addresses',
        ),
      );
    }
    addresses.sort((a, b) => _addressRank(a).compareTo(_addressRank(b)));
    final seen = <String>{};
    final urls = <String>[];
    for (final address in addresses) {
      if (!seen.add(address)) continue;
      urls.add('http://$address:$_port/t/$_token');
    }
    _urls = List.unmodifiable(urls);
    notifyListeners();
  }

  static int _addressRank(String address) {
    if (address.startsWith('192.168.')) return 0;
    if (address.startsWith('10.')) return 1;
    if (address.startsWith('172.')) return 2;
    if (address.startsWith('100.')) return 3;
    return 4;
  }

  static String _randomToken() {
    final random = Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < 12; i++) {
      buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      response.headers.set('Access-Control-Allow-Origin', '*');
      if (request.method == 'OPTIONS') {
        response.statusCode = HttpStatus.noContent;
        await response.close();
        return;
      }
      if (request.method != 'GET' && request.method != 'POST') {
        await _sendJson(response, HttpStatus.methodNotAllowed, {
          'error': 'method_not_allowed',
        });
        return;
      }
      final segments = request.uri.pathSegments;
      if (segments.length < 2 || segments[0] != 't' || segments[1] != _token) {
        await _sendJson(response, HttpStatus.forbidden, {'error': 'forbidden'});
        return;
      }
      final route = segments.sublist(2);
      if (route.isEmpty) {
        await _sendJson(response, HttpStatus.notFound, {'error': 'not_found'});
        return;
      }
      if (route[0] == 'sync') {
        if (request.method != 'POST') {
          await _sendJson(response, HttpStatus.methodNotAllowed, {
            'error': 'method_not_allowed',
          });
          return;
        }
        final body = await request
            .cast<List<int>>()
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 20));
        dynamic decoded;
        try {
          decoded = jsonDecode(body);
        } on FormatException {
          await _sendJson(response, HttpStatus.badRequest, {
            'error': 'invalid_json',
          });
          return;
        }
        if (decoded is! Map) {
          await _sendJson(response, HttpStatus.badRequest, {
            'error': 'invalid_state',
          });
          return;
        }
        await applyDeviceSyncState(Map<String, dynamic>.from(decoded));
        await _sendJson(
          response,
          HttpStatus.ok,
          await collectDeviceSyncState(),
        );
        unawaited(DeviceSyncService().mirrorToLocalUpscaleIfRunning());
        return;
      }
      if (route[0] == 'cancel') {
        if (request.method != 'POST') {
          await _sendJson(response, HttpStatus.methodNotAllowed, {
            'error': 'method_not_allowed',
          });
          return;
        }
        try {
          await request.drain<void>().timeout(const Duration(seconds: 3));
        } catch (_) {}
        _cancelUpscaleWork();
        await _sendJson(response, HttpStatus.ok, {'status': 'cancelled'});
        return;
      }
      if (route[0] == 'prefetch') {
        if (request.method != 'POST') {
          await _sendJson(response, HttpStatus.methodNotAllowed, {
            'error': 'method_not_allowed',
          });
          return;
        }
        final length = request.contentLength;
        if (length <= 0 || length > 32768) {
          await _sendJson(response, HttpStatus.badRequest, {
            'error': 'invalid_body',
          });
          return;
        }
        final body = await request
            .cast<List<int>>()
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 10));
        dynamic decoded;
        try {
          decoded = jsonDecode(body);
        } on FormatException {
          await _sendJson(response, HttpStatus.badRequest, {
            'error': 'invalid_json',
          });
          return;
        }
        if (decoded is! Map) {
          await _sendJson(response, HttpStatus.badRequest, {
            'error': 'invalid_body',
          });
          return;
        }
        final payload = Map<String, dynamic>.from(decoded);
        final rawItems = payload['items'] ?? payload['pages'];
        final items = <_LocalPrefetchTarget>[];
        if (rawItems is List) {
          for (final raw in rawItems) {
            if (raw is! Map) continue;
            final item = Map<String, dynamic>.from(raw);
            final pathWord = item['pathWord']?.toString() ?? '';
            final chapterUuid = item['chapterUuid']?.toString() ?? '';
            final indexValue = item['index'];
            final index = indexValue is int
                ? indexValue
                : int.tryParse(indexValue?.toString() ?? '');
            if (pathWord.isEmpty ||
                chapterUuid.isEmpty ||
                index == null ||
                index < 0) {
              continue;
            }
            items.add(_LocalPrefetchTarget(pathWord, chapterUuid, index));
            if (items.length >= _maxPrefetchItems) break;
          }
        }
        if (payload['cancel'] == true || items.isEmpty) {
          _cancelUpscaleWork();
          await _sendJson(response, HttpStatus.accepted, {
            'status': 'cancelled',
            'count': 0,
          });
          return;
        }
        final maxWValue = payload['maxW'];
        final maxW = LocalPageTranscoder.normalizeMaxWidth(
          maxWValue is int
              ? maxWValue
              : int.tryParse(maxWValue?.toString() ?? ''),
        );
        final raw = payload['raw'] == true;
        final removeWatermark = payload['rmwm'] == true;
        _setPrefetchWindow(
          items,
          upscale: payload['upscale'] == true,
          maxWidth: maxW,
          raw: raw,
          removeWatermark: removeWatermark,
        );
        await _sendJson(response, HttpStatus.accepted, {
          'status': 'queued',
          'count': items.length,
        });
        return;
      }
      if (request.method != 'GET') {
        await _sendJson(response, HttpStatus.methodNotAllowed, {
          'error': 'method_not_allowed',
        });
        return;
      }
      switch (route[0]) {
        case 'ping':
          await _sendJson(response, HttpStatus.ok, {
            'ok': true,
            'name': 'LUOBO Read',
            'version': 1,
          });
        case 'comics':
          await _sendJson(response, HttpStatus.ok, await _listComics());
        case 'comic':
          if (route.length < 2) {
            await _sendJson(response, HttpStatus.notFound, {
              'error': 'not_found',
            });
            return;
          }
          final detail = await _comicDetail(route[1]);
          if (detail == null) {
            await _sendJson(response, HttpStatus.notFound, {
              'error': 'not_found',
            });
            return;
          }
          await _sendJson(response, HttpStatus.ok, detail);
        case 'cover':
          if (route.length < 2) {
            await _sendJson(response, HttpStatus.notFound, {
              'error': 'not_found',
            });
            return;
          }
          await _sendCover(response, route[1]);
        case 'page':
          if (route.length < 4) {
            await _sendJson(response, HttpStatus.notFound, {
              'error': 'not_found',
            });
            return;
          }
          final index = int.tryParse(route[3]);
          if (index == null || index < 0) {
            await _sendJson(response, HttpStatus.notFound, {
              'error': 'not_found',
            });
            return;
          }
          final pageQuery = request.uri.queryParameters;
          final rawMode = pageQuery['raw'] == '1';
          final maxW = LocalPageTranscoder.normalizeMaxWidth(
            int.tryParse(pageQuery['maxW'] ?? ''),
          );
          final isLan = isLanRemoteAddress(
            request.connectionInfo?.remoteAddress,
          );
          await _sendPage(
            response,
            route[1],
            route[2],
            index,
            raw: rawMode,
            maxWidth: maxW,
            isLan: isLan,
          );
        case 'upscaled':
          if (route.length < 4) {
            await _sendJson(response, HttpStatus.notFound, {
              'error': 'not_found',
            });
            return;
          }
          final index = int.tryParse(route[3]);
          if (index == null || index < 0) {
            await _sendJson(response, HttpStatus.notFound, {
              'error': 'not_found',
            });
            return;
          }
          final upscaledQuery = request.uri.queryParameters;
          final upscaledMaxW = LocalPageTranscoder.normalizeMaxWidth(
            int.tryParse(upscaledQuery['maxW'] ?? ''),
          );
          await _sendUpscaledPage(
            response,
            route[1],
            route[2],
            index,
            lowPriority: upscaledQuery['priority'] == '1',
            maxWidth: upscaledMaxW,
            removeWatermark: upscaledQuery['rmwm'] == '1',
          );
        default:
          await _sendJson(response, HttpStatus.notFound, {
            'error': 'not_found',
          });
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'local_library_server.request',
        ),
      );
      try {
        await _sendJson(response, HttpStatus.internalServerError, {
          'error': 'internal_error',
        });
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>> _listComics() async {
    final downloads = _downloads;
    await downloads.init();
    final folderStore = ComicFolderStore();
    await folderStore.init();
    final entries = <LocalComicEntry>[];
    for (final entry in downloads.localComics()) {
      final pathWord = entry.info.comic.pathWord;
      if (RemoteComicSource.isRemotePathWord(pathWord)) continue;
      if (downloads.downloadedChapters(pathWord).isEmpty) continue;
      entries.add(entry);
    }

    // 与电脑端本地漫画一致：按导入的顶层文件夹分组，其余漫画放在无标题分组。
    final registered = <String>[];
    for (final folder in folderStore.folders) {
      final normalized = normalizeComicFolderPath(folder.path);
      if (!registered.any(
        (existing) => comicFolderKey(existing) == comicFolderKey(normalized),
      )) {
        registered.add(normalized);
      }
    }
    final topRegistered = <String>[];
    for (final folder in registered) {
      final isNested = registered.any(
        (other) =>
            comicFolderKey(other) != comicFolderKey(folder) &&
            _isSameOrInsidePath(folder, other),
      );
      if (!isNested) topRegistered.add(folder);
    }

    final candidateByPathWord = <String, String>{};
    for (final entry in entries) {
      final info = entry.info;
      final pathWord = info.comic.pathWord;
      final filePath = _comicSourceFilePath(info);
      String? matched;
      if (filePath != null && filePath.isNotEmpty) {
        for (final folder in topRegistered) {
          if (!_isSameOrInsidePath(filePath, folder)) continue;
          if (matched == null ||
              comicFolderKey(folder).length > comicFolderKey(matched).length) {
            matched = folder;
          }
        }
      }
      if (matched != null) {
        candidateByPathWord[pathWord] = matched;
        continue;
      }
      final resolved = resolveComicImportRoot(info);
      if (resolved != null && resolved.isNotEmpty) {
        candidateByPathWord[pathWord] = resolved;
      }
    }

    final allRoots = <String>[];
    void addRoot(String root) {
      final key = comicFolderKey(root);
      if (allRoots.any((existing) => comicFolderKey(existing) == key)) return;
      allRoots.add(root);
    }

    for (final folder in topRegistered) {
      addRoot(folder);
    }
    for (final root in candidateByPathWord.values) {
      addRoot(root);
    }
    final topRoots = <String>[];
    for (final root in allRoots) {
      final isNested = allRoots.any(
        (other) =>
            comicFolderKey(other) != comicFolderKey(root) &&
            _isSameOrInsidePath(root, other),
      );
      if (!isNested) topRoots.add(root);
    }

    final rootByPathWord = <String, String>{};
    for (final entry in candidateByPathWord.entries) {
      for (final top in topRoots) {
        if (_isSameOrInsidePath(entry.value, top)) {
          rootByPathWord[entry.key] = top;
          break;
        }
      }
    }

    final grouped = <String, List<LocalComicEntry>>{};
    for (final root in topRoots) {
      grouped[root] = <LocalComicEntry>[];
    }
    grouped[''] = <LocalComicEntry>[];
    for (final entry in entries) {
      final root = rootByPathWord[entry.info.comic.pathWord] ?? '';
      grouped.putIfAbsent(root, () => <LocalComicEntry>[]).add(entry);
    }

    final groups = <Map<String, dynamic>>[];
    final comics = <Map<String, dynamic>>[];
    for (final entry in grouped.entries) {
      if (entry.value.isEmpty) continue;
      final root = entry.key;
      final title = root.isEmpty ? '' : p.basename(root);
      groups.add({'key': root, 'title': title});
      for (final comicEntry in entry.value) {
        final info = comicEntry.info;
        final pathWord = info.comic.pathWord;
        comics.add({
          'pathWord': pathWord,
          'name': info.comic.name,
          'chapterCount': downloads.downloadedChapters(pathWord).length,
          'updatedAt': info.updatedAt.toIso8601String(),
          'authors': [for (final author in info.comic.authors) author.name],
          'groupKey': root,
          'groupTitle': title,
        });
      }
    }
    return {'comics': comics, 'groups': groups};
  }

  static bool _isSameOrInsidePath(String path, String parent) {
    final pathKey = comicFolderKey(path);
    final parentKey = comicFolderKey(parent);
    if (pathKey == parentKey) return true;
    final prefix = parentKey.endsWith(p.separator)
        ? parentKey
        : '$parentKey${p.separator}';
    return pathKey.startsWith(prefix);
  }

  static String? _comicSourceFilePath(LocalComicInfo info) {
    final cover = info.coverPath;
    if (cover != null && cover.isNotEmpty) {
      final archive = ComicArchiveSource.decode(cover);
      if (archive != null) return archive.zipPath;
      final localFile = ComicFileSource.decode(cover);
      if (localFile != null) return localFile;
    }
    final sourceFolder = info.sourceFolder;
    if (sourceFolder != null && sourceFolder.isNotEmpty) return sourceFolder;
    final importRoot = info.importRoot;
    if (importRoot != null && importRoot.isNotEmpty) return importRoot;
    return null;
  }

  Future<Map<String, dynamic>?> _comicDetail(String pathWord) async {
    final downloads = _downloads;
    await downloads.init();
    final info = downloads.getLocalComicInfo(pathWord);
    if (info == null) return null;
    final chapters = downloads.downloadedChapters(pathWord);
    return {
      'comic': {
        'pathWord': pathWord,
        'name': info.comic.name,
        'cover': info.coverPath ?? '',
        'authors': [for (final author in info.comic.authors) author.name],
      },
      'chapters': [
        for (final chapter in chapters)
          {
            'uuid': chapter.chapterUuid,
            'name': chapter.chapterName,
            'index': chapter.chapterIndex,
            'order': chapter.sortOrder,
            'pageCount': chapter.pageCount,
            'group': chapter.chapterGroup,
          },
      ],
    };
  }

  Future<void> _sendCover(HttpResponse response, String pathWord) async {
    final downloads = _downloads;
    await downloads.init();
    final info = downloads.getLocalComicInfo(pathWord);
    final cover = info?.coverPath;
    if (cover == null || cover.isEmpty) {
      await _sendJson(response, HttpStatus.notFound, {'error': 'no_cover'});
      return;
    }
    final Uint8List bytes;
    try {
      bytes = await LocalImageSource.readBytes(cover);
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'local_library_server.cover',
        ),
      );
      await _sendJson(response, HttpStatus.notFound, {'error': 'no_cover'});
      return;
    }
    await _sendBytes(response, bytes, cover);
  }

  Future<void> _sendPage(
    HttpResponse response,
    String pathWord,
    String chapterUuid,
    int index, {
    bool raw = false,
    int? maxWidth,
    bool isLan = false,
  }) async {
    final downloads = _downloads;
    await downloads.init();
    final detail = await downloads.getDownloadedChapterDetail(
      pathWord,
      chapterUuid,
    );
    if (detail == null || index >= detail.contents.length) {
      await _sendJson(response, HttpStatus.notFound, {'error': 'not_found'});
      return;
    }
    final source = detail.contents[index];
    if (source.isEmpty) {
      await _sendJson(response, HttpStatus.notFound, {'error': 'not_found'});
      return;
    }
    // 局域网或显式 raw=1：命中已转码缓存则直出，未命中时直接返回原图字节，
    // 避免在纯 Dart WebP 编码上阻塞 300-800ms。
    if (raw || (maxWidth == null && isLan)) {
      final cached = await LocalPageTranscoder.readCached(source);
      if (cached != null) {
        await _sendBytes(response, cached, source);
        return;
      }
      final original = await LocalImageSource.readBytes(source);
      await _sendBytes(response, original, source);
      return;
    }
    final targetQuality = maxWidth != null
        ? LocalPageTranscoder.remoteQuality
        : LocalPageTranscoder.quality;
    final cached = await LocalPageTranscoder.readCached(
      source,
      maxWidth: maxWidth,
      quality: targetQuality,
    );
    if (cached != null) {
      await _sendBytes(response, cached, source);
      return;
    }
    final original = await LocalImageSource.readBytes(source);
    final bytes = await LocalPageTranscoder.optimize(
      source,
      original,
      maxWidth: maxWidth,
      quality: targetQuality,
    );
    await _sendBytes(response, bytes, source);
  }

  Future<void> _sendUpscaledPage(
    HttpResponse response,
    String pathWord,
    String chapterUuid,
    int index, {
    required bool lowPriority,
    int? maxWidth,
    bool removeWatermark = false,
  }) async {
    final downloads = _downloads;
    await downloads.init();
    final detail = await downloads.getDownloadedChapterDetail(
      pathWord,
      chapterUuid,
    );
    if (detail == null || index >= detail.contents.length) {
      await _sendJson(response, HttpStatus.notFound, {'error': 'not_found'});
      return;
    }
    final source = detail.contents[index];
    if (source.isEmpty) {
      await _sendJson(response, HttpStatus.notFound, {'error': 'not_found'});
      return;
    }
    final upscaleCacheKey = removeWatermark
        ? '$source#upscaled#rmwm1'
        : '$source#upscaled';
    if (maxWidth != null) {
      final cachedScaled = await LocalPageTranscoder.readCached(
        upscaleCacheKey,
        maxWidth: maxWidth,
        quality: LocalPageTranscoder.remoteQuality,
      );
      if (cachedScaled != null) {
        await _sendBytes(response, cachedScaled, source);
        return;
      }
    }
    if (_prefetchComicPathWord.isNotEmpty &&
        _prefetchComicPathWord != pathWord) {
      _cancelUpscaleWork();
    }
    _prefetchComicPathWord = pathWord;
    if (LocalUpscaleSession.activeToken <= 0) {
      LocalUpscaleSession.begin();
    }
    var bytes = await loadLocalPageBytes(
      source,
      upscale: true,
      lowPriority: lowPriority,
      removeWatermark: removeWatermark,
    );
    if (maxWidth != null) {
      bytes = await LocalPageTranscoder.optimize(
        upscaleCacheKey,
        bytes,
        maxWidth: maxWidth,
        quality: LocalPageTranscoder.remoteQuality,
      );
    }
    await _sendBytes(response, bytes, source);
  }

  void _cancelUpscaleWork() {
    _prefetchGeneration++;
    _prefetchTargets = const <_LocalPrefetchTarget>[];
    _prefetchDone.clear();
    _prefetchComicPathWord = '';
    _prefetchUpscale = false;
    final active = LocalUpscaleSession.activeToken;
    if (active > 0) {
      LocalUpscaleSession.cancel(active);
    }
    unawaited(UpscaleService.cancelServerUpscale(localOnly: true));
  }

  void _setPrefetchWindow(
    List<_LocalPrefetchTarget> items, {
    required bool upscale,
    int? maxWidth,
    bool raw = false,
    bool removeWatermark = false,
  }) {
    final incomingPathWord = items.isNotEmpty ? items.first.pathWord : '';
    final comicSwitched =
        _prefetchComicPathWord.isNotEmpty &&
        incomingPathWord.isNotEmpty &&
        _prefetchComicPathWord != incomingPathWord;
    final upscaleDisabled = _prefetchUpscale && !upscale;
    if (upscaleDisabled || (comicSwitched && (_prefetchUpscale || upscale))) {
      _cancelUpscaleWork();
    }
    if (upscale && LocalUpscaleSession.activeToken <= 0) {
      LocalUpscaleSession.begin();
    }
    if (_prefetchUpscale != upscale ||
        _prefetchMaxWidth != maxWidth ||
        _prefetchRaw != raw ||
        _prefetchRemoveWatermark != removeWatermark) {
      _prefetchDone.clear();
    }
    final keys = items.map((item) => item.key).toSet();
    _prefetchDone.removeWhere((key) => !keys.contains(key));
    _prefetchTargets = List<_LocalPrefetchTarget>.unmodifiable(items);
    _prefetchComicPathWord = incomingPathWord;
    _prefetchUpscale = upscale;
    _prefetchMaxWidth = maxWidth;
    _prefetchRaw = raw;
    _prefetchRemoveWatermark = removeWatermark;
    if (items.isEmpty) return;
    // 局域网非超分直出原图，不需要电脑后台耗 CPU 预转 WebP。
    if (!upscale && raw) return;
    final maxWorkers = upscale ? 1 : _webpPrefetchConcurrency;
    while (_prefetchWorkers < maxWorkers) {
      _prefetchWorkers++;
      unawaited(_runPrefetchLoop());
    }
  }

  Future<void> _runPrefetchLoop() async {
    final generation = _prefetchGeneration;
    try {
      while (_prefetchGeneration == generation) {
        _LocalPrefetchTarget? next;
        for (final target in _prefetchTargets) {
          if (_prefetchDone.contains(target.key)) continue;
          next = target;
          break;
        }
        if (next == null || _prefetchGeneration != generation) break;
        final target = next;
        _prefetchDone.add(target.key);
        try {
          await _prefetchOne(
            target,
            upscale: _prefetchUpscale,
            maxWidth: _prefetchMaxWidth,
            raw: _prefetchRaw,
            removeWatermark: _prefetchRemoveWatermark,
          );
        } catch (error, stack) {
          unawaited(
            AppLogger.instance.recordWarning(
              error,
              stackTrace: stack,
              source: 'local_library_server.prefetch',
            ),
          );
        }
      }
    } finally {
      _prefetchWorkers--;
    }
  }

  Future<void> _prefetchOne(
    _LocalPrefetchTarget target, {
    required bool upscale,
    int? maxWidth,
    bool raw = false,
    bool removeWatermark = false,
  }) async {
    final downloads = _downloads;
    await downloads.init();
    final detail = await downloads.getDownloadedChapterDetail(
      target.pathWord,
      target.chapterUuid,
    );
    if (detail == null || target.index >= detail.contents.length) return;
    final source = detail.contents[target.index];
    if (source.isEmpty) return;
    if (upscale) {
      final upscaleCacheKey = removeWatermark
          ? '$source#upscaled#rmwm1'
          : '$source#upscaled';
      if (maxWidth != null &&
          await LocalPageTranscoder.hasCached(
            upscaleCacheKey,
            maxWidth: maxWidth,
            quality: LocalPageTranscoder.remoteQuality,
          )) {
        return;
      }
      // 低优先级：当前页请求到来时能让位给当前页。
      final bytes = await loadLocalPageBytes(
        source,
        upscale: true,
        lowPriority: true,
        removeWatermark: removeWatermark,
      );
      if (maxWidth != null) {
        await LocalPageTranscoder.optimize(
          upscaleCacheKey,
          bytes,
          maxWidth: maxWidth,
          quality: LocalPageTranscoder.remoteQuality,
        );
      }
    } else if (!raw) {
      // 外网/Tailscale 不开超分时提前按目标宽度转成 WebP 并写入磁盘缓存。
      final targetQuality = maxWidth != null
          ? LocalPageTranscoder.remoteQuality
          : LocalPageTranscoder.quality;
      if (await LocalPageTranscoder.hasCached(
        source,
        maxWidth: maxWidth,
        quality: targetQuality,
      )) {
        return;
      }
      final original = await LocalImageSource.readBytes(source);
      await LocalPageTranscoder.optimize(
        source,
        original,
        maxWidth: maxWidth,
        quality: targetQuality,
      );
    }
  }

  Future<void> _sendBytes(
    HttpResponse response,
    Uint8List bytes,
    String source,
  ) async {
    response.statusCode = HttpStatus.ok;
    response.headers.set(HttpHeaders.contentTypeHeader, _mimeTypeOf(bytes));
    response.headers.set(HttpHeaders.contentLengthHeader, bytes.length);
    response.headers.set(
      HttpHeaders.cacheControlHeader,
      'public, max-age=3600',
    );
    response.add(bytes);
    await response.close();
  }

  Future<void> _sendJson(
    HttpResponse response,
    int statusCode,
    Map<String, dynamic> body,
  ) async {
    final bytes = utf8.encode(jsonEncode(body));
    response.statusCode = statusCode;
    response.headers.set(
      HttpHeaders.contentTypeHeader,
      'application/json; charset=utf-8',
    );
    response.headers.set(HttpHeaders.contentLengthHeader, bytes.length);
    response.add(bytes);
    await response.close();
  }

  static String _mimeTypeOf(Uint8List bytes) {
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

  @visibleForTesting
  void resetForTesting() {
    _server = null;
    _token = '';
    _port = null;
    _urls = const <String>[];
    _starting = null;
    _prefetchTargets = const <_LocalPrefetchTarget>[];
    _prefetchDone.clear();
    _prefetchUpscale = false;
    _prefetchMaxWidth = null;
    _prefetchRaw = false;
    _prefetchRemoveWatermark = false;
    _prefetchWorkers = 0;
  }
}

class _LocalPrefetchTarget {
  const _LocalPrefetchTarget(this.pathWord, this.chapterUuid, this.index);

  final String pathWord;
  final String chapterUuid;
  final int index;

  String get key => '$pathWord|$chapterUuid|$index';
}
