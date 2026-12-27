import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/l10n/app_localizations.dart';
import 'package:luobo_read/models/novel.dart';
import 'package:luobo_read/models/novel_reader_rich.dart';
import 'package:luobo_read/models/novel_reading_progress.dart';
import 'package:luobo_read/models/user_manager.dart';
import 'package:luobo_read/pages/about_page.dart' show AboutPage;
import 'package:luobo_read/pages/profile_page.dart';
import 'package:luobo_read/providers/epub_providers.dart';
import 'package:luobo_read/repositories/epub_library.dart';
import 'package:luobo_read/utils/app_update.dart';
import 'package:luobo_read/utils/novel_reading_store.dart';
import 'package:luobo_read/utils/reading_history.dart';
import 'package:luobo_read/widgets/setting_tile_group.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

Widget _buildTestApp(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(setupSecureCredentialStoreForTest);
  tearDown(teardownSecureCredentialStoreForTest);

  Future<void> pumpProfilePage(
    WidgetTester tester, {
    NovelVolumeDetail? epubIndex,
    Map<String, EpubBookGroup> epubGroups = const {},
  }) async {
    SharedPreferences.setMockInitialValues({});
    await UserManager().init();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          epubHistoryIndexProvider.overrideWith((ref, id) async => epubIndex),
          epubGroupsByBookProvider.overrideWithValue(epubGroups),
        ],
        child: wrapWithApp(const ProfilePage(), wrapInScaffold: false),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('mobile layout shows quick dock and unified settings card', (
    tester,
  ) async {
    _useNarrowScreen(tester);
    await pumpProfilePage(tester);

    expect(find.text('我的'), findsOneWidget);
    expect(find.text('下载中心'), findsOneWidget);
    expect(find.text('浏览记录'), findsOneWidget);
    expect(find.text('书签'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('profile-pc-library-entry')),
      findsOneWidget,
    );

    final settingsGroup = tester.widget<SettingTileGroup>(
      find.byType(SettingTileGroup),
    );
    expect(settingsGroup.unified, isTrue);

    expect(find.text('通用'), findsOneWidget);
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('网络'), findsOneWidget);
    expect(find.text('备份与同步'), findsOneWidget);
    expect(find.text('关于'), findsOneWidget);
  });

  testWidgets('desktop workbench splits navigation and detail pane cleanly', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2.0;
    tester.view.physicalSize = const Size(1100 * 2, 900 * 2);
    addTearDown(tester.view.reset);

    await pumpProfilePage(tester);

    expect(
      find.byKey(const ValueKey('profile-pc-library-entry')),
      findsOneWidget,
    );
    expect(find.text('下载中心'), findsOneWidget);
    expect(find.text('书签'), findsOneWidget);
    expect(find.text('通用'), findsWidgets);
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('关于'), findsOneWidget);

    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('about page shows error log entry', (tester) async {
    SharedPreferences.setMockInitialValues({'app_logging_enabled': true});
    PackageInfo.setMockInitialValues(
      appName: 'Kira',
      packageName: 'com.example.kira',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    await UserManager().init();
    // This test only checks the log entry. Suppress AboutPage's automatic
    // network update check without running a real HTTP client.
    final previousUpdateState = AppUpdateService.state.value;
    AppUpdateService.state.value = const AppUpdateState.checking();
    addTearDown(() => AppUpdateService.state.value = previousUpdateState);

    await tester.pumpWidget(_buildTestApp(const AboutPage()));
    // AboutPage 的更新检查指示器常驻动画会让 pumpAndSettle 永不结束，
    // 用固定 pump 等首帧与异步初始化完成。
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('日志'), findsOneWidget);
    expect(find.byIcon(Icons.bug_report_outlined), findsOneWidget);
  });

  testWidgets('继续阅读漫画：章节名可截断，页/总页进度完整保留', (tester) async {
    _useNarrowScreen(tester);
    await pumpProfilePage(tester);
    await ReadingHistory.save(
      pathWord: 'comic-long',
      comicName: '夏日回忆',
      chapterUuid: 'chapter-12',
      chapterName: '第12话 这是一个特别特别长的章节标题用来把副标题整行都塞满',
      page: 12,
      totalPage: 30,
    );
    await ReadingHistory.flush();
    await tester.pumpAndSettle();

    final banner = find.ancestor(
      of: find.text('夏日回忆'),
      matching: find.byType(InkWell),
    );
    expect(banner, findsOneWidget);
    expect(
      find.descendant(of: banner, matching: find.text('漫画')),
      findsOneWidget,
    );
    final progress = find.descendant(of: banner, matching: find.text('12/30'));
    expect(progress, findsOneWidget);
    expect(
      find.descendant(of: banner, matching: find.text('第 12 页')),
      findsNothing,
    );

    _expectTextTruncatedButProgressIntact(
      tester,
      container: banner,
      progress: progress,
      textPrefix: '第12话',
    );
  });

  testWidgets('继续阅读漫画：没有总页数的老记录退回「第 N 页」', (tester) async {
    _useNarrowScreen(tester);
    await pumpProfilePage(tester);
    await ReadingHistory.save(
      pathWord: 'comic-legacy',
      comicName: '旧记录',
      chapterUuid: 'chapter-3',
      chapterName: '第3话',
      page: 3,
    );
    await ReadingHistory.flush();
    await tester.pumpAndSettle();

    final banner = find.ancestor(
      of: find.text('旧记录'),
      matching: find.byType(InkWell),
    );
    expect(banner, findsOneWidget);
    expect(
      find.descendant(of: banner, matching: find.text('第 3 页')),
      findsOneWidget,
    );
  });

  testWidgets('继续阅读轻小说：标题可截断，卷内整数百分比不被挤掉', (tester) async {
    _useNarrowScreen(tester);
    await pumpProfilePage(tester);
    const longBookName = '特别特别长的书名用来把标题整行都占满';
    const longChapter = '第一章 标题同样长到会把整行塞满';
    await NovelReadingStore().saveProgress(
      NovelReadingProgress(
        pathWord: 'novel-long',
        name: longBookName,
        cover: '',
        volumeId: 'vol-1',
        volumeName: '第一卷',
        chapterName: longChapter,
        updatedAt: DateTime.now(),
        progress: 0.4237,
      ),
    );
    await tester.pumpAndSettle();

    final banner = find.ancestor(
      of: find.text(longBookName),
      matching: find.byType(InkWell),
    );
    expect(banner, findsOneWidget);
    expect(
      find.descendant(of: banner, matching: find.text('轻小说')),
      findsOneWidget,
    );
    final progress = find.descendant(of: banner, matching: find.text('42%'));
    expect(progress, findsOneWidget);

    _expectTextTruncatedButProgressIntact(
      tester,
      container: banner,
      progress: progress,
      textPrefix: '第一卷 · $longChapter',
    );

    // 未读到卷末不得四舍五入成 100%。
    await NovelReadingStore().saveProgress(
      NovelReadingProgress(
        pathWord: 'novel-long',
        name: longBookName,
        cover: '',
        volumeId: 'vol-1',
        volumeName: '第一卷',
        chapterName: longChapter,
        updatedAt: DateTime.now().add(const Duration(minutes: 1)),
        progress: 0.9999,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: banner, matching: find.text('99%')),
      findsOneWidget,
    );
  });

  for (final (grouped, hasIndex, location) in [
    (false, true, '第二章'),
    (false, false, ''),
    (true, true, '第 2 卷 · 第二章'),
    (true, false, '第 2 卷'),
  ]) {
    testWidgets('继续阅读 EPUB：按本地记录显示位置并去重（$grouped，$hasIndex）', (tester) async {
      _useNarrowScreen(tester);
      const volumeTitle = '示例作品 2';
      final bookId = 'epub-${'1' * 64}';
      final index = NovelVolumeDetail(
        book: NovelBook(pathWord: bookId, name: volumeTitle),
        volume: const NovelVolume(
          id: EpubLibrary.volumeId,
          name: volumeTitle,
          contents: [NovelContentEntry(name: volumeTitle, contentType: 1)],
        ),
        toc: const [
          NovelReaderTocItem(
            title: '第一章',
            target: NovelReaderTarget(entryIndex: 0, paragraphIndex: 2),
          ),
          NovelReaderTocItem(
            title: '$volumeTitle：第二章',
            target: NovelReaderTarget(entryIndex: 0, paragraphIndex: 10),
          ),
        ],
      );
      await pumpProfilePage(
        tester,
        epubIndex: hasIndex ? index : null,
        epubGroups: {
          if (grouped)
            bookId: EpubBookGroup(
              key: 'series',
              title: '示例作品',
              books: [
                EpubBook(id: bookId, title: volumeTitle),
                EpubBook(id: 'epub-${'2' * 64}', title: '示例作品 3'),
              ],
            ),
        },
      );
      await NovelReadingStore().saveProgress(
        NovelReadingProgress(
          pathWord: bookId,
          name: volumeTitle,
          cover: '',
          volumeId: EpubLibrary.volumeId,
          volumeName: volumeTitle,
          chapterName: volumeTitle,
          paragraphIndex: 12,
          progress: 0.42,
          updatedAt: DateTime.now(),
        ),
      );
      await tester.pumpAndSettle();

      final book = grouped ? '示例作品' : volumeTitle;
      final banner = find.ancestor(
        of: find.text(book),
        matching: find.byType(InkWell),
      );
      expect(banner, findsOneWidget);
      final labels = find.descendant(of: banner, matching: find.byType(Text));
      expect(tester.widgetList<Text>(labels).map((text) => text.data), [
        book,
        '轻小说',
        location.isEmpty ? '继续阅读轻小说' : location,
        '42%',
      ]);
    });
  }
}

