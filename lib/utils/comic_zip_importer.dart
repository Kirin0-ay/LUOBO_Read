import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'comic_archive_source.dart';

class ComicZipException implements Exception {
  const ComicZipException(this.code);

  final String code;

  @override
  String toString() => 'ComicZipException($code)';
}

class ComicZipChapter {
  final String uuid;
  final String name;
  final int index;
  final List<String> pages;

  const ComicZipChapter({
    required this.uuid,
    required this.name,
    required this.index,
    required this.pages,
  });
}

class ComicZipImportResult {
  final String pathWord;
  final String comicName;
  final String? coverPath;
  final List<ComicZipChapter> chapters;

  const ComicZipImportResult({
    required this.pathWord,
    required this.comicName,
    required this.coverPath,
    required this.chapters,
  });
}

String comicZipPathWord(Uint8List bytes) =>
    'zip_${sha1.convert(bytes).toString().substring(0, 16)}';

String comicFolderZipPathWord(String folderPath) =>
    'zip_${sha1.convert(utf8.encode(folderPath)).toString().substring(0, 16)}';

const _imageExtensions = {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp'};
const _maxImages = 5000;
const _maxReferenceImages = 200000;

int naturalCompare(String a, String b) {
  final lowerA = a.toLowerCase();
  final lowerB = b.toLowerCase();
  var i = 0;
  var j = 0;
  while (i < lowerA.length && j < lowerB.length) {
    final ca = lowerA.codeUnitAt(i);
    final cb = lowerB.codeUnitAt(j);
    final digitA = ca >= 48 && ca <= 57;
    final digitB = cb >= 48 && cb <= 57;
    if (digitA && digitB) {
      var endA = i;
      while (endA < lowerA.length) {
        final c = lowerA.codeUnitAt(endA);
        if (c < 48 || c > 57) break;
        endA++;
      }
      var endB = j;
      while (endB < lowerB.length) {
        final c = lowerB.codeUnitAt(endB);
        if (c < 48 || c > 57) break;
        endB++;
      }
      final numA = int.parse(lowerA.substring(i, endA));
      final numB = int.parse(lowerB.substring(j, endB));
      if (numA != numB) return numA.compareTo(numB);
      i = endA;
      j = endB;
      continue;
    }
    if (ca != cb) return ca.compareTo(cb);
    i++;
    j++;
  }
  final lenCompare = lowerA.length.compareTo(lowerB.length);
  if (lenCompare != 0) return lenCompare;
  return a.compareTo(b);
}

String _stripExtension(String name) {
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

Future<ComicZipImportResult> extractComicZipArchive({
  required Uint8List bytes,
  required String fileName,
  required String directoryPath,
  required String pathWord,
}) async {
  final comicName = _stripExtension(p.basename(fileName)).trim();
  final safeName = comicName.isEmpty ? 'ZIP 漫画' : comicName;
  final result = await Isolate.run(
    () => _extractZipToDirectory(
      bytes: bytes,
      comicName: safeName,
      directoryPath: directoryPath,
      pathWord: pathWord,
    ),
  );
  final error = result['error'];
  if (error is String) throw ComicZipException(error);
  final chapters = <ComicZipChapter>[];
  for (final raw in (result['chapters'] as List? ?? const [])) {
    if (raw is! Map) continue;
    final map = Map<String, dynamic>.from(raw);
    chapters.add(
      ComicZipChapter(
        uuid: map['uuid']?.toString() ?? '',
        name: map['name']?.toString() ?? '',
        index: map['index'] is int ? map['index'] as int : 0,
        pages: (map['pages'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
      ),
    );
  }
  return ComicZipImportResult(
    pathWord: result['pathWord']?.toString() ?? pathWord,
    comicName: result['comicName']?.toString() ?? safeName,
    coverPath: result['coverPath']?.toString(),
    chapters: chapters,
  );
}

Map<String, dynamic> _extractZipToDirectory({
  required Uint8List bytes,
  required String comicName,
  required String directoryPath,
  required String pathWord,
}) {
  try {
    final archive = ZipDecoder().decodeBytes(bytes);
    final groups = <String, List<ArchiveFile>>{};
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final normalized = entry.name.replaceAll('\\', '/');
      final segments = normalized
          .split('/')
          .where((s) => s.isNotEmpty)
          .toList();
      if (segments.isEmpty) continue;
      if (segments.any((s) => s == '__MACOSX' || s.startsWith('.'))) {
        continue;
      }
      final base = segments.last;
      if (base.toLowerCase() == 'thumbs.db') continue;
      final ext = p.extension(base).toLowerCase();
      if (!_imageExtensions.contains(ext)) continue;
      final dir = segments.take(segments.length - 1).join('/');
      groups.putIfAbsent(dir, () => []).add(entry);
    }
    if (groups.isEmpty) return {'error': 'empty'};
    final totalImages = groups.values.fold<int>(0, (n, l) => n + l.length);
    if (totalImages > _maxImages) return {'error': 'too_large'};

    final sortedKeys = groups.keys.toList()..sort(naturalCompare);
    final comicDir = Directory(directoryPath);
    comicDir.createSync(recursive: true);

    String chapterLabel(String dir, int singleIndex) {
      if (dir.isEmpty) return '第${singleIndex + 1}话';
      final name = dir.split('/').last;
      if (groups.length == 1 && name.toLowerCase() == comicName.toLowerCase()) {
        return '第${singleIndex + 1}话';
      }
      return name;
    }

    final commonPrefix = <String>[];
    if (sortedKeys.length > 1 && sortedKeys.every((k) => k.isNotEmpty)) {
      final split = sortedKeys.map((k) => k.split('/')).toList();
      for (var i = 0; i < split.first.length - 1; i++) {
        final segment = split.first[i];
        if (split.every((parts) => parts.length > i && parts[i] == segment)) {
          commonPrefix.add(segment);
        } else {
          break;
        }
      }
    }

    final chapters = <Map<String, dynamic>>[];
    String? coverPath;
    for (
      var chapterIndex = 0;
      chapterIndex < sortedKeys.length;
      chapterIndex++
    ) {
      final dir = sortedKeys[chapterIndex];
      final entries = groups[dir]!
        ..sort((a, b) => naturalCompare(a.name, b.name));
      final uuid = 'ch${(chapterIndex + 1).toString().padLeft(3, '0')}';
      final chapterDir = Directory(p.join(comicDir.path, uuid));
      chapterDir.createSync(recursive: true);
      final pages = <String>[];
      for (var pageIndex = 0; pageIndex < entries.length; pageIndex++) {
        final entry = entries[pageIndex];
        final data = entry.readBytes();
        if (data == null) continue;
        final ext = p.extension(entry.name).toLowerCase();
        final file = File(
          p.join(
            chapterDir.path,
            '${(pageIndex + 1).toString().padLeft(4, '0')}$ext',
          ),
        );
        file.writeAsBytesSync(data, flush: true);
        pages.add(file.path);
        if (coverPath == null) {
          final cover = File(p.join(comicDir.path, 'cover$ext'));
          cover.writeAsBytesSync(data, flush: true);
          coverPath = cover.path;
        }
      }
      if (pages.isEmpty) {
        chapterDir.deleteSync(recursive: true);
        continue;
      }
      var label = chapterLabel(dir, chapters.length);
      if (commonPrefix.isNotEmpty && dir.isNotEmpty) {
        final parts = dir.split('/');
        final rest = parts.skip(commonPrefix.length).join('/');
        if (rest.isNotEmpty) label = rest;
      }
      chapters.add({
        'uuid': uuid,
        'name': label,
        'index': chapters.length,
        'pages': pages,
      });
    }
    if (chapters.isEmpty) return {'error': 'empty'};
    return {
      'pathWord': pathWord,
      'comicName': comicName,
      'coverPath': coverPath,
      'chapters': chapters,
    };
  } on FileSystemException {
    return {'error': 'io'};
  } catch (_) {
    return {'error': 'corrupted'};
  }
}

Map<String, List<ArchiveFile>> _collectImageGroups(Archive archive) {
  final groups = <String, List<ArchiveFile>>{};
  for (final entry in archive.files) {
    if (!entry.isFile) continue;
    final normalized = entry.name.replaceAll('\\', '/');
    final segments = normalized.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) continue;
    if (segments.any((s) => s == '__MACOSX' || s.startsWith('.'))) {
      continue;
    }
    final base = segments.last;
    if (base.toLowerCase() == 'thumbs.db') continue;
    final ext = p.extension(base).toLowerCase();
    if (!_imageExtensions.contains(ext)) continue;
    final dir = segments.take(segments.length - 1).join('/');
    groups.putIfAbsent(dir, () => []).add(entry);
  }
  return groups;
}

List<String> _commonDirPrefix(List<String> keys) {
  final prefix = <String>[];
  if (keys.length <= 1 || keys.any((k) => k.isEmpty)) return prefix;
  final split = keys.map((k) => k.split('/')).toList();
  for (var i = 0; i < split.first.length - 1; i++) {
    final segment = split.first[i];
    if (split.every((parts) => parts.length > i && parts[i] == segment)) {
      prefix.add(segment);
    } else {
      break;
    }
  }
  return prefix;
}

Future<ComicZipImportResult> extractComicZipFilesArchive({
  required String comicName,
  required String directoryPath,
  required String pathWord,
  required List<String> zipPaths,
}) async {
  final safeName = comicName.trim().isEmpty ? 'ZIP 漫画' : comicName.trim();
  final result = await Isolate.run(
    () => _extractZipFilesToDirectory(
      comicName: safeName,
      directoryPath: directoryPath,
      pathWord: pathWord,
      zipPaths: List<String>.of(zipPaths),
    ),
  );
  final error = result['error'];
  if (error is String) throw ComicZipException(error);
  final chapters = <ComicZipChapter>[];
  for (final raw in (result['chapters'] as List? ?? const [])) {
    if (raw is! Map) continue;
    final map = Map<String, dynamic>.from(raw);
    chapters.add(
      ComicZipChapter(
        uuid: map['uuid']?.toString() ?? '',
        name: map['name']?.toString() ?? '',
        index: map['index'] is int ? map['index'] as int : 0,
        pages: (map['pages'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
      ),
    );
  }
  return ComicZipImportResult(
    pathWord: result['pathWord']?.toString() ?? pathWord,
    comicName: result['comicName']?.toString() ?? safeName,
    coverPath: result['coverPath']?.toString(),
    chapters: chapters,
  );
}

Map<String, dynamic> _extractZipFilesToDirectory({
  required String comicName,
  required String directoryPath,
  required String pathWord,
  required List<String> zipPaths,
}) {
  try {
    final comicDir = Directory(directoryPath);
    var totalImages = 0;
    final chapters = <Map<String, dynamic>>[];
    String? coverPath;

    for (final zipPath in zipPaths) {
      final file = File(zipPath);
      if (!file.existsSync()) continue;
      Archive archive;
      try {
        archive = ZipDecoder().decodeBytes(file.readAsBytesSync());
      } catch (_) {
        continue;
      }
      final groups = _collectImageGroups(archive);
      if (groups.isEmpty) continue;
      totalImages += groups.values.fold<int>(0, (n, l) => n + l.length);
      if (totalImages > _maxImages) return {'error': 'too_large'};

      final sortedKeys = groups.keys.toList()..sort(naturalCompare);
      final commonPrefix = _commonDirPrefix(sortedKeys);
      final zipLabel = _stripExtension(p.basename(zipPath)).trim();

      for (final dir in sortedKeys) {
        final entries = groups[dir]!
          ..sort((a, b) => naturalCompare(a.name, b.name));
        final uuid = 'ch${(chapters.length + 1).toString().padLeft(3, '0')}';
        final chapterDir = Directory(p.join(comicDir.path, uuid));
        chapterDir.createSync(recursive: true);
        final pages = <String>[];
        for (var pageIndex = 0; pageIndex < entries.length; pageIndex++) {
          final entry = entries[pageIndex];
          final data = entry.readBytes();
          if (data == null) continue;
          final ext = p.extension(entry.name).toLowerCase();
          final pageFile = File(
            p.join(
              chapterDir.path,
              '${(pageIndex + 1).toString().padLeft(4, '0')}$ext',
            ),
          );
          pageFile.writeAsBytesSync(data, flush: true);
          pages.add(pageFile.path);
          if (coverPath == null) {
            final cover = File(p.join(comicDir.path, 'cover$ext'));
            cover.writeAsBytesSync(data, flush: true);
            coverPath = cover.path;
          }
        }
        if (pages.isEmpty) {
          chapterDir.deleteSync(recursive: true);
          continue;
        }
        String label;
        if (sortedKeys.length == 1) {
          label = zipLabel.isEmpty ? '第${chapters.length + 1}话' : zipLabel;
        } else {
          var folderLabel = dir.isEmpty
              ? '第${chapters.length + 1}话'
              : dir.split('/').last;
          if (dir.isNotEmpty && commonPrefix.isNotEmpty) {
            final rest = dir.split('/').skip(commonPrefix.length).join(' - ');
            if (rest.isNotEmpty) folderLabel = rest;
          }
          label = zipLabel.isEmpty ? folderLabel : '$zipLabel - $folderLabel';
        }
        chapters.add({
          'uuid': uuid,
          'name': label,
          'index': chapters.length,
          'pages': pages,
        });
      }
    }
    if (chapters.isEmpty) return {'error': 'empty'};
    return {
      'pathWord': pathWord,
      'comicName': comicName,
      'coverPath': coverPath,
      'chapters': chapters,
    };
  } on FileSystemException {
    return {'error': 'io'};
  } catch (_) {
    return {'error': 'corrupted'};
  }
}

/// 只扫描 ZIP/CBZ 的目录与图片条目名，不复制/解压图片，返回指向原压缩包
/// 条目的虚拟来源。用于直接读取原文件夹中的漫画。
Future<ComicZipImportResult> scanComicZipFilesReference({
  required String comicName,
  required String pathWord,
  required List<String> zipPaths,
}) async {
  final safeName = comicName.trim().isEmpty ? 'ZIP 漫画' : comicName.trim();
  final result = await Isolate.run(
    () => _scanZipFilesForReference(
      comicName: safeName,
      pathWord: pathWord,
      zipPaths: List<String>.of(zipPaths),
    ),
  );
  final error = result['error'];
  if (error is String) throw ComicZipException(error);
  final chapters = <ComicZipChapter>[];
  for (final raw in (result['chapters'] as List? ?? const [])) {
    if (raw is! Map) continue;
    final map = Map<String, dynamic>.from(raw);
    chapters.add(
      ComicZipChapter(
        uuid: map['uuid']?.toString() ?? '',
        name: map['name']?.toString() ?? '',
        index: map['index'] is int ? map['index'] as int : 0,
        pages: (map['pages'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
      ),
    );
  }
  return ComicZipImportResult(
    pathWord: result['pathWord']?.toString() ?? pathWord,
    comicName: result['comicName']?.toString() ?? safeName,
    coverPath: result['coverPath']?.toString(),
    chapters: chapters,
  );
}

Map<String, dynamic> _scanZipFilesForReference({
  required String comicName,
  required String pathWord,
  required List<String> zipPaths,
}) {
  try {
    var totalImages = 0;
    final chapters = <Map<String, dynamic>>[];
    String? coverPath;

    for (final zipPath in zipPaths) {
      final file = File(zipPath);
      if (!file.existsSync()) continue;
      final input = InputFileStream(zipPath);
      Map<String, List<ArchiveFile>> groups;
      try {
        final archive = ZipDecoder().decodeStream(input);
        groups = _collectImageGroups(archive);
      } catch (_) {
        continue;
      } finally {
        input.closeSync();
      }
      if (groups.isEmpty) continue;
      totalImages += groups.values.fold<int>(0, (n, l) => n + l.length);
      if (totalImages > _maxReferenceImages) return {'error': 'too_large'};

      final sortedKeys = groups.keys.toList()..sort(naturalCompare);
      final commonPrefix = _commonDirPrefix(sortedKeys);
      final zipLabel = _stripExtension(p.basename(zipPath)).trim();

      for (final dir in sortedKeys) {
        final entries = groups[dir]!
          ..sort((a, b) => naturalCompare(a.name, b.name));
        if (entries.isEmpty) continue;
        final uuid = 'ch${(chapters.length + 1).toString().padLeft(3, '0')}';
        final pages = [
          for (final entry in entries)
            ComicArchiveSource.encode(file.path, entry.name),
        ];
        coverPath ??= pages.first;
        String label;
        if (sortedKeys.length == 1) {
          label = zipLabel.isEmpty ? '第${chapters.length + 1}话' : zipLabel;
        } else {
          var folderLabel = dir.isEmpty
              ? '第${chapters.length + 1}话'
              : dir.split('/').last;
          if (dir.isNotEmpty && commonPrefix.isNotEmpty) {
            final rest = dir.split('/').skip(commonPrefix.length).join(' - ');
            if (rest.isNotEmpty) folderLabel = rest;
          }
          label = zipLabel.isEmpty ? folderLabel : '$zipLabel - $folderLabel';
        }
        chapters.add({
          'uuid': uuid,
          'name': label,
          'index': chapters.length,
          'pages': pages,
        });
      }
    }
    if (chapters.isEmpty) return {'error': 'empty'};
    return {
      'pathWord': pathWord,
      'comicName': comicName,
      'coverPath': coverPath,
      'chapters': chapters,
    };
  } on FileSystemException {
    return {'error': 'io'};
  } catch (_) {
    return {'error': 'corrupted'};
  }
}
