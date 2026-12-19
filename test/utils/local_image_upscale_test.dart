import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/utils/comic_archive_source.dart';
import 'package:luobo_read/utils/local_image_upscale.dart';
import 'package:luobo_read/utils/upscale_engine.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late File source;
  late Directory cacheDir;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('local_upscale_test_');
    source = File(p.join(temp.path, 'page.jpg'))..writeAsBytesSync([1, 2, 3]);
    cacheDir = Directory(p.join(temp.path, 'cache'));
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('开启超分时调用超分器并复用磁盘缓存，关闭时返回原图', () async {
    var calls = 0;
    Future<Uint8List?> fakeUpscaler(Uint8List bytes, String contentType) async {
      calls++;
      return Uint8List.fromList([9, 9, 9]);
    }

    expect(await loadLocalPageBytes(source.path, upscale: false), [1, 2, 3]);
    expect(calls, 0);

    final result = await loadLocalPageBytes(
      ComicFileSource.encode(source.path),
      upscale: true,
      upscaler: fakeUpscaler,
      cacheDirectory: cacheDir,
    );
    expect(result, [9, 9, 9]);
    expect(calls, 1);

    final cached = await loadLocalPageBytes(
      ComicFileSource.encode(source.path),
      upscale: true,
      upscaler: fakeUpscaler,
      cacheDirectory: cacheDir,
    );
    expect(cached, [9, 9, 9]);
    expect(calls, 1);
  });

  test('超分失败时回退原图，源文件变化后缓存失效重新超分', () async {
    Future<Uint8List?> failing(Uint8List bytes, String contentType) async =>
        null;
    expect(
      await loadLocalPageBytes(
        source.path,
        upscale: true,
        upscaler: failing,
        cacheDirectory: cacheDir,
      ),
      [1, 2, 3],
    );

    var calls = 0;
    Future<Uint8List?> fake(Uint8List bytes, String contentType) async {
      calls++;
      return Uint8List.fromList([8]);
    }

    await loadLocalPageBytes(
      source.path,
      upscale: true,
      upscaler: fake,
      cacheDirectory: cacheDir,
    );
    expect(calls, 1);

    source.writeAsBytesSync([1, 2, 3, 4]);
    await loadLocalPageBytes(
      source.path,
      upscale: true,
      upscaler: fake,
      cacheDirectory: cacheDir,
    );
    expect(calls, 2);
  });

  test('阅读图片提供器根据超分开关切换', () {
    expect(
      localReaderImageProvider(source.path, upscale: false),
      isA<FileImage>(),
    );
    expect(
      localReaderImageProvider(source.path, upscale: true),
      isA<LocalUpscaledImageProvider>(),
    );
  });

  test('并发加载同一页只超分一次，缓存最多保留 100 页', () async {
    var calls = 0;
    Future<Uint8List?> fake(Uint8List bytes, String contentType) async {
      calls++;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return Uint8List.fromList([9, 9, 9]);
    }

    final results = await Future.wait([
      loadLocalPageBytes(
        source.path,
        upscale: true,
        upscaler: fake,
        cacheDirectory: cacheDir,
      ),
      loadLocalPageBytes(
        source.path,
        upscale: true,
        upscaler: fake,
        cacheDirectory: cacheDir,
      ),
    ]);
    expect(results, [
      [9, 9, 9],
      [9, 9, 9],
    ]);
    expect(calls, 1);

    Future<Uint8List?> cachedFake(Uint8List bytes, String contentType) async =>
        Uint8List.fromList([7]);
    for (var i = 0; i < 101; i++) {
      final file = File(p.join(temp.path, 'page_$i.jpg'))
        ..writeAsBytesSync([i]);
      await loadLocalPageBytes(
        file.path,
        upscale: true,
        upscaler: cachedFake,
        cacheDirectory: cacheDir,
      );
    }
    final cachedFiles = cacheDir
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.img'))
        .length;
    expect(cachedFiles, lessThanOrEqualTo(100));
  });

  test('退出旧漫画取消会话后新漫画会话保持有效', () {
    final first = LocalUpscaleSession.begin();
    expect(LocalUpscaleSession.isActive(first), isTrue);
    final second = LocalUpscaleSession.begin();
    expect(LocalUpscaleSession.isActive(first), isFalse);
    expect(LocalUpscaleSession.isActive(second), isTrue);
    LocalUpscaleSession.cancel(first);
    expect(LocalUpscaleSession.isActive(second), isTrue);
    LocalUpscaleSession.cancel(second);
    expect(LocalUpscaleSession.isActive(second), isFalse);
  });

  test('取消旧漫画会话时写入超分取消标记，新会话不受影响', () {
    final first = LocalUpscaleSession.begin();
    final firstFlag = File(upscaleCancelFlagPath(first));
    expect(firstFlag.existsSync(), isFalse);

    final second = LocalUpscaleSession.begin();
    expect(firstFlag.existsSync(), isTrue);
    final secondFlag = File(upscaleCancelFlagPath(second));
    expect(secondFlag.existsSync(), isFalse);

    LocalUpscaleSession.cancel(second);
    expect(secondFlag.existsSync(), isTrue);
    firstFlag.deleteSync();
    secondFlag.deleteSync();
  });
}
