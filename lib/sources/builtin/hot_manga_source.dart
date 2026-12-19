import '../../api/api_transport.dart';
import '../manga_source.dart';

/// 热辣漫画（HOT）内置源配置。
///
/// 与现有 [ApiTransport] 保持同一套 App 请求头；迁移完成前先只暴露
/// 源身份、能力、线路和图片请求头，避免影响现有页面行为。
class HotMangaSource implements MangaSource {
  const HotMangaSource();

  static const String sourceId = 'hot';
  static const String _mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 15; 23113RKC6C Build/AQ3A.240812.002; wv) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
      'Chrome/131.0.6778.200 Mobile Safari/537.36';

  @override
  String get id => sourceId;

  @override
  String get displayName => '热辣漫画';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
    auth: true,
    bookshelf: true,
    comments: true,
    novels: true,
  );

  @override
  SourceRequestProfile get requestProfile => SourceRequestProfile(
    sourceId: id,
    displayName: displayName,
    apiHosts: routes.expand((route) => route).toList(growable: false),
    imageHosts: const <String>[
      'mangafunb.fun',
      'mangafuna.xyz',
      'rsc.cdn77.org',
    ],
    headers: const <String, String>{
      'Accept': 'application/json',
      'Content-Encoding': 'gzip, compress, br',
      'platform': '3',
      'User-Agent': _mobileUserAgent,
      'webp': '1',
      'version': '2024.04.28',
      'X-Requested-With': 'com.manga2020.app',
    },
    imageHeaders: const <String, String>{
      'user-agent': _mobileUserAgent,
      'accept':
          'image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8',
      'x-requested-with': 'com.manga2020.app',
      'sec-fetch-site': 'cross-site',
      'sec-fetch-mode': 'no-cors',
      'sec-fetch-dest': 'image',
      'accept-encoding': 'gzip, deflate',
      'accept-language': 'zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7',
    },
  );
}
