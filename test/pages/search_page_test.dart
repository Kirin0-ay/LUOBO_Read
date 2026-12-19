import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:luobo_read/l10n/app_localizations.dart';
import 'package:luobo_read/pages/home_page.dart' show ComicCard;
import 'package:luobo_read/pages/search_page.dart';
import 'package:luobo_read/routing/app_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';
import 'search_page_test_support.dart';

void _configureView(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpSearchFrames(tester);
  });
}

Future<void> _pumpPage(
  WidgetTester tester,
  SearchTestRig rig, {
  Size size = const Size(480, 960),
  double textScale = 1,
  int randomSeed = 1,
}) async {
  _configureView(tester, size);
  await tester.pumpWidget(
    searchTestApp(
      SearchPage(
        api: rig.api,
        recommendationRepository: rig.recommendations,
        random: Random(randomSeed),
      ),
      textScale: textScale,
    ),
  );
  await pumpSearchFrames(tester);
}

AppLocalizations _l10n(WidgetTester tester) =>
    AppLocalizations.of(tester.element(find.byType(SearchPage).first))!;

List<String> _visibleComics(WidgetTester tester) => tester
    .widgetList<ComicCard>(find.byType(ComicCard))
    .map((card) => card.comic.name)
    .toList();

int _gridChildCount(WidgetTester tester) {
  final grid = tester.widget<SliverGrid>(find.byType(SliverGrid).first);
  return (grid.delegate as SliverChildBuilderDelegate).childCount ?? -1;
}

GoRouter _keyboardRouter(SearchTestRig rig) => GoRouter(
  initialLocation: '/',
  routes: [
    GoRoute(
      path: '/',
      builder: (context, _) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => context.pushNamed(AppRoutes.search),
            child: const Text('打开搜索'),
          ),
        ),
      ),
    ),
    GoRoute(
      path: '/search',
      name: AppRoutes.search,
      builder: (_, _) => SearchPage(
        api: rig.api,
        recommendationRepository: rig.recommendations,
        random: Random(1),
      ),
    ),
    GoRoute(
      path: '/comic/:pathWord',
      name: AppRoutes.comicDetail,
      builder: (_, state) =>
          Scaffold(body: Text('详情:${state.pathParameters['pathWord']}')),
    ),
  ],
);

