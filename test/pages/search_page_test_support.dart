import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/api/api_client.dart';
import 'package:luobo_read/api/manga/manga_api.dart';
import 'package:luobo_read/l10n/app_localizations.dart';
import 'package:luobo_read/models/api_ordering.dart';
import 'package:luobo_read/models/comic.dart' as m;
import 'package:luobo_read/pages/search_page.dart';
import 'package:luobo_read/repositories/popular_top_comics_repository.dart';

/// 列表交互测试只保留封面占位，不访问图片网络、目录插件或磁盘缓存。
void installSearchImageCache() {
  CachedNetworkImageProvider.defaultCacheManager = _PlaceholderImageCache();
}

class _PlaceholderImageCache extends Fake
    implements BaseCacheManager, ImageCacheManager {
  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) => const Stream.empty();

  @override
  Stream<FileResponse> getImageFile(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
    int? maxHeight,
    int? maxWidth,
  }) => const Stream.empty();
}

typedef ComicPage = ({List<m.Comic> list, int total});

List<m.Comic> testComics(String prefix, int count) => [
  for (var i = 0; i < count; i++)
    m.Comic(name: '$prefix$i', pathWord: '${prefix}_$i', cover: ''),
];

/// 每个请求独立持有 Completer，可让旧请求在新请求之前或之后成功/失败。
class PendingComicRequest {
  PendingComicRequest({
    required this.offset,
    this.query,
    this.ordering,
    this.limit,
  });

  final int offset;
  final String? query;
  final String? ordering;
  final int? limit;
  final response = Completer<ComicPage>();

  void succeed(List<String> names, {int? total}) {
    response.complete(comicPage(names, total: total));
  }

  void complete(ComicPage page) => response.complete(page);

  void fail() => response.completeError(StateError('受控请求失败'));
}

ComicPage comicPage(List<String> names, {int? total}) => (
  list: [
    for (final name in names) m.Comic(name: name, pathWord: name, cover: ''),
  ],
  total: total ?? names.length,
);

class ControlledMangaApi extends Fake implements MangaApi {
  final searches = <PendingComicRequest>[];
  final listings = <PendingComicRequest>[];

  @override
  Future<ComicPage> searchComics(
    String query, {
    int limit = 20,
    int offset = 0,
  }) {
    final request = PendingComicRequest(
      offset: offset,
      query: query,
      limit: limit,
    );
    searches.add(request);
    return request.response.future;
  }

  @override
  Future<ComicPage> getComicList({
    String ordering = ApiOrdering.popular,
    int limit = 21,
    int offset = 0,
    String? theme,
    String? author,
  }) {
    final request = PendingComicRequest(
      offset: offset,
      ordering: ordering,
      limit: limit,
    );
    listings.add(request);
    return request.response.future;
  }
}

class SearchTestApiClient extends Fake implements ApiClient {
  SearchTestApiClient(this.manga);

  @override
  final ControlledMangaApi manga;
}

/// 保留仓库的缓存/强制刷新接口语义，数据源与失败由测试控制。
class MemoryPopularTopRepository extends PopularTopComicsRepository {
  MemoryPopularTopRepository({required super.api})
    : pool = testComics('热门', 60);

  List<m.Comic> pool;
  Future<List<m.Comic>> Function()? loader;
  Future<List<m.Comic>> Function()? refreshLoader;
  int loadCalls = 0;
  int refreshCalls = 0;

  @override
  Future<List<m.Comic>> load() {
    loadCalls++;
    return loader?.call() ?? Future.value(pool);
  }

  @override
  Future<List<m.Comic>> forceRefreshApi() {
    refreshCalls++;
    return refreshLoader?.call() ?? loader?.call() ?? Future.value(pool);
  }
}

class SearchTestRig {
  final manga = ControlledMangaApi();
  late final api = SearchTestApiClient(manga);
  late final recommendations = MemoryPopularTopRepository(api: api);

  Widget get page =>
      SearchPage(api: api, recommendationRepository: recommendations);
}

Widget searchTestApp(Widget child, {double textScale = 1}) => MaterialApp(
  locale: const Locale('zh'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: child,
);

/// 持续骨架动画不会停止调度帧，不能在受控请求完成前 pumpAndSettle。
Future<void> pumpSearchFrames(WidgetTester tester, {int count = 8}) async {
  for (var i = 0; i < count; i++) {
    // AppStorage 缓存的 prefs future 建于测试真实异步区，需让该区完成存储回调。
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> submitSearch(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(TextField), query);
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await pumpSearchFrames(tester);
}
