import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/models/comic.dart' hide Theme;
import 'package:luobo_read/utils/comic_favorite_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ComicFavoriteStore().resetForTesting();
  });

  test('收藏与取消收藏会持久化并加载回来', () async {
    final store = ComicFavoriteStore();
    await store.init();
    final comic = Comic(name: '漫画A', pathWord: 'comic-a', cover: 'cover');
    expect(store.isFavorite('comic-a'), isFalse);

    final added = await store.toggle(comic);
    expect(added, isTrue);
    expect(store.isFavorite('comic-a'), isTrue);
    expect(store.count, 1);

    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(ComicFavoriteStore.storageKey)!;
    expect(saved, hasLength(1));
    expect(jsonDecode(saved.single)['comic']['path_word'], 'comic-a');

    await ComicFavoriteStore().resetForTesting();
    await ComicFavoriteStore().init();
    expect(ComicFavoriteStore().isFavorite('comic-a'), isTrue);
    expect(ComicFavoriteStore().items.single.comic.name, '漫画A');

    final removed = await ComicFavoriteStore().toggle(comic);
    expect(removed, isFalse);
    expect(ComicFavoriteStore().isFavorite('comic-a'), isFalse);
  });

  test('最新收藏在前，重复收藏不产生重复项', () async {
    final store = ComicFavoriteStore();
    await store.toggle(Comic(name: 'A', pathWord: 'a', cover: ''));
    await store.toggle(Comic(name: 'B', pathWord: 'b', cover: ''));
    await store.toggle(Comic(name: 'C', pathWord: 'c', cover: ''));
    expect(store.items.map((e) => e.comic.pathWord), ['c', 'b', 'a']);

    await store.remove('b');
    expect(store.items.map((e) => e.comic.pathWord), ['c', 'a']);

    await store.toggle(Comic(name: 'A', pathWord: 'a', cover: ''));
    await store.toggle(Comic(name: 'A', pathWord: 'a', cover: ''));
    expect(store.items.map((e) => e.comic.pathWord), ['a', 'c']);
  });

  test('损坏的条目被跳过，空 pathWord 不收藏', () async {
    SharedPreferences.setMockInitialValues({
      ComicFavoriteStore.storageKey: [
        'not-json',
        jsonEncode({
          'comic': {'path_word': ''},
        }),
        jsonEncode({
          'comic': {'name': 'X', 'path_word': 'x', 'cover': ''},
          'favorited_at': DateTime(2026).toIso8601String(),
        }),
      ],
    });
    await ComicFavoriteStore().resetForTesting();
    await ComicFavoriteStore().init();
    expect(ComicFavoriteStore().items.map((e) => e.comic.pathWord), ['x']);

    final added = await ComicFavoriteStore().toggle(
      Comic(name: '空', pathWord: '', cover: ''),
    );
    expect(added, isFalse);
    expect(ComicFavoriteStore().count, 1);
  });
}
