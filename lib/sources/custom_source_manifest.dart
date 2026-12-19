import 'package:flutter/foundation.dart';

import 'manga_source.dart';

/// 自定义源的声明式接口定义。
///
/// `path`/`query` 值支持占位符：`{comicId}`、`{chapterId}`、`{group}`、
/// `{query}`、`{page}`、`{offset}`、`{limit}`。
@immutable
class CustomSourceEndpoint {
  const CustomSourceEndpoint({
    required this.name,
    this.method = 'GET',
    required this.path,
    this.query = const <String, String>{},
    this.headers = const <String, String>{},
    this.responseListPath = 'list',
    this.responseTotalPath = 'total',
    this.responseObjectPath = '',
    this.fieldMap = const <String, String>{},
    this.cacheTtl = const Duration(minutes: 5),
  });

  final String name;
  final String method;
  final String path;
  final Map<String, String> query;
  final Map<String, String> headers;
  final String responseListPath;
  final String responseTotalPath;

  /// 详情接口响应对象的 JSON 路径（点号分隔）；为空表示响应根对象。
  final String responseObjectPath;

  /// 统一字段到源 JSON 字段的映射，例如 `id=path_word`、`cover=cover`。
  final Map<String, String> fieldMap;

  /// GET 请求结果缓存时间；`Duration.zero` 表示不缓存。
  final Duration cacheTtl;

  factory CustomSourceEndpoint.fromJson(Map<String, dynamic> json) {
    final name = _requiredString(json, 'name', 'endpoint.name');
    final path = _requiredString(json, 'path', 'endpoint.path');
    if (!path.startsWith('/') &&
        !path.startsWith('http://') &&
        !path.startsWith('https://')) {
      throw FormatException('endpoint.path 必须以 / 或 http(s):// 开头: $path');
    }
    final method = (json['method'] as String? ?? 'GET').toUpperCase();
    if (!const <String>{'GET', 'POST', 'PUT', 'DELETE'}.contains(method)) {
      throw FormatException('endpoint.method 不受支持: $method');
    }
    final rawObjectPath = json['responseObjectPath'];
    if (rawObjectPath != null && rawObjectPath is! String) {
      throw const FormatException('endpoint.responseObjectPath 必须是字符串');
    }
    final rawCache = json['cacheTtlSeconds'];
    if (rawCache != null && (rawCache is! int || rawCache < 0)) {
      throw const FormatException('endpoint.cacheTtlSeconds 必须是非负整数');
    }
    return CustomSourceEndpoint(
      name: name,
      method: method,
      path: path,
      query: _stringMap(json['query'], 'endpoint.query'),
      headers: _stringMap(json['headers'], 'endpoint.headers'),
      responseListPath: (json['responseListPath'] as String?)?.trim() ?? 'list',
      responseTotalPath:
          (json['responseTotalPath'] as String?)?.trim() ?? 'total',
      responseObjectPath: (rawObjectPath as String?)?.trim() ?? '',
      fieldMap: _stringMap(json['fieldMap'], 'endpoint.fieldMap'),
      cacheTtl: rawCache is int
          ? Duration(seconds: rawCache)
          : const Duration(minutes: 5),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'method': method,
    'path': path,
    'query': query,
    'headers': headers,
    'responseListPath': responseListPath,
    'responseTotalPath': responseTotalPath,
    'responseObjectPath': responseObjectPath,
    'fieldMap': fieldMap,
    'cacheTtlSeconds': cacheTtl.inSeconds,
  };
}

/// 用户或社区添加的自定义源清单（JSON 规则）。
@immutable
class CustomSourceManifest {
  const CustomSourceManifest({
    this.format = currentFormat,
    required this.id,
    required this.displayName,
    required this.apiHosts,
    this.imageHosts = const <String>[],
    this.headers = const <String, String>{},
    this.imageHeaders = const <String, String>{},
    this.imageReferer,
    this.rateLimit = const SourceRateLimit(),
    this.capabilities = const SourceCapabilities(),
    this.endpoints = const <CustomSourceEndpoint>[],
  });

  static const int currentFormat = 1;
  static final RegExp _validId = RegExp(r'^[a-z0-9][a-z0-9_-]{0,48}$');

