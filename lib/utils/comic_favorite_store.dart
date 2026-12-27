import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/comic.dart' hide Theme;
import 'app_logger.dart';

class ComicFavoriteEntry {
  final Comic comic;
  final DateTime favoritedAt;
  final DateTime? lastReadAt;
  final int? readChapterNumber;
  final int? totalChapters;
  final bool hasUpdate;

  const ComicFavoriteEntry({
    required this.comic,
    required this.favoritedAt,
    this.lastReadAt,
    this.readChapterNumber,
    this.totalChapters,
    this.hasUpdate = false,
  });

  DateTime get sortTime => lastReadAt ?? favoritedAt;

  factory ComicFavoriteEntry.fromJson(Map<String, dynamic> json) {
    final read = int.tryParse(json['read_chapter_number']?.toString() ?? '');
    final total = int.tryParse(json['total_chapters']?.toString() ?? '');
    return ComicFavoriteEntry(
      comic: Comic.fromJson(
        Map<String, dynamic>.from(json['comic'] as Map? ?? const {}),
      ),
      favoritedAt:
          DateTime.tryParse(json['favorited_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      lastReadAt: DateTime.tryParse(json['last_read_at']?.toString() ?? ''),
      readChapterNumber: read != null && read > 0 ? read : null,
      totalChapters: total != null && total > 0 ? total : null,
      hasUpdate: json['has_update'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'comic': comic.toJson(),
    'favorited_at': favoritedAt.toIso8601String(),
    if (lastReadAt != null) 'last_read_at': lastReadAt!.toIso8601String(),
    if (readChapterNumber != null) 'read_chapter_number': readChapterNumber,
    if (totalChapters != null) 'total_chapters': totalChapters,
    if (hasUpdate) 'has_update': true,
  };

  ComicFavoriteEntry copyWith({
    Comic? comic,
    DateTime? favoritedAt,
    DateTime? lastReadAt,
    int? readChapterNumber,
    int? totalChapters,
    bool? hasUpdate,
  }) => ComicFavoriteEntry(
    comic: comic ?? this.comic,
    favoritedAt: favoritedAt ?? this.favoritedAt,
    lastReadAt: lastReadAt ?? this.lastReadAt,
    readChapterNumber: readChapterNumber ?? this.readChapterNumber,
    totalChapters: totalChapters ?? this.totalChapters,
    hasUpdate: hasUpdate ?? this.hasUpdate,
  );
}

/// 本地漫画收藏（只看本地列表，不依赖拷贝账号登录，也不包含轻小说）。
class ComicFavoriteStore extends ChangeNotifier {
  ComicFavoriteStore._();

  static final ComicFavoriteStore _instance = ComicFavoriteStore._();
  factory ComicFavoriteStore() => _instance;

  static const storageKey = 'comic_favorites_v1';

  List<ComicFavoriteEntry> _items = [];
  bool _loaded = false;
  Future<void>? _loading;
  Timer? _persistTimer;

  List<ComicFavoriteEntry> get items => List.unmodifiable(_items);
  bool get loaded => _loaded;
  int get count => _items.length;

  ComicFavoriteEntry? entryFor(String pathWord) {
    for (final entry in _items) {
      if (entry.comic.pathWord == pathWord) return entry;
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
    final loaded = <ComicFavoriteEntry>[];
    final seen = <String>{};
    for (final item in raw) {
      try {
        final decoded = jsonDecode(item);
        if (decoded is! Map) continue;
        final entry = ComicFavoriteEntry.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        if (entry.comic.pathWord.isEmpty) continue;
        if (!seen.add(entry.comic.pathWord)) continue;
        loaded.add(entry);
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'comic_favorites.decode',
          ),
        );
      }
    }
    _items = loaded;
    _sortItems();
    _loaded = true;
    notifyListeners();
  }

  void _sortItems() {
    _items.sort((a, b) {
      final byUpdate = (b.hasUpdate ? 1 : 0).compareTo(a.hasUpdate ? 1 : 0);
      if (byUpdate != 0) return byUpdate;
      final byTime = b.sortTime.compareTo(a.sortTime);
      if (byTime != 0) return byTime;
      return b.favoritedAt.compareTo(a.favoritedAt);
    });
  }

  bool isFavorite(String pathWord) =>
      _items.any((entry) => entry.comic.pathWord == pathWord);

  Future<bool> toggle(Comic comic) async {
    await init();
    final pathWord = comic.pathWord;
    if (pathWord.isEmpty) return false;
    final index = _items.indexWhere(
      (entry) => entry.comic.pathWord == pathWord,
    );
    final added = index < 0;
    if (added) {
      _items = [
        ComicFavoriteEntry(
          comic: comic,
          favoritedAt: DateTime.now(),
          totalChapters: _totalChaptersFromComic(comic),
        ),
        ..._items,
      ];
    } else {
      _items = List.of(_items)..removeAt(index);
    }
    _sortItems();
    await _persist();
    notifyListeners();
    return added;
  }

  Future<void> remove(String pathWord) async {
    await init();
    final index = _items.indexWhere(
      (entry) => entry.comic.pathWord == pathWord,
    );
    if (index < 0) return;
    _items = List.of(_items)..removeAt(index);
    await _persist();
    notifyListeners();
  }

  /// 阅读器保存进度时同步收藏的阅读章节与最后阅读时间。
  Future<void> updateReadingProgress({
    required String pathWord,
    String? chapterName,
    int? chapterNumber,
    int? totalChapters,
    DateTime? readAt,
  }) async {
    await init();
    final index = _items.indexWhere(
      (entry) => entry.comic.pathWord == pathWord,
    );
    if (index < 0) return;
    final current = _items[index];
    final nextReadAt = readAt ?? DateTime.now();
    if (current.lastReadAt != null &&
        nextReadAt.isBefore(current.lastReadAt!)) {
      return;
    }
    final next = current.copyWith(
      lastReadAt: nextReadAt,
      readChapterNumber: chapterNumber ?? current.readChapterNumber,
      totalChapters: (totalChapters != null && totalChapters > 0)
          ? totalChapters
          : current.totalChapters,
    );
    _items = List.of(_items)..[index] = next;
    _sortItems();
    notifyListeners();
    _schedulePersist();
  }

  /// 批量同步多个收藏条目的阅读进度：合并修改后仅排序、通知与延迟落盘一次。
  Future<void> updateReadingProgressBatch(
    Iterable<
      ({
        String pathWord,
        String? chapterName,
        int? chapterNumber,
        int? totalChapters,
        DateTime? readAt,
      })
    >
    updates,
  ) async {
    await init();
    final indexByPath = <String, int>{
      for (var i = 0; i < _items.length; i++) _items[i].comic.pathWord: i,
    };
    List<ComicFavoriteEntry>? nextItems;
    for (final update in updates) {
      final index = indexByPath[update.pathWord];
      if (index == null) continue;
      final current = (nextItems ?? _items)[index];
      final nextReadAt = update.readAt ?? DateTime.now();
      if (current.lastReadAt != null &&
          nextReadAt.isBefore(current.lastReadAt!)) {
        continue;
      }
      final nextChapter = update.chapterNumber ?? current.readChapterNumber;
      final nextTotal =
          (update.totalChapters != null && update.totalChapters! > 0)
          ? update.totalChapters
          : current.totalChapters;
      if (current.lastReadAt == nextReadAt &&
          current.readChapterNumber == nextChapter &&
          current.totalChapters == nextTotal) {
        continue;
      }
      nextItems ??= List.of(_items);
      nextItems[index] = current.copyWith(
        lastReadAt: nextReadAt,
        readChapterNumber: nextChapter,
        totalChapters: nextTotal,
      );
    }
    if (nextItems == null) return;
    _items = nextItems;
    _sortItems();
    notifyListeners();
    _schedulePersist();
  }

  /// 详情页刷新漫画元数据：检测收藏后是否有新章节，并更新章节总数。
  Future<void> refreshComicMetadata(Comic comic, {int? totalChapters}) async {
    await init();
    final index = _items.indexWhere(
      (entry) => entry.comic.pathWord == comic.pathWord,
    );
    if (index < 0) return;
    final current = _items[index];
    final incomingTime = DateTime.tryParse(comic.datetimeUpdated ?? '');
    final currentTime = DateTime.tryParse(current.comic.datetimeUpdated ?? '');
    final incomingOlder =
        incomingTime != null &&
        currentTime != null &&
        incomingTime.isBefore(currentTime);
    final changed = !incomingOlder && _chapterChanged(current.comic, comic);
    final next = current.copyWith(
      comic: incomingOlder ? current.comic : comic,
      totalChapters: (totalChapters != null && totalChapters > 0)
          ? totalChapters
          : current.totalChapters ?? _totalChaptersFromComic(comic),
      hasUpdate: current.hasUpdate || changed,
    );
    _items = List.of(_items)..[index] = next;
    _sortItems();
    await _persist();
    notifyListeners();
  }

  /// 用户从收藏页打开这部漫画后清除更新角标。
  Future<void> clearUpdate(String pathWord) async {
    await init();
    final index = _items.indexWhere(
      (entry) => entry.comic.pathWord == pathWord,
    );
    if (index < 0 || !_items[index].hasUpdate) return;
    _items = List.of(_items)
      ..[index] = _items[index].copyWith(hasUpdate: false);
    _sortItems();
    await _persist();
    notifyListeners();
  }

  Future<void> updateChapterTotal(String pathWord, int totalChapters) async {
    if (totalChapters <= 0) return;
    await init();
    final index = _items.indexWhere(
      (entry) => entry.comic.pathWord == pathWord,
    );
    if (index < 0) return;
    final current = _items[index];
    if (current.totalChapters == totalChapters) return;
    _items = List.of(_items)
      ..[index] = current.copyWith(totalChapters: totalChapters);
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(storageKey, [
      for (final entry in _items) jsonEncode(entry.toJson()),
    ]);
  }

  void _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 600), () {
      _persistTimer = null;
      unawaited(
        _persist().catchError((Object error, StackTrace stack) {
          unawaited(
            AppLogger.instance.recordWarning(
              error,
              stackTrace: stack,
              source: 'comic_favorites.persist',
            ),
          );
        }),
      );
    });
  }

