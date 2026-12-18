import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/api/api_client.dart';
import 'package:luobo_read/api/manga/manga_api.dart';
import 'package:luobo_read/models/chapter.dart';
import 'package:luobo_read/models/user_manager.dart';
import 'package:luobo_read/pages/reader_page.dart';
import 'package:luobo_read/utils/bookmark_store.dart';
import 'package:luobo_read/utils/reading_history.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test_helpers.dart';

class _ReaderApi extends Fake implements ApiClient {
  _ReaderApi(this.manga);

  @override
  final MangaApi manga;
}

class _ReaderMangaApi extends Fake implements MangaApi {
  _ReaderMangaApi(this.chapters);

  final Map<String, ChapterDetail> chapters;
  final requestedChapters = <String>[];

  @override
  Future<ChapterDetail> getChapterDetail(
    String pathWord,
    String chapterUuid, {
    bool forceRefresh = false,
  }) async {
    requestedChapters.add(chapterUuid);
    return chapters[chapterUuid]!;
  }
}

ChapterDetail _chapter(
  String uuid, {
  String? prev,
  String? next,
  int pages = 1,
}) {
  return ChapterDetail(
    uuid: uuid,
    index: 0,
    name: uuid,
    prev: prev,
    next: next,
    contents: List.filled(pages, File('assets/ic_launcher.png').absolute.path),
    isDownloaded: true,
  );
}

Future<void> _openReader(
  WidgetTester tester, {
  required String chapterUuid,
  required bool pageMode,
  required bool continuousReading,
}) async {
  final user = UserManager();
  await user.setReaderMode(pageMode ? 1 : 0);
  await user.setReaderScrollDirection(2);
  await user.setReaderContinuousReading(continuousReading);

  await tester.pumpWidget(
    wrapWithApp(
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ReaderPage(
                pathWord: 'reader-prefetch-test',
                comicName: '测试漫画',
                group: 'default',
                chapterUuid: chapterUuid,
                chapterName: chapterUuid,
              ),
            ),
          ),
          child: const Text('打开阅读器'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开阅读器'));
  for (var attempt = 0; attempt < 10; attempt++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    if (find.byType(PageView).evaluate().isNotEmpty ||
        find.byType(ScrollablePositionedList).evaluate().isNotEmpty) {
      break;
    }
  }
  expect(find.byType(ReaderPage), findsOneWidget);
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ApiClient originalApi;
  late Directory tempDirectory;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'kira-reader-prefetch-',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          pathProvider,
          (_) async => tempDirectory.path,
        );
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    await tempDirectory.delete(recursive: true);
  });

  setUp(() async {
    await ReadingHistory.flush();
    SharedPreferences.setMockInitialValues({});
    setupSecureCredentialStoreForTest();
    BookmarkStore().debugReset();
    originalApi = ApiClient();
    UserManager().reader.resetPrefsCache();
    await UserManager().reader.initFromPrefs(
      await SharedPreferences.getInstance(),
    );
  });

  tearDown(() async {
    await ReadingHistory.flush();
    BookmarkStore().debugReset();
    ApiClient.setTestInstance(originalApi);
    teardownSecureCredentialStoreForTest();
  });

  testWidgets('翻页模式在章节末尾前提前加载下一话', (tester) async {
    final manga = _ReaderMangaApi({
      'ch1': _chapter('ch1', next: 'ch2', pages: 8),
      'ch2': _chapter('ch2', prev: 'ch1', pages: 4),
    });
    ApiClient.setTestInstance(_ReaderApi(manga));
    await _openReader(
      tester,
      chapterUuid: 'ch1',
      pageMode: true,
      continuousReading: true,
    );

    final pageView = tester.widget<PageView>(find.byType(PageView));
    pageView.controller!.jumpToPage(3);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(manga.requestedChapters, isNot(contains('ch2')));

    pageView.controller!.jumpToPage(4);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(manga.requestedChapters, contains('ch2'));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('非连续滚动模式在章节末尾前预取下一话详情', (tester) async {
    final manga = _ReaderMangaApi({
      'ch1': _chapter('ch1', next: 'ch2', pages: 8),
      'ch2': _chapter('ch2', prev: 'ch1', pages: 4),
    });
    ApiClient.setTestInstance(_ReaderApi(manga));
    await _openReader(
      tester,
      chapterUuid: 'ch1',
      pageMode: false,
      continuousReading: false,
    );

    final list = tester.widget<ScrollablePositionedList>(
      find.byType(ScrollablePositionedList),
    );
    // 非连续模式有 prev==null 的 header，图片从 index 1 开始；第 5 页是 index 5。
    list.itemScrollController!.jumpTo(index: 5);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(manga.requestedChapters, contains('ch2'));

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
