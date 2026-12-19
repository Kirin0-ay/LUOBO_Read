import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/api/api_client.dart';
import 'package:luobo_read/api/manga/manga_api.dart';
import 'package:luobo_read/models/api_ordering.dart';
import 'package:luobo_read/models/comic.dart' as m;
import 'package:luobo_read/pages/home_page.dart' show ComicCard;
import 'package:luobo_read/pages/ranking_page.dart';
import 'package:luobo_read/widgets/filter_chip_row.dart';

import '../test_helpers.dart';
import 'search_page_test_support.dart' show installSearchImageCache;

class _FakeMangaApi extends Fake implements MangaApi {
  int pageTotal = 4;
  final listCalls = <({String ordering, String? theme})>[];
  final copyListCalls = <({String ordering, String? theme, String? top})>[];

  @override
  Future<List<m.Theme>> getComicTags() async => [
    m.Theme(name: '冒险', pathWord: 'maoxian', count: 100),
    m.Theme(name: '爱情', pathWord: 'aiqing', count: 500),
  ];

  @override
  Future<m.CopyFilterOptions> getCopyFilterOptions() async =>
      m.CopyFilterOptions(
        tops: [
          m.Theme(name: '日漫', pathWord: 'japan'),
          m.Theme(name: '韩漫', pathWord: 'korea'),
          m.Theme(name: '美漫', pathWord: 'west'),
          m.Theme(name: '已完结', pathWord: 'finish'),
        ],
      );

  @override
  Future<({List<m.Comic> list, int total})> getCopyComicList({
    String ordering = ApiOrdering.popular,
    int limit = 21,
    int offset = 0,
    String? theme,
    String? top,
  }) async {
    copyListCalls.add((ordering: ordering, theme: theme, top: top));
    if (theme != null && top == null) {
      return (
        list: [
          for (var i = 0; i < 4; i++)
            m.Comic(name: '分页$i', pathWord: 'page-$i', cover: ''),
        ],
        total: 100,
      );
    }
    final total = switch (top) {
      'japan' => 50000,
      'west' => 8000,
      'korea' => 4000,
      _ => 0,
    };
    return (list: const <m.Comic>[], total: total);
  }

  @override
  Future<({List<m.Comic> list, int total})> getComicList({
    String ordering = ApiOrdering.popular,
    int limit = 21,
    int offset = 0,
    String? theme,
    String? author,
  }) async {
    listCalls.add((ordering: ordering, theme: theme));
    final count = pageTotal == 4 ? 4 : 21;
    return (
      list: [
        for (var i = 0; i < count; i++)
          m.Comic(name: '漫画$i', pathWord: 'comic-$i', cover: ''),
      ],
      total: pageTotal,
    );
  }
}

class _FakeApiClient extends Fake implements ApiClient {
  _FakeApiClient(this.manga);

  @override
  final MangaApi manga;
}

void main() {
  setUpAll(installSearchImageCache);

  testWidgets('排行页占满全屏并带题材标签与按数量排序的国家筛选', (tester) async {
    tester.view.physicalSize = const Size(1920, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final manga = _FakeMangaApi();
    await tester.pumpWidget(
      wrapWithApp(RankingPage(api: _FakeApiClient(manga))),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('爱情'), findsOneWidget);
    expect(find.text('冒险'), findsOneWidget);
    expect(find.text('国家'), findsOneWidget);
    expect(find.text('已完结'), findsNothing);

    final japanX = tester.getTopLeft(find.text('日漫')).dx;
    final westX = tester.getTopLeft(find.text('美漫')).dx;
    final koreaX = tester.getTopLeft(find.text('韩漫')).dx;
    expect(japanX, lessThan(westX));
    expect(westX, lessThan(koreaX));

    expect(tester.getTopLeft(find.byType(ComicCard).first).dx, 16);

    await tester.tap(find.text('爱情'));
    await tester.pump();
    await tester.pump();
    expect(manga.listCalls.last.theme, 'aiqing');

    await tester.tap(find.text('韩漫'));
    await tester.pump();
    await tester.pump();
    expect(manga.listCalls.length, 2);
    expect(manga.copyListCalls.last.top, 'korea');
    expect(manga.copyListCalls.last.theme, 'aiqing');

    await tester.tap(find.byType(FilterTagsToggleButton));
    await tester.pump();
    expect(find.text('全部标签'), findsOneWidget);
    expect(find.textContaining('500'), findsOneWidget);
  });

  testWidgets('排行页下滑自动加载下一页且不显示加载更多按钮', (tester) async {
    tester.view.physicalSize = const Size(1920, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final manga = _FakeMangaApi()..pageTotal = 100;
    await tester.pumpWidget(
      wrapWithApp(RankingPage(api: _FakeApiClient(manga))),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(manga.listCalls.length, greaterThan(1));
    expect(find.textContaining('加载更多'), findsNothing);
  });
}