  Future<void> flush() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    await _persist();
  }

  List<Map<String, dynamic>> exportSynced() => [
    for (final entry in _items) entry.toJson(),
  ];

  Future<void> applySynced(List<dynamic> rawItems) async {
    await init();
    final local = <String, ComicFavoriteEntry>{
      for (final entry in _items) entry.comic.pathWord: entry,
    };
    var changed = false;
    for (final item in rawItems) {
      if (item is! Map) continue;
      ComicFavoriteEntry incoming;
      try {
        incoming = ComicFavoriteEntry.fromJson(Map<String, dynamic>.from(item));
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'comic_favorites.sync_decode',
          ),
        );
        continue;
      }
      final pathWord = incoming.comic.pathWord;
      if (pathWord.isEmpty) continue;
      final existing = local[pathWord];
      local[pathWord] = existing == null
          ? incoming
          : _mergeEntries(existing, incoming);
      changed = true;
    }
    if (!changed) return;
    _items = local.values.toList();
    _sortItems();
    await _persist();
    notifyListeners();
  }

  static ComicFavoriteEntry _mergeEntries(
    ComicFavoriteEntry a,
    ComicFavoriteEntry b,
  ) {
    final bNewer = _isComicNewer(b.comic, a.comic);
    final newer = bNewer ? b : a;
    final older = bNewer ? a : b;
    final metadataChanged = _chapterChanged(older.comic, newer.comic);
    final lastReadAt = _later(a.lastReadAt, b.lastReadAt);
    final progressSource = _progressSource(a, b);
    return ComicFavoriteEntry(
      comic: newer.comic,
      favoritedAt: a.favoritedAt.isBefore(b.favoritedAt)
          ? a.favoritedAt
          : b.favoritedAt,
      lastReadAt: lastReadAt,
      readChapterNumber: progressSource.readChapterNumber,
      totalChapters: _maxInt(
        _maxInt(a.totalChapters, b.totalChapters),
        _totalChaptersFromComic(newer.comic),
      ),
      hasUpdate: a.hasUpdate || b.hasUpdate || metadataChanged,
    );
  }

  static ComicFavoriteEntry _progressSource(
    ComicFavoriteEntry a,
    ComicFavoriteEntry b,
  ) {
    final aTime = a.lastReadAt;
    final bTime = b.lastReadAt;
    if (aTime == null && bTime == null) {
      return (a.readChapterNumber ?? 0) >= (b.readChapterNumber ?? 0) ? a : b;
    }
    if (aTime == null) return b;
    if (bTime == null) return a;
    return aTime.isAfter(bTime) ? a : b;
  }

  static DateTime? _later(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.isAfter(b) ? a : b;
  }

  static int? _maxInt(int? a, int? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a > b ? a : b;
  }

  static bool _isComicNewer(Comic a, Comic b) {
    final aTime = DateTime.tryParse(a.datetimeUpdated ?? '');
    final bTime = DateTime.tryParse(b.datetimeUpdated ?? '');
    if (aTime != null && bTime != null) return aTime.isAfter(bTime);
    if (aTime != null) return true;
    if (bTime != null) return false;
    return _chapterKey(a).isNotEmpty && _chapterKey(b).isEmpty;
  }

  static String _chapterKey(Comic comic) {
    final id = comic.lastChapterId?.trim() ?? '';
    if (id.isNotEmpty) return id;
    return comic.lastChapterName?.trim() ?? '';
  }

  static bool _chapterChanged(Comic oldComic, Comic newComic) {
    final oldKey = _chapterKey(oldComic);
    final newKey = _chapterKey(newComic);
    return oldKey.isNotEmpty && newKey.isNotEmpty && oldKey != newKey;
  }

  static int? _totalChaptersFromComic(Comic comic) {
    final groups = comic.groups;
    if (groups == null || groups.isEmpty) return null;
    var total = 0;
    for (final group in groups.values) {
      total += group.count;
    }
    return total > 0 ? total : null;
  }

  @visibleForTesting
  Future<void> resetForTesting() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    _items = [];
    _loaded = false;
    _loading = null;
    notifyListeners();
  }
}
