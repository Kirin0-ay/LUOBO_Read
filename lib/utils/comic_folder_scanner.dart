import 'dart:io';

import 'package:path/path.dart' as p;

class ComicFolderEntry {
  final String title;
  final String sourcePath;
  final List<String> zipPaths;
  final List<String> imagePaths;

  const ComicFolderEntry({
    required this.title,
    required this.sourcePath,
    this.zipPaths = const [],
    this.imagePaths = const [],
  });

  bool get isImageEntry => zipPaths.isEmpty && imagePaths.isNotEmpty;
}

class ComicFolderScanException implements Exception {
  const ComicFolderScanException(this.code);

  final String code;

  @override
  String toString() => 'ComicFolderScanException($code)';
}

bool _isZip(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.zip') || lower.endsWith('.cbz');
}

const _imageExtensions = {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp'};

bool _isImage(String path) =>
    _imageExtensions.contains(p.extension(path).toLowerCase());

int _naturalCompare(String a, String b) {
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

bool _isIgnoredSegment(String segment) =>
    segment.startsWith('.') ||
    segment == 'System Volume Information' ||
    segment == r'$RECYCLE.BIN' ||
    segment == '__MACOSX';

Future<List<String>> _collectImages(Directory directory) async {
  final found = <(String, String)>[];
  await for (final entity in directory.list(
    recursive: true,
    followLinks: false,
  )) {
    final relative = p.relative(entity.path, from: directory.path);
    if (relative
        .split(Platform.pathSeparator)
        .any((segment) => segment.isEmpty || _isIgnoredSegment(segment))) {
      continue;
    }
    if (entity is! File || !_isImage(entity.path)) continue;
    found.add((relative, entity.path));
  }
  found.sort((a, b) {
    final byBase = _naturalCompare(p.basename(a.$2), p.basename(b.$2));
    return byBase != 0 ? byBase : _naturalCompare(a.$1, b.$1);
  });
  return [for (final item in found) item.$2];
}

Future<List<String>> _collectZips(Directory directory) async {
  final found = <(String, String)>[];
  await for (final entity in directory.list(
    recursive: true,
    followLinks: false,
  )) {
    final relative = p.relative(entity.path, from: directory.path);
    if (relative
        .split(Platform.pathSeparator)
        .any((segment) => segment.isEmpty || _isIgnoredSegment(segment))) {
      continue;
    }
    if (entity is! File || !_isZip(entity.path)) continue;
    found.add((relative, entity.path));
  }
  found.sort((a, b) {
    final byBase = _naturalCompare(p.basename(a.$2), p.basename(b.$2));
    return byBase != 0 ? byBase : _naturalCompare(a.$1, b.$1);
  });
  return [for (final item in found) item.$2];
}

/// Scans [rootPath]: every immediate subfolder containing ZIP/CBZ files becomes
/// one comic titled with the subfolder name. Loose ZIP files directly in
/// [rootPath] become one comic titled with the root folder name.
Future<List<ComicFolderEntry>> scanComicFolder(
  String rootPath, {
  bool allowEmpty = false,
}) async {
  final root = Directory(p.normalize(rootPath));
  if (!await root.exists()) {
    throw const ComicFolderScanException('not_found');
  }
  final subfolders = <Directory>[];
  final looseZips = <String>[];
  final looseImages = <String>[];
  await for (final entity in root.list(followLinks: false)) {
    final name = p.basename(entity.path);
    if (_isIgnoredSegment(name)) continue;
    if (entity is Directory) {
      subfolders.add(entity);
    } else if (entity is File && _isZip(entity.path)) {
      looseZips.add(entity.path);
    } else if (entity is File && _isImage(entity.path)) {
      looseImages.add(entity.path);
    }
  }
  subfolders.sort(
    (a, b) => _naturalCompare(p.basename(a.path), p.basename(b.path)),
  );
  looseZips.sort((a, b) => _naturalCompare(p.basename(a), p.basename(b)));
  looseImages.sort((a, b) => _naturalCompare(p.basename(a), p.basename(b)));
  final entries = <ComicFolderEntry>[];
  for (final folder in subfolders) {
    final zips = await _collectZips(folder);
    if (zips.isNotEmpty) {
      entries.add(
        ComicFolderEntry(
          title: p.basename(folder.path),
          sourcePath: p.normalize(folder.path),
          zipPaths: zips,
        ),
      );
      continue;
    }
    final images = await _collectImages(folder);
    if (images.isEmpty) continue;
    entries.add(
      ComicFolderEntry(
        title: p.basename(folder.path),
        sourcePath: p.normalize(folder.path),
        imagePaths: images,
      ),
    );
  }
  if (looseZips.isNotEmpty) {
    entries.add(
      ComicFolderEntry(
        title: p.basename(root.path),
        sourcePath: root.path,
        zipPaths: looseZips,
      ),
    );
  } else if (entries.isEmpty && looseImages.isNotEmpty) {
    entries.add(
      ComicFolderEntry(
        title: p.basename(root.path),
        sourcePath: root.path,
        imagePaths: looseImages,
      ),
    );
  }
  if (entries.isEmpty && !allowEmpty) {
    throw const ComicFolderScanException('no_zips');
  }
  return entries;
}
