import 'package:flutter/foundation.dart';

/// 源支持的能力标记，用于前端按源显示可用功能。
@immutable
class SourceCapabilities {
  const SourceCapabilities({
    this.discovery = true,
    this.search = true,
    this.detail = true,
    this.chapters = true,
    this.images = true,
    this.auth = false,
    this.bookshelf = false,
    this.comments = false,
    this.novels = false,
  });

  final bool discovery;
  final bool search;
  final bool detail;
  final bool chapters;
  final bool images;
  final bool auth;
  final bool bookshelf;
  final bool comments;
  final bool novels;
}

/// 单个源的请求频率与重试约束。
@immutable
class SourceRateLimit {
  const SourceRateLimit({
    this.maxConcurrent = 2,
    this.minInterval = const Duration(milliseconds: 250),
    this.maxAttempts = 3,
    this.backoffBase = const Duration(milliseconds: 500),
    this.backoffMax = const Duration(seconds: 30),
  });

  final int maxConcurrent;
  final Duration minInterval;
  final int maxAttempts;
  final Duration backoffBase;
  final Duration backoffMax;
}

/// 源的请求配置：API 域名、请求头、图片请求头与限速规则。
///
/// 新增漫画源时只需要提供这套配置和对应的适配器/声明式规则，
/// 不再把站点专用请求头散落在页面和阅读器里。
@immutable
class SourceRequestProfile {
  const SourceRequestProfile({
    required this.sourceId,
    required this.displayName,
    required this.apiHosts,
    this.imageHosts = const <String>[],
    this.headers = const <String, String>{},
    this.imageHeaders = const <String, String>{},
    this.imageReferer,
    this.rateLimit = const SourceRateLimit(),
  });

  final String sourceId;
  final String displayName;
  final List<String> apiHosts;

  /// 图片 CDN 域名后缀；为空时回退到 [apiHosts]。
  final List<String> imageHosts;
  final Map<String, String> headers;
  final Map<String, String> imageHeaders;
  final String? imageReferer;
  final SourceRateLimit rateLimit;

  Map<String, String> headersFor(Uri uri) {
    return <String, String>{...headers};
  }

  Map<String, String> imageHeadersFor(Uri uri) {
    return <String, String>{
      ...imageHeaders,
      if (imageReferer != null && imageReferer!.isNotEmpty)
        'Referer': imageReferer!,
    };
  }
}

/// 漫画源的最小身份与配置接口。
///
/// 数据接口会在此之上按能力逐步拆分（例如 `CatalogSource`、`AuthSource`），
/// 内置源和自定义源都实现该接口，前端只依赖源注册表而不直接依赖站点。
abstract interface class MangaSource {
  String get id;
  String get displayName;
  SourceCapabilities get capabilities;
  SourceRequestProfile get requestProfile;
}
