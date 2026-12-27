import 'dart:math' as math;

import '../api/api_client.dart';
import '../api/novel/novel_api.dart';
import '../models/comic.dart' hide Theme;
import '../models/novel.dart';
import '../sources/builtin/jm_manga_source.dart';
import 'comic_favorite_store.dart';
import 'data_cache.dart';
import 'novel_favorite_store.dart';

class _TagSeed {
  const _TagSeed({required this.key, required this.name, required this.weight});

  final String key;
  final String name;
  final int weight;
}

class _CachedPool<T> {
  _CachedPool({required this.high, required this.low, required this.fetchedAt});

  final List<T> high;
  final List<T> low;
  final DateTime fetchedAt;

  bool get isFresh =>
      DateTime.now().difference(fetchedAt) < const Duration(minutes: 15);
}

class PersonalizedRecommendation<T> {
  const PersonalizedRecommendation({
    required this.items,
    required this.matchedTagNames,
    required this.sourceId,
  });

  final List<T> items;
  final List<String> matchedTagNames;
  final String sourceId;

  bool get isTagBased => matchedTagNames.isNotEmpty;
}

/// 基于用户收藏标签的「高低人气混排」推荐引擎。
///
/// 防风控与源隔离原则：
/// 1. 仅读取本地已保存的收藏（及书架本地缓存）标签，不逐本拉取详情；
/// 2. 严格按当前源查询（热辣只查热辣、拷贝只查拷贝、JM 只查 JM、轻小说只查轻小说）；
/// 3. 每个推荐批次仅发起 2~4 次常规分页请求（1 页高人气 + 1 页中低人气随机偏移），
///    并在内存中缓存 15 分钟，避免高频刷库触发站点限流。
class PersonalizedRecommender {
  PersonalizedRecommender._();

  static const int _pageSize = 24;
  static const int _maxTagsPerRound = 2;

  static final Map<String, _CachedPool<Comic>> _comicPoolCache = {};
  static final Map<String, _CachedPool<NovelBook>> _novelPoolCache = {};

  /// 将高人气池与中低人气池按约 1:1 比例随机抽样合并，排除已收藏项，
  /// 最终按人气值从高到低排列（保留高人气头部作品的同时混入中低人气冷门佳作）。
  static List<T> stratifyByPopularity<T>({
    required List<T> highPool,
    required List<T> lowPool,
    required int Function(T item) popularityOf,
    required String Function(T item) keyOf,
    required Set<String> excludeKeys,
    required math.Random random,
    int targetCount = 30,
  }) {
    final seen = Set<String>.of(excludeKeys);
    final highCandidates = <T>[];
    for (final item in highPool) {
      final k = keyOf(item);
      if (k.isEmpty || !seen.add(k)) continue;
      highCandidates.add(item);
    }
    final lowCandidates = <T>[];
    for (final item in lowPool) {
      final k = keyOf(item);
      if (k.isEmpty || !seen.add(k)) continue;
      lowCandidates.add(item);
    }

    highCandidates.shuffle(random);
    lowCandidates.shuffle(random);

    final highQuota = targetCount ~/ 2;
    final lowQuota = targetCount - highQuota;

    final pickedHigh = highCandidates.take(highQuota).toList();
    final pickedLow = lowCandidates.take(lowQuota).toList();

    // 某一边候选不足时，用另一边剩余候补齐
    var remaining = targetCount - pickedHigh.length - pickedLow.length;
    if (remaining > 0 && highCandidates.length > pickedHigh.length) {
      pickedHigh.addAll(highCandidates.skip(pickedHigh.length).take(remaining));
      remaining = targetCount - pickedHigh.length - pickedLow.length;
    }
    if (remaining > 0 && lowCandidates.length > pickedLow.length) {
      pickedLow.addAll(lowCandidates.skip(pickedLow.length).take(remaining));
    }

    // 记录分桶标记：当部分源（如 JM 列表页）未返回真实点击数时，
    // 仍能保证高人气桶排在前、中低人气桶排在后。
    final scored = <({T item, int popular, int tier})>[
      for (final item in pickedHigh)
        (item: item, popular: popularityOf(item), tier: 1),
      for (final item in pickedLow)
        (item: item, popular: popularityOf(item), tier: 0),
    ];

    scored.sort((a, b) {
      final byPop = b.popular.compareTo(a.popular);
      if (byPop != 0) return byPop;
      return b.tier.compareTo(a.tier);
    });

    return [for (final entry in scored) entry.item];
  }

