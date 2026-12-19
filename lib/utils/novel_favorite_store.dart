import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/novel.dart';
import 'app_logger.dart';

class NovelFavoriteEntry {
  final NovelBook book;
  final DateTime favoritedAt;

  const NovelFavoriteEntry({required this.book, required this.favoritedAt});

  factory NovelFavoriteEntry.fromJson(Map<String, dynamic> json) =>
      NovelFavoriteEntry(
        book: NovelBook.fromJson(
          Map<String, dynamic>.from(json['book'] as Map? ?? const {}),
        ),
        favoritedAt:
            DateTime.tryParse(json['favorited_at']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );

  Map<String, dynamic> toJson() => {
    'book': book.toJson(),
    'favorited_at': favoritedAt.toIso8601String(),
  };
}

/// 本地轻小说收藏（不依赖拷贝账号登录，与漫画收藏分开保存）。
class NovelFavoriteStore extends ChangeNotifier {
  NovelFavoriteStore._();

  static final NovelFavoriteStore _instance = NovelFavoriteStore._();
  factory NovelFavoriteStore() => _instance;

  static const storageKey = 'novel_favorites_v1';

  List<NovelFavoriteEntry> _items = [];
  bool _loaded = false;
  Future<void>? _loading;

  List<NovelFavoriteEntry> get items => List.unmodifiable(_items);
  bool get loaded => _loaded;
  int get count => _items.length;

  Future<void> init() {
    if (_loaded) return Future.value();
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(storageKey) ?? const <String>[];
    final loaded = <NovelFavoriteEntry>[];
    final seen = <String>{};
    for (final item in raw) {
      try {
        final decoded = jsonDecode(item);
        if (decoded is! Map) continue;
        final entry = NovelFavoriteEntry.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        if (entry.book.pathWord.isEmpty) continue;
        if (!seen.add(entry.book.pathWord)) continue;
        loaded.add(entry);
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'novel_favorites.decode',
          ),
        );
      }
    }
    loaded.sort((a, b) => b.favoritedAt.compareTo(a.favoritedAt));
    _items = loaded;
    _loaded = true;
    notifyListeners();
  }

  bool isFavorite(String pathWord) =>
      _items.any((entry) => entry.book.pathWord == pathWord);

  Future<bool> toggle(NovelBook book) async {
    await init();
    final pathWord = book.pathWord;
    if (pathWord.isEmpty) return false;
    final index = _items.indexWhere((entry) => entry.book.pathWord == pathWord);
    final added = index < 0;
    if (added) {
      _items = [
        NovelFavoriteEntry(book: book, favoritedAt: DateTime.now()),
        ..._items,
      ];
    } else {
      _items = List.of(_items)..removeAt(index);
    }
    await _persist();
    notifyListeners();
    return added;
  }

  Future<void> remove(String pathWord) async {
    await init();
    final index = _items.indexWhere((entry) => entry.book.pathWord == pathWord);
    if (index < 0) return;
    _items = List.of(_items)..removeAt(index);
    await _persist();
    notifyListeners();
  }

  List<Map<String, dynamic>> exportSynced() => [
    for (final entry in _items) entry.toJson(),
  ];

  Future<void> applySynced(List<dynamic> rawItems) async {
    await init();
    final local = <String, NovelFavoriteEntry>{
      for (final entry in _items) entry.book.pathWord: entry,
    };
    var changed = false;
    for (final item in rawItems) {
      if (item is! Map) continue;
      NovelFavoriteEntry incoming;
      try {
        incoming = NovelFavoriteEntry.fromJson(Map<String, dynamic>.from(item));
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'novel_favorites.sync_decode',
          ),
        );
        continue;
      }
      final pathWord = incoming.book.pathWord;
      if (pathWord.isEmpty) continue;
      final existing = local[pathWord];
      if (existing == null) {
        local[pathWord] = incoming;
      } else {
        final incomingNewer = _isBookNewer(incoming.book, existing.book);
        local[pathWord] = NovelFavoriteEntry(
          book: incomingNewer ? incoming.book : existing.book,
          favoritedAt: existing.favoritedAt.isBefore(incoming.favoritedAt)
              ? existing.favoritedAt
              : incoming.favoritedAt,
        );
      }
      changed = true;
    }
    if (!changed) return;
    _items = local.values.toList()
      ..sort((a, b) => b.favoritedAt.compareTo(a.favoritedAt));
    await _persist();
    notifyListeners();
  }

  static bool _isBookNewer(NovelBook a, NovelBook b) {
    final aTime = DateTime.tryParse(a.datetimeUpdated);
    final bTime = DateTime.tryParse(b.datetimeUpdated);
    if (aTime != null && bTime != null) return aTime.isAfter(bTime);
    if (aTime != null) return true;
    if (bTime != null) return false;
    return a.lastChapterName != null &&
        a.lastChapterName!.isNotEmpty &&
        (b.lastChapterName == null || b.lastChapterName!.isEmpty);
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(storageKey, [
      for (final entry in _items) jsonEncode(entry.toJson()),
    ]);
  }

  @visibleForTesting
  Future<void> resetForTesting() async {
    _items = [];
    _loaded = false;
    _loading = null;
    notifyListeners();
  }
}