Widget _routerApp(GoRouter router) => MaterialApp.router(
  locale: const Locale('zh'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  routerConfig: router,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(installSearchImageCache);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    setupSecureCredentialStoreForTest();
  });

  tearDown(teardownSecureCredentialStoreForTest);

  testWidgets('未输入关键词时展示随机推荐，不再显示发现与热门搜索', (tester) async {
    final rig = SearchTestRig();
    await _pumpPage(tester, rig);

    final l10n = _l10n(tester);
    expect(find.byType(TabBar), findsNothing);
    expect(find.text(l10n.discoverTabLabel), findsNothing);
    expect(find.text(l10n.hotSearchTitle), findsNothing);
    expect(find.text(l10n.randomRecommendTitle), findsOneWidget);
    expect(_gridChildCount(tester), 30);

    final poolNames = rig.recommendations.pool.map((c) => c.name).toSet();
    final visible = _visibleComics(tester);
    expect(visible, isNotEmpty);
    expect(visible.every(poolNames.contains), isTrue);
    expect(rig.recommendations.loadCalls, 1);
    expect(rig.manga.searches, isEmpty);
    expect(rig.manga.listings, isEmpty);
  });

  testWidgets('每次打开搜索页都会重新随机挑选推荐漫画', (tester) async {
    final rig = SearchTestRig();
    await _pumpPage(tester, rig, size: const Size(800, 2000));
    final first = _visibleComics(tester);

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpSearchFrames(tester);
    await _pumpPage(tester, rig, size: const Size(800, 2000), randomSeed: 2);
    final second = _visibleComics(tester);

    expect(first, isNotEmpty);
    expect(second, isNotEmpty);
    expect(first, isNot(equals(second)));
  });

  testWidgets('随机推荐加载失败可重试，重试成功后显示推荐', (tester) async {
    final rig = SearchTestRig();
    rig.recommendations.loader = () => Future.error(StateError('推荐加载失败'));
    await _pumpPage(tester, rig);

    expect(find.textContaining('推荐加载失败'), findsOneWidget);
    expect(find.text(_l10n(tester).randomRecommendTitle), findsNothing);

    rig.recommendations.loader = () async => rig.recommendations.pool;
    await tester.tap(find.text(_l10n(tester).retryButton));
    await pumpSearchFrames(tester);
    expect(find.textContaining('推荐加载失败'), findsNothing);
    expect(find.text(_l10n(tester).randomRecommendTitle), findsOneWidget);
    expect(_gridChildCount(tester), 30);
  });

  testWidgets('下拉刷新重新拉取榜单并重新随机', (tester) async {
    final rig = SearchTestRig();
    await _pumpPage(tester, rig);
    expect(rig.recommendations.refreshCalls, 0);

    rig.recommendations.refreshLoader = () async => testComics('刷新', 5);
    final refresh = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await pumpSearchFrames(tester);
    await refresh;

    expect(rig.recommendations.refreshCalls, 1);
    expect(_gridChildCount(tester), 5);
    expect(
      _visibleComics(tester).every((name) => name.startsWith('刷新')),
      isTrue,
    );
  });

  testWidgets('搜索出结果、空结果与清空后回到随机推荐', (tester) async {
    final rig = SearchTestRig();
    await _pumpPage(tester, rig);
    final l10n = _l10n(tester);

    await submitSearch(tester, '  关键词  ');
    expect(rig.manga.searches.single.query, '关键词');
    expect(find.text(l10n.randomRecommendTitle), findsNothing);
    rig.manga.searches.single.succeed(['搜索结果']);
    await pumpSearchFrames(tester);
    expect(_visibleComics(tester), contains('搜索结果'));
    expect(find.text(l10n.randomRecommendTitle), findsNothing);

    await tester.tap(find.byTooltip(l10n.searchClearTooltip));
    await pumpSearchFrames(tester);
    expect(find.text(l10n.randomRecommendTitle), findsOneWidget);
    expect(_visibleComics(tester).contains('搜索结果'), isFalse);

    await submitSearch(tester, '不存在');
    rig.manga.searches.last.succeed([]);
    await pumpSearchFrames(tester);
    expect(find.text(l10n.searchEmptyResults), findsOneWidget);

    await tester.tap(find.byTooltip(l10n.searchClearTooltip));
    await pumpSearchFrames(tester);
    expect(find.text(l10n.searchEmptyResults), findsNothing);
    expect(find.text(l10n.randomRecommendTitle), findsOneWidget);
  });

  testWidgets('搜索首屏失败重试同一关键词，分页从原 offset 继续', (tester) async {
    final rig = SearchTestRig();
    await _pumpPage(tester, rig);
    final l10n = _l10n(tester);

    await submitSearch(tester, '重试词');
    rig.manga.searches.single.fail();
    await pumpSearchFrames(tester);
    expect(find.textContaining('受控请求失败'), findsOneWidget);

    await tester.tap(find.text(l10n.retryButton));
    await pumpSearchFrames(tester);
    expect(rig.manga.searches, hasLength(2));
    expect(rig.manga.searches.last.query, '重试词');
    rig.manga.searches.last.succeed(['第一页'], total: 25);
    await pumpSearchFrames(tester);
    expect(_visibleComics(tester), contains('第一页'));

    final footer = find.text(l10n.loadMoreProgress(1, 25));
    expect(footer, findsOneWidget);
    await tester.tap(footer);
    await pumpSearchFrames(tester);
    expect(rig.manga.searches, hasLength(3));
    expect(rig.manga.searches.last.offset, 1);
  });

  testWidgets('全屏宽屏下内容区自动加宽，搜索框限制舒适宽度', (tester) async {
    final rig = SearchTestRig();
    await _pumpPage(tester, rig, size: const Size(2560, 1400));
    expect(find.text(_l10n(tester).randomRecommendTitle), findsOneWidget);
    final searchBarWidth = tester.getSize(find.byType(SearchBar)).width;
    expect(searchBarWidth, lessThanOrEqualTo(760));
    expect(searchBarWidth, greaterThan(600));
    final firstCard = tester.getTopLeft(find.byType(ComicCard).first);
    // 原 1200 内容宽度时 left≈696；全屏加宽到 1800 后 left≈396。
    expect(firstCard.dx, closeTo(396, 24));
    expect(_gridChildCount(tester), 30);
  });

  testWidgets('Esc 返回上一页，Ctrl+F 聚焦搜索框，键盘 Enter 打开聚焦漫画', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    final rig = SearchTestRig();
    final router = _keyboardRouter(rig);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpSearchFrames(tester);
      router.dispose();
    });
    await tester.pumpWidget(_routerApp(router));
    await pumpSearchFrames(tester);
    await tester.tap(find.text('打开搜索'));
    await pumpSearchFrames(tester);
    expect(find.text(_l10n(tester).randomRecommendTitle), findsOneWidget);

    // Ctrl+F 聚焦搜索框。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await pumpSearchFrames(tester);
    final textField = tester.widget<TextField>(find.byType(TextField));
    expect(textField.focusNode!.hasFocus, isTrue);

    // 聚焦第一张推荐卡片后按 Enter 打开详情。
    final cards = find.byType(ComicCard);
    Focus.of(tester.element(cards.first)).requestFocus();
    await pumpSearchFrames(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await pumpSearchFrames(tester);
    expect(find.textContaining('详情:'), findsOneWidget);

    // 返回搜索页后按 Esc 返回上一页。
    router.pop();
    await pumpSearchFrames(tester);
    expect(find.text(_l10n(tester).randomRecommendTitle), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await pumpSearchFrames(tester);
    expect(find.text('打开搜索'), findsOneWidget);
  });
}
