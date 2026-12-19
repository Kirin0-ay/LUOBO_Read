import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/sources/custom_source_client.dart';
import 'package:luobo_read/sources/custom_source_manifest.dart';
import 'package:luobo_read/sources/request_scheduler.dart';

class _Failure {
  const _Failure(this.statusCode);

  final int statusCode;
}

Dio _mockDio(
  List<RequestOptions> requests,
  dynamic Function(RequestOptions options) responder,
) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        requests.add(options);
        final result = responder(options);
        if (result is _Failure) {
          handler.reject(
            DioException(
              requestOptions: options,
              response: Response<dynamic>(
                requestOptions: options,
                statusCode: result.statusCode,
              ),
              type: DioExceptionType.badResponse,
            ),
          );
          return;
        }
        handler.resolve(
          Response<dynamic>(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode(result),
          ),
        );
      },
    ),
  );
  return dio;
}

CustomMangaSource _source() {
  final manifest = CustomSourceManifest.fromJson(const <String, dynamic>{
    'id': 'demo',
    'displayName': '示例源',
    'apiHosts': <String>['api.example.com'],
    'headers': <String, dynamic>{'Accept': 'application/json'},
    'imageHeaders': <String, dynamic>{'User-Agent': 'demo-reader'},
    'imageReferer': 'https://example.com/',
    'rateLimit': <String, dynamic>{'maxAttempts': 3, 'backoffBaseMs': 0},
    'endpoints': <dynamic>[
      <String, dynamic>{
        'name': 'home',
        'path': '/api/home',
        'responseListPath': 'data.list',
        'responseTotalPath': 'data.total',
        'fieldMap': <String, dynamic>{
          'id': 'comic.path_word',
          'title': 'comic.name',
          'cover': 'comic.cover',
          'authors': 'comic.author',
          'description': 'comic.brief',
          'latestChapter': 'comic.last_chapter_name',
        },
      },
      <String, dynamic>{
        'name': 'search',
        'path': '/api/search/{query}',
        'query': <String, dynamic>{'page': '{page}', 'limit': '{limit}'},
        'headers': <String, dynamic>{'X-Page': '{page}'},
        'responseListPath': 'data.list',
        'responseTotalPath': 'data.total',
        'fieldMap': <String, dynamic>{
          'id': 'path_word',
          'title': 'name',
          'cover': 'cover',
        },
      },
      <String, dynamic>{
        'name': 'detail',
        'path': '/api/comic/{comicId}',
        'responseObjectPath': 'data.comic',
        'fieldMap': <String, dynamic>{
          'id': 'path_word',
          'title': 'name',
          'cover': 'cover',
          'description': 'brief',
        },
      },
      <String, dynamic>{
        'name': 'chapters',
        'path': '/api/comic/{comicId}/chapters',
        'query': <String, dynamic>{'group': '{group}'},
        'responseListPath': 'results.list',
        'fieldMap': <String, dynamic>{
          'id': 'uuid',
          'name': 'name',
          'index': 'index',
        },
      },
      <String, dynamic>{
        'name': 'chapterPages',
        'path': '/api/comic/{comicId}/chapter/{chapterId}',
        'responseListPath': 'data.pages',
        'cacheTtlSeconds': 60,
      },
    ],
  });
  return CustomMangaSource(manifest);
}

