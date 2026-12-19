import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:luobo_read/utils/comic_archive_source.dart';
import 'package:luobo_read/utils/local_page_transcode.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _TempPaths extends PathProviderPlatform {
  _TempPaths(this.path);

  final String path;

  @override
  Future<String?> getTemporaryPath() async => path;
}

Uint8List _dummyPng(int seed) {
  final image = img.Image(width: 512, height: 512);
  var state = (seed * 0x9E3779B1 + 12345) & 0xFFFFFFFF;
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      state = (state * 1664525 + 1013904223) & 0xFFFFFFFF;
      image.setPixelRgb(
        x,
        y,
        (state >> 16) & 0xFF,
        (state >> 8) & 0xFF,
        state & 0xFF,
      );
    }
  }
  return img.encodePng(image);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late PathProviderPlatform oldPaths;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('local-page-webp-test-');
    oldPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TempPaths(tempDir.path);
  });

  tearDown(() async {
    PathProviderPlatform.instance = oldPaths;
    await tempDir.delete(recursive: true);
  });

  test('PNG 页面转成 WebP 并写入磁盘缓存，第二次命中缓存', () async {
    final sourceFile = File('${tempDir.path}/page.png');
    final original = _dummyPng(1);
    await sourceFile.writeAsBytes(original);
    final source = ComicFileSource.encode(sourceFile.path);

    final first = await LocalPageTranscoder.optimize(source, original);
    expect(first.length, lessThan(original.length));
    expect(String.fromCharCodes(first.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(first.sublist(8, 12)), 'WEBP');

    final cacheDir = Directory('${tempDir.path}/local_library_webp_cache_v1');
    final cacheFiles = cacheDir
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.webp'))
        .toList();
    expect(cacheFiles, hasLength(1));

    final second = await LocalPageTranscoder.optimize(source, original);
    expect(second, first);
  });

  test('磁盘缓存只保留最近的 100 张', () async {
    final cacheDir = Directory('${tempDir.path}/local_library_webp_cache_v1');
    await cacheDir.create(recursive: true);
    final now = DateTime.now();
    for (var i = 0; i < LocalPageTranscoder.maxCacheFiles + 2; i++) {
      final file = File('${cacheDir.path}/old_$i.webp');
      await file.writeAsBytes(Uint8List.fromList([1, 2, 3, i]));
      await file.setLastModified(now.subtract(Duration(minutes: i + 1)));
    }

    final sourceFile = File('${tempDir.path}/page.png');
    final original = _dummyPng(2);
    await sourceFile.writeAsBytes(original);
    final source = ComicFileSource.encode(sourceFile.path);
    await LocalPageTranscoder.optimize(source, original);

    final remaining = cacheDir
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.webp'))
        .toList();
    expect(remaining.length, LocalPageTranscoder.maxCacheFiles);
    expect(remaining.any((file) => file.path.contains('old_0.webp')), isTrue);
    expect(
      remaining.any(
        (file) =>
            file.path.contains('old_${LocalPageTranscoder.maxCacheFiles + 1}'),
      ),
      isFalse,
    );
  });
}
