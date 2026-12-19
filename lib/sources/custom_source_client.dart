import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';

import 'custom_source_manifest.dart';
import 'request_scheduler.dart';
import 'source_models.dart';

/// 声明式自定义源的请求与解析引擎。
///
/// 只执行清单中定义的 HTTP 接口与 JSON 字段映射，不执行任意脚本。
class CustomSourceClient {
  CustomSourceClient({
    required this.source,
    Dio? dio,
    RequestScheduler? scheduler,
    RequestCache? cache,
    math.Random? random,
  }) : _dio = dio ?? Dio(),
       _cache = cache ?? RequestCache(),
       _random = random ?? math.Random() {
    final limit = source.manifest.rateLimit;
    _scheduler =
        scheduler ??
        RequestScheduler(
          maxConcurrent: limit.maxConcurrent,
          minInterval: limit.minInterval,
        );
  }

  final CustomMangaSource source;
  final Dio _dio;
  final RequestCache _cache;
  final math.Random _random;
  late final RequestScheduler _scheduler;

  CustomSourceManifest get manifest => source.manifest;

  /// 发起清单中定义的接口请求并返回解析后的 JSON。
  Future<dynamic> fetchJson(
    String endpointName, {
    Map<String, String> params = const <String, String>{},
    bool forceRefresh = false,
  }) async {
    final endpoint = _endpoint(endpointName);
    final variables = <String, String>{
      'page': '1',
      'limit': '20',
      'offset': '0',
      'group': 'default',
      ...params,
    };
    final uri = _buildUri(endpoint, variables);
    final headers = <String, String>{
      for (final entry in manifest.headers.entries)
        entry.key: _render(entry.value, variables),
      for (final entry in endpoint.headers.entries)
        entry.key: _render(entry.value, variables),
    };
    final cacheKey = '${manifest.id}:$endpointName:${endpoint.method}:$uri';
    final limit = manifest.rateLimit;

    Future<dynamic> load() async {
      final response = await _scheduler.run<Response<dynamic>>(
        () => _dio.request<dynamic>(
          uri.toString(),
          options: Options(
            method: endpoint.method,
            headers: headers,
            responseType: ResponseType.plain,
          ),
        ),
        policy: RetryPolicy(
          maxAttempts: limit.maxAttempts,
          baseDelay: limit.backoffBase,
          maxDelay: limit.backoffMax,
        ),
        retryIf: _shouldRetry,
        retryAfterOf: _retryAfter,
        random: _random,
      );
      return _decodeBody(response.data);
    }

    if (endpoint.method == 'GET' && endpoint.cacheTtl > Duration.zero) {
      return _cache.getOrLoad<dynamic>(
        cacheKey,
        ttl: endpoint.cacheTtl,
        loader: load,
        forceRefresh: forceRefresh,
      );
    }
    return load();
  }

  Future<SourcePage<SourceComic>> searchComics(
    String query, {
    int page = 1,
    int limit = 20,
    bool forceRefresh = false,
  }) async {
    final endpoint = _endpoint('search');
    final data = await fetchJson(
      'search',
      params: <String, String>{
        'query': query,
        'page': '$page',
        'offset': '${(page - 1) * limit}',
        'limit': '$limit',
      },
      forceRefresh: forceRefresh,
    );
    return _parseComicPage(endpoint, data);
  }

  Future<SourcePage<SourceComic>> homeComics({
    int page = 1,
    int limit = 20,
    bool forceRefresh = false,
  }) async {
    final endpoint = _endpoint('home');
    final data = await fetchJson(
      'home',
      params: <String, String>{
        'page': '$page',
        'offset': '${(page - 1) * limit}',
        'limit': '$limit',
      },
      forceRefresh: forceRefresh,
    );
    return _parseComicPage(endpoint, data);
  }

  Future<SourceComic> comicDetail(
    String comicId, {
    bool forceRefresh = false,
  }) async {
    final endpoint = _endpoint('detail');
    final data = await fetchJson(
      'detail',
      params: <String, String>{'comicId': comicId},
      forceRefresh: forceRefresh,
    );
    final object = endpoint.responseObjectPath.isEmpty
        ? data
        : _readPath(data, endpoint.responseObjectPath);
    if (object is! Map) {
      throw const FormatException('详情响应不是 JSON 对象');
    }
    return _parseComic(Map<String, dynamic>.from(object), endpoint);
  }