void main() {
  test('首页列表解析与分页信息', () async {
    final requests = <RequestOptions>[];
    final dio = _mockDio(requests, (options) {
      return <String, dynamic>{
        'data': <String, dynamic>{
          'total': 2,
          'list': <dynamic>[
            <String, dynamic>{
              'comic': <String, dynamic>{
                'path_word': 'one',
                'name': '第一本',
                'cover': '/covers/one.jpg',
                'author': <dynamic>[
                  <String, dynamic>{'name': '作者A'},
                ],
                'brief': '简介',
                'last_chapter_name': '第 1 话',
              },
            },
            <String, dynamic>{
              'comic': <String, dynamic>{
                'path_word': 'two',
                'name': '第二本',
                'cover': 'https://cdn.example.com/two.jpg',
              },
            },
            <String, dynamic>{'invalid': true},
          ],
        },
      };
    });
    final client = CustomSourceClient(
      source: _source(),
      dio: dio,
      scheduler: RequestScheduler(
        minInterval: Duration.zero,
        now: () => DateTime(2026),
      ),
    );

    final page = await client.homeComics();

    expect(page.total, 2);
    expect(page.items, hasLength(2));
    expect(page.items.first.id, 'one');
    expect(page.items.first.title, '第一本');
    expect(page.items.first.coverUrl, 'https://api.example.com/covers/one.jpg');
    expect(page.items.first.authors, <String>['作者A']);
    expect(page.items.first.description, '简介');
    expect(page.items.first.latestChapterName, '第 1 话');
    expect(page.items.last.coverUrl, 'https://cdn.example.com/two.jpg');
    expect(requests.single.uri.host, 'api.example.com');
    expect(requests.single.uri.path, '/api/home');
    expect(requests.single.headers['Accept'], 'application/json');
  });

  test('搜索接口模板替换、请求头、缓存与强制刷新', () async {
    final requests = <RequestOptions>[];
    final dio = _mockDio(requests, (options) {
      return <String, dynamic>{
        'data': <String, dynamic>{
          'total': 1,
          'list': <dynamic>[
            <String, dynamic>{
              'path_word': 'naruto',
              'name': '火影',
              'cover': 'https://cdn.example.com/n.jpg',
            },
          ],
        },
      };
    });
    final client = CustomSourceClient(
      source: _source(),
      dio: dio,
      scheduler: RequestScheduler(
        minInterval: Duration.zero,
        now: () => DateTime(2026),
      ),
    );

    final first = await client.searchComics('naruto', page: 2, limit: 15);
    expect(first.items.single.id, 'naruto');
    expect(first.items.single.title, '火影');
    expect(first.total, 1);
    expect(requests, hasLength(1));
    final firstRequest = requests.single;
    expect(firstRequest.uri.path, '/api/search/naruto');
    expect(firstRequest.uri.queryParameters['page'], '2');
    expect(firstRequest.uri.queryParameters['limit'], '15');
    expect(firstRequest.headers['X-Page'], '2');
    expect(firstRequest.headers['Accept'], 'application/json');

    await client.searchComics('naruto', page: 2, limit: 15);
    expect(requests, hasLength(1), reason: 'TTL 内应命中缓存');

    await client.searchComics('naruto', page: 2, limit: 15, forceRefresh: true);
    expect(requests, hasLength(2));

    await client.searchComics('naruto', page: 3, limit: 15);
    expect(requests, hasLength(3));
  });

  test('详情、章节列表与章节图片解析', () async {
    final requests = <RequestOptions>[];
    final dio = _mockDio(requests, (options) {
      final path = options.uri.path;
      if (path == '/api/comic/one') {
        return <String, dynamic>{
          'data': <String, dynamic>{
            'comic': <String, dynamic>{
              'path_word': 'one',
              'name': '第一本',
              'cover': '/cover.jpg',
              'brief': '简介',
            },
          },
        };
      }
      if (path == '/api/comic/one/chapters') {
        return <String, dynamic>{
          'results': <String, dynamic>{
            'list': <dynamic>[
              <String, dynamic>{'uuid': 'c1', 'name': '第 1 话', 'index': 0},
              <String, dynamic>{'uuid': 'c2', 'name': '第 2 话', 'index': 1},
              <String, dynamic>{'name': 'no id'},
            ],
          },
        };
      }
      if (path == '/api/comic/one/chapter/c1') {
        return <String, dynamic>{
          'data': <String, dynamic>{
            'pages': <dynamic>[
              '/p/1.jpg',
              <String, dynamic>{'url': 'https://cdn.example.com/2.jpg'},
              <String, dynamic>{'url': 'p/3.jpg'},
              <int, dynamic>{},
            ],
          },
        };
      }
      return <String, dynamic>{};
    });
    final client = CustomSourceClient(
      source: _source(),
      dio: dio,
      scheduler: RequestScheduler(
        minInterval: Duration.zero,
        now: () => DateTime(2026),
      ),
    );

    final detail = await client.comicDetail('one');
    expect(detail.id, 'one');
    expect(detail.title, '第一本');
    expect(detail.coverUrl, 'https://api.example.com/cover.jpg');

    final chapters = await client.chapters('one');
    expect(chapters.items, hasLength(2));
    expect(chapters.items.first.id, 'c1');
    expect(chapters.items.first.index, 0);
    expect(chapters.items.last.name, '第 2 话');
    expect(requests.last.uri.queryParameters['group'], 'default');

    final pages = await client.chapterPages('one', 'c1');
    expect(pages.pages, <String>[
      'https://api.example.com/p/1.jpg',
      'https://cdn.example.com/2.jpg',
      'https://api.example.com/p/3.jpg',
    ]);
  });

  test('临时错误按策略重试并在成功后返回', () async {
    final requests = <RequestOptions>[];
    var attempt = 0;
    final dio = _mockDio(requests, (options) {
      attempt++;
      if (attempt == 1) {
        return const _Failure(503);
      }
      return <String, dynamic>{
        'data': <String, dynamic>{
          'total': 1,
          'list': <dynamic>[
            <String, dynamic>{'path_word': 'retry', 'name': '重试成功'},
          ],
        },
      };
    });
    final client = CustomSourceClient(
      source: _source(),
      dio: dio,
      scheduler: RequestScheduler(
        minInterval: Duration.zero,
        now: () => DateTime(2026),
        sleep: (_) async {},
      ),
      random: math.Random(1),
    );

    final page = await client.searchComics('retry');
    expect(attempt, 2);
    expect(requests, hasLength(2));
    expect(page.items.single.id, 'retry');
  });

  test('未配置接口与非法 JSON 报错', () async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: 'not-json',
            ),
          );
        },
      ),
    );
    final client = CustomSourceClient(
      source: _source(),
      dio: dio,
      scheduler: RequestScheduler(
        minInterval: Duration.zero,
        now: () => DateTime(2026),
      ),
    );

    await expectLater(client.fetchJson('missing'), throwsStateError);
    await expectLater(client.searchComics('abc'), throwsFormatException);
  });
}
