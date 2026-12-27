import '../jm/jm_crypto.dart';
import '../manga_source.dart';

/// JMComic（禁漫天堂 / JMComic-Crawler-Python 同源移动端接口）内置源配置。
class JmMangaSource implements MangaSource {
  const JmMangaSource();

  static const String sourceId = 'jm';
  static const String pathWordPrefix = 'jm:';

  /// 默认移动端 API 域名列表（参考 JMComic-Crawler-Python 官方配置）。
  static const List<String> defaultApiDomains = <String>[
    'www.cdnutc.club',
    'www.cdnutc.cc',
    'www.cdngwc.net',
    'www.cdngwc.club',
    'www.cdnutc.me',
  ];

  /// 默认图片 CDN 域名列表（`/setting` 返回 `img_host` 时优先使用动态值）。
  static const List<String> defaultImageDomains = <String>[
    'cdn-msp.jmdanjonproxy.vip',
    'cdn-msp2.jmdanjonproxy.vip',
    'cdn-msp.jmdanjonproxy.xyz',
    'cdn-msp12.jmdanjonproxy.xyz',
    'cdn-msp.jmapiproxy3.cc',
    'cdn-msp2.jmapiproxy3.cc',
    'cdn-msp.jmapiproxy1.cc',
    'cdn-msp.jmapiproxy2.cc',
  ];

  /// 动态域名下发服务地址。
  static const List<String> domainServerUrls = <String>[
    'https://rup4a04-c01.tos-ap-southeast-1.bytepluses.com/newsvr-2025.txt',
    'https://rup4a04-c02.tos-cn-hongkong.bytepluses.com/newsvr-2025.txt',
    'https://rup4a04-c03.tos-cn-beijing.bytepluses.com.cn/newsvr-2025.txt',
  ];

  static const String mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 9; V1938CT Build/PQ3A.190705.11211812; wv) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
      'Chrome/91.0.4472.114 Safari/537.36';

  static bool isJmPathWord(String pathWord) =>
      pathWord.startsWith(pathWordPrefix);

  static String pathWordForAlbum(String albumId) {
    final cleaned = albumId.trim();
    if (cleaned.startsWith(pathWordPrefix)) return cleaned;
    return '$pathWordPrefix$cleaned';
  }

  static String albumIdFromPathWord(String pathWord) {
    if (pathWord.startsWith(pathWordPrefix)) {
      return pathWord.substring(pathWordPrefix.length).trim();
    }
    return pathWord.trim();
  }

  @override
  String get id => sourceId;

  @override
  String get displayName => 'JMComic';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities();

  @override
  SourceRequestProfile get requestProfile => SourceRequestProfile(
    sourceId: id,
    displayName: displayName,
    apiHosts: defaultApiDomains,
    imageHosts: const <String>[
      'jmdanjonproxy.vip',
      'jmdanjonproxy.xyz',
      'jmapiproxy1.cc',
      'jmapiproxy2.cc',
      'jmapiproxy3.cc',
      'cdn-msp.jmapiproxy1.cc',
      'cdn-msp.jmapiproxy2.cc',
      'cdn-msp.jmapiproxy3.cc',
      'cdn-msp.jmdanjonproxy.vip',
      'cdn-msp.jmdanjonproxy.xyz',
      '18comic.vip',
      '18comic.org',
    ],
    headers: const <String, String>{
      'Accept-Encoding': 'gzip, deflate',
      'User-Agent': mobileUserAgent,
      'X-Requested-With': 'com.JMComic3.app',
      'Accept': '*/*',
      'Accept-Language': 'zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7',
      'X-App-Version': JmCrypto.appVersion,
    },
    imageHeaders: const <String, String>{
      'User-Agent': mobileUserAgent,
      'Accept':
          'image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8',
      'X-Requested-With': 'com.JMComic3.app',
      'Accept-Encoding': 'gzip, deflate',
      'Accept-Language': 'zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7',
    },
    imageReferer: 'https://${defaultApiDomains.first}/',
    rateLimit: const SourceRateLimit(
      maxConcurrent: 3,
      minInterval: Duration(milliseconds: 200),
    ),
  );
}
