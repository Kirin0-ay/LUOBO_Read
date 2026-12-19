import '../api/api_client.dart';
import '../models/cached_repository.dart';
import '../models/comic.dart' as m;
import '../utils/json_helpers.dart';

/// 热门漫画前 500 名（热辣源热度排序），供搜索页随机推荐使用。
///
/// 榜单变化较慢，按 TTL 缓存整份前 500 名；每次打开搜索页都从这份名单里
/// 重新随机挑选，避免每次打开都请求 500 条数据。
class PopularTopComicsRepository extends CachedRepository<List<m.Comic>> {
  PopularTopComicsRepository({ApiClient? api})
    : _api = api ?? ApiClient(),
      super(
        cacheKey: 'popular_top_comics_v1',
        ttl: const Duration(hours: 12),
        skipApiIfCacheFresh: true,
        deserialize: (json) => jsonList(json, 'list')
            .whereType<Map>()
            .map((item) => m.Comic.fromJson(Map<String, dynamic>.from(item)))
            .where((comic) => comic.pathWord.isNotEmpty)
            .toList(),
        serialize: (list) => {
          'list': list.map((comic) => comic.toJson()).toList(),
        },
      );

  static const int maxCount = 500;
  static const int _pageSize = 100;

  final ApiClient _api;

  @override
  Future<List<m.Comic>> fetchFromApi() async {
    final result = <m.Comic>[];
    final seen = <String>{};
    var offset = 0;
    while (offset < maxCount && result.length < maxCount) {
      final limit = (maxCount - offset).clamp(1, _pageSize);
      final page = await _api.manga.getComicList(limit: limit, offset: offset);
      if (page.list.isEmpty) break;
      offset += page.list.length;
      for (final comic in page.list) {
        if (comic.pathWord.isEmpty) continue;
        if (!seen.add(comic.pathWord)) continue;
        result.add(comic);
        if (result.length >= maxCount) break;
      }
      final total = page.total;
      if (total > 0 && offset >= total) break;
      if (page.list.length < limit && offset >= total) break;
    }
    return result;
  }
}
