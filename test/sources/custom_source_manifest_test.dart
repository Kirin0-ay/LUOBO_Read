import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/sources/custom_source_manifest.dart';
import 'package:luobo_read/sources/manga_source.dart';

void main() {
  Map<String, dynamic> sampleJson() => <String, dynamic>{
    'format': 1,
    'id': 'demo-source',
    'displayName': '示例漫画源',
    'apiHosts': <String>['api.example.com', 'm.example.com'],
    'headers': <String, dynamic>{'Accept': 'application/json'},
    'imageHeaders': <String, dynamic>{'User-Agent': 'demo-reader'},
    'imageReferer': 'https://example.com/',
    'rateLimit': <String, dynamic>{
      'maxConcurrent': 1,
      'minIntervalMs': 800,
      'maxAttempts': 2,
      'backoffBaseMs': 1000,
      'backoffMaxMs': 10000,
    },
    'capabilities': <String, dynamic>{
      'discovery': true,
      'search': true,
      'auth': false,
      'comments': false,
    },
    'endpoints': <dynamic>[
      <String, dynamic>{
        'name': 'search',
        'method': 'get',
        'path': '/api/search',
        'query': <String, dynamic>{'q': '{query}', 'page': '{page}'},
        'headers': <String, dynamic>{'X-Source': 'demo'},
        'responseListPath': 'data.list',
        'responseTotalPath': 'data.total',
        'fieldMap': <String, dynamic>{
          'id': 'path_word',
          'title': 'name',
          'cover': 'cover',
        },
      },
    ],
  };

  test('解析声明式自定义源配置', () {
    final manifest = CustomSourceManifest.fromJson(sampleJson());

    expect(manifest.format, 1);
    expect(manifest.id, 'demo-source');
    expect(manifest.displayName, '示例漫画源');
    expect(manifest.apiHosts, <String>['api.example.com', 'm.example.com']);
    expect(manifest.headers['Accept'], 'application/json');
    expect(manifest.imageReferer, 'https://example.com/');
    expect(manifest.rateLimit.maxConcurrent, 1);
    expect(manifest.rateLimit.minInterval, const Duration(milliseconds: 800));
    expect(manifest.rateLimit.maxAttempts, 2);
    expect(manifest.capabilities.search, isTrue);
    expect(manifest.capabilities.auth, isFalse);
    expect(manifest.capabilities.novels, isFalse);
    expect(manifest.endpoints, hasLength(1));
    final search = manifest.endpoints.single;
    expect(search.name, 'search');
    expect(search.method, 'GET');
    expect(search.path, '/api/search');
    expect(search.query['q'], '{query}');
    expect(search.responseListPath, 'data.list');
    expect(search.fieldMap['id'], 'path_word');
  });

  test('配置可序列化回写并再次解析', () {
    final manifest = CustomSourceManifest.fromJson(sampleJson());
    final roundTrip = CustomSourceManifest.fromJson(manifest.toJson());

    expect(roundTrip.id, manifest.id);
    expect(roundTrip.apiHosts, manifest.apiHosts);
    expect(roundTrip.rateLimit.minInterval, manifest.rateLimit.minInterval);
    expect(
      roundTrip.endpoints.single.fieldMap,
      manifest.endpoints.single.fieldMap,
    );
    expect(roundTrip.imageHeaders, manifest.imageHeaders);
  });

  test('CustomMangaSource 暴露请求配置与能力', () {
    final source = CustomMangaSource(
      CustomSourceManifest.fromJson(sampleJson()),
    );
    final profile = source.requestProfile;

    expect(source.id, 'demo-source');
    expect(source.displayName, '示例漫画源');
    expect(profile.apiHosts, <String>['api.example.com', 'm.example.com']);
    expect(
      profile.imageHeadersFor(Uri.parse('https://cdn.example.com/a.jpg')),
      <String, String>{
        'User-Agent': 'demo-reader',
        'Referer': 'https://example.com/',
      },
    );
    expect(source.capabilities.discovery, isTrue);
  });

  test('imageHosts 默认追加 apiHosts，也可单独配置', () {
    final defaultHosts = CustomSourceManifest.fromJson(const <String, dynamic>{
      'id': 'hosts-default',
      'displayName': 'Default',
      'apiHosts': <String>['api.example.com'],
    });
    expect(defaultHosts.imageHosts, <String>['api.example.com']);

    final custom = CustomSourceManifest.fromJson(const <String, dynamic>{
      'id': 'hosts-custom',
      'displayName': 'Custom',
      'apiHosts': <String>['api.example.com'],
      'imageHosts': <String>['img.example.com'],
    });
    expect(custom.imageHosts, <String>['img.example.com']);
    expect(CustomSourceManifest.fromJson(custom.toJson()).imageHosts, <String>[
      'img.example.com',
    ]);
  });

  test('拒绝非法配置', () {
    expect(
      () => CustomSourceManifest.fromJson(sampleJson()..['id'] = 'Invalid ID'),
      throwsFormatException,
    );
    expect(
      () => CustomSourceManifest.fromJson(sampleJson()..['format'] = 2),
      throwsFormatException,
    );
    expect(
      () => CustomSourceManifest.fromJson(
        sampleJson()..['apiHosts'] = <String>['https://bad/path'],
      ),
      throwsFormatException,
    );
    expect(
      () => CustomSourceManifest.fromJson(
        sampleJson()
          ..['endpoints'] = <dynamic>[
            <String, dynamic>{'name': 'home', 'path': '/'},
            <String, dynamic>{'name': 'home', 'path': '/b'},
          ],
      ),
      throwsFormatException,
    );
    expect(
      () => CustomSourceManifest.fromJson(
        sampleJson()
          ..['endpoints'] = <dynamic>[
            <String, dynamic>{'name': 'home', 'path': 'relative'},
          ],
      ),
      throwsFormatException,
    );
    expect(
      () => CustomSourceManifest.fromJson(
        sampleJson()..['rateLimit'] = <String, dynamic>{'maxConcurrent': 0},
      ),
      throwsFormatException,
    );
  });

  test('默认能力与默认限速', () {
    final manifest = CustomSourceManifest.fromJson(const <String, dynamic>{
      'id': 'minimal',
      'displayName': 'Minimal',
      'apiHosts': <String>['minimal.example.com'],
    });
    expect(manifest.capabilities.images, isTrue);
    expect(manifest.rateLimit.maxConcurrent, 2);
    expect(manifest.endpoints, isEmpty);
    expect(manifest.rateLimit.minInterval, const SourceRateLimit().minInterval);
  });
}
