import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/utils/comic_archive_source.dart';
import 'package:luobo_read/utils/comic_folder_scanner.dart';
import 'package:luobo_read/utils/comic_zip_importer.dart';
import 'package:luobo_read/utils/download_manager.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _zip(Map<String, List<int>> members) {
  final archive = Archive();
  for (final entry in members.entries) {
    archive.addFile(ArchiveFile.bytes(entry.key, entry.value));
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late DownloadManager manager;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('luobo_zip_import_');
    manager = DownloadManager.forTesting(rootDirectory: root);
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('ZIP 漫画按文件夹分话并写入本地漫画库，可在本地阅读', () async {
    final bytes = _zip({
      '示例漫画/第10话/1.jpg': [1, 2, 3],
      '示例漫画/第2话/02.png': [5],
      '示例漫画/第2话/01.png': [4],
      '__MACOSX/._ignored.jpg': [0],
      'README.txt': [7],
    });

    final info = await manager.importZipComic(
      bytes: bytes,
      fileName: '示例漫画.zip',
    );
    expect(info.comic.name, '示例漫画');
    expect(info.coverPath, isNotNull);
    expect(File(info.coverPath!).existsSync(), isTrue);

    final entries = manager.localComics();
    expect(entries, hasLength(1));
    expect(entries.single.downloadedCount, 2);

    final chapters = manager.downloadedChapters(info.comic.pathWord);
    expect(chapters.map((c) => c.chapterName), ['第2话', '第10话']);
    expect(chapters.first.pageCount, 2);

    final detail = await manager.getDownloadedChapterDetail(
      info.comic.pathWord,
      chapters.first.chapterUuid,
    );
    expect(detail, isNotNull);
    expect(detail!.contents, hasLength(2));
    for (final page in detail.contents) {
      expect(File(page).existsSync(), isTrue);
    }

    await manager.deleteLocalComics([info.comic.pathWord]);
    expect(manager.localComics(), isEmpty);
  });

  test('没有图片的 ZIP 抛出空压缩包错误', () async {
    final bytes = _zip({
      'readme.txt': [1, 2, 3],
    });
    await expectLater(
      manager.importZipComic(bytes: bytes, fileName: '空包.zip'),
      throwsA(isA<ComicZipException>().having((e) => e.code, 'code', 'empty')),
    );
  });

  test('扫描文件夹：每个子文件夹一部漫画，标题取文件夹名，ZIP 递归收集', () async {
    Future<void> writeZip(String path, List<int> data) async {
      final file = File(path);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(_zip({'1.jpg': data}));
    }

    await writeZip(p.join(root.path, '漫画甲', '第2卷.zip'), [1]);
    await writeZip(p.join(root.path, '漫画甲', '分卷', '第1卷.zip'), [2]);
    await writeZip(p.join(root.path, '漫画甲', '第10卷.cbz'), [3]);
    await writeZip(p.join(root.path, '漫画乙', 'vol1.zip'), [4]);
    await writeZip(p.join(root.path, '散装.zip'), [5]);
    await Directory(p.join(root.path, '空文件夹')).create();

    final entries = await scanComicFolder(root.path);
    expect(entries.map((e) => e.title), ['漫画乙', '漫画甲', p.basename(root.path)]);
    final byTitle = {for (final entry in entries) entry.title: entry};
    expect(byTitle['漫画甲']!.zipPaths.map(p.basename), [
      '第1卷.zip',
      '第2卷.zip',
      '第10卷.cbz',
    ]);
    expect(byTitle['漫画乙']!.zipPaths.map(p.basename), ['vol1.zip']);
    expect(byTitle[p.basename(root.path)]!.zipPaths.map(p.basename), [
      '散装.zip',
    ]);
  });

  test('按文件夹导入多卷 ZIP：文件夹名为标题，ZIP 名为话名，第一张为封面', () async {
    final folder = Directory(p.join(root.path, '示例作品'));
    await folder.create(recursive: true);
    final vol1 = File(p.join(folder.path, '第1卷.zip'));
    final vol2 = File(p.join(folder.path, '第2卷.zip'));
    await vol1.writeAsBytes(
      _zip({
        'a/2.jpg': [2],
        'a/1.jpg': [1],
        'a/10.jpg': [10],
      }),
    );
    await vol2.writeAsBytes(
      _zip({
        'b/1.png': [3],
      }),
    );

    final info = await manager.importZipFolderComic(
      title: '示例作品',
      sourcePath: folder.path,
      zipPaths: [vol2.path, vol1.path],
    );
    expect(info.comic.name, '示例作品');
    expect(ComicArchiveSource.isArchive(info.coverPath!), isTrue);
    expect(LocalImageSource.exists(info.coverPath!), isTrue);
    expect(await LocalImageSource.readBytes(info.coverPath!), [1]);

    final chapters = manager.downloadedChapters(info.comic.pathWord);
    expect(chapters.map((c) => c.chapterName), ['第1卷', '第2卷']);
    expect(chapters.first.pageCount, 3);

    final detail = await manager.getDownloadedChapterDetail(
      info.comic.pathWord,
      chapters.first.chapterUuid,
    );
    expect(detail!.contents, hasLength(3));
    for (final page in detail.contents) {
      expect(ComicArchiveSource.isArchive(page), isTrue);
      expect(LocalImageSource.exists(page), isTrue);
    }
    expect(await LocalImageSource.readBytes(detail.contents.first), [1]);
    expect(await LocalImageSource.readBytes(detail.contents.last), [10]);

    // 直接读取模式不复制图片文件。
    final comicDir = Directory(p.join(root.path, info.comic.pathWord));
    final imageFiles = comicDir
        .listSync(recursive: true)
        .whereType<File>()
        .where(
          (f) => const {
            '.jpg',
            '.jpeg',
            '.png',
            '.webp',
          }.contains(p.extension(f.path).toLowerCase()),
        );
    expect(imageFiles, isEmpty);

    await manager.deleteLocalComics([info.comic.pathWord]);
    expect(vol1.existsSync(), isTrue);
    expect(vol2.existsSync(), isTrue);
  });
}
