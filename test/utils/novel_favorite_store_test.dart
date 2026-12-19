import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/models/novel.dart';
import 'package:luobo_read/utils/novel_favorite_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await NovelFavoriteStore().resetForTesting();
  });

  test('轻小说收藏与取消收藏会持久化并加载回来', () async {
    final store = NovelFavoriteStore();
    await store.init();
    const book = NovelBook(pathWord: 'novel-a', name: '小说A', cover: 'cover');
    expect(store.isFavorite('novel-a'), isFalse);

    expect(await store.toggle(book), isTrue);
    expect(store.isFavorite('novel-a'), isTrue);

    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(NovelFavoriteStore.storageKey)!;
    expect(saved, hasLength(1));
    expect(jsonDecode(saved.single)['book']['path_word'], 'novel-a');

    await NovelFavoriteStore().resetForTesting();
    await NovelFavoriteStore().init();
    expect(NovelFavoriteStore().isFavorite('novel-a'), isTrue);
    expect(NovelFavoriteStore().items.single.book.name, '小说A');

    expect(await NovelFavoriteStore().toggle(book), isFalse);
    expect(NovelFavoriteStore().isFavorite('novel-a'), isFalse);
  });

  test('最新收藏在前，空 pathWord 不收藏', () async {
    final store = NovelFavoriteStore();
    await store.toggle(const NovelBook(pathWord: 'a', name: 'A'));
    await store.toggle(const NovelBook(pathWord: 'b', name: 'B'));
    await store.toggle(const NovelBook(pathWord: 'c', name: 'C'));
    expect(store.items.map((e) => e.book.pathWord), ['c', 'b', 'a']);

    await store.remove('b');
    expect(store.items.map((e) => e.book.pathWord), ['c', 'a']);

    expect(
      await store.toggle(const NovelBook(pathWord: '', name: '空')),
      isFalse,
    );
    expect(store.count, 2);
  });

  test('与漫画收藏使用不同存储键', () async {
    await NovelFavoriteStore().toggle(
      const NovelBook(pathWord: 'same', name: '同名作品'),
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('comic_favorites_v1'), isNull);
    expect(prefs.getStringList(NovelFavoriteStore.storageKey), hasLength(1));
  });
}
