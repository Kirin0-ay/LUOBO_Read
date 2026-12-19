import '../../api/manga/manga_api.dart';
import '../../models/api_ordering.dart';
import '../../models/comic.dart';

/// 拷贝漫画源的数据适配器。
///
/// COPY 接口使用独立的请求头与域名，统一从本适配器进入，避免和热辣源混用。
class CopyMangaAdapter {
  const CopyMangaAdapter(this._api);

  final MangaApi _api;

  Future<CopyMangaHome> home() => _api.getCopyMangaHome();

  Future<({List<MangaTopic> list, int total})> topics({
    int limit = 18,
    int offset = 0,
  }) => _api.getCopyTopics(limit: limit, offset: offset);

  Future<MangaTopic> topic(String pathWord) => _api.getCopyTopic(pathWord);

  Future<({List<Comic> list, int total})> topicComics(
    String pathWord, {
    int limit = 20,
    int offset = 0,
  }) => _api.getCopyTopicComics(pathWord, limit: limit, offset: offset);

  Future<({List<Comic> list, int total})> recommendations({
    int limit = 21,
    int offset = 0,
  }) => _api.getCopyRecommendations(limit: limit, offset: offset);

  Future<({List<Comic> list, int total})> newestComics({
    int limit = 21,
    int offset = 0,
  }) => _api.getCopyNewestComics(limit: limit, offset: offset);

  Future<({List<Comic> list, int total})> finishedComics({
    int limit = 21,
    int offset = 0,
  }) => _api.getCopyFinishedComics(limit: limit, offset: offset);

  Future<({List<Comic> list, int total})> rankComics({
    String dateType = 'day',
    String audienceType = 'male',
    int limit = 21,
    int offset = 0,
  }) => _api.getCopyRankComics(
    dateType: dateType,
    audienceType: audienceType,
    limit: limit,
    offset: offset,
  );

  Future<List<Theme>> tags() => _api.getCopyComicTags();

  Future<({List<Comic> list, int total})> search(
    String query, {
    int limit = 20,
    int offset = 0,
  }) => _api.searchCopyComics(query, limit: limit, offset: offset);

  Future<CopyFilterOptions> filterOptions() => _api.getCopyFilterOptions();

  Future<({List<Comic> list, int total})> comicList({
    String ordering = ApiOrdering.popular,
    int limit = 21,
    int offset = 0,
    String? theme,
    String? top,
  }) => _api.getCopyComicList(
    ordering: ordering,
    limit: limit,
    offset: offset,
    theme: theme,
    top: top,
  );

  Future<String> latestAppVersion() => _api.fetchCopyLatestAppVersion();
}