  /// 按权重不放回随机抽取最多 [maxCount] 个标签。
  static List<_TagSeed> _pickWeightedTags(
    List<_TagSeed> seeds,
    math.Random random,
    int maxCount,
  ) {
    if (seeds.isEmpty || maxCount <= 0) return const [];
    final pool = List<_TagSeed>.of(seeds);
    final picked = <_TagSeed>[];
    final target = math.min(maxCount, pool.length);
    for (var i = 0; i < target; i++) {
      final totalWeight = pool.fold<int>(0, (sum, s) => sum + s.weight);
      if (totalWeight <= 0) break;
      var roll = random.nextInt(totalWeight);
      var chosenIndex = 0;
      for (var j = 0; j < pool.length; j++) {
        roll -= pool[j].weight;
        if (roll < 0) {
          chosenIndex = j;
          break;
        }
      }
      picked.add(pool.removeAt(chosenIndex));
    }
    return picked;
  }

  static Future<({List<_TagSeed> tags, Set<String> exclude})>
  _collectComicFavoriteTags(String sourceId) async {
    final store = ComicFavoriteStore();
    await store.init();
    final favorites = store.items;
    final exclude = <String>{
      for (final entry in favorites)
        if (entry.comic.pathWord.isNotEmpty) entry.comic.pathWord,
    };

    final isJm = sourceId == JmMangaSource.sourceId;
    final preferred = <Comic>[];
    final fallback = <Comic>[];

    for (final entry in favorites) {
      final comic = entry.comic;
      final comicIsJm = JmMangaSource.isJmPathWord(comic.pathWord);
      if (isJm == comicIsJm) {
        preferred.add(comic);
      } else {
        fallback.add(comic);
      }
    }

    // 非 JM 源额外读取本地在线书架缓存（0 网络请求）
    if (!isJm) {
      try {
        final raw = await DataCache().get('bookshelf_comic');
        if (raw is Map) {
          final items = raw['items'];
          if (items is List) {
            for (final item in items) {
              if (item is! Map) continue;
              final comicMap = item['comic'];
              if (comicMap is! Map) continue;
              final comic = Comic.fromJson(Map<String, dynamic>.from(comicMap));
              if (comic.pathWord.isNotEmpty) {
                exclude.add(comic.pathWord);
                if (!JmMangaSource.isJmPathWord(comic.pathWord)) {
                  preferred.add(comic);
                }
              }
            }
          }
        }
      } catch (_) {
        // 缓存缺失或格式变更时静默忽略
      }
    }

    List<_TagSeed> extractSeeds(List<Comic> list) {
      final weights = <String, int>{};
      final names = <String, String>{};
      for (final comic in list) {
        final seenInComic = <String>{};
        for (final t in comic.themes) {
          final name = t.name.trim();
          final key = isJm ? name : t.pathWord.trim();
          if (key.isEmpty || name.isEmpty) continue;
          if (!seenInComic.add(key)) continue;
          weights[key] = (weights[key] ?? 0) + 1;
          names[key] = name;
        }
      }
      return [
        for (final entry in weights.entries)
          _TagSeed(
            key: entry.key,
            name: names[entry.key] ?? entry.key,
            weight: entry.value,
          ),
      ];
    }

    var seeds = extractSeeds(preferred);
    if (seeds.isEmpty && fallback.isNotEmpty) {
      // 例如 JM 尚未收藏带标签的作品，但其他收藏里有标签名，可借标签关键词搜 JM 库
      seeds = extractSeeds(fallback);
    }
    return (tags: seeds, exclude: exclude);
  }

