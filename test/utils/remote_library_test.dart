import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/models/comic.dart' hide Theme;
import 'package:luobo_read/utils/comic_archive_source.dart';
import 'package:luobo_read/utils/comic_favorite_store.dart';
import 'package:luobo_read/utils/comic_folder_store.dart';
import 'package:luobo_read/utils/download_manager.dart';
import 'package:luobo_read/utils/local_image_upscale.dart';
import 'package:luobo_read/utils/local_library_server.dart';
import 'package:luobo_read/utils/reading_history.dart';
import 'package:luobo_read/utils/remote_library_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

Future<Map<String, dynamic>> _getJson(String url) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    expect(response.statusCode, 200, reason: body);
    return Map<String, dynamic>.from(jsonDecode(body) as Map);
  } finally {
    client.close(force: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late DownloadManager downloads;
  late LocalLibraryServer server;
  HttpOverrides? previousOverrides;

  setUp(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('remote-library-test-');
    downloads = DownloadManager.forTesting(
      rootDirectory: Directory('${tempDir.path}/downloads'),
    );
    final sourceDir = Directory('${tempDir.path}/comic/卷一');
    await sourceDir.create(recursive: true);
    await File('${sourceDir.path}/01.png').writeAsBytes(_png);
    await File('${sourceDir.path}/02.png').writeAsBytes(_png);
    await downloads.importImageFolderComic(
      title: '卷一',
      sourcePath: sourceDir.path,
      imagePaths: ['${sourceDir.path}/01.png', '${sourceDir.path}/02.png'],
    );
    await ComicFolderStore().resetForTesting();
    await ComicFavoriteStore().resetForTesting();
    await ReadingHistory.flush();
    await ReadingHistory.clear();
    server = LocalLibraryServer.forTesting(downloads);
  });

  tearDown(() async {
    await server.stop();
    await ComicFolderStore().resetForTesting();
    await ComicFavoriteStore().resetForTesting();
    await ReadingHistory.clear();
    await tempDir.delete(recursive: true);
    HttpOverrides.global = previousOverrides;
  });

  test('电脑书库服务列出漫画、章节、封面与页面，令牌错误返回 403', () async {
    await server.start();
    final base = 'http://127.0.0.1:${server.port}/t/${server.token}';

    final comics = await _getJson('$base/comics');
    final list = comics['comics'] as List;
    expect(list, hasLength(1));
    final comic = list.single as Map;
    final pathWord = comic['pathWord'] as String;
    expect(comic['name'], '卷一');
    expect(comic['chapterCount'], 1);

    final detail = await _getJson('$base/comic/$pathWord');
    final chapters = detail['chapters'] as List;
    expect(chapters, hasLength(1));
    final chapterUuid = (chapters.single as Map)['uuid'] as String;
    expect((chapters.single as Map)['pageCount'], 2);

    final client = HttpClient();
    try {
      final coverReq = await client.getUrl(Uri.parse('$base/cover/$pathWord'));
      final coverResp = await coverReq.close();
      expect(coverResp.statusCode, 200);
      expect(coverResp.headers.contentType?.mimeType, 'image/png');
      expect(await coverResp.fold<List<int>>([], (a, b) => a..addAll(b)), _png);

      final pageReq = await client.getUrl(
        Uri.parse('$base/page/$pathWord/$chapterUuid/1'),
      );
      final pageResp = await pageReq.close();
      expect(pageResp.statusCode, 200);
      expect(await pageResp.fold<List<int>>([], (a, b) => a..addAll(b)), _png);

      final forbiddenReq = await client.getUrl(
        Uri.parse('http://127.0.0.1:${server.port}/t/wrong/comics'),
      );
      final forbiddenResp = await forbiddenReq.close();
      expect(forbiddenResp.statusCode, 403);
      await forbiddenResp.drain<void>();
    } finally {
      client.close(force: true);
    }
  });

  test('手机端客户端同步目录后可直接读取电脑图片字节并用于本地阅读', () async {
    await server.start();
    final base = 'http://127.0.0.1:${server.port}/t/${server.token}';
    final client = RemoteLibraryClient(base, downloads: downloads);

    final comics = await client.fetchComics();
    expect(comics, hasLength(1));
    final detail = await client.fetchComic(comics.single.pathWord);
    final localPathWord = await client.syncComicMetadata(detail);
    expect(RemoteComicSource.isRemotePathWord(localPathWord), isTrue);

    final chapter = await downloads.getDownloadedChapterDetail(
      localPathWord,
      detail.chapters.single.uuid,
    );
    expect(chapter, isNotNull);
    expect(chapter!.isDownloaded, isTrue);
    expect(chapter.contents, hasLength(2));
    expect(RemoteComicSource.isRemote(chapter.contents.first), isTrue);
    expect(LocalImageSource.exists(chapter.contents.first), isTrue);
    expect(await LocalImageSource.readBytes(chapter.contents.first), _png);
    expect(
      await loadLocalPageBytes(chapter.contents.first, upscale: false),
      _png,
    );
  });

  test('电脑书库页面字节按 URL 落盘缓存，未开超分时使用缓存图片提供器', () async {
    await server.start();
    final base = 'http://127.0.0.1:${server.port}/t/${server.token}';
    final client = RemoteLibraryClient(base, downloads: downloads);
    final comics = await client.fetchComics();
    final detail = await client.fetchComic(comics.single.pathWord);
    final localPathWord = await client.syncComicMetadata(detail);
    final chapter = await downloads.getDownloadedChapterDetail(
      localPathWord,
      detail.chapters.single.uuid,
    );
    final url = chapter!.contents.first;
    final cacheDir = Directory('${tempDir.path}/remote_pages');

    expect(
      localReaderImageProvider(url, upscale: false),
      isA<RemoteCachedPageImageProvider>(),
    );
    expect(
      localReaderImageProvider(url, upscale: true),
      isA<RemoteLibraryUpscaledPageImageProvider>(),
    );
    expect(
      remoteLibraryUpscaledPageUrl(url),
      url.replaceFirst('/page/', '/upscaled/'),
    );
    expect(
      localReaderImageProvider('${tempDir.path}/01.png', upscale: false),
      isNot(isA<RemoteCachedPageImageProvider>()),
    );
    expect(await loadRemotePageBytes(url, cacheDirectory: cacheDir), _png);
    final cachedFiles = cacheDir
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.img'))
        .toList();
    expect(cachedFiles, hasLength(1));
    await server.stop();
    expect(await loadRemotePageBytes(url, cacheDirectory: cacheDir), _png);
    // 切换主机（如局域网 ↔ Tailscale）时复用同一份手机磁盘缓存。
    final samePageOtherHost = Uri.parse(
      url,
    ).replace(host: '100.96.119.115', port: 8766).toString();
    expect(
      await loadRemotePageBytes(samePageOtherHost, cacheDirectory: cacheDir),
      _png,
    );
  });

  test('电脑书库 POST /prefetch 接受预取窗口并校验访问令牌', () async {
    await server.start();
    final base = 'http://127.0.0.1:${server.port}/t/${server.token}';
    final client = HttpClient();
    try {
      final body = utf8.encode(
        jsonEncode({
          'upscale': false,
          'items': [
            for (var i = 0; i < RemoteLibraryPrefetch.maxItems; i++)
              {'pathWord': 'zip_test', 'chapterUuid': 'ch001', 'index': i},
          ],
        }),
      );
      final request = await client.postUrl(Uri.parse('$base/prefetch'));
      request.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      request.headers.set(HttpHeaders.contentLengthHeader, body.length);
      request.add(body);
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      expect(response.statusCode, 202, reason: text);
      expect(
        (jsonDecode(text) as Map)['count'],
        RemoteLibraryPrefetch.maxItems,
      );

      final wrongBody = utf8.encode(jsonEncode({'items': const []}));
      final wrong = await client.postUrl(
        Uri.parse('http://127.0.0.1:${server.port}/t/wrong/prefetch'),
      );
      wrong.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      wrong.headers.set(HttpHeaders.contentLengthHeader, wrongBody.length);
      wrong.add(wrongBody);
      final wrongResponse = await wrong.close();
      await wrongResponse.drain<void>();
      expect(wrongResponse.statusCode, 403);
    } finally {
      client.close(force: true);
    }
  });

  test('书库按导入文件夹返回分组信息，手机端解析 groupKey 与 groupTitle', () async {
    final folderA = normalizeComicFolderPath('${tempDir.path}/合集A');
    final folderComic = Directory('$folderA/漫画甲');
    await folderComic.create(recursive: true);
    final imageA = '${folderComic.path}/01.png';
    await File(imageA).writeAsBytes(_png);
    await ComicFolderStore().addFolder(folderA);
    await downloads.importImageFolderComic(
      title: '漫画甲',
      sourcePath: folderComic.path,
      imagePaths: [imageA],
      importRoot: folderA,
    );
    await server.start();
    final base = 'http://127.0.0.1:${server.port}/t/${server.token}';

    final json = await _getJson('$base/comics');
    final groups = json['groups'] as List;
    expect(groups.map((g) => (g as Map)['title']), ['合集A', '']);
    final comics = json['comics'] as List;
    final grouped =
        comics.firstWhere((c) => (c as Map)['name'] == '漫画甲') as Map;
    expect(grouped['groupKey'], folderA);
    expect(grouped['groupTitle'], '合集A');

    final client = RemoteLibraryClient(base, downloads: downloads);
    final parsed = await client.fetchComics();
    expect(parsed.first.name, '漫画甲');
    expect(parsed.first.groupTitle, '合集A');
    expect(parsed.last.groupTitle, '');
  });

  test('POST /sync 合并两端收藏与浏览记录并返回完整合并状态', () async {
    await server.start();
    final base = 'http://127.0.0.1:${server.port}/t/${server.token}';
    final client = HttpClient();
    try {
      final body = utf8.encode(
        jsonEncode({
          'version': 1,
          'deviceId': 'phone-test',
          'comicFavorites': [
            {
              'comic': Comic(
                name: '手机收藏',
                pathWord: 'fav-phone',
                cover: '',
                lastChapterId: 'ch-1',
              ).toJson(),
              'favorited_at': '2026-01-01T00:00:00Z',
              'read_chapter_number': 3,
              'total_chapters': 10,
            },
          ],
          'novelFavorites': const [],
          'comicHistory': [
            {
              'pathWord': 'hist-phone',
              'chapterUuid': 'ch-9',
              'chapterName': '第9话',
              'page': 2,
              'totalPage': 20,
              'updatedAt': DateTime.now().toIso8601String(),
            },
          ],
          'novelHistory': const [],
        }),
      );
      final request = await client.postUrl(Uri.parse('$base/sync'));
      request.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      request.headers.set(HttpHeaders.contentLengthHeader, body.length);
      request.add(body);
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      expect(response.statusCode, 200, reason: text);
      final merged = Map<String, dynamic>.from(jsonDecode(text) as Map);
      expect(merged['comicFavorites'], hasLength(1));
      expect(merged['comicHistory'], hasLength(1));
      expect(ComicFavoriteStore().isFavorite('fav-phone'), isTrue);
      final recent = await ReadingHistory.readRecent();
      expect(recent.single.pathWord, 'hist-phone');
    } finally {
      client.close(force: true);
    }
  });

  test('规范化电脑地址与本地 pathWord 稳定生成', () {
    expect(
      RemoteLibraryClient.normalizeUrl(' 192.168.1.5:8766/t/abc/ '),
      'http://192.168.1.5:8766/t/abc',
    );
    final a = RemoteLibraryClient('http://192.168.1.5:8766/t/abc');
    final b = RemoteLibraryClient('http://192.168.1.5:8766/t/abc');
    final remote = RemoteLibraryClient('http://100.109.224.71:8766/t/abc');
    expect(a.localPathWordFor('zip_1'), b.localPathWordFor('zip_1'));
    expect(a.localPathWordFor('zip_1'), startsWith('remote_'));
    expect(a.localPathWordFor('zip_1'), isNot(a.localPathWordFor('zip_2')));
    // 同一 token 下切换局域网/远程地址不生成新条目标识。
    expect(a.localPathWordFor('zip_1'), remote.localPathWordFor('zip_1'));
  });
}
