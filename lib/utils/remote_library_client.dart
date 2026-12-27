import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'app_logger.dart';
import 'comic_archive_source.dart';
import 'download_manager.dart';
import 'endpoint_auto_switcher.dart';
import 'remote_library_endpoints.dart';
import 'remote_library_http.dart';

export 'remote_library_endpoints.dart'
    show rewriteRemoteLibraryUrl, RemoteLibraryAddressConfig;

class RemoteLibraryException implements Exception {
  const RemoteLibraryException(this.message);

  final String message;

  @override
  String toString() => message;
}

class RemoteComicEntry {
  final String pathWord;
  final String name;
  final int chapterCount;
  final List<String> authors;
  final String groupKey;
  final String groupTitle;

  const RemoteComicEntry({
    required this.pathWord,
    required this.name,
    required this.chapterCount,
    this.authors = const [],
    this.groupKey = '',
    this.groupTitle = '',
  });
}

class RemoteChapterEntry {
  final String uuid;
  final String name;
  final int index;
  final int order;
  final int pageCount;

  const RemoteChapterEntry({
    required this.uuid,
    required this.name,
    required this.index,
    required this.order,
    required this.pageCount,
  });
}

class RemoteComicDetail {
  final RemoteComicEntry comic;
  final List<RemoteChapterEntry> chapters;

  const RemoteComicDetail({required this.comic, required this.chapters});
}

/// 把手机端本地书库的后续页预取窗口发送给电脑端书库服务。
///
/// 电脑端会在后台提前读取/超分这些页并写入缓存，手机翻到时直接命中。
/// 多次快速翻页只合并发送最新一批，避免旧窗口覆盖新窗口。
class RemoteLibraryPrefetch {
  RemoteLibraryPrefetch._();

  static const int maxItems = 50;

  static List<String> _pendingUrls = const <String>[];
  static bool _pendingUpscale = false;
  static bool _sending = false;
  static int _cancelVersion = 0;

  static Future<void> schedule(
    List<String> pageUrls, {
    required bool upscale,
  }) async {
    if (pageUrls.isEmpty) return;
    final version = _cancelVersion;
    _pendingUrls = List<String>.unmodifiable(pageUrls.take(maxItems));
    _pendingUpscale = upscale;
    if (_sending) return;
    _sending = true;
    try {
      while (_pendingUrls.isNotEmpty) {
        if (_cancelVersion != version) break;
        final urls = _pendingUrls;
        final upscale = _pendingUpscale;
        _pendingUrls = const <String>[];
        await _sendWithFailover(urls, upscale: upscale);
      }
    } finally {
      _sending = false;
    }
  }

  /// 通知电脑本地书库（8766）立即清空后台预取队列并中止正在进行的超分任务。
  static Future<void> cancel() async {
    _cancelVersion++;
    _pendingUrls = const <String>[];
    final active = await RemoteLibraryEndpoints.resolve();
    var endpoint = _routeEndpoint(active, const <String>[], 'cancel');
    if (endpoint == null) return;
    final ok = await _sendCancel(endpoint);
    if (ok) return;
    if (active.isNotEmpty) {
      final next = await RemoteLibraryEndpoints.onRequestFailed(active);
      if (next.isNotEmpty && next != active) {
        endpoint = _routeEndpoint(next, const <String>[], 'cancel');
        if (endpoint != null) {
          await _sendCancel(endpoint);
        }
      }
    }
  }