  static Future<({List<_TagSeed> tags, Set<String> exclude})>
  _collectNovelFavoriteTags() async {
    final store = NovelFavoriteStore();
    await store.init();
    final favorites = store.items;
    final exclude = <String>{
      for (final entry in favorites)
        if (entry.book.pathWord.isNotEmpty) entry.book.pathWord,
    };

    final weights = <String, int>{};
    final names = <String, String>{};
    for (final entry in favorites) {
      final seenInBook = <String>{};
      for (final tag in entry.book.themes) {
        final key = tag.pathWord.trim();
        final name = tag.name.trim();
        if (key.isEmpty || name.isEmpty) continue;
        if (!seenInBook.add(key)) continue;
        weights[key] = (weights[key] ?? 0) + 1;
        names[key] = name;
      }
    }
    final seeds = [
      for (final entry in weights.entries)
        _TagSeed(
          key: entry.key,
          name: names[entry.key] ?? entry.key,
          weight: entry.value,
        ),
    ];
    return (tags: seeds, exclude: exclude);
  }

  /// 为当前漫画源（`hot` / `copy` / `jm`）生成基于收藏标签、高低人气混排的随机推荐。
  static Future<PersonalizedRecommendation<Comic>> recommendComics({
    required String sourceId,
    required ApiClient api,
    math.Random? random,
    bool forceRefresh = false,
    int count = 30,
  }) async {
    final rng = random ?? math.Random();
    final fav = await _collectComicFavoriteTags(sourceId);
    final pickedTags = _pickWeightedTags(fav.tags, rng, _maxTagsPerRound);

    final highPool = <Comic>[];
    final lowPool = <Comic>[];
    final matchedNames = <String>[];

    Future<void> fetchForTag(_TagSeed? tag) async {
      final tagKey = tag?.key ?? '';
      final cacheKey = '$sourceId::$tagKey';
      if (!forceRefresh) {
        final cached = _comicPoolCache[cacheKey];
        if (cached != null && cached.isFresh) {
          highPool.addAll(cached.high);
          lowPool.addAll(cached.low);
          if (tag != null &&
              (cached.high.isNotEmpty || cached.low.isNotEmpty)) {
            matchedNames.add(tag.name);
          }
          return;
        }
      }

      final pair = await _fetchComicBands(
        sourceId: sourceId,
        api: api,
        tagKey: tagKey,
        random: rng,
      );
      _comicPoolCache[cacheKey] = _CachedPool<Comic>(
        high: pair.high,
        low: pair.low,
        fetchedAt: DateTime.now(),
      );
      highPool.addAll(pair.high);
      lowPool.addAll(pair.low);
      if (tag != null && (pair.high.isNotEmpty || pair.low.isNotEmpty)) {
        matchedNames.add(tag.name);
      }
    }

    if (pickedTags.isNotEmpty) {
      for (final tag in pickedTags) {
        try {
          await fetchForTag(tag);
        } catch (_) {
          // 单个标签请求失败时跳过，不阻塞其余标签或兜底推荐
        }
      }
    }

    // 若用户无收藏标签，或所选标签在当前源未命中足够作品，兜底从当前源全库高低人气混排抽样
    if (highPool.length + lowPool.length < count ~/ 2) {
      await fetchForTag(null);
    }

    final items = stratifyByPopularity<Comic>(
      highPool: highPool,
      lowPool: lowPool,
      popularityOf: (c) => c.popular,
      keyOf: (c) => c.pathWord,
      excludeKeys: fav.exclude,
      random: rng,
      targetCount: count,
    );

    return PersonalizedRecommendation<Comic>(
      items: items,
      matchedTagNames: matchedNames,
      sourceId: sourceId,
    );
  }

