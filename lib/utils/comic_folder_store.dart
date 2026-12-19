import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'comic_archive_source.dart';
import 'download_manager.dart';

class ComicImportFolder {
  final String path;
  final String name;

  const ComicImportFolder({required this.path, required this.name});

  Map<String, dynamic> toJson() => {'path': path, 'name': name};
}

String normalizeComicFolderPath(String path) =>
    p.normalize(File(path).absolute.path);

String comicFolderKey(String path) {
  final normalized = normalizeComicFolderPath(path);
  return Platform.isWindows ? normalized.toLowerCase() : normalized;
}

/// 从旧版直接读取漫画的封面来源推断其所在根文件夹，便于自动迁移分组。
String? inferComicImportRootFromCover(String? coverPath) {
  if (coverPath == null || coverPath.isEmpty) return null;
  final decoded = ComicArchiveSource.decode(coverPath);
  if (decoded == null) return null;
  final zipDir = p.dirname(decoded.zipPath);
  final root = p.dirname(zipDir);
  if (root.isEmpty ||
      p.equals(root, zipDir) ||
      p.equals(root, decoded.zipPath)) {
    return null;
  }
  return normalizeComicFolderPath(root);
}

String? resolveComicImportRoot(LocalComicInfo info) {
  final stored = info.importRoot;
  if (stored != null && stored.isNotEmpty) {
    return normalizeComicFolderPath(stored);
  }
  return inferComicImportRootFromCover(info.coverPath);
}

/// 已导入的漫画根文件夹列表，持久化供本地漫画按文件夹分组与刷新。
class ComicFolderStore extends ChangeNotifier {
  ComicFolderStore._();

  static final ComicFolderStore _instance = ComicFolderStore._();
  factory ComicFolderStore() => _instance;

  static const storageKey = 'comic_import_folders_v1';

  List<ComicImportFolder> _folders = [];
  bool _loaded = false;

  List<ComicImportFolder> get folders => List.unmodifiable(_folders);
  bool get loaded => _loaded;

  Future<void> init() async {
    if (_loaded) return;
    await reload();
  }

  Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(storageKey) ?? const <String>[];
    final loaded = <ComicImportFolder>[];
    final seen = <String>{};
    for (final item in raw) {
      try {
        final decoded = jsonDecode(item);
        if (decoded is! Map) continue;
        final path = decoded['path']?.toString();
        if (path == null || path.isEmpty) continue;
        final normalized = normalizeComicFolderPath(path);
        final key = comicFolderKey(normalized);
        if (!seen.add(key)) continue;
        loaded.add(
          ComicImportFolder(path: normalized, name: p.basename(normalized)),
        );
      } catch (_) {
        continue;
      }
    }
    _folders = loaded;
    _loaded = true;
    notifyListeners();
  }

  Future<void> addFolder(String path) async {
    await init();
    final normalized = normalizeComicFolderPath(path);
    final key = comicFolderKey(normalized);
    final name = p.basename(normalized);
    final index = _folders.indexWhere(
      (folder) => comicFolderKey(folder.path) == key,
    );
    if (index >= 0) {
      if (_folders[index].path == normalized && _folders[index].name == name) {
        return;
      }
      _folders = List.of(_folders)
        ..[index] = ComicImportFolder(path: normalized, name: name);
    } else {
      _folders = [..._folders, ComicImportFolder(path: normalized, name: name)];
    }
    await _persist();
    notifyListeners();
  }

  Future<void> removeFolder(String path) async {
    await init();
    final key = comicFolderKey(path);
    final next = _folders
        .where((folder) => comicFolderKey(folder.path) != key)
        .toList();
    if (next.length == _folders.length) return;
    _folders = next;
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(storageKey, [
      for (final folder in _folders) jsonEncode(folder.toJson()),
    ]);
  }

  @visibleForTesting
  Future<void> resetForTesting() async {
    _folders = [];
    _loaded = false;
    notifyListeners();
  }
}
