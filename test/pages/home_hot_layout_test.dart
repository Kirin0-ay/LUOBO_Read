import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/models/comic.dart' hide Theme;
import 'package:luobo_read/models/user_manager.dart';
import 'package:luobo_read/pages/home_page.dart';
import 'package:luobo_read/providers/repository_providers.dart';
import 'package:luobo_read/repositories/manga_home_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';
import 'search_page_test_support.dart' show installSearchImageCache;

class _HotHomeRepository extends MangaHomeRepository {
  _HotHomeRepository(this.data);

  final MangaHomeData data;

  @override
  Future<MangaHomeData?> loadAFromCache() async => data;

  @override
  Future<MangaHomeData> loadA() async => data;
}

MangaHomeData _homeData([int count = 12]) => MangaHomeData(
  home: const MangaHome(),
  popularRanking: [
    for (var i = 0; i < count; i++)
      Comic(
        name: i == 0 ? '热度第一' : '热度$i',
        pathWord: 'hot-$i',
        cover: '',
        popular: 100 - i,
      ),
  ],
  recentUpdates: [
    for (var i = 0; i < count; i++)
      Comic(name: i == 0 ? '最近更新作品' : '更新$i', pathWord: 'new-$i', cover: ''),
  ],
);

Future<void> _mount(WidgetTester tester, Size size, {int count = 12}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        mangaHomeRepositoryProvider.overrideWithValue(
          _HotHomeRepository(_homeData(count)),
        ),
      ],
      child: wrapWithApp(const HomePage(), wrapInScaffold: false),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  setUpAll(installSearchImageCache);

  setUp(() async {
    setupSecureCredentialStoreForTest();
    SharedPreferences.setMockInitialValues({
      'manga_home_source': 'hot',
      'banner_visible': false,
    });
    await UserManager().init();
  });

  tearDown(teardownSecureCredentialStoreForTest);

  testWidgets('热辣首页上下两块：热度排行在上，最近更新在下，各两行', (tester) async {
    await _mount(tester, const Size(1200, 1800), count: 32);

    expect(find.text('漫画热度排行'), findsOneWidget);
    expect(find.text('最近更新'), findsOneWidget);
    expect(find.text('全站阅读热度榜'), findsOneWidget);
    expect(find.text('最近更新的作品'), findsOneWidget);
    expect(find.text('热门推荐'), findsNothing);
    expect(find.text('漫画排行'), findsNothing);
    expect(find.text('热度第一'), findsOneWidget);
    expect(find.text('最近更新作品'), findsOneWidget);

    final popularHeader = tester.getCenter(find.text('漫画热度排行'));
    final recentHeader = tester.getCenter(find.text('最近更新'));
    expect(popularHeader.dy, lessThan(recentHeader.dy));
    expect(recentHeader.dy - popularHeader.dy, greaterThan(300));

    final grids = tester.widgetList<GridView>(find.byType(GridView)).toList();
    expect(grids, hasLength(2));
    for (final grid in grids) {
      final delegate =
          grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect(delegate.crossAxisCount, greaterThan(6));
      expect(
        grid.childrenDelegate.estimatedChildCount,
        delegate.crossAxisCount * 2,
      );
    }

    expect(find.byType(RefreshIndicator), findsNothing);
    expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('热辣首页宽屏按窗口大小增加列数并保持卡片比例', (tester) async {
    await _mount(tester, const Size(2400, 1800), count: 32);

    final grids = tester.widgetList<GridView>(find.byType(GridView)).toList();
    expect(grids, hasLength(2));
    for (final grid in grids) {
      final delegate =
          grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect(delegate.crossAxisCount, greaterThan(6));
      expect(
        grid.childrenDelegate.estimatedChildCount,
        delegate.crossAxisCount * 2,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('热辣首页窄屏顺序显示热度排行与最近更新', (tester) async {
    await _mount(tester, const Size(375, 1800));

    expect(find.text('漫画热度排行'), findsOneWidget);
    expect(find.text('最近更新'), findsOneWidget);
    expect(find.text('热门推荐'), findsNothing);
    expect(find.text('漫画排行'), findsNothing);
    final popularHeader = tester.getCenter(find.text('漫画热度排行'));
    final recentHeader = tester.getCenter(find.text('最近更新'));
    expect(popularHeader.dy, lessThan(recentHeader.dy));
    expect(find.byType(RefreshIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
