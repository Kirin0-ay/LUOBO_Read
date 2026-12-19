import 'dart:async';

import 'app_logger.dart';
import 'comic_folder_scanner.dart';
import 'comic_folder_store.dart';
import 'comic_zip_importer.dart';
import 'download_manager.dart';

class ComicFolderImportOutcome {
  final int imported;
  final int total;
  final List<({String title, Object error})> failures;

  const ComicFolderImportOutcome({
    required this.imported,
    required this.total,
    required this.failures,
  });
}

class ComicFolderImporter {
  const ComicFolderImporter(this.downloads);

  final DownloadManager downloads;

  /// 扫描并导入/同步一个根文件夹中的全部漫画。
  ///
  /// [allowEmpty] 为 true 时（刷新场景）文件夹内没有 ZIP 会清空该分组下的
  /// 旧漫画记录；为 false 时（首次导入）抛出无漫画错误。
  Future<ComicFolderImportOutcome> syncFolder(
    String rootPath, {
    bool allowEmpty = false,
    void Function(int total)? onTotal,
    void Function(int done, int total)? onProgress,
  }) async {
    final normalized = normalizeComicFolderPath(rootPath);
    final entries = await scanComicFolder(normalized, allowEmpty: allowEmpty);
    await downloads.init();

    final scannedPathWords = <String>{
      for (final entry in entries)
        comicFolderZipPathWord(normalizeComicFolderPath(entry.sourcePath)),
    };
    final targetKey = comicFolderKey(normalized);
    final stalePathWords = <String>[];
    for (final existing in downloads.localComics()) {
      final info = existing.info;
      final root = resolveComicImportRoot(info);
      if (root == null || comicFolderKey(root) != targetKey) continue;
      if (!scannedPathWords.contains(info.comic.pathWord)) {
        stalePathWords.add(info.comic.pathWord);
      }
    }

    onTotal?.call(entries.length);
    var imported = 0;
    final failures = <({String title, Object error})>[];
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      try {
        if (entry.isImageEntry) {
          await downloads.importImageFolderComic(
            title: entry.title,
            sourcePath: entry.sourcePath,
            imagePaths: entry.imagePaths,
            importRoot: normalized,
          );
        } else {
          await downloads.importZipFolderComic(
            title: entry.title,
            sourcePath: entry.sourcePath,
            zipPaths: entry.zipPaths,
            importRoot: normalized,
          );
        }
        imported++;
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'comic_folder_import.entry',
          ),
        );
        failures.add((title: entry.title, error: error));
      }
      onProgress?.call(i + 1, entries.length);
    }

    if (stalePathWords.isNotEmpty) {
      await downloads.deleteLocalComics(stalePathWords);
    }
    return ComicFolderImportOutcome(
      imported: imported,
      total: entries.length,
      failures: failures,
    );
  }

  /// 移除某个文件夹在当前应用中的全部漫画记录，不修改原文件夹内容。
  Future<int> deleteFolderComics(String rootPath) async {
    await downloads.init();
    final targetKey = comicFolderKey(rootPath);
    final targets = <String>[];
    for (final existing in downloads.localComics()) {
      final root = resolveComicImportRoot(existing.info);
      if (root == null || comicFolderKey(root) != targetKey) continue;
      targets.add(existing.info.comic.pathWord);
    }
    if (targets.isNotEmpty) await downloads.deleteLocalComics(targets);
    return targets.length;
  }
}
