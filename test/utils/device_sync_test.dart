import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/models/comic.dart' hide Theme;
import 'package:luobo_read/models/novel.dart';
import 'package:luobo_read/utils/comic_favorite_store.dart';
import 'package:luobo_read/utils/device_sync_service.dart';
import 'package:luobo_read/utils/novel_favorite_store.dart';
import 'package:luobo_read/utils/novel_reading_store.dart';
import 'package:luobo_read/utils/reading_history.dart';
import 'package:shared_preferences/shared_preferences.dart';

Comic _comic(
  String pathWord, {
  String? lastChapterId,
  String? datetimeUpdated,
  String? statusDisplay,
  int? statusValue,
  int totalChapters = 0,
}) => Comic(
  name: '漫画$pathWord',
  pathWord: pathWord,
  cover: '',
  lastChapterId: lastChapterId,
  datetimeUpdated: datetimeUpdated,
  status: statusDisplay == null && statusValue == null
      ? null
      : {'value': statusValue, 'display': statusDisplay},
  groups: totalChapters > 0
      ? {
          'default': ComicGroup(
            pathWord: 'default',
            count: totalChapters,
            name: '默认',
          ),
        }
      : null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ReadingHistory.flush();
    await ReadingHistory.clear();
    await NovelReadingStore().clear();
    await ComicFavoriteStore().resetForTesting();
    await NovelFavoriteStore().resetForTesting();
  });

  tearDown(() async {
    await ReadingHistory.flush();
    await ReadingHistory.clear();
    await NovelReadingStore().clear();
    await ComicFavoriteStore().resetForTesting();
    await NovelFavoriteStore().resetForTesting();
  });

  test('收藏同步合并元数据与阅读进度，检测到更新并保留最新进度', () async {
    final store = ComicFavoriteStore();
    await store.applySynced([
      {
        'comic': _comic(
          'c1',
          lastChapterId: 'ch-1',
          datetimeUpdated: '2026-01-01T00:00:00Z',
        ).toJson(),
        'favorited_at': '2026-01-01T00:00:00Z',
      },
    ]);
    expect(store.entryFor('c1')!.hasUpdate, isFalse);

    await store.applySynced([
      {
        'comic': _comic(
          'c1',
          lastChapterId: 'ch-2',
          datetimeUpdated: '2026-02-01T00:00:00Z',
          totalChapters: 100,
        ).toJson(),
        'favorited_at': '2026-01-02T00:00:00Z',
        'last_read_at': '2026-02-02T00:00:00Z',
        'read_chapter_number': 90,
        'total_chapters': 100,
      },
    ]);
    final entry = store.entryFor('c1')!;
    expect(entry.comic.lastChapterId, 'ch-2');
    expect(entry.favoritedAt, DateTime.utc(2026));
    expect(entry.lastReadAt, DateTime.utc(2026, 2, 2));
    expect(entry.readChapterNumber, 90);
    expect(entry.totalChapters, 100);
    expect(entry.hasUpdate, isTrue);
  });

  test('收藏顺序先按更新角标再按最后阅读时间排序', () async {
    final store = ComicFavoriteStore();
    final a = _comic('a', lastChapterId: 'a1');
    final b = _comic('b', lastChapterId: 'b1');
    await store.toggle(a);
    await store.toggle(b);
    await store.updateReadingProgress(
      pathWord: 'a',
      chapterName: '第1话',
      chapterNumber: 1,
      readAt: DateTime.utc(2026),
    );
    await store.updateReadingProgress(
      pathWord: 'b',
      chapterName: '第2话',
      chapterNumber: 2,
      readAt: DateTime.utc(2026, 2),
    );
    expect(store.items.map((e) => e.comic.pathWord), ['b', 'a']);

    await store.refreshComicMetadata(
      _comic('a', lastChapterId: 'a2', datetimeUpdated: '2026-03-01'),
    );
    expect(store.entryFor('a')!.hasUpdate, isTrue);
    expect(store.items.map((e) => e.comic.pathWord), ['a', 'b']);
    expect(store.entryFor('a')!.totalChapters, isNull);
  });

  test('浏览记录合并最新进度、累计已读章节并只保留最近 20 条', () async {
    final raw = <Map<String, dynamic>>[];
    for (var i = 0; i < 25; i++) {
      raw.add({
        'pathWord': 'p$i',
        'chapterUuid': 'ch$i',
        'chapterName': '第${i + 1}话',
        'page': 1,
        'totalPage': 10,
        'updatedAt': DateTime.utc(
          2026,
        ).add(Duration(hours: i)).toIso8601String(),
      });
    }
    // 同一部漫画的旧记录与新记录合并，保留新进度并累计已读章节。
    raw.add({
      'pathWord': 'p5',
      'chapterUuid': 'ch5-new',
      'chapterName': '第20话',
      'page': 3,
      'totalPage': 12,
      'readChapterUuids': ['ch5-new', 'ch5-extra'],
      'updatedAt': DateTime.utc(2026, 3).toIso8601String(),
    });
    await ReadingHistory.mergeSynced(raw);
    final recent = await ReadingHistory.readRecent();
    expect(recent, hasLength(20));
    expect(recent.first.pathWord, 'p5');
    expect(recent.first.record.chapterName, '第20话');
    expect(recent.first.record.page, 3);
    expect(
      recent.first.record.readChapterUuids,
      containsAll(['ch5-new', 'ch5-extra']),
    );
    expect(recent.last.pathWord, 'p6');
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().where((key) => key.startsWith('reading_history_')),
      isNot(contains('reading_history_p0')),
    );
  });

  test('设备状态交换整合收藏与浏览记录，并用浏览记录回填收藏进度', () async {
    final store = ComicFavoriteStore();
    await store.toggle(_comic('c1', totalChapters: 100));
    await NovelFavoriteStore().toggle(
      const NovelBook(pathWord: 'n1', name: '小说1'),
    );
    final localState =
        jsonDecode(jsonEncode(await collectDeviceSyncState()))
            as Map<String, dynamic>;
    expect(localState['comicFavorites'], hasLength(1));
    expect(localState['novelFavorites'], hasLength(1));

    await applyDeviceSyncState({
      'version': 1,
      'comicFavorites': [
        {
          'comic': _comic('c2', lastChapterId: 'x').toJson(),
          'favorited_at': '2026-01-01T00:00:00Z',
        },
      ],
      'novelFavorites': [
        {
          'book': const NovelBook(pathWord: 'n2', name: '小说2').toJson(),
          'favorited_at': '2026-01-01T00:00:00Z',
        },
      ],
      'comicHistory': [
        {
          'pathWord': 'c1',
          'chapterUuid': 'ch45',
          'chapterName': '第45话',
          'page': 1,
          'totalPage': 10,
          'updatedAt': DateTime.now().toIso8601String(),
        },
      ],
      'novelHistory': const [],
    });

    expect(ComicFavoriteStore().items.map((e) => e.comic.pathWord).toSet(), {
      'c1',
      'c2',
    });
    expect(NovelFavoriteStore().items.map((e) => e.book.pathWord).toSet(), {
      'n1',
      'n2',
    });
    final entry = ComicFavoriteStore().entryFor('c1')!;
    expect(entry.readChapterNumber, 45);
    expect(entry.totalChapters, 100);
    final recent = await ReadingHistory.readRecent();
    expect(recent.single.pathWord, 'c1');
    expect(recent.single.record.chapterUuid, 'ch45');
  });
}
