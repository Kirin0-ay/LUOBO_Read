import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_logger.dart';

class LocalComicFavoriteEntry {
  final String pathWord;
  final String name;
  final String? coverPath;
  final int chapterCount;
  final DateTime favoritedAt;

  const LocalComicFavoriteEntry({
    required this.pathWord,
    required this.name,
    this.coverPath,
    this.chapterCount = 0,
    required this.favoritedAt,
  });

  factory LocalComicFavoriteEntry.fromJson(Map<String, dynamic> json) {
    final rawCover = json['cover_path']?.toString().trim();
    return LocalComicFavoriteEntry(
      pathWord: json['path_word']?.toString().trim() ?? '',
      name: json['name']?.toString().trim() ?? '',
      coverPath: rawCover != null && rawCover.isNotEmpty ? rawCover : null,
      chapterCount: int.tryParse(json['chapter_count']?.toString() ?? '') ?? 0,
      favoritedAt:
          DateTime.tryParse(json['favorited_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  Map<String, dynamic> toJson() => {
    'path_word': pathWord,
    'name': name,
    if (coverPath != null && coverPath!.isNotEmpty) 'cover_path': coverPath,
    'chapter_count': chapterCount,
    'favorited_at': favoritedAt.toIso8601String(),
  };

  LocalComicFavoriteEntry copyWith({
    String? name,
    String? coverPath,
    int? chapterCount,
    DateTime? favoritedAt,
  }) => LocalComicFavoriteEntry(
    pathWord: pathWord,
    name: name ?? this.name,
    coverPath: coverPath ?? this.coverPath,
    chapterCount: chapterCount ?? this.chapterCount,
    favoritedAt: favoritedAt ?? this.favoritedAt,
  );
}

/// 本地导入/已下载漫画的独立收藏存储。
class LocalComicFavoriteStore extends ChangeNotifier {
  LocalComicFavoriteStore._();

  static final LocalComicFavoriteStore _instance = LocalComicFavoriteStore._();
  factory LocalComicFavoriteStore() => _instance;

  static const storageKey = 'local_comic_favorites_v1';

  List<LocalComicFavoriteEntry> _items = [];
  bool _loaded = false;
  Future<void>? _loading;

  List<LocalComicFavoriteEntry> get items => List.unmodifiable(_items);
  bool get loaded => _loaded;
  int get count => _items.length;

  bool isFavorited(String pathWord) =>
      _items.any((entry) => entry.pathWord == pathWord);

  LocalComicFavoriteEntry? entryFor(String pathWord) {
    for (final entry in _items) {
      if (entry.pathWord == pathWord) return entry;
    }
    return null;
  }

  Future<void> init() {
    if (_loaded) return Future.value();
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(storageKey) ?? const <String>[];
    final loaded = <LocalComicFavoriteEntry>[];
    final seen = <String>{};
    for (final item in raw) {
      try {
        final decoded = jsonDecode(item);
        if (decoded is! Map) continue;
        final entry = LocalComicFavoriteEntry.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        if (entry.pathWord.isEmpty) continue;
        if (!seen.add(entry.pathWord)) continue;
        loaded.add(entry);
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'local_comic_favorite_store.load',
          ),
        );
      }
    }
    loaded.sort((a, b) => b.favoritedAt.compareTo(a.favoritedAt));
    _items = loaded;
    _loaded = true;
    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = _items
        .map((entry) => jsonEncode(entry.toJson()))
        .toList(growable: false);
    await prefs.setStringList(storageKey, encoded);
  }

  Future<bool> toggle({
    required String pathWord,
    required String name,
    String? coverPath,
    int chapterCount = 0,
  }) async {
    await init();
    if (isFavorited(pathWord)) {
      await remove(pathWord);
      return false;
    }
    await add(
      pathWord: pathWord,
      name: name,
      coverPath: coverPath,
      chapterCount: chapterCount,
    );
    return true;
  }

  Future<void> add({
    required String pathWord,
    required String name,
    String? coverPath,
    int chapterCount = 0,
  }) async {
    await init();
    final trimmed = pathWord.trim();
    if (trimmed.isEmpty) return;
    final entry = LocalComicFavoriteEntry(
      pathWord: trimmed,
      name: name.trim().isEmpty ? trimmed : name.trim(),
      coverPath: coverPath,
      chapterCount: chapterCount,
      favoritedAt: DateTime.now(),
    );
    _items = [
      entry,
      ..._items.where((item) => item.pathWord != trimmed),
    ];
    notifyListeners();
    await _persist();
  }

  Future<void> remove(String pathWord) async {
    await init();
    final next = _items.where((item) => item.pathWord != pathWord).toList();
    if (next.length == _items.length) return;
    _items = next;
    notifyListeners();
    await _persist();
  }
}
