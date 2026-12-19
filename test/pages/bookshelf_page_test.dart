import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:luobo_read/api/api_client.dart';
import 'package:luobo_read/api/manga/manga_api.dart';
import 'package:luobo_read/api/novel/novel_api.dart';
import 'package:luobo_read/models/api_ordering.dart';
import 'package:luobo_read/models/comic.dart' hide Theme;
import 'package:luobo_read/models/novel.dart';
import 'package:luobo_read/pages/bookshelf_page.dart';
import 'package:luobo_read/providers/app_providers.dart';
import 'package:luobo_read/providers/epub_providers.dart';
import 'package:luobo_read/providers/novel_providers.dart';
import 'package:luobo_read/providers/repository_providers.dart';
import 'package:luobo_read/repositories/bookshelf_repository.dart';
import 'package:luobo_read/repositories/epub_library.dart';
import 'package:luobo_read/repositories/novel_bookshelf_repository.dart';
import 'package:luobo_read/routing/app_router.dart';
import 'package:luobo_read/utils/comic_favorite_store.dart';
import 'package:luobo_read/utils/novel_favorite_store.dart';
import 'package:luobo_read/utils/reading_history.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../novel_api_test.dart' show NovelTestUser;
import '../test_helpers.dart';
import 'search_page_test_support.dart' show installSearchImageCache;

class _User extends NovelTestUser {
  @override
  bool showNovel = true;

  @override
  bool get isLoggedIn => isCopyLoggedIn;

  @override
  bool get isCopyLoggedIn => copyToken?.isNotEmpty == true;

  @override
  String get bookshelfOrdering => ApiOrdering.datetimeUpdated;
}

class _MangaApi extends Fake implements MangaApi {
  int calls = 0;

  @override
  Future<({List<BookshelfItem> list, int total})> getBookshelf({
    int limit = 18,
    int offset = 0,
    String ordering = ApiOrdering.datetimeUpdated,
  }) async {
    calls++;
    return (list: const <BookshelfItem>[], total: 0);
  }
}

class _Client extends Fake implements ApiClient {
  _Client(this.manga);

  @override
  final MangaApi manga;
}

class _ComicRepo extends ComicBookshelfRepository {
  @override
  Future<ComicBookshelfData?> loadFromCache() async => null;

  @override
  Future<void> saveToCache(ComicBookshelfData data) async {}
}

class _NovelApi extends Fake implements NovelApi {
  _NovelApi(this.user);
  final _User user;

  @override
  String get cacheScope => user.copyToken ?? 'guest';
}

class _NovelRepo extends NovelBookshelfRepository {
  _NovelRepo(NovelApi api) : super(api: api);

  int calls = 0;

  @override
  Future<NovelShelfCache> load({String? ordering}) async {
    calls++;
    return NovelShelfCache(
      items: const [],
      total: 0,
      scope: 'account',
      cacheTime: DateTime.now(),
    );
  }

  @override
  Future<NovelShelfCache> forceRefreshApi({String? ordering}) =>
      load(ordering: ordering);
}

class _LocalLibrary extends EpubLibrary {
  int calls = 0;
  final books = <EpubBook>[];

  @override
  Future<List<EpubBook>> listBooks() async {
    ++calls;
    return List.of(books);
  }

  @override
  Future<File?> coverFile(String id) async => null;

  @override
  Future<void> deleteBook(String id, {bool deleteOriginal = false}) async =>
      books.removeWhere((book) => book.id == id);
}

class _Harness {
  final user = _User()..copyToken = 'account';
  final library = _LocalLibrary();
  final manga = _MangaApi();
  final comicRepo = _ComicRepo();
  late final novelApi = _NovelApi(user);
  late final novelRepo = _NovelRepo(novelApi);

