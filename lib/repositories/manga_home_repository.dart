import '../api/api_client.dart';
import '../models/api_ordering.dart';
import '../models/cached_repository.dart';
import '../models/comic.dart' hide Theme;

/// Wraps the manga home data with popularity ranking and recent updates.
class MangaHomeData {
  final MangaHome home;
  final List<Comic> popularRanking;
  final List<Comic> recentUpdates;
  final int? popularTotal;
  final int? recentTotal;

  const MangaHomeData({
    required this.home,
    this.popularRanking = const [],
    List<Comic>? recentUpdates,
    List<Comic>? ranking,
    this.popularTotal,
    this.recentTotal,
  }) : recentUpdates = recentUpdates ?? ranking ?? const [];

  /// 兼容旧缓存/调用方的字段名：原来的 ranking 实际为按更新时间排序的列表。
  List<Comic> get ranking => recentUpdates;

  factory MangaHomeData.fromJson(Map<String, dynamic> json) {
    final popular = _parseComics(json['popularRanking']);
    final recent = _parseComics(json['recentUpdates'] ?? json['ranking']);
    return MangaHomeData(
      home: MangaHome.fromJson(Map<String, dynamic>.from(json['home'])),
      popularRanking: popular,
      recentUpdates: recent,
      popularTotal: _parseTotal(json['popularTotal'], popular.length),
      recentTotal: _parseTotal(json['recentTotal'], recent.length),
    );
  }

  static int _parseTotal(dynamic raw, int fallback) {
    if (raw is int) return raw;
    return int.tryParse(raw?.toString() ?? '') ?? fallback;
  }

  static List<Comic> _parseComics(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((entry) => Comic.fromJson(Map<String, dynamic>.from(entry)))
        .toList();
  }

  Map<String, dynamic> toJson() => {
    'home': home.toJson(),
    'popularRanking': popularRanking.map((c) => c.toJson()).toList(),
    'recentUpdates': recentUpdates.map((c) => c.toJson()).toList(),
    'popularTotal': popularTotal ?? popularRanking.length,
    'recentTotal': recentTotal ?? recentUpdates.length,
  };
}

/// Wraps the copy manga home data for cache storage.
class CopyMangaHomeData {
  final CopyMangaHome home;

  const CopyMangaHomeData({required this.home});

  factory CopyMangaHomeData.fromJson(Map<String, dynamic> json) =>
      CopyMangaHomeData(
        home: CopyMangaHome.fromJson(Map<String, dynamic>.from(json['home'])),
      );

  Map<String, dynamic> toJson() => {'home': home.toJson()};
}

/// Dual-cached repository for the manga home page (HOT + COPY sources).
class MangaHomeRepository
    extends DualCachedRepository<MangaHomeData, CopyMangaHomeData> {
  MangaHomeRepository()
    : super(
        cacheKeyA: 'manga_home_hot_v2',
        cacheKeyB: 'manga_home_copy_v1',
        ttlA: const Duration(hours: 1),
        ttlB: const Duration(hours: 1),
        deserializeA: MangaHomeData.fromJson,
        deserializeB: CopyMangaHomeData.fromJson,
        serializeA: (d) => d.toJson(),
        serializeB: (d) => d.toJson(),
      );

  final _api = ApiClient();

  @override
  Future<MangaHomeData> fetchAFromApi() async {
    final homeFuture = _api.manga.getMangaHome();
    final popularFuture = _api.manga.getComicList(limit: 32);
    final recentFuture = _api.manga.getComicList(
      ordering: ApiOrdering.datetimeUpdated,
      limit: 32,
    );
    final home = await homeFuture;
    final popular = await popularFuture;
    final recent = await recentFuture;
    return MangaHomeData(
      home: home,
      popularRanking: popular.list,
      recentUpdates: recent.list,
      popularTotal: popular.total,
      recentTotal: recent.total,
    );
  }

  /// 首页热度排行分页加载。
  Future<({List<Comic> list, int total})> loadPopularPage({
    required int offset,
    int limit = 12,
  }) => _api.manga.getComicList(limit: limit, offset: offset);

  /// 首页最近更新分页加载。
  Future<({List<Comic> list, int total})> loadRecentPage({
    required int offset,
    int limit = 12,
  }) => _api.manga.getComicList(
    ordering: ApiOrdering.datetimeUpdated,
    limit: limit,
    offset: offset,
  );

  @override
  Future<CopyMangaHomeData?> loadBFromCache() async {
    final data = await super.loadBFromCache();
    return data != null && data.home.hasContent ? data : null;
  }

  @override
  Future<CopyMangaHomeData> fetchBFromApi() async {
    final home = await _api.manga.getCopyMangaHome();
    // 上游可能成功返回空数据，不让它覆盖仍可展示的缓存。
    if (!home.hasContent) throw const EmptyCopyMangaHomeException();
    return CopyMangaHomeData(home: home);
  }
}

class EmptyCopyMangaHomeException implements Exception {
  const EmptyCopyMangaHomeException();

  @override
  String toString() => 'COPY home response contains no displayable content';
}