  static Future<({List<Comic> high, List<Comic> low})> _fetchComicBands({
    required String sourceId,
    required ApiClient api,
    required String tagKey,
    required math.Random random,
  }) async {
    if (sourceId == JmMangaSource.sourceId) {
      final first = tagKey.isNotEmpty
          ? await api.jmManga.search(tagKey, ordering: 'mv')
          : await api.jmManga.getCategoryPage(ordering: 'mv');
      final high = first.list;
      final pageLen = high.isEmpty ? 20 : high.length;
      final totalPages = first.total > pageLen
          ? (first.total / pageLen).ceil()
          : 1;
      final maxPage = math.min(totalPages, 12);
      var low = const <Comic>[];
      if (maxPage >= 2) {
        final minPage = maxPage >= 3 ? 3 : 2;
        final lowPage = minPage + random.nextInt(maxPage - minPage + 1);
        final second = tagKey.isNotEmpty
            ? await api.jmManga.search(tagKey, page: lowPage, ordering: 'mv')
            : await api.jmManga.getCategoryPage(ordering: 'mv', page: lowPage);
        low = second.list;
      }
      return (high: high, low: low);
    }

    Future<({List<Comic> list, int total})> fetchPage(int offset) {
      if (sourceId == 'copy') {
        return api.manga.getCopyComicList(
          limit: _pageSize,
          offset: offset,
          theme: tagKey.isEmpty ? null : tagKey,
        );
      }
      return api.manga.getComicList(
        limit: _pageSize,
        offset: offset,
        theme: tagKey.isEmpty ? null : tagKey,
      );
    }

    final first = await fetchPage(0);
    final high = first.list;
    var low = const <Comic>[];
    if (first.total > _pageSize * 2) {
      final maxOffset = math.min(first.total - _pageSize, 400);
      final minOffset = math.min(
        math.max(_pageSize, (first.total * 0.25).round()),
        maxOffset,
      );
      final span = math.max(1, maxOffset - minOffset + 1);
      final lowOffset = minOffset + random.nextInt(span);
      final second = await fetchPage(lowOffset);
      low = second.list;
    }
    return (high: high, low: low);
  }

  /// 为轻小说生成基于轻小说收藏标签、高低人气混排的随机推荐（仅查 `/api/v3/books`）。
  static Future<PersonalizedRecommendation<NovelBook>> recommendNovels({
    required NovelApi api,
    math.Random? random,
    bool forceRefresh = false,
    int count = 30,
  }) async {
    final rng = random ?? math.Random();
    final fav = await _collectNovelFavoriteTags();
    final pickedTags = _pickWeightedTags(fav.tags, rng, _maxTagsPerRound);

    final highPool = <NovelBook>[];
    final lowPool = <NovelBook>[];
    final matchedNames = <String>[];

    Future<void> fetchForTag(_TagSeed? tag) async {
      final tagKey = tag?.key ?? '';
      final cacheKey = 'novel::$tagKey';
      if (!forceRefresh) {
        final cached = _novelPoolCache[cacheKey];
        if (cached != null && cached.isFresh) {
          highPool.addAll(cached.high);
          lowPool.addAll(cached.low);
          if (tag != null &&
              (cached.high.isNotEmpty || cached.low.isNotEmpty)) {
            matchedNames.add(tag.name);
          }
          return;
        }
      }

      final first = await api.getBooks(theme: tagKey, limit: _pageSize);
      final high = first.list;
      var low = const <NovelBook>[];
      if (first.total > _pageSize * 2) {
        final maxOffset = math.min(first.total - _pageSize, 300);
        final minOffset = math.min(
          math.max(_pageSize, (first.total * 0.25).round()),
          maxOffset,
        );
        final span = math.max(1, maxOffset - minOffset + 1);
        final lowOffset = minOffset + rng.nextInt(span);
        final second = await api.getBooks(
          theme: tagKey,
          limit: _pageSize,
          offset: lowOffset,
        );
        low = second.list;
      }

      _novelPoolCache[cacheKey] = _CachedPool<NovelBook>(
        high: high,
        low: low,
        fetchedAt: DateTime.now(),
      );
      highPool.addAll(high);
      lowPool.addAll(low);
      if (tag != null && (high.isNotEmpty || low.isNotEmpty)) {
        matchedNames.add(tag.name);
      }
    }

    if (pickedTags.isNotEmpty) {
      for (final tag in pickedTags) {
        try {
          await fetchForTag(tag);
        } catch (_) {
          // 单个标签失败不影响其余推荐
        }
      }
    }

    if (highPool.length + lowPool.length < count ~/ 2) {
      await fetchForTag(null);
    }

    final items = stratifyByPopularity<NovelBook>(
      highPool: highPool,
      lowPool: lowPool,
      popularityOf: (b) => b.popular,
      keyOf: (b) => b.pathWord,
      excludeKeys: fav.exclude,
      random: rng,
      targetCount: count,
    );

    return PersonalizedRecommendation<NovelBook>(
      items: items,
      matchedTagNames: matchedNames,
      sourceId: 'novel',
    );
  }
}
