import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../../models/chapter.dart';
import '../../models/comic.dart';
import '../../utils/app_dio.dart';
import '../builtin/jm_manga_source.dart';
import 'jm_crypto.dart';

/// JMComic 分类筛选定义。
class JmCategoryOption {
  const JmCategoryOption({required this.slug, required this.label});

  final String slug;
  final String label;
}

/// JMComic 排序定义。
class JmOrderingOption {
  const JmOrderingOption({required this.value, required this.label});

  final String value;
  final String label;
}

/// JMComic 移动端 API 客户端（参考 JMComic-Crawler-Python 协议）。
///
/// 负责：
/// - 动态 API 域名发现（`newsvr-2025.txt` 解密）与多域名自动故障转移
/// - `/setting` 获取最新图片 CDN 域名
/// - 分类/排行（`/categories/filter`）、搜索（`/search` + 车号直达 `/album`）
/// - 作品详情（`/album`）与章节图片列表（`/chapter`）
class JmApiClient {
  JmApiClient({Dio? dio})
    : _dio =
          dio ??
          AppDio.create(
            source: 'jm_api',
            enableErrorLog: false,
            options: BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 20),
              sendTimeout: const Duration(seconds: 12),
              responseType: ResponseType.plain,
              validateStatus: (status) => status != null && status < 500,
            ),
          );

  static const List<JmCategoryOption> categories = <JmCategoryOption>[
    JmCategoryOption(slug: '0', label: '全部'),
    JmCategoryOption(slug: 'doujin', label: '同人'),
    JmCategoryOption(slug: 'single', label: '单本'),
    JmCategoryOption(slug: 'short', label: '短篇'),
    JmCategoryOption(slug: 'hanman', label: '韩漫'),
    JmCategoryOption(slug: 'meiman', label: '美漫'),
    JmCategoryOption(slug: 'doujin_cosplay', label: 'Cosplay'),
    JmCategoryOption(slug: '3D', label: '3D'),
    JmCategoryOption(slug: 'another', label: '其他'),
  ];

  static const List<JmOrderingOption> orderings = <JmOrderingOption>[
    JmOrderingOption(value: 'mr', label: '最新'),
    JmOrderingOption(value: 'mv', label: '最多点击'),
    JmOrderingOption(value: 'mv_t', label: '日榜'),
    JmOrderingOption(value: 'mv_w', label: '周榜'),
    JmOrderingOption(value: 'mv_m', label: '月榜'),
    JmOrderingOption(value: 'tf', label: '最多收藏'),
    JmOrderingOption(value: 'mp', label: '最多图片'),
  ];

  static final RegExp _jmIdQueryRegex = RegExp(
    r'^(?:jm)?(\d{4,9})$',
    caseSensitive: false,
  );

  final Dio _dio;
  final List<String> _apiDomains = List<String>.of(
    JmMangaSource.defaultApiDomains,
  );
  int _activeDomainIndex = 0;
  bool _domainDiscoveryTried = false;
  String _imgHost = JmMangaSource.defaultImageDomains.first;
  bool _settingLoaded = false;

  /// 缓存近期拉取过的专辑章节列表，避免详情页刚拉完 `/album` 后
  /// `getChapterList` 重复请求一次网络。
  final Map<String, List<Chapter>> _chaptersCache = <String, List<Chapter>>{};

  /// 缓存从 `/album` 详情接口获取到的真实阅读热度（列表接口不返回 `total_views`）。
  final Map<String, int> _popularCache = <String, int>{};

  String get currentImgHost => _imgHost;
  String get currentApiDomain =>
      _apiDomains[_activeDomainIndex % _apiDomains.length];

  /// 分类 / 排行分页列表。
  Future<({List<Comic> list, int total})> getCategoryPage({
    String category = '0',
    String ordering = 'mr',
    int page = 1,
  }) async {
    await _ensureSettingLoaded();
    final data = await _requestJson(
      '/categories/filter',
      queryParameters: <String, dynamic>{
        'page': page,
        'order': ordering,
        'c': category,
        'o': ordering,
      },
    );
    final rawList = _extractContentList(data);
    final list = rawList.map(_parseSummaryComic).toList();
    final total = _parseTotal(data, fallback: list.length);
    return (list: list, total: total);
  }

  /// 关键词搜索；若输入纯数字或 `JM123456`，直接拉取对应本子并排在首位。
  Future<({List<Comic> list, int total})> search(
    String query, {
    int page = 1,
    String ordering = 'mr',
  }) async {
    await _ensureSettingLoaded();
    final trimmed = query.trim();
    if (trimmed.isEmpty) return (list: const <Comic>[], total: 0);

    final idMatch = _jmIdQueryRegex.firstMatch(trimmed);
    if (idMatch != null && page == 1) {
      final albumId = idMatch.group(1)!;
      try {
        final detail = await getAlbumDetail(albumId);
        return (list: <Comic>[detail.comic], total: 1);
      } catch (_) {
        // ID 未命中时回退到普通关键词搜索
      }
    }

    final data = await _requestJson(
      '/search',
      queryParameters: <String, dynamic>{
        'main_tag': 0,
        'search_query': trimmed,
        'page': page,
        'o': ordering,
      },
    );
    if (data is Map<String, dynamic> && data['redirect_aid'] != null) {
      final redirectAid = data['redirect_aid'].toString().trim();
      if (redirectAid.isNotEmpty) {
        final detail = await getAlbumDetail(redirectAid);
        return (list: <Comic>[detail.comic], total: 1);
      }
    }
    final rawList = _extractContentList(data);
    final list = rawList.map(_parseSummaryComic).toList();
    final total = _parseTotal(data, fallback: list.length);
    return (list: list, total: total);
  }

  /// 作品详情 + 章节列表。
  Future<({Comic comic, List<Chapter> chapters})> getAlbumDetail(
    String albumIdOrPathWord,
  ) async {
    await _ensureSettingLoaded();
    final albumId = JmMangaSource.albumIdFromPathWord(albumIdOrPathWord);
    final raw = await _requestJson(
      '/album',
      queryParameters: <String, dynamic>{'id': albumId},
    );
    final map = raw is Map<String, dynamic>
        ? raw
        : throw const FormatException('JMComic 详情返回格式异常');

    final id = _str(map['id'], fallback: albumId);
    final name = _str(map['name'], fallback: 'JM$id');
    final description = _str(map['description']);
    final authors = _parseStringList(
      map['author'],
    ).map((a) => Author(name: a, pathWord: a)).toList();
    final tags = _parseStringList(
      map['tags'],
    ).map((t) => Theme(name: t, pathWord: t)).toList();
    final totalViews = _parseInt(map['total_views']);
    if (totalViews > 0) {
      _popularCache[id] = totalViews;
    }
    final addtime = _formatTimestamp(map['addtime']);

    final rawSeries = map['series'];
    final chapters = <Chapter>[];
    if (rawSeries is List && rawSeries.isNotEmpty) {
      for (var i = 0; i < rawSeries.length; i++) {
        final item = rawSeries[i];
        if (item is! Map) continue;
        final itemMap = Map<String, dynamic>.from(item);
        final cid = _str(itemMap['id']);
        if (cid.isEmpty) continue;
        final sort = _str(itemMap['sort'], fallback: '${i + 1}');
        final title = _str(itemMap['name']);
        final displayName = title.isNotEmpty ? '第$sort话 $title' : '第$sort话';
        chapters.add(
          Chapter(uuid: cid, index: i, name: displayName, ordered: i + 1),
        );
      }
    }
    if (chapters.isEmpty) {
      chapters.add(Chapter(uuid: id, index: 0, name: '全一话', ordered: 1));
    }

    // 填充 prev / next 指针，便于阅读器上下话切换
    final linkedChapters = <Chapter>[];
    for (var i = 0; i < chapters.length; i++) {
      final c = chapters[i];
      linkedChapters.add(
        Chapter(
          uuid: c.uuid,
          index: i,
          name: c.name,
          size: c.size,
          datetimeCreated: addtime,
          prev: i > 0 ? chapters[i - 1].uuid : null,
          next: i + 1 < chapters.length ? chapters[i + 1].uuid : null,
          ordered: i + 1,
        ),
      );
    }

    _chaptersCache[id] = linkedChapters;

    final lastChapter = linkedChapters.last;
    final comic = Comic(
      uuid: id,
      name: name,
      pathWord: JmMangaSource.pathWordForAlbum(id),
      cover: coverUrlForAlbum(id),
      popular: totalViews,
      authors: authors,
      themes: tags,
      datetimeUpdated: addtime,
      brief: description.isNotEmpty ? description : null,
      lastChapterId: lastChapter.uuid,
      lastChapterName: lastChapter.name,
      groups: <String, ComicGroup>{
        'default': ComicGroup(
          pathWord: 'default',
          count: linkedChapters.length,
          name: '默认',
        ),
      },
    );

    return (comic: comic, chapters: linkedChapters);
  }

  /// 获取作品章节列表（优先复用详情缓存）。
  Future<({List<Chapter> list, int total})> getChapterList(
    String albumIdOrPathWord, {
    int limit = 100,
    int offset = 0,
  }) async {
    final albumId = JmMangaSource.albumIdFromPathWord(albumIdOrPathWord);
    var chapters = _chaptersCache[albumId];
    if (chapters == null) {
      final detail = await getAlbumDetail(albumId);
      chapters = detail.chapters;
    }
    if (offset >= chapters.length) {
      return (list: const <Chapter>[], total: chapters.length);
    }
    final end = (offset + limit).clamp(0, chapters.length);
    return (list: chapters.sublist(offset, end), total: chapters.length);
  }

  /// 获取章节页面图片列表。
  Future<ChapterDetail> getChapterDetail(
    String albumIdOrPathWord,
    String chapterId,
  ) async {
    await _ensureSettingLoaded();
    final albumId = JmMangaSource.albumIdFromPathWord(albumIdOrPathWord);
    final raw = await _requestJson(
      '/chapter',
      queryParameters: <String, dynamic>{'id': chapterId},
      tokenSecret: JmCrypto.appTokenSecretChapter,
    );
    final map = raw is Map<String, dynamic>
        ? raw
        : throw const FormatException('JMComic 章节返回格式异常');

    final images = _parseStringList(map['images']);
    final urls = images
        .map((imgName) => photoUrlFor(chapterId, imgName))
        .toList(growable: false);

    final cachedChapters = _chaptersCache[albumId];
    Chapter? matched;
    if (cachedChapters != null) {
      for (final c in cachedChapters) {
        if (c.uuid == chapterId) {
          matched = c;
          break;
        }
      }
    }

    return ChapterDetail(
      uuid: chapterId,
      index: matched?.index ?? 0,
      name: matched?.name ?? _str(map['name'], fallback: 'JM$chapterId'),
      size: urls.length,
      datetimeCreated: _formatTimestamp(map['addtime']),
      prev: matched?.prev,
      next: matched?.next,
      ordered: matched?.ordered ?? 1,
      contents: urls,
    );
  }

  String coverUrlForAlbum(String albumId) =>
      'https://$_imgHost/media/albums/${albumId}_3x4.jpg';

  String photoUrlFor(String chapterId, String filename) {
    if (filename.startsWith('http://') || filename.startsWith('https://')) {
      return filename;
    }
    return 'https://$_imgHost/media/photos/$chapterId/$filename';
  }

  // ---- 内部请求与域名管理 ----

  Future<void> _ensureSettingLoaded() async {
    if (_settingLoaded) return;
    _settingLoaded = true;
    try {
      final raw = await _requestJson('/setting');
      if (raw is Map<String, dynamic>) {
        final host = _normalizeHost(_str(raw['img_host']));
        if (host.isNotEmpty) {
          _imgHost = host;
        }
      }
    } catch (_) {
      // 沿用默认图片 CDN 域名
    }
  }

  Future<void> _discoverDomainsIfNeeded() async {
    if (_domainDiscoveryTried) return;
    _domainDiscoveryTried = true;
    for (final url in JmMangaSource.domainServerUrls) {
      try {
        final resp = await _dio.get<String>(
          url,
          options: Options(
            headers: const <String, String>{
              'User-Agent': JmMangaSource.mobileUserAgent,
            },
          ),
        );
        final body = resp.data?.trim() ?? '';
        if (resp.statusCode != 200 || body.isEmpty) continue;
        final decrypted = JmCrypto.decryptDomainServerText(body);
        final decoded = jsonDecode(decrypted);
        final discovered = <String>[];
        if (decoded is Map && decoded['Server'] is List) {
          for (final item in decoded['Server'] as List) {
            final host = _normalizeHost(item.toString());
            if (host.isNotEmpty) discovered.add(host);
          }
        }
        if (discovered.isNotEmpty) {
          for (final host in discovered.reversed) {
            _apiDomains.remove(host);
            _apiDomains.insert(0, host);
          }
          _activeDomainIndex = 0;
          return;
        }
      } catch (_) {
        // 尝试下一个下发地址
      }
    }
  }

  Future<dynamic> _requestJson(
    String path, {
    Map<String, dynamic>? queryParameters,
    String tokenSecret = JmCrypto.appTokenSecret,
  }) async {
    Object? lastError;
    final tried = <String>{};

    for (var attempt = 0; attempt < 2; attempt++) {
      final count = _apiDomains.length;
      for (var step = 0; step < count; step++) {
        final idx = (_activeDomainIndex + step) % _apiDomains.length;
        final domain = _apiDomains[idx];
        if (!tried.add(domain)) continue;
        try {
          final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;
          final headers = <String, String>{
            'User-Agent': JmMangaSource.mobileUserAgent,
            'Accept-Encoding': 'gzip, deflate',
            'X-Requested-With': 'com.JMComic3.app',
            'token': JmCrypto.buildToken(ts, secret: tokenSecret),
            'tokenparam': JmCrypto.buildTokenParam(ts),
          };
          final response = await _dio.get<String>(
            'https://$domain$path',
            queryParameters: queryParameters,
            options: Options(headers: headers),
          );
          if (response.statusCode != 200) {
            throw DioException(
              requestOptions: response.requestOptions,
              response: response,
              message: 'JMComic 接口返回 HTTP ${response.statusCode}',
            );
          }
          final body = response.data ?? '';
          final decoded = jsonDecode(body);
          if (decoded is! Map<String, dynamic>) {
            throw const FormatException('JMComic 响应不是合法 JSON 对象');
          }
          final code = _parseInt(decoded['code'], fallback: 200);
          if (code != 200) {
            throw StateError(
              'JMComic 接口错误 ($code): ${_str(decoded['errorMsg'])}',
            );
          }
          final rawData = decoded['data'];
          _activeDomainIndex = idx;
          if (rawData is String && rawData.isNotEmpty) {
            final decrypted = JmCrypto.decryptApiData(rawData, ts);
            return jsonDecode(decrypted);
          }
          return rawData;
        } catch (e) {
          lastError = e;
        }
      }
      if (!_domainDiscoveryTried) {
        await _discoverDomainsIfNeeded();
      } else {
        break;
      }
    }
    throw lastError ?? StateError('JMComic 所有可用域名均请求失败');
  }

  // ---- JSON 解析辅助 ----

  Comic _parseSummaryComic(Map<String, dynamic> map) {
    final id = _str(map['id']);
    final name = _str(map['name'], fallback: 'JM$id');
    final author = _str(map['author']);
    final categoryName = map['category'] is Map
        ? _str((map['category'] as Map)['title'])
        : '';
    return Comic(
      uuid: id,
      name: name,
      pathWord: JmMangaSource.pathWordForAlbum(id),
      cover: coverUrlForAlbum(id),
      popular: _parseInt(
        map['total_views'] ?? map['views'],
        fallback: _popularCache[id] ?? 0,
      ),
      authors: author.isNotEmpty
          ? <Author>[Author(name: author, pathWord: author)]
          : const <Author>[],
      themes: categoryName.isNotEmpty
          ? <Theme>[Theme(name: categoryName, pathWord: categoryName)]
          : const <Theme>[],
      datetimeUpdated: _formatTimestamp(map['update_at'] ?? map['addtime']),
    );
  }

  List<Map<String, dynamic>> _extractContentList(dynamic data) {
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    if (data is Map) {
      final content = data['content'];
      if (content is List) {
        return content
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    }
    return const <Map<String, dynamic>>[];
  }

  int _parseTotal(dynamic data, {required int fallback}) {
    if (data is Map) {
      final total = _parseInt(data['total'], fallback: -1);
      if (total >= 0) return total;
    }
    return fallback;
  }

  static List<String> _parseStringList(dynamic value) {
    if (value is List) {
      return value
          .map((e) => e?.toString().trim() ?? '')
          .where((e) => e.isNotEmpty)
          .toList();
    }
    if (value is String && value.trim().isNotEmpty) {
      return <String>[value.trim()];
    }
    return const <String>[];
  }

  static String _str(dynamic value, {String fallback = ''}) {
    if (value == null) return fallback;
    final s = value.toString().trim();
    return s.isEmpty ? fallback : s;
  }

  static int _parseInt(dynamic value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static String? _formatTimestamp(dynamic value) {
    final ts = _parseInt(value);
    if (ts <= 0) return null;
    final dt = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${pad(dt.month)}-${pad(dt.day)}';
  }

  static String _normalizeHost(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';
    s = s.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
    final slash = s.indexOf('/');
    if (slash >= 0) s = s.substring(0, slash);
    return s.trim();
  }
}
