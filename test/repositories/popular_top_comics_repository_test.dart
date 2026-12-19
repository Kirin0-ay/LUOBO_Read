import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/api/api_client.dart';
import 'package:luobo_read/api/manga/manga_api.dart';
import 'package:luobo_read/models/api_ordering.dart';
import 'package:luobo_read/models/comic.dart' as m;
import 'package:luobo_read/repositories/popular_top_comics_repository.dart';

class _PagingMangaApi extends Fake implements MangaApi {
  _PagingMangaApi({required this.total, this.cap});

  final int total;
  final int? cap;
  final requests = <({int limit, int offset, String ordering})>[];

  @override
  Future<({List<m.Comic> list, int total})> getComicList({
    String ordering = ApiOrdering.popular,
    int limit = 21,
    int offset = 0,
    String? theme,
    String? author,
  }) async {
    requests.add((limit: limit, offset: offset, ordering: ordering));
    final pageSize = cap == null ? limit : math.min(limit, cap!);
    final count = math.max(0, math.min(pageSize, total - offset));
    return (
      list: [
        for (var i = 0; i < count; i++)
          m.Comic(
            name: '漫画${offset + i}',
            pathWord: 'comic_${offset + i}',
            cover: '',
          ),
      ],
      total: total,
    );
  }
}

class _PagingApiClient extends Fake implements ApiClient {
  _PagingApiClient(this.manga);

  @override
  final MangaApi manga;
}

void main() {
  test('按热度排行榜最多取前 500 名', () async {
    final manga = _PagingMangaApi(total: 1000);
    final repo = PopularTopComicsRepository(api: _PagingApiClient(manga));

    final list = await repo.fetchFromApi();
    expect(list, hasLength(500));
    expect(list.first.pathWord, 'comic_0');
    expect(list.last.pathWord, 'comic_499');
    expect(manga.requests, hasLength(5));
    expect(manga.requests.map((r) => r.offset), [0, 100, 200, 300, 400]);
    expect(manga.requests.map((r) => r.limit), [100, 100, 100, 100, 100]);
    expect(
      manga.requests.every((r) => r.ordering == ApiOrdering.popular),
      isTrue,
    );
  });

  test('服务端单页上限较小或榜单不足 500 时也能正常翻完', () async {
    final capped = _PagingMangaApi(total: 1000, cap: 30);
    final cappedList = await PopularTopComicsRepository(
      api: _PagingApiClient(capped),
    ).fetchFromApi();
    expect(cappedList, hasLength(500));
    expect(capped.requests.first.limit, 100);
    expect(capped.requests.last.offset, greaterThanOrEqualTo(470));

    final short = _PagingMangaApi(total: 120);
    final shortList = await PopularTopComicsRepository(
      api: _PagingApiClient(short),
    ).fetchFromApi();
    expect(shortList, hasLength(120));
    expect(short.requests.map((r) => r.offset), [0, 100]);
  });
}
