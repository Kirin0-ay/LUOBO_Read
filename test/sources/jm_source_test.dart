import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:luobo_read/sources/builtin/jm_manga_source.dart';
import 'package:luobo_read/sources/jm/jm_crypto.dart';
import 'package:luobo_read/sources/jm/jm_image_descrambler.dart';
import 'package:luobo_read/sources/source_registry.dart';

void main() {
  group('JmCrypto', () {
    test('AES-256-ECB 加密解密往返一致（含中文与多块）', () {
      const ts = 1710000000;
      const payload =
          '{"id":"422866","name":"测试漫画JMComic","images":["00001.webp"]}';
      final keyHex = JmCrypto.md5Hex('$ts${JmCrypto.appDataSecret}');
      final keyBytes = Uint8List.fromList(utf8.encode(keyHex));
      final cipher = JmCrypto.aes256EcbEncrypt(
        Uint8List.fromList(utf8.encode(payload)),
        keyBytes,
      );
      final decrypted = JmCrypto.decryptApiData(base64.encode(cipher), ts);
      expect(decrypted, payload);
    });

    test('域名服务密文解密往返一致', () {
      const payload = '{"Server":["api-a.example.test","api-b.example.test"]}';
      final keyHex = JmCrypto.md5Hex(JmCrypto.domainServerSecret);
      final keyBytes = Uint8List.fromList(utf8.encode(keyHex));
      final cipher = JmCrypto.aes256EcbEncrypt(
        Uint8List.fromList(utf8.encode(payload)),
        keyBytes,
      );
      expect(JmCrypto.decryptDomainServerText(base64.encode(cipher)), payload);
    });

    test('token 与 tokenparam 格式正确', () {
      const ts = 1700000000;
      expect(JmCrypto.buildTokenParam(ts), '1700000000,${JmCrypto.appVersion}');
      expect(JmCrypto.buildToken(ts), hasLength(32));
      expect(
        JmCrypto.buildToken(ts, secret: JmCrypto.appTokenSecretChapter),
        isNot(JmCrypto.buildToken(ts)),
      );
    });
  });

  group('JmImageDescrambler', () {
    test('parsePhotoUrl 正确解析章节图与非章节图', () {
      final parsed = JmImageDescrambler.parsePhotoUrl(
        'https://img.example.test/media/photos/422866/00001.webp',
      );
      expect(parsed, isNotNull);
      expect(parsed!.photoId, 422866);
      expect(parsed.nameWithoutExt, '00001');
      expect(parsed.ext, 'webp');

      expect(
        JmImageDescrambler.parsePhotoUrl(
          'https://img.example.test/media/albums/422866_3x4.jpg',
        ),
        isNull,
      );
    });

    test('getSegmentationNum 分段阈值正确', () {
      expect(JmImageDescrambler.getSegmentationNum(220979, '00001'), 0);
      expect(JmImageDescrambler.getSegmentationNum(220980, '00001'), 10);
      expect(JmImageDescrambler.getSegmentationNum(268849, '00001'), 10);
      final n1 = JmImageDescrambler.getSegmentationNum(300000, '00001');
      expect(n1, inInclusiveRange(2, 20));
      expect(n1.isEven, isTrue);
      final n2 = JmImageDescrambler.getSegmentationNum(450000, '00001');
      expect(n2, inInclusiveRange(2, 16));
      expect(n2.isEven, isTrue);
    });

    test('scramble -> descramble 逐像素完全还原（含不能整除高度）', () {
      const w = 16;
      const h = 103; // 103 % 10 == 3，覆盖余数分支
      final original = img.Image(width: w, height: h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          original.setPixelRgb(x, y, y * 2, x * 10, (x + y) % 256);
        }
      }

      for (final segments in <int>[2, 6, 10, 14]) {
        final scrambled = JmImageDescrambler.scrambleImage(original, segments);
        final restored = JmImageDescrambler.descrambleImage(
          scrambled,
          segments,
        );
        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            final pOrig = original.getPixel(x, y);
            final pRest = restored.getPixel(x, y);
            expect(
              [pRest.r, pRest.g, pRest.b],
              [pOrig.r, pOrig.g, pOrig.b],
              reason: 'segments=$segments at ($x, $y)',
            );
          }
        }
      }
    });
  });

  group('SourceRegistry & JmMangaSource', () {
    test('JMComic 已注册为内置源且域名匹配图片请求头', () {
      final jm = SourceRegistry.instance.find(JmMangaSource.sourceId);
      expect(jm, isNotNull);
      expect(jm!.displayName, 'JMComic');
      expect(SourceRegistry.builtInIds, contains(JmMangaSource.sourceId));

      final sampleHost = JmMangaSource.defaultImageDomains.first;
      final profile = SourceRegistry.instance.imageProfileForUrl(
        'https://$sampleHost/media/photos/422866/00001.webp',
      );
      expect(profile?.sourceId, JmMangaSource.sourceId);
      expect(profile?.imageHeaders['X-Requested-With'], 'com.JMComic3.app');
    });

    test('pathWord 编解码工具正确', () {
      expect(JmMangaSource.pathWordForAlbum('422866'), 'jm:422866');
      expect(JmMangaSource.isJmPathWord('jm:422866'), isTrue);
      expect(JmMangaSource.albumIdFromPathWord('jm:422866'), '422866');
      expect(JmMangaSource.isJmPathWord('normal_comic'), isFalse);
    });
  });
}