  static Future<bool> _sendCancel(String endpoint) async {
    try {
      final response = await RemoteLibraryHttp.postJson(
        endpoint,
        const <String, dynamic>{},
        headerTimeout: const Duration(seconds: 3),
        streamTimeout: const Duration(seconds: 4),
      );
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _sendWithFailover(
    List<String> urls, {
    required bool upscale,
  }) async {
    final active = await RemoteLibraryEndpoints.resolve();
    var endpoint = _endpointFor(active, urls);
    if (endpoint == null) return;
    var ok = await _send(endpoint, urls, upscale: upscale);
    if (ok) return;
    if (active.isNotEmpty) {
      final next = await RemoteLibraryEndpoints.onRequestFailed(active);
      if (next.isNotEmpty && next != active) {
        endpoint = _endpointFor(next, urls);
        if (endpoint != null) {
          ok = await _send(endpoint, urls, upscale: upscale);
        }
      }
    }
    if (!ok) {
      unawaited(
        AppLogger.instance.recordWarning(
          '电脑书库预取请求失败',
          source: 'remote_library.prefetch',
        ),
      );
    }
  }

  static String? _endpointFor(String activeBase, List<String> urls) =>
      _routeEndpoint(activeBase, urls, 'prefetch');

  static String? _routeEndpoint(
    String activeBase,
    List<String> urls,
    String routeName,
  ) {
    final activeUri = Uri.tryParse(normalizeRemoteLibraryBase(activeBase));
    if (activeUri != null) {
      final activeSegments = activeUri.pathSegments;
      if (activeSegments.length >= 2 &&
          activeSegments[0] == 't' &&
          activeSegments[1].isNotEmpty) {
        return activeUri
            .replace(
              pathSegments: <String>[...activeSegments, routeName],
              queryParameters: const <String, String>{},
            )
            .toString();
      }
    }
    for (final url in urls) {
      final uri = Uri.tryParse(url);
      if (uri == null) continue;
      final segments = uri.pathSegments;
      if (segments.length == 6 && segments[0] == 't' && segments[2] == 'page') {
        return uri
            .replace(
              pathSegments: <String>['t', segments[1], routeName],
              queryParameters: const <String, String>{},
            )
            .toString();
      }
    }
    return null;
  }

  static Future<bool> _send(
    String endpoint,
    List<String> urls, {
    required bool upscale,
  }) async {
    final items = <Map<String, dynamic>>[];
    for (final url in urls.take(maxItems)) {
      final uri = Uri.tryParse(url);
      if (uri == null) continue;
      final segments = uri.pathSegments;
      if (segments.length != 6 || segments[0] != 't' || segments[2] != 'page') {
        continue;
      }
      final index = int.tryParse(segments[5]);
      if (index == null || index < 0) continue;
      items.add(<String, dynamic>{
        'pathWord': segments[3],
        'chapterUuid': segments[4],
        'index': index,
      });
    }
    if (items.isEmpty) return true;
    try {
      final isRemote = RemoteLibraryEndpoints.isRemoteConnection(endpoint);
      final maxW = isRemote ? RemoteLibraryEndpoints.targetMaxWidth : null;
      final rmwm = upscale && RemoteLibraryEndpoints.removeWatermarkEnabled;
      final response = await RemoteLibraryHttp.postJson(
        endpoint,
        <String, dynamic>{
          'items': items,
          'upscale': upscale,
          'raw': !isRemote,
          if (maxW != null && maxW > 0) 'maxW': maxW,
          if (rmwm) 'rmwm': true,
        },
        headerTimeout: const Duration(seconds: 4),
        streamTimeout: const Duration(seconds: 6),
      );
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }
}

/// 手机端访问电脑内置本地漫画书库服务的客户端。
class RemoteLibraryClient {
  RemoteLibraryClient(this.baseUrl, {DownloadManager? downloads})
    : _fixedBaseUrl = normalizeUrl(baseUrl),
      _downloads = downloads;

  /// 自动模式：每次请求通过 [RemoteLibraryEndpoints] 解析当前活跃地址。
  RemoteLibraryClient.auto({DownloadManager? downloads})
    : baseUrl = '',
      _fixedBaseUrl = '',
      _downloads = downloads;

  static const urlStorageKey = remoteLibraryLegacyUrlKey;

  final String baseUrl;
  final String _fixedBaseUrl;
  final DownloadManager? _downloads;
  String _resolvedBaseUrl = '';

  DownloadManager get _downloadManager => _downloads ?? DownloadManager();

  bool get isDynamic => _fixedBaseUrl.isEmpty;

  /// 当前活跃地址（用于 UI 展示；最新状态以 switcher 为准）。
  String get currentBaseUrl {
    if (isDynamic && RemoteLibraryEndpoints.switcher.activeUrl.isNotEmpty) {
      return RemoteLibraryEndpoints.switcher.activeUrl;
    }
    if (_resolvedBaseUrl.isNotEmpty) return _resolvedBaseUrl;
    return _fixedBaseUrl;
  }

  static String normalizeUrl(String raw) => normalizeRemoteLibraryBase(raw);

  static Future<RemoteLibraryAddressConfig> loadAddressConfig() =>
      RemoteLibraryEndpoints.loadConfig();

  static Future<RemoteLibraryAddressConfig> saveAddressConfig({
    String? lanUrl,
    String? remoteUrl,
    bool? autoSwitch,
  }) => RemoteLibraryEndpoints.saveConfig(
    lanUrl: lanUrl,
    remoteUrl: remoteUrl,
    autoSwitch: autoSwitch,
  );

  /// 兼容旧调用：返回当前活跃地址；未配置时返回空字符串。
  static Future<String> loadUrl() async {
    final config = await RemoteLibraryEndpoints.loadConfig();
    if (!config.hasAny) return '';
    final active = await RemoteLibraryEndpoints.resolve();
    return active.isNotEmpty ? active : config.primaryUrl;
  }

  /// 兼容旧调用：单个地址保存到局域网/远程字段（按 Tailscale 特征归类）。
  static Future<void> saveUrl(String url) async {
    final normalized = normalizeUrl(url);
    if (normalized.isEmpty) {
      await RemoteLibraryEndpoints.clear();
      return;
    }
    if (EndpointAutoSwitcher.isTailscaleHost(normalized)) {
      await RemoteLibraryEndpoints.saveConfig(
        lanUrl: '',
        remoteUrl: normalized,
        autoSwitch: true,
      );
    } else {
      await RemoteLibraryEndpoints.saveConfig(
        lanUrl: normalized,
        remoteUrl: '',
        autoSwitch: true,
      );
    }
  }

  static Future<void> clearUrl() => RemoteLibraryEndpoints.clear();

  String coverUrl(String pathWord) => coverUrlFor(currentBaseUrl, pathWord);

  String pageUrl(String pathWord, String chapterUuid, int index) =>
      pageUrlFor(currentBaseUrl, pathWord, chapterUuid, index);

  static String coverUrlFor(String baseUrl, String pathWord) =>
      '$baseUrl/cover/${Uri.encodeComponent(pathWord)}';

  static String pageUrlFor(
    String baseUrl,
    String pathWord,
    String chapterUuid,
    int index,
  ) =>
      '$baseUrl/page/${Uri.encodeComponent(pathWord)}'
      '/${Uri.encodeComponent(chapterUuid)}/$index';

  /// 手机端本地条目标识与主机无关：同一 token 下切局域网/远程不重复生成条目。
  static String localPathWordForBase(String baseUrl, String remotePathWord) {
    final normalized = normalizeUrl(baseUrl);
    final token = remoteLibraryTokenFromBase(normalized);
    final identity = token.isNotEmpty ? 'token:$token' : 'base:$normalized';
    final hash = sha1
        .convert(utf8.encode('remote-library-v2|$identity|$remotePathWord'))
        .toString()
        .substring(0, 16);
    return '${RemoteComicSource.pathWordPrefix}$hash';
  }

  /// 旧版条目标识（哈希包含完整 baseUrl），用于复用手机里已存在的条目。
  static String legacyLocalPathWordForBase(
    String baseUrl,
    String remotePathWord,
  ) {
    final normalized = normalizeUrl(baseUrl);
    final hash = sha1
        .convert(utf8.encode('$normalized|$remotePathWord'))
        .toString()
        .substring(0, 16);
    return '${RemoteComicSource.pathWordPrefix}$hash';
  }

  String localPathWordFor(String remotePathWord) =>
      localPathWordForBase(currentBaseUrl, remotePathWord);

  Future<String> _resolveBase() async {
    if (!isDynamic) return _fixedBaseUrl;
    final resolved = await RemoteLibraryEndpoints.resolve();
    if (resolved.isNotEmpty) _resolvedBaseUrl = resolved;
    return resolved;
  }

  Future<T> _withFailover<T>(Future<T> Function(String base) call) async {
    final base = await _resolveBase();
    if (base.isEmpty) {
      throw const RemoteLibraryException('电脑地址无效');
    }
    try {
      return await call(base);
    } on RemoteLibraryException {
      rethrow;
    } catch (error) {
      if (!isDynamic || !EndpointAutoSwitcher.isTransportFailure(error)) {
        rethrow;
      }
      final next = await RemoteLibraryEndpoints.onRequestFailed(base);
      if (next.isEmpty || next == base) rethrow;
      _resolvedBaseUrl = next;
      return call(next);
    }
  }

  Future<List<RemoteComicEntry>> fetchComics() async {
    final data = await _getJson('/comics');
    final rawList = data['comics'];
    if (rawList is! List) {
      throw const RemoteLibraryException('电脑书库返回格式不正确');
    }
    final result = <RemoteComicEntry>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final pathWord = item['pathWord']?.toString() ?? '';
      if (pathWord.isEmpty) continue;
      final authorsRaw = item['authors'];
      result.add(
        RemoteComicEntry(
          pathWord: pathWord,
          name: item['name']?.toString() ?? pathWord,
          chapterCount: _asInt(item['chapterCount']),
          authors: authorsRaw is List
              ? [
                  for (final author in authorsRaw)
                    if (author.toString().isNotEmpty) author.toString(),
                ]
              : const [],
          groupKey: item['groupKey']?.toString() ?? '',
          groupTitle: item['groupTitle']?.toString() ?? '',
        ),
      );
    }
    return result;
  }

  Future<RemoteComicDetail> fetchComic(String pathWord) async {
    final data = await _getJson('/comic/${Uri.encodeComponent(pathWord)}');
    final rawComic = data['comic'];
    if (rawComic is! Map) {
      throw const RemoteLibraryException('电脑书库返回的漫画信息不完整');
    }
    final comicPathWord = rawComic['pathWord']?.toString() ?? pathWord;
    final rawChapters = data['chapters'];
    final chapters = <RemoteChapterEntry>[];
    if (rawChapters is List) {
      for (final item in rawChapters) {
        if (item is! Map) continue;
        final uuid = item['uuid']?.toString() ?? '';
        if (uuid.isEmpty) continue;
        chapters.add(
          RemoteChapterEntry(
            uuid: uuid,
            name: item['name']?.toString() ?? uuid,
            index: _asInt(item['index']),
            order: _asInt(item['order']),
            pageCount: _asInt(item['pageCount']),
          ),
        );
      }
    }
    return RemoteComicDetail(
      comic: RemoteComicEntry(
        pathWord: comicPathWord,
        name: rawComic['name']?.toString() ?? comicPathWord,
        chapterCount: chapters.length,
      ),
      chapters: chapters,
    );
  }

  /// 把漫画目录写入手机本地元数据缓存，页面指向电脑图片地址，返回关联的本地 pathWord。
  Future<String> syncComicMetadata(RemoteComicDetail detail) async {
    final base = await _resolveBase();
    if (base.isEmpty) {
      throw const RemoteLibraryException('电脑地址无效');
    }
    final remotePathWord = detail.comic.pathWord;
    final chapters = <RemoteComicChapter>[
      for (final chapter in detail.chapters)
        if (chapter.pageCount > 0)
          RemoteComicChapter(
            uuid: chapter.uuid,
            name: chapter.name,
            index: chapter.index,
            pages: [
              for (var i = 0; i < chapter.pageCount; i++)
                pageUrlFor(base, remotePathWord, chapter.uuid, i),
            ],
          ),
    ];
    await _downloadManager.init();
    final localPathWord = await _resolveLocalPathWord(remotePathWord, base);
    final info = await _downloadManager.importRemoteComicReference(
      pathWord: localPathWord,
      comicName: detail.comic.name,
      coverUrl: coverUrlFor(base, remotePathWord),
      chapters: chapters,
    );
    return info.comic.pathWord;
  }

  Future<String> _resolveLocalPathWord(
    String remotePathWord,
    String base,
  ) async {
    final stable = localPathWordForBase(base, remotePathWord);
    final candidates = <String>[stable];
    void addLegacy(String candidateBase) {
      final normalized = normalizeUrl(candidateBase);
      if (normalized.isEmpty) return;
      final legacy = legacyLocalPathWordForBase(normalized, remotePathWord);
      if (!candidates.contains(legacy)) candidates.add(legacy);
    }

    addLegacy(base);
    final config = await RemoteLibraryEndpoints.loadConfig();
    addLegacy(config.lanUrl);
    addLegacy(config.remoteUrl);
    addLegacy(config.primaryUrl);
    for (final candidate in candidates) {
      if (_downloadManager.getLocalComicInfo(candidate) != null) {
        return candidate;
      }
    }
    return stable;
  }

  /// 把本机收藏与浏览记录发给电脑合并，并取回合并后的完整状态。
  Future<Map<String, dynamic>> exchangeSync(Map<String, dynamic> state) async {
    try {
      final response = await _withFailover((base) {
        final uri = Uri.tryParse('$base/sync');
        if (uri == null) {
          throw const RemoteLibraryException('电脑地址无效');
        }
        return RemoteLibraryHttp.postJson(
          uri.toString(),
          state,
          headerTimeout: const Duration(seconds: 30),
          streamTimeout: const Duration(seconds: 30),
        );
      });
      if (response.statusCode != 200) {
        throw RemoteLibraryException(
          response.statusCode == 403
              ? '连接地址中的访问令牌不正确'
              : '同步失败：HTTP ${response.statusCode}',
        );
      }
      final decoded = jsonDecode(utf8.decode(response.bytes));
      if (decoded is! Map) {
        throw const RemoteLibraryException('同步返回格式不正确');
      }
      return Map<String, dynamic>.from(decoded);
    } on RemoteLibraryException {
      rethrow;
    } on SocketException {
      throw const RemoteLibraryException('无法连接电脑：请检查电脑书库是否开启且在同一网络');
    } on TimeoutException {
      throw const RemoteLibraryException('同步超时');
    } on FormatException {
      throw const RemoteLibraryException('同步返回的不是有效数据');
    } on HttpException catch (error) {
      throw RemoteLibraryException('同步失败：${error.message}');
    }
  }

  Future<Map<String, dynamic>> _getJson(String path) async {
    try {
      final response = await _withFailover((base) {
        final uri = Uri.tryParse('$base$path');
        if (uri == null) {
          throw const RemoteLibraryException('电脑地址无效');
        }
        return RemoteLibraryHttp.get(
          uri.toString(),
          streamTimeout: const Duration(seconds: 20),
        );
      });
      if (response.statusCode != 200) {
        throw RemoteLibraryException(
          response.statusCode == 403
              ? '连接地址中的访问令牌不正确'
              : '电脑书库返回 HTTP ${response.statusCode}',
        );
      }
      final decoded = jsonDecode(utf8.decode(response.bytes));
      if (decoded is! Map) {
        throw const RemoteLibraryException('电脑书库返回格式不正确');
      }
      return Map<String, dynamic>.from(decoded);
    } on RemoteLibraryException {
      rethrow;
    } on SocketException {
      throw const RemoteLibraryException('无法连接电脑：请检查电脑书库是否开启且在同一网络');
    } on TimeoutException {
      throw const RemoteLibraryException('连接电脑超时');
    } on FormatException {
      throw const RemoteLibraryException('电脑书库返回的不是有效数据');
    } on HttpException catch (error) {
      throw RemoteLibraryException('连接电脑失败：${error.message}');
    }
  }

  static int _asInt(Object? value) {
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}
