import '../../api/api_transport.dart';
import '../manga_source.dart';

/// 拷贝漫画（COPY）内置源配置。
///
/// COPY 接口使用独立的 `copy_api` 请求头（`COPY/<version>` + `source: copyApp`），
/// 不能与热辣那套浏览器/App 请求头混用。
class CopyMangaSource implements MangaSource {
  const CopyMangaSource();

  static const String sourceId = 'copy';

  @override
  String get id => sourceId;

  @override
  String get displayName => '拷贝漫画';

  @override
  SourceCapabilities get capabilities =>
      const SourceCapabilities(auth: true, bookshelf: true, comments: true);

  @override
  SourceRequestProfile get requestProfile => SourceRequestProfile(
    sourceId: id,
    displayName: displayName,
    apiHosts: const <String>[defaultCopyApiHost],
    imageHosts: const <String>[
      'manga-copy.com',
      'mangacopy.com',
      'copymanga.tv',
      'copy-manga.com',
      'rsc.cdn77.org',
    ],
    headers: const <String, String>{
      'User-Agent': 'COPY/$defaultCopyAppVersion',
      'Accept': 'application/json',
      'source': 'copyApp',
      'platform': '3',
      'version': defaultCopyAppVersion,
      'webp': '1',
      'Connection': 'keep-alive',
      'Accept-Encoding': 'gzip',
    },
    imageHeaders: const <String, String>{
      'user-agent':
          'Mozilla/5.0 (Linux; Android 12; 23117RK66C Build/V417IR; wv) '
          'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
          'Chrome/110.0.5481.154 Mobile Safari/537.36',
      'accept':
          'image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8',
      'x-requested-with': 'com.manga2020.app',
      'accept-encoding': 'gzip, deflate',
      'accept-language': 'zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7',
    },
    imageReferer: 'https://$defaultCopyLoginHost/',
    rateLimit: const SourceRateLimit(minInterval: Duration(milliseconds: 300)),
  );
}