  final int format;
  final String id;
  final String displayName;
  final List<String> apiHosts;
  final List<String> imageHosts;
  final Map<String, String> headers;
  final Map<String, String> imageHeaders;
  final String? imageReferer;
  final SourceRateLimit rateLimit;
  final SourceCapabilities capabilities;
  final List<CustomSourceEndpoint> endpoints;

  factory CustomSourceManifest.fromJson(Map<String, dynamic> json) {
    final formatValue = json['format'] ?? currentFormat;
    if (formatValue is! int) {
      throw const FormatException('format 必须是整数');
    }
    if (formatValue != currentFormat) {
      throw FormatException('不支持的源配置格式版本: $formatValue');
    }
    final id = _requiredString(json, 'id', 'id');
    if (!_validId.hasMatch(id)) {
      throw FormatException('id 只能包含小写字母、数字、_ 和 -，且不超过 49 个字符: $id');
    }
    final displayName = _requiredString(json, 'displayName', 'displayName');
    final rawHosts = json['apiHosts'];
    if (rawHosts is! List || rawHosts.isEmpty) {
      throw const FormatException('apiHosts 必须是非空字符串数组');
    }
    final hosts = <String>[];
    for (final raw in rawHosts) {
      if (raw is! String || raw.trim().isEmpty) {
        throw const FormatException('apiHosts 必须是非空字符串数组');
      }
      final host = raw.trim();
      if (host.contains('/') || host.contains(' ')) {
        throw FormatException('apiHosts 只能填写域名，不要包含协议或路径: $host');
      }
      hosts.add(host);
    }
    List<String> parseHosts(Object? raw, String label) {
      if (raw is! List) {
        throw FormatException('$label 必须是字符串数组');
      }
      final result = <String>[];
      for (final item in raw) {
        if (item is! String || item.trim().isEmpty) {
          throw FormatException('$label 必须是字符串数组');
        }
        final host = item.trim().toLowerCase();
        if (host.contains('/') || host.contains(' ')) {
          throw FormatException('$label 只能填写域名: $host');
        }
        result.add(host);
      }
      return result;
    }

    final rawImageHosts = json['imageHosts'];
    final imageHosts = rawImageHosts == null
        ? hosts
        : parseHosts(rawImageHosts, 'imageHosts');
    final rawEndpoints = json['endpoints'];
    final endpoints = <CustomSourceEndpoint>[];
    if (rawEndpoints != null) {
      if (rawEndpoints is! List) {
        throw const FormatException('endpoints 必须是数组');
      }
      final names = <String>{};
      for (final raw in rawEndpoints) {
        if (raw is! Map) throw const FormatException('endpoint 必须是对象');
        final endpoint = CustomSourceEndpoint.fromJson(
          Map<String, dynamic>.from(raw),
        );
        if (!names.add(endpoint.name)) {
          throw FormatException('endpoint.name 重复: ${endpoint.name}');
        }
        endpoints.add(endpoint);
      }
    }
    final rawReferer = json['imageReferer'];
    if (rawReferer != null && rawReferer is! String) {
      throw const FormatException('imageReferer 必须是字符串');
    }
    return CustomSourceManifest(
      format: formatValue,
      id: id,
      displayName: displayName,
      apiHosts: List<String>.unmodifiable(hosts),
      imageHosts: List<String>.unmodifiable(imageHosts),
      headers: _stringMap(json['headers'], 'headers'),
      imageHeaders: _stringMap(json['imageHeaders'], 'imageHeaders'),
      imageReferer: rawReferer is String && rawReferer.trim().isNotEmpty
          ? rawReferer.trim()
          : null,
      rateLimit: _parseRateLimit(json['rateLimit']),
      capabilities: _parseCapabilities(json['capabilities']),
      endpoints: List<CustomSourceEndpoint>.unmodifiable(endpoints),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'format': format,
    'id': id,
    'displayName': displayName,
    'apiHosts': apiHosts,
    'imageHosts': imageHosts,
    'headers': headers,
    'imageHeaders': imageHeaders,
    if (imageReferer != null) 'imageReferer': imageReferer,
    'rateLimit': <String, dynamic>{
      'maxConcurrent': rateLimit.maxConcurrent,
      'minIntervalMs': rateLimit.minInterval.inMilliseconds,
      'maxAttempts': rateLimit.maxAttempts,
      'backoffBaseMs': rateLimit.backoffBase.inMilliseconds,
      'backoffMaxMs': rateLimit.backoffMax.inMilliseconds,
    },
    'capabilities': <String, bool>{
      'discovery': capabilities.discovery,
      'search': capabilities.search,
      'detail': capabilities.detail,
      'chapters': capabilities.chapters,
      'images': capabilities.images,
      'auth': capabilities.auth,
      'bookshelf': capabilities.bookshelf,
      'comments': capabilities.comments,
      'novels': capabilities.novels,
    },
    'endpoints': endpoints.map((e) => e.toJson()).toList(growable: false),
  };
}

/// 由声明式清单生成的可注册源。
class CustomMangaSource implements MangaSource {
  CustomMangaSource(this.manifest) {
    if (manifest.id.isEmpty) {
      throw ArgumentError.value(manifest.id, 'manifest.id', '不能为空');
    }
  }

