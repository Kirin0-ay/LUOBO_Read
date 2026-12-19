import '../../api/manga/manga_api.dart';
import '../../models/api_ordering.dart';
import '../../models/chapter.dart';
import '../../models/chapter_comment.dart';
import '../../models/comic.dart';
import '../../models/comic_comment.dart';

/// 热辣漫画源的数据适配器。
///
/// 现有 [MangaApi] 仍保留兼容转发，新代码和后续页面应通过本适配器访问
/// 热辣源的接口，避免直接调用混合了两套源的 `MangaApi`。
class HotMangaAdapter {
  const HotMangaAdapter(this._api);

  final MangaApi _api;

  Future<MangaHome> home() => _api.getMangaHome();

  Future<List<String>> keywords() => _api.getHotKeywords();

  Future<List<Theme>> tags() => _api.getComicTags();

  Future<List<Comic>> recommendations({
    int pos = 2201202,
    int limit = 24,
    int offset = 0,
  }) => _api.getRecommendations(pos: pos, limit: limit, offset: offset);

  Future<({List<Comic> list, int total})> comicList({
    String ordering = ApiOrdering.popular,
    int limit = 21,
    int offset = 0,
    String? theme,
    String? author,
  }) => _api.getComicList(
    ordering: ordering,
    limit: limit,
    offset: offset,
    theme: theme,
    author: author,
  );

  Future<Comic> comicDetail(String pathWord) => _api.getComicDetail(pathWord);

  Future<Map<String, dynamic>> comicQuery(String pathWord) =>
      _api.getComicQuery(pathWord);

  Future<({List<Chapter> list, int total})> chapters(
    String pathWord, {
    String group = 'default',
    int limit = 100,
    int offset = 0,
  }) =>
      _api.getChapterList(pathWord, group: group, limit: limit, offset: offset);

  Future<({List<Comic> list, int total})> search(
    String query, {
    int limit = 20,
    int offset = 0,
  }) => _api.searchComics(query, limit: limit, offset: offset);

  Future<ChapterDetail> chapterPages(
    String pathWord,
    String chapterUuid, {
    bool forceRefresh = false,
  }) =>
      _api.getChapterDetail(pathWord, chapterUuid, forceRefresh: forceRefresh);

  Future<({List<ChapterComment> list, int total})> chapterComments(
    String chapterId, {
    int limit = 30,
    int offset = 0,
  }) => _api.getChapterComments(chapterId, limit: limit, offset: offset);

  Future<({List<ChapterComment> list, int total})> chapterCommentsPages(
    String chapterId, {
    int? pages,
  }) => _api.getChapterCommentsPages(chapterId, pages: pages);

  Future<void> postChapterComment(String chapterId, String content) =>
      _api.postChapterComment(chapterId, content);

  Future<void> postComicComment(
    String comicId,
    String content, {
    int? replyId,
  }) => _api.postComicComment(comicId, content, replyId: replyId);

  Future<({List<ComicComment> list, int total})> comicComments(
    String comicId, {
    String replyId = '',
    int limit = 10,
    int offset = 0,
  }) => _api.getComicComments(
    comicId,
    replyId: replyId,
    limit: limit,
    offset: offset,
  );

  Future<({List<BookshelfItem> list, int total})> bookshelf({
    int limit = 12,
    int offset = 0,
    String ordering = ApiOrdering.datetimeModifier,
  }) => _api.getBookshelf(limit: limit, offset: offset, ordering: ordering);

  Future<void> toggleCollect(String comicId, {required bool collect}) =>
      _api.toggleCollect(comicId, collect: collect);
}