/// 360 逻辑宽：单列布局，且副标题宽度不足以放下长名称，能压出省略号。
void _useNarrowScreen(WidgetTester tester) {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  addTearDown(tester.view.reset);
}

/// 长文案被省略号截断、进度保持完整的两条断言。
void _expectTextTruncatedButProgressIntact(
  WidgetTester tester, {
  required Finder container,
  required Finder progress,
  required String textPrefix,
}) {
  final text = find.descendant(
    of: container,
    matching: find.textContaining(textPrefix),
  );
  expect(text, findsOneWidget);
  expect(
    tester.renderObject<RenderParagraph>(text).size.width,
    lessThan(_intrinsicTextWidth(tester, text)),
    reason: '长文案应被压缩，好给进度让位',
  );
  expect(
    tester.renderObject<RenderParagraph>(progress).size.width,
    moreOrLessEquals(_intrinsicTextWidth(tester, progress), epsilon: 0.5),
    reason: '进度不能被省略号截掉',
  );
}

/// 单行文本的固有宽度：与实际渲染宽度相等即说明没有被截断。
double _intrinsicTextWidth(WidgetTester tester, Finder finder) {
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  return (TextPainter(
    text: paragraph.text,
    textDirection: TextDirection.ltr,
    textScaler: paragraph.textScaler,
    maxLines: 1,
  )..layout()).size.width;
}