  Future<SourcePage<SourceChapter>> chapters(
    String comicId, {
    String group = 'default',
    int page = 1,
    int limit = 100,
    bool forceRefresh = false,
  }) async {
    final endpoint = _endpoint('chapters');
    final data = await fetchJson(
      'chapters',
      params: <String, String>{
        'comicId': comicId,
        'group': group,
        'page': '$page',
        'offset': '${(page - 1) * limit}',
        'limit': '$limit',
      },
      forceRefresh: forceRefresh,
    );
    final (rawItems, total) = _listAndTotal(endpoint, data);
    final chapters = <SourceChapter>[];
    for (var i = 0; i < rawItems.length; i++) {
      final raw = rawItems[i];
      if (raw is! Map) continue;
      final item = Map<String, dynamic>.from(raw);
      final id = _stringField(item, endpoint, 'id', const <String>[
        'id',
        'uuid',
        'chapter_id',
        'path_word',
      ]);
      if (id.isEmpty) continue;
      final name = _stringField(item, endpoint, 'name', const <String>[
        'name',
        'title',
      ], fallback: id);
      final indexRaw = _stringField(item, endpoint, 'index', const <String>[
        'index',
        'order',
      ]);
      final index = int.tryParse(indexRaw) ?? (i + 1);
      chapters.add(SourceChapter(id: id, name: name, index: index));
    }
    return SourcePage<SourceChapter>(items: chapters, total: total);
  }

  Future<SourceChapterPages> chapterPages(
    String comicId,
    String chapterId, {
    bool forceRefresh = false,
  }) async {
    final endpoint = _endpoint('chapterPages');
    final data = await fetchJson(
      'chapterPages',
      params: <String, String>{'comicId': comicId, 'chapterId': chapterId},
      forceRefresh: forceRefresh,
    );
    final (rawItems, _) = _listAndTotal(endpoint, data);
    final pages = <String>[];
    for (final raw in rawItems) {
      if (raw is String) {
        final url = _resolveUrl(raw);
        if (url.isNotEmpty) pages.add(url);
        continue;
      }
      if (raw is! Map) continue;
      final item = Map<String, dynamic>.from(raw);
      final url = _stringField(item, endpoint, 'url', const <String>[
        'url',
        'image',
        'src',
        'path',
      ]);
      final resolved = _resolveUrl(url);
      if (resolved.isNotEmpty) pages.add(resolved);
    }
    return SourceChapterPages(
      comicId: comicId,
      chapterId: chapterId,
      pages: pages,
    );
  }

