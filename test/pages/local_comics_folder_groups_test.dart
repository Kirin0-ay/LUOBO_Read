import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/models/comic.dart' hide Theme;
import 'package:luobo_read/pages/local_comics_page.dart';
import 'package:luobo_read/utils/comic_folder_store.dart';
import 'package:luobo_read/utils/download_manager.dart';
import 'package:luobo_read/widgets/local_content_list_page.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await ComicFolderStore().resetForTesting();
  });

  tearDown(() async {
    await ComicFolderStore().resetForTesting();
  });

  testWidgets('本地漫画按导入文件夹分组显示名称与刷新按钮', (tester) async {
    final temp = Directory.systemTemp.createTempSync('local_folder_groups_');
    addTearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });
    final folderA = normalizeComicFolderPath(p.join(temp.path, '合集A'));
    final folderB = normalizeComicFolderPath(p.join(temp.path, '合集B'));
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({
        ComicFolderStore.storageKey: [
          jsonEncode({'path': folderA, 'name': '合集A'}),
          jsonEncode({'path': folderB, 'name': '合集B'}),
        ],
      });
      await ComicFolderStore().reload();
      final root = Directory(p.join(temp.path, 'downloads'))..createSync();
      await File(p.join(root.path, 'manifest.json')).writeAsString(
        jsonEncode({
          'version': 1,
          'comics': {
            'a1': {
              'a1-ch': DownloadedChapterSummary(
                chapterUuid: 'a1-ch',
                chapterName: '第1话',
                pageCount: 1,
                savedAt: DateTime.utc(2026),
              ).toJson(),
            },
            'b1': {
              'b1-ch': DownloadedChapterSummary(
                chapterUuid: 'b1-ch',
                chapterName: '第1话',
                pageCount: 1,
                savedAt: DateTime.utc(2026),
              ).toJson(),
            },
            'c1': {
              'c1-ch': DownloadedChapterSummary(
                chapterUuid: 'c1-ch',
                chapterName: '第1话',
                pageCount: 1,
                savedAt: DateTime.utc(2026),
              ).toJson(),
            },
          },
        }),
      );
      for (final (pathWord, name, folder) in [
        ('a1', '漫画甲', folderA),
        ('b1', '漫画乙', folderB),
        ('c1', '子文件夹漫画', p.join(folderA, '子文件夹')),
      ]) {
        final dir = Directory(p.join(root.path, pathWord))..createSync();
        await File(p.join(dir.path, 'comic.json')).writeAsString(
          jsonEncode(
            LocalComicInfo(
              comic: Comic(name: name, pathWord: pathWord, cover: ''),
              coverPath: null,
              updatedAt: DateTime.utc(2026),
              importRoot: folder,
              sourceFolder: p.join(folder, name),
            ).toJson(),
          ),
        );
      }
      final manager = DownloadManager.forTesting(rootDirectory: root);
      addTearDown(manager.dispose);
      await manager.init();
      await tester.pumpWidget(
        wrapWithApp(LocalComicsPage(downloads: manager), wrapInScaffold: false),
      );
      await tester.pump();
      await tester.pump();
    });
    expect(find.text('合集A'), findsOneWidget);
    expect(find.text('合集B'), findsOneWidget);
    expect(find.text('子文件夹'), findsNothing);
    expect(find.byTooltip('刷新文件夹'), findsNWidgets(2));
    expect(find.byTooltip('删除文件夹'), findsNWidgets(2));
    expect(find.text('漫画甲'), findsOneWidget);
    expect(find.text('子文件夹漫画'), findsOneWidget);
    expect(find.text('漫画乙'), findsOneWidget);

    await tester.tap(find.text('合集A'));
    await tester.pumpAndSettle();
    expect(find.text('漫画甲'), findsNothing);
    expect(find.text('子文件夹漫画'), findsNothing);
    expect(find.text('漫画乙'), findsOneWidget);
    await tester.tap(find.text('合集A'));
    await tester.pumpAndSettle();
    expect(find.text('漫画甲'), findsOneWidget);
    expect(find.text('子文件夹漫画'), findsOneWidget);
  });

  testWidgets('点击分组刷新按钮触发对应文件夹回调', (tester) async {
    final calls = <String>[];
    final deleted = <String>[];
    final entry = ComicLocalContentEntry(
      LocalComicEntry(
        info: LocalComicInfo(
          comic: Comic(name: '甲', pathWord: 'a', cover: ''),
          coverPath: null,
          updatedAt: DateTime.utc(2026),
        ),
        downloadedCount: 1,
      ),
      importedLabel: '本地导入',
    );
    final manager = _NoopNotifier();
    addTearDown(manager.dispose);
    await tester.pumpWidget(
      wrapWithApp(
        SizedBox(
          height: 600,
          child: LocalContentListPage(
            embedded: true,
            title: '本地漫画',
            emptyTitle: '',
            emptySubtitle: '',
            downloadFolderName: 'comic_downloads',
            deleteDialogTitle: '',
            deleteDialogContent: (_) => '',
            deleteToastPrefix: '',
            deleteToastSuffix: '',
            heroTagPrefix: 'test',
            gridAspectRatio: 0.58,
            unitLabel: '话',
            downloadManager: manager,
            initDownloads: () async {},
            getLocalItems: () => [entry],
            deleteLocalItems: (_) async {},
            onOpenDetail: (_, _) {},
            buildGroups: (_) => [
              LocalContentGroup(
                key: '/folderA',
                title: '文件夹A',
                canRefresh: true,
                items: [entry],
              ),
            ],
            onRefreshGroup: (key) async => calls.add(key),
            onDeleteGroup: (key) async => deleted.add(key),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('文件夹A'), findsOneWidget);
    await tester.tap(find.byTooltip('刷新文件夹'));
    await tester.pump();
    expect(calls, ['/folderA']);
    expect(find.byTooltip('删除文件夹'), findsOneWidget);
    await tester.tap(find.byTooltip('删除文件夹'));
    await tester.pump();
    expect(deleted, ['/folderA']);
  });
}

class _NoopNotifier extends ChangeNotifier {}