  Future<void> pump(
    WidgetTester tester, {
    bool dark = false,
    bool withRouter = false,
  }) async {
    final router = withRouter
        ? GoRouter(
            routes: [
              GoRoute(path: '/', builder: (_, _) => const BookshelfPage()),
              GoRoute(
                path: '/detail/:pathWord',
                name: AppRoutes.comicDetail,
                builder: (_, _) => const Scaffold(body: Text('详情目标')),
              ),
              GoRoute(
                path: '/novel/:pathWord',
                name: AppRoutes.novelDetail,
                builder: (_, _) => const Scaffold(body: Text('小说详情目标')),
              ),
            ],
          )
        : null;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      router?.dispose();
      novelRepo.dispose();
      user.dispose();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          userManagerProvider.overrideWithValue(user),
          epubLibraryProvider.overrideWithValue(library),
          apiClientProvider.overrideWithValue(_Client(manga)),
          comicBookshelfRepoProvider.overrideWithValue(comicRepo),
          novelApiProvider.overrideWithValue(novelApi),
          novelShelfRepoProvider.overrideWithValue(novelRepo),
        ],
        child: wrapWithApp(
          Theme(
            data: ThemeData(
              brightness: dark ? Brightness.dark : Brightness.light,
            ),
            child: router == null
                ? const BookshelfPage()
                : Router.withConfig(config: router),
          ),
          wrapInScaffold: false,
        ),
      ),
    );
    await settle(tester);
  }
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(installSearchImageCache);
  setUp(() async {
    await ReadingHistory.flush();
    SharedPreferences.setMockInitialValues({});
    setupSecureCredentialStoreForTest();
    await ComicFavoriteStore().resetForTesting();
    await NovelFavoriteStore().resetForTesting();
  });
  tearDown(() async {
    await ReadingHistory.flush();
    teardownSecureCredentialStoreForTest();
  });

  testWidgets('书架只显示收藏与本地标签，不加载在线书架、书库与轻小说', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = _Harness();
    await h.pump(tester);

    expect(find.widgetWithText(Tab, '收藏'), findsOneWidget);
    expect(find.widgetWithText(Tab, '本地'), findsOneWidget);
    expect(find.widgetWithText(Tab, '漫画'), findsNothing);
    expect(find.widgetWithText(Tab, '轻小说'), findsNothing);
    expect(find.text('还没有导入 EPUB'), findsNothing);
    // 进入书架即读出本地作品数，但不挂载未访问的本地网格。
    expect(h.library.calls, 1);
    expect(h.manga.calls, 0);
    expect(h.novelRepo.calls, 0);
    expect(find.text('还没有收藏漫画'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('收藏页展示本地收藏漫画，点击进入详情', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = _Harness();
    await tester.runAsync(
      () => ComicFavoriteStore().toggle(
        Comic(name: '收藏漫画', pathWord: 'fav-comic', cover: ''),
      ),
    );
    await h.pump(tester, withRouter: true);

    expect(find.widgetWithText(Tab, '收藏 (1)'), findsOneWidget);
    expect(find.text('收藏漫画'), findsOneWidget);
    await tester.tap(find.text('收藏漫画'));
    await settle(tester);
    expect(find.text('详情目标'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('取消收藏后收藏页实时更新为空状态', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final comic = Comic(name: '收藏漫画', pathWord: 'fav-comic', cover: '');
    final h = _Harness();
    await tester.runAsync(() => ComicFavoriteStore().toggle(comic));
    await h.pump(tester);
    expect(find.text('收藏漫画'), findsOneWidget);

    await tester.runAsync(() => ComicFavoriteStore().toggle(comic));
    await settle(tester);
    expect(find.text('收藏漫画'), findsNothing);
    expect(find.text('还没有收藏漫画'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('收藏卡片显示阅读话数进度、连载状态与更新角标', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = _Harness();
    final comic = Comic(
      name: '连载漫画',
      pathWord: 'fav-progress',
      cover: '',
      lastChapterId: 'ch-1',
      datetimeUpdated: '2026-01-01T00:00:00Z',
      status: const {'value': 0, 'display': '连载中'},
      groups: {
        'default': ComicGroup(pathWord: 'default', count: 100, name: '默认'),
      },
    );
    await tester.runAsync(() async {
      await ComicFavoriteStore().toggle(comic);
      await ComicFavoriteStore().updateReadingProgress(
        pathWord: 'fav-progress',
        chapterName: '第90话',
        chapterNumber: 90,
      );
      await ComicFavoriteStore().flush();
    });
    await h.pump(tester);
    expect(find.text('连载漫画'), findsOneWidget);
    expect(find.text('90/100话'), findsOneWidget);
    expect(find.text('连载中'), findsOneWidget);
    expect(find.text('更新'), findsNothing);

    await tester.runAsync(
      () => ComicFavoriteStore().refreshComicMetadata(
        Comic(
          name: '连载漫画',
          pathWord: 'fav-progress',
          cover: '',
          lastChapterId: 'ch-2',
          datetimeUpdated: '2026-02-01T00:00:00Z',
          status: const {'value': 1, 'display': '已完结'},
          groups: {
            'default': ComicGroup(pathWord: 'default', count: 100, name: '默认'),
          },
        ),
      ),
    );
    await settle(tester);
    expect(find.text('更新'), findsOneWidget);
    expect(find.text('已完结'), findsOneWidget);
    expect(find.text('90/100话'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('收藏页区分漫画与轻小说并支持筛选，点击轻小说进入小说详情', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = _Harness();
    await tester.runAsync(
      () => ComicFavoriteStore().toggle(
        Comic(name: '收藏漫画', pathWord: 'fav-comic', cover: ''),
      ),
    );
    await tester.runAsync(
      () => NovelFavoriteStore().toggle(
        const NovelBook(pathWord: 'fav-novel', name: '收藏轻小说'),
      ),
    );
    await h.pump(tester, withRouter: true);

    expect(find.widgetWithText(Tab, '收藏 (2)'), findsOneWidget);
    expect(find.text('收藏漫画'), findsOneWidget);
    expect(find.text('收藏轻小说'), findsOneWidget);
    expect(find.text('漫画'), findsOneWidget);
    expect(find.text('轻小说'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, '轻小说 (1)'));
    await settle(tester);
    expect(find.text('收藏轻小说'), findsOneWidget);
    expect(find.text('收藏漫画'), findsNothing);

    await tester.tap(find.widgetWithText(FilterChip, '漫画 (1)'));
    await settle(tester);
    expect(find.text('收藏漫画'), findsOneWidget);
    expect(find.text('收藏轻小说'), findsNothing);

    await tester.tap(find.widgetWithText(FilterChip, '全部 (2)'));
    await settle(tester);
    expect(find.text('收藏漫画'), findsOneWidget);
    expect(find.text('收藏轻小说'), findsOneWidget);

    await tester.tap(find.text('收藏轻小说'));
    await settle(tester);
    expect(find.text('小说详情目标'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('本地是独立书架标签，未登录或隐藏轻小说时也保留', (tester) async {
    tester.view.physicalSize = const Size(320, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = _Harness()..user.copyToken = null;
    await h.pump(tester);
    expect(find.text('还没有导入 EPUB'), findsNothing);
    expect(find.text('本地 (0)'), findsNothing);
    expect(h.library.calls, 1);

    await tester.tap(find.text('本地'));
    await settle(tester);
    expect(find.text('还没有导入 EPUB'), findsOneWidget);
    expect(find.widgetWithText(FloatingActionButton, '导入'), findsOneWidget);
    expect(h.library.calls, 1);

    h.user
      ..showNovel = false
      ..copyToken = null;
    await settle(tester);
    expect(find.widgetWithText(Tab, '轻小说'), findsNothing);
    expect(
      find.byKey(const ValueKey('local_bookshelf_section_novel')),
      findsOneWidget,
    );
    expect(find.text('还没有导入 EPUB'), findsOneWidget);
    expect(h.library.calls, 1);
    expect(h.manga.calls, 0);
    expect(h.novelRepo.calls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('本地标签统计作品而非卷，并在批量删除后更新', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = _Harness()..user.copyToken = null;
    h.library.books.addAll(const [
      EpubBook(id: 'one', title: '示例作品 8'),
      EpubBook(id: 'two', title: '示例作品 12'),
      EpubBook(id: 'three', title: '独立作品'),
    ]);
    await h.pump(tester);
    expect(find.text('本地 (2)'), findsOneWidget);
    expect(find.text('本地 (3)'), findsNothing);
    expect(find.text('独立作品'), findsNothing);
    await tester.tap(find.text('本地 (2)'));
    await settle(tester);
    expect(find.text('示例作品'), findsOneWidget);
    expect(find.text('2 卷'), findsNothing);
    expect(h.library.calls, 1);

    expect(find.text('多选'), findsNothing);
    final fab = find.widgetWithText(FloatingActionButton, '导入');
    expect(fab.hitTestable(), findsOneWidget);
    final rect = tester.getRect(fab);
    expect(rect.right, closeTo(375 - 16, 1));
    expect(rect.bottom, closeTo(812 - 16, 1));
    await tester.longPress(find.text('示例作品'));
    await settle(tester);
    expect(fab, findsNothing);
    expect(find.text('已选 1 部'), findsOneWidget);
    await tester.tap(find.byTooltip('删除'));
    await settle(tester);
    await tester.tap(find.text('删除'));
    await settle(tester);
    expect(h.library.books.map((book) => book.id), ['three']);
    expect(find.text('本地 (1)'), findsOneWidget);
    expect(find.text('独立作品'), findsOneWidget);
    expect(find.text('2 卷'), findsNothing);
    expect(h.library.calls, 2);
  });

  testWidgets('本地书架滚动后仍可进入和退出多选', (tester) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = _Harness()..user.copyToken = null;
    for (var i = 0; i < 24; i++) {
      h.library.books.add(EpubBook(id: 'local-$i', title: '独立作品-$i'));
    }
    await h.pump(tester);
    await tester.tap(find.text('本地 (24)'));
    await settle(tester);

    final first = find.text('独立作品-0');
    final position = Scrollable.of(tester.element(first)).position;
    await tester.drag(first, const Offset(0, -480));
    await settle(tester);
    expect(position.pixels, greaterThan(0));
    expect(
      find.widgetWithText(FloatingActionButton, '导入').hitTestable(),
      findsOneWidget,
    );
    final card = find.textContaining('独立作品-').hitTestable().first;
    await tester.longPress(card);
    await settle(tester);
    expect(find.text('已选 1 部'), findsOneWidget);
    await tester.tap(find.byTooltip('全选').hitTestable());
    await settle(tester);
    expect(find.text('已选 24 部'), findsOneWidget);
    await tester.tap(find.byTooltip('取消').hitTestable());
    await settle(tester);
    expect(find.text('已选 24 部'), findsNothing);
    expect(h.library.books, hasLength(24));
    expect(tester.takeException(), isNull);
  });
}