  final CustomSourceManifest manifest;

  @override
  String get id => manifest.id;

  @override
  String get displayName => manifest.displayName;

  @override
  SourceCapabilities get capabilities => manifest.capabilities;

  @override
  SourceRequestProfile get requestProfile => SourceRequestProfile(
    sourceId: manifest.id,
    displayName: manifest.displayName,
    apiHosts: manifest.apiHosts,
    imageHosts: manifest.imageHosts,
    headers: manifest.headers,
    imageHeaders: manifest.imageHeaders,
    imageReferer: manifest.imageReferer,
    rateLimit: manifest.rateLimit,
  );
}

String _requiredString(Map<String, dynamic> json, String key, String label) {
  final value = json[key];
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('$label 必须是非空字符串');
  }
  return value.trim();
}

Map<String, String> _stringMap(Object? raw, String label) {
  if (raw == null) return const <String, String>{};
  if (raw is! Map) throw FormatException('$label 必须是字符串对象');
  final result = <String, String>{};
  raw.forEach((key, value) {
    if (key is! String || value is! String) {
      throw FormatException('$label 的键和值都必须是字符串');
    }
    result[key] = value;
  });
  return Map<String, String>.unmodifiable(result);
}

SourceRateLimit _parseRateLimit(Object? raw) {
  if (raw == null) return const SourceRateLimit();
  if (raw is! Map) throw const FormatException('rateLimit 必须是对象');
  int intValue(String key, int fallback, {int min = 0}) {
    final value = raw[key];
    if (value == null) return fallback;
    if (value is! int || value < min) {
      throw FormatException('rateLimit.$key 必须是不小于 $min 的整数');
    }
    return value;
  }

  return SourceRateLimit(
    maxConcurrent: intValue('maxConcurrent', 2, min: 1),
    minInterval: Duration(milliseconds: intValue('minIntervalMs', 250)),
    maxAttempts: intValue('maxAttempts', 3, min: 1),
    backoffBase: Duration(milliseconds: intValue('backoffBaseMs', 500)),
    backoffMax: Duration(milliseconds: intValue('backoffMaxMs', 30000)),
  );
}

SourceCapabilities _parseCapabilities(Object? raw) {
  if (raw == null) return const SourceCapabilities();
  if (raw is! Map) throw const FormatException('capabilities 必须是对象');
  bool flag(String key, bool fallback) {
    final value = raw[key];
    if (value == null) return fallback;
    if (value is! bool) throw FormatException('capabilities.$key 必须是布尔值');
    return value;
  }

  const defaults = SourceCapabilities();
  return SourceCapabilities(
    discovery: flag('discovery', defaults.discovery),
    search: flag('search', defaults.search),
    detail: flag('detail', defaults.detail),
    chapters: flag('chapters', defaults.chapters),
    images: flag('images', defaults.images),
    auth: flag('auth', defaults.auth),
    bookshelf: flag('bookshelf', defaults.bookshelf),
    comments: flag('comments', defaults.comments),
    novels: flag('novels', defaults.novels),
  );
}
