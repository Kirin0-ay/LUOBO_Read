import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/sources/builtin/copy_manga_source.dart';
import 'package:luobo_read/sources/builtin/hot_manga_source.dart';
import 'package:luobo_read/sources/custom_source_manifest.dart';
import 'package:luobo_read/sources/manga_source.dart';
import 'package:luobo_read/sources/source_registry.dart';

void main() {
  test('内置热辣和拷贝源可被注册表查询', () {
    final registry = SourceRegistry(
      initialSources: const <MangaSource>[HotMangaSource(), CopyMangaSource()],
    );

    expect(registry.ids, containsAll(<String>['hot', 'copy']));
    expect(registry.find('hot'), isA<HotMangaSource>());
    expect(registry.find('copy'), isA<CopyMangaSource>());
    expect(registry.require('hot').displayName, '热辣漫画');
    expect(registry.find('missing'), isNull);
    expect(() => registry.require('missing'), throwsArgumentError);
  });

  test('内置源请求配置包含对应站点请求头', () {
    final hot = const HotMangaSource().requestProfile;
    expect(hot.apiHosts, contains('mapi.hotmangasg.com'));
    expect(hot.headers['X-Requested-With'], 'com.manga2020.app');
    expect(hot.headers['platform'], '3');
    expect(hot.imageHeaders['x-requested-with'], 'com.manga2020.app');

    final copy = const CopyMangaSource().requestProfile;
    expect(copy.apiHosts, contains('api.copy202601.com'));
    expect(copy.headers['source'], 'copyApp');
    expect(copy.headers['User-Agent'], startsWith('COPY/'));
    final imageHeaders = copy.imageHeadersFor(
      Uri.parse('https://example.com/page.jpg'),
    );
    expect(imageHeaders['Referer'], contains('copy4000.com'));
  });

  test('运行时注册自定义源并保护内置源', () {
    final manifest = CustomSourceManifest.fromJson(const <String, dynamic>{
      'id': 'demo',
      'displayName': '示例源',
      'apiHosts': <String>['api.example.com'],
      'imageReferer': 'https://example.com/',
      'endpoints': <dynamic>[
        <String, dynamic>{
          'name': 'home',
          'path': '/api/home',
          'query': <String, dynamic>{'page': '{page}'},
        },
      ],
    });
    final source = CustomMangaSource(manifest);
    final registry = SourceRegistry(
      initialSources: const <MangaSource>[HotMangaSource(), CopyMangaSource()],
    );

    expect(registry.register(source), isTrue);
    expect(registry.find('demo'), same(source));
    expect(registry.register(source), isFalse);
    expect(registry.register(source, replace: true), isTrue);
    expect(
      () => registry.register(const HotMangaSource(), replace: true),
      throwsArgumentError,
    );
    expect(registry.unregister('hot'), isFalse);
    expect(registry.unregister('demo'), isTrue);
    expect(registry.find('demo'), isNull);
  });

  test('按图片域名匹配源配置并支持指定优先源', () {
    final manifest = CustomSourceManifest.fromJson(const <String, dynamic>{
      'id': 'demo',
      'displayName': '示例源',
      'apiHosts': <String>['api.example.com'],
      'imageHosts': <String>['img.example.com'],
      'imageHeaders': <String, dynamic>{'X-Demo': '1'},
    });
    final registry = SourceRegistry(
      initialSources: const <MangaSource>[HotMangaSource(), CopyMangaSource()],
    );
    registry.register(CustomMangaSource(manifest));

    final hot = registry.imageProfileForUrl(
      'https://sz.mangafunb.fun/page.webp',
    );
    expect(hot?.sourceId, 'hot');
    final copy = registry.imageProfileForUrl('https://mangacopy.com/page.webp');
    expect(copy?.sourceId, 'copy');
    final custom = registry.imageProfileForUrl(
      'https://cdn.img.example.com/page.webp',
    );
    expect(custom?.sourceId, 'demo');
    expect(
      custom?.imageHeadersFor(
        Uri.parse('https://cdn.img.example.com/a.webp'),
      )['X-Demo'],
      '1',
    );
    expect(
      registry
          .imageProfileForUrl(
            'https://unknown.example.com/a.jpg',
            preferredSourceId: 'demo',
          )
          ?.sourceId,
      'demo',
    );
    expect(
      registry.imageProfileForUrl('https://unknown.example.com/a.jpg'),
      isNull,
    );
  });

  test('非法源 ID 会被拒绝', () {
    final registry = SourceRegistry();
    expect(() => registry.register(const _BadIdSource()), throwsArgumentError);
    expect(
      () => registry.register(CustomMangaSource(_manifestWithId('BadID'))),
      throwsArgumentError,
    );
  });
}

class _BadIdSource implements HotMangaSource {
  const _BadIdSource();

  @override
  String get id => 'Bad ID!';

  @override
  String get displayName => 'Bad';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities();

  @override
  SourceRequestProfile get requestProfile => const SourceRequestProfile(
    sourceId: 'Bad ID!',
    displayName: 'Bad',
    apiHosts: <String>['example.com'],
  );
}

CustomSourceManifest _manifestWithId(String id) => CustomSourceManifest(
  id: id,
  displayName: 'Bad',
  apiHosts: const <String>['example.com'],
);
