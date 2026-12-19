import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/utils/comic_archive_source.dart';
import 'package:luobo_read/utils/comic_folder_importer.dart';
import 'package:luobo_read/utils/comic_folder_scanner.dart';
import 'package:luobo_read/utils/comic_folder_store.dart';
import 'package:luobo_read/utils/download_manager.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _zip(List<int> imageBytes) {
  final archive = Archive()..addFile(ArchiveFile.bytes('1.jpg', imageBytes));
  return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late DownloadManager manager;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ComicFolderStore().resetForTesting();
    temp = await Directory.systemTemp.createTemp('luobo_folder_sync_');
    manager = DownloadManager.forTesting(
      rootDirectory: Directory(p.join(temp.path, 'downloads')),
    );
  });

  tearDown(() async {
    manager.dispose();
    await ComicFolderStore().resetForTesting();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<void> addManga(Directory root, String name, List<int> bytes) async {
    final file = File(p.join(root.path, name, '第1卷.zip'));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(_zip(bytes));
  }

  test('刷新文件夹自动导入新增漫画并移除已删除漫画', () async {
    final root = Directory(p.join(temp.path, '我的漫画'))..createSync();
    await addManga(root, '漫画甲', [1]);
    await addManga(root, '漫画乙', [2]);
    final importer = ComicFolderImporter(manager);

    final first = await importer.syncFolder(root.path);
    expect(first.total, 2);
    expect(first.imported, 2);
    expect(manager.localComics().map((e) => e.info.comic.name).toSet(), {
      '漫画甲',
      '漫画乙',
    });
    for (final entry in manager.localComics()) {
      expect(entry.info.importRoot, normalizeComicFolderPath(root.path));
    }

    await addManga(root, '漫画丙', [3]);
    await Directory(p.join(root.path, '漫画乙')).delete(recursive: true);
    final second = await importer.syncFolder(root.path);
    expect(second.total, 2);
    expect(manager.localComics().map((e) => e.info.comic.name).toSet(), {
      '漫画甲',
      '漫画丙',
    });

    await Directory(p.join(root.path, '漫画甲')).delete(recursive: true);
    await Directory(p.join(root.path, '漫画丙')).delete(recursive: true);
    final cleared = await importer.syncFolder(root.path, allowEmpty: true);
    expect(cleared.total, 0);
    expect(manager.localComics(), isEmpty);
  });

  test('多个文件夹分别保留各自分组并互不影响', () async {
    final rootA = Directory(p.join(temp.path, '文件夹A'))..createSync();
    final rootB = Directory(p.join(temp.path, '文件夹B'))..createSync();
    await addManga(rootA, 'A漫画', [1]);
    await addManga(rootB, 'B漫画', [2]);
    final importer = ComicFolderImporter(manager);

    await importer.syncFolder(rootA.path);
    await importer.syncFolder(rootB.path);
    expect(manager.localComics().map((e) => e.info.comic.name).toSet(), {
      'A漫画',
      'B漫画',
    });
    expect(manager.localComics().map((e) => e.info.importRoot).toSet(), {
      normalizeComicFolderPath(rootA.path),
      normalizeComicFolderPath(rootB.path),
    });

    await Directory(p.join(rootA.path, 'A漫画')).delete(recursive: true);
    await importer.syncFolder(rootA.path, allowEmpty: true);
    expect(manager.localComics().map((e) => e.info.comic.name).toSet(), {
      'B漫画',
    });

    final emptyRoot = Directory(p.join(temp.path, '空文件夹'))..createSync();
    await expectLater(
      importer.syncFolder(emptyRoot.path),
      throwsA(isA<ComicFolderScanException>()),
    );
  });

  test('文件夹列表持久化，可添加多个并保持名称', () async {
    final store = ComicFolderStore();
    final rootA = p.join(temp.path, '合集 A');
    final rootB = p.join(temp.path, '合集 B');
    await store.addFolder(rootA);
    await store.addFolder(rootB);
    expect(store.folders.map((f) => f.name), ['合集 A', '合集 B']);

    await store.resetForTesting();
    await store.init();
    expect(store.folders.map((f) => f.name), ['合集 A', '合集 B']);
    expect(store.folders.map((f) => f.path), [
      normalizeComicFolderPath(rootA),
      normalizeComicFolderPath(rootB),
    ]);

    await store.removeFolder(rootA);
    expect(store.folders.map((f) => f.name), ['合集 B']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(ComicFolderStore.storageKey), [
      jsonEncode({'path': normalizeComicFolderPath(rootB), 'name': '合集 B'}),
    ]);
  });

  test('文件夹内直接存放图片时按图片漫画导入，可阅读并可删除分组', () async {
    final root = Directory(p.join(temp.path, '图片合集'))..createSync();
    final mangaDir = Directory(p.join(root.path, '图片漫画'))..createSync();
    final first = File(p.join(mangaDir.path, '1.jpg'))
      ..writeAsBytesSync([1, 2]);
    final second = File(p.join(mangaDir.path, '2.png'))..writeAsBytesSync([3]);
    final tenth = File(p.join(mangaDir.path, '10.jpg'))..writeAsBytesSync([10]);
    File(p.join(mangaDir.path, '说明.txt')).writeAsStringSync('ignored');

    final outcome = await ComicFolderImporter(manager).syncFolder(root.path);
    expect(outcome.total, 1);
    expect(outcome.imported, 1);

    final comic = manager.localComics().single;
    expect(comic.info.comic.name, '图片漫画');
    expect(comic.info.coverPath, startsWith('comicfile://'));
    expect(LocalImageSource.exists(comic.info.coverPath!), isTrue);
    expect(await LocalImageSource.readBytes(comic.info.coverPath!), [1, 2]);

    final chapters = manager.downloadedChapters(comic.info.comic.pathWord);
    expect(chapters, hasLength(1));
    expect(chapters.single.pageCount, 3);
    final detail = await manager.getDownloadedChapterDetail(
      comic.info.comic.pathWord,
      chapters.single.chapterUuid,
    );
    expect(detail!.contents, hasLength(3));
    expect(await LocalImageSource.readBytes(detail.contents.first), [1, 2]);
    expect(await LocalImageSource.readBytes(detail.contents.last), [10]);

    final removed = await ComicFolderImporter(
      manager,
    ).deleteFolderComics(root.path);
    expect(removed, 1);
    expect(manager.localComics(), isEmpty);
    // 删除分组只移除应用内记录，原图片保持不动。
    expect(first.existsSync(), isTrue);
    expect(second.existsSync(), isTrue);
    expect(tenth.existsSync(), isTrue);
  });
}