  SourcePage<SourceComic> _parseComicPage(
    CustomSourceEndpoint endpoint,
    dynamic data,
  ) {
    final (rawItems, total) = _listAndTotal(endpoint, data);
    final comics = <SourceComic>[];
    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final comic = _parseComic(Map<String, dynamic>.from(raw), endpoint);
      if (comic.id.isNotEmpty) comics.add(comic);
    }
    return SourcePage<SourceComic>(items: comics, total: total);
  }

  SourceComic _parseComic(
    Map<String, dynamic> item,
    CustomSourceEndpoint endpoint,
  ) {
    final id = _stringField(item, endpoint, 'id', const <String>[
      'id',
      'uuid',
      'path_word',
      'pathWord',
      'comic_id',
    ]);
    final title = _stringField(item, endpoint, 'title', const <String>[
      'title',
      'name',
      'comic_name',
    ], fallback: id);
    final cover = _resolveUrl(
      _stringField(item, endpoint, 'cover', const <String>[
        'cover',
        'cover_url',
        'coverUrl',
        'image',
      ]),
    );
    final authors = _stringListField(item, endpoint, 'authors', const <String>[
      'authors',
      'author',
      'author_name',
    ]);
    final description = _stringField(
      item,
      endpoint,
      'description',
      const <String>['description', 'brief', 'intro'],
    );
    final latestChapter = _stringField(
      item,
      endpoint,
      'latestChapter',
      const <String>[
        'latestChapter',
        'last_chapter_name',
        'lastChapterName',
        'latest_chapter',
      ],
    );
    return SourceComic(
      sourceId: manifest.id,
      id: id,
      title: title,
      coverUrl: cover,
      authors: authors,
      description: description,
      latestChapterName: latestChapter,
    );
  }

  CustomSourceEndpoint _endpoint(String name) {
    for (final endpoint in manifest.endpoints) {
      if (endpoint.name == name) return endpoint;
    }
    throw StateError('源 ${manifest.id} 未配置 $name 接口');
  }

  Uri _buildUri(CustomSourceEndpoint endpoint, Map<String, String> vars) {
    final renderedPath = _render(endpoint.path, vars, encodePath: true);
    final Uri base =
        renderedPath.startsWith('http://') ||
            renderedPath.startsWith('https://')
        ? Uri.parse(renderedPath)
        : Uri.parse('https://${manifest.apiHosts.first}$renderedPath');
    if (endpoint.query.isEmpty) return base;
    final query = <String, String>{
      ...base.queryParameters,
      for (final entry in endpoint.query.entries)
        entry.key: _render(entry.value, vars),
    };
    return base.replace(queryParameters: query);
  }

  String _render(
    String template,
    Map<String, String> vars, {
    bool encodePath = false,
  }) {
    return template.replaceAllMapped(RegExp(r'\{([A-Za-z0-9_]+)\}'), (match) {
      final key = match.group(1)!;
      if (!vars.containsKey(key)) {
        throw FormatException('缺少模板参数: $key');
      }
      final value = vars[key]!;
      return encodePath ? Uri.encodeComponent(value) : value;
    });
  }

  (List<dynamic>, int) _listAndTotal(
    CustomSourceEndpoint endpoint,
    dynamic data,
  ) {
    final rawList = _readPath(data, endpoint.responseListPath);
    final items = rawList is List ? rawList : const <dynamic>[];
    final rawTotal = endpoint.responseTotalPath.isEmpty
        ? null
        : _readPath(data, endpoint.responseTotalPath);
    final total = rawTotal is int
        ? rawTotal
        : int.tryParse(rawTotal?.toString() ?? '') ?? items.length;
    return (items, total);
  }

  dynamic _readPath(dynamic data, String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return data;
    dynamic current = data;
    for (final segment in trimmed.split('.')) {
      if (current is Map) {
        current = current[segment];
      } else if (current is List) {
        final index = int.tryParse(segment);
        if (index == null || index < 0 || index >= current.length) return null;
        current = current[index];
      } else {
        return null;
      }
      if (current == null) return null;
    }
    return current;
  }

  String _stringAtPath(dynamic data, String path) {
    final value = _readPath(data, path);
    if (value == null) return '';
    if (value is String) return value;
    if (value is num || value is bool) return value.toString();
    return '';
  }

  String _stringField(
    Map<String, dynamic> item,
    CustomSourceEndpoint endpoint,
    String normalized,
    List<String> fallbacks, {
    String fallback = '',
  }) {
    final mapped = endpoint.fieldMap[normalized];
    if (mapped != null && mapped.isNotEmpty) {
      final value = _stringAtPath(item, mapped);
      if (value.isNotEmpty) return value;
    }
    for (final key in fallbacks) {
      final value = _stringAtPath(item, key);
      if (value.isNotEmpty) return value;
    }
    return fallback;
  }

  List<String> _stringListField(
    Map<String, dynamic> item,
    CustomSourceEndpoint endpoint,
    String normalized,
    List<String> fallbacks,
  ) {
    final mapped = endpoint.fieldMap[normalized];
    final raw = mapped != null && mapped.isNotEmpty
        ? _readPath(item, mapped)
        : () {
            for (final key in fallbacks) {
              final value = _readPath(item, key);
              if (value != null) return value;
            }
            return null;
          }();
    if (raw == null) return const <String>[];
    if (raw is String) {
      final trimmed = raw.trim();
      return trimmed.isEmpty ? const <String>[] : <String>[trimmed];
    }
    if (raw is List) {
      final result = <String>[];
      for (final entry in raw) {
        if (entry is String && entry.trim().isNotEmpty) {
          result.add(entry.trim());
        } else if (entry is Map) {
          final name = _stringAtPath(entry, 'name');
          if (name.isNotEmpty) result.add(name);
        }
      }
      return result;
    }
    return const <String>[];
  }

  String _resolveUrl(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return '';
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return value;
    }
    if (value.startsWith('//')) return 'https:$value';
    final base = Uri.parse('https://${manifest.apiHosts.first}');
    return base.resolve(value).toString();
  }

  dynamic _decodeBody(dynamic data) {
    if (data == null) return null;
    if (data is String) {
      final trimmed = data.trim();
      if (trimmed.isEmpty) return null;
      try {
        return jsonDecode(trimmed);
      } catch (_) {
        throw const FormatException('接口响应不是合法 JSON');
      }
    }
    return data;
  }

  bool _shouldRetry(Object error) {
    if (error is! DioException) return false;
    final status = error.response?.statusCode;
    if (status != null) return RetryPolicy.isTransientStatus(status);
    return error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.connectionError;
  }

  Duration? _retryAfter(Object error) {
    if (error is! DioException) return null;
    final raw = error.response?.headers.value('retry-after');
    if (raw == null) return null;
    final seconds = int.tryParse(raw.trim());
    if (seconds == null || seconds <= 0) return null;
    return Duration(seconds: seconds);
  }
}
