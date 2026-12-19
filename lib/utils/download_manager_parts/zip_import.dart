part of '../download_manager.dart';

extension DownloadManagerZipImportPart on DownloadManager {
  /// 将 ZIP/CBZ 漫画压缩包解压到本地漫画目录并写入 manifest，
  /// 使导入的漫画可以直接复用本地详情页与阅读器。
  Future<LocalComicInfo> importZipComic({
    required Uint8List bytes,
    required String fileName,
  }) async {
    await init();
    final pathWord = comicZipPathWord(bytes);
    final comicDir = _comicDirectory(pathWord);
    await _prepareImportedComicDir(pathWord, comicDir);

    final result = await extractComicZipArchive(
      bytes: bytes,
      fileName: fileName,
      directoryPath: comicDir.path,
      pathWord: pathWord,
    );
    return _storeImportedComic(pathWord, result);
  }

  /// 将一个文件夹内（含子文件夹）的所有 ZIP/CBZ 作为同一部漫画导入，
  /// 标题使用传入的文件夹名，每个压缩包对应一话（多目录压缩包按目录分话）。
  Future<LocalComicInfo> importZipFolderComic({
    required String title,
    required String sourcePath,
    required List<String> zipPaths,
    String? importRoot,
  }) async {
    await init();
    final normalizedSource = File(sourcePath).absolute.path;
    final pathWord = comicFolderZipPathWord(normalizedSource);
    final comicDir = _comicDirectory(pathWord);
    await _prepareImportedComicDir(pathWord, comicDir);

    final sortedZips = List<String>.of(zipPaths)
      ..sort((a, b) {
        String base(String path) => path.replaceAll('\\', '/').split('/').last;
        final byBase = naturalCompare(base(a), base(b));
        return byBase != 0 ? byBase : naturalCompare(a, b);
      });
    final result = await scanComicZipFilesReference(
      comicName: title,
      pathWord: pathWord,
      zipPaths: sortedZips,
    );
    return _storeImportedComic(
      pathWord,
      result,
      importRoot: importRoot,
      sourceFolder: sourcePath,
    );
  }

  /// 将文件夹内直接存放的图片作为一部漫画导入，标题取文件夹名，
  /// 第一张图片作为封面，页面直接引用原始图片文件，不复制。
  Future<LocalComicInfo> importImageFolderComic({
    required String title,
    required String sourcePath,
    required List<String> imagePaths,
    String? importRoot,
  }) async {
    await init();
    final normalizedSource = File(sourcePath).absolute.path;
    final pathWord = comicFolderZipPathWord(normalizedSource);
    final comicDir = _comicDirectory(pathWord);
    await _prepareImportedComicDir(pathWord, comicDir);

    String baseName(String path) => path.replaceAll('\\', '/').split('/').last;
    final sortedImages = List<String>.of(imagePaths)
      ..sort((a, b) {
        final byBase = naturalCompare(baseName(a), baseName(b));
        return byBase != 0 ? byBase : naturalCompare(a, b);
      });
    final pages = [
      for (final path in sortedImages)
        ComicFileSource.encode(File(path).absolute.path),
    ];
    if (pages.isEmpty) throw const ComicZipException('empty');
    final trimmedTitle = title.trim();
    final result = ComicZipImportResult(
      pathWord: pathWord,
      comicName: trimmedTitle.isEmpty ? '图片漫画' : trimmedTitle,
      coverPath: pages.first,
      chapters: [
        ComicZipChapter(uuid: 'ch001', name: '第1话', index: 0, pages: pages),
      ],
    );
    return _storeImportedComic(
      pathWord,
      result,
      importRoot: importRoot,
      sourceFolder: sourcePath,
    );
  }

  Future<void> _prepareImportedComicDir(
    String pathWord,
    Directory comicDir,
  ) async {
    if (_manifest.containsKey(pathWord)) {
      _manifest.remove(pathWord);
    }
    if (await comicDir.exists()) {
      await comicDir.delete(recursive: true);
    }
  }

  Future<LocalComicInfo> _storeImportedComic(
    String pathWord,
    ComicZipImportResult result, {
    String? importRoot,
    String? sourceFolder,
  }) async {
    if (result.chapters.isEmpty) {
      throw const ComicZipException('empty');
    }
    final now = DateTime.now();
    _manifest[pathWord] = {};
    for (final chapter in result.chapters) {
      final detail = ChapterDetail(
        uuid: chapter.uuid,
        index: chapter.index,
        name: chapter.name,
        ordered: chapter.index + 1,
        contents: chapter.pages,
        isDownloaded: true,
      );
      await _writeChapterMetadata(pathWord, chapter.uuid, detail);
      _manifest[pathWord]![chapter.uuid] = DownloadedChapterSummary(
        chapterUuid: chapter.uuid,
        chapterName: chapter.name,
        chapterIndex: chapter.index,
        chapterOrder: chapter.index + 1,
        pageCount: chapter.pages.length,
        savedAt: now,
      );
    }
    await _persistManifest();

    final info = LocalComicInfo(
      comic: Comic(
        name: result.comicName,
        pathWord: pathWord,
        cover: result.coverPath ?? '',
      ),
      coverPath: result.coverPath,
      updatedAt: now,
      importRoot: importRoot,
      sourceFolder: sourceFolder,
    );
    await _writeComicMetadata(pathWord, info);
    _notifyListeners();
    return info;
  }
}
