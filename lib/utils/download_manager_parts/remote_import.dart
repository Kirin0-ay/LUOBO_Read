part of '../download_manager.dart';

extension DownloadManagerRemoteImportPart on DownloadManager {
  /// 把电脑书库的漫画目录写入本地元数据缓存，页面直接引用电脑端图片地址，
  /// 不把图片复制到手机。阅读时仍走本地漫画详情页与阅读器。
  Future<LocalComicInfo> importRemoteComicReference({
    required String pathWord,
    required String comicName,
    required String coverUrl,
    required List<RemoteComicChapter> chapters,
  }) async {
    await init();
    final trimmedTitle = comicName.trim();
    final result = ComicZipImportResult(
      pathWord: pathWord,
      comicName: trimmedTitle.isEmpty ? '电脑漫画' : trimmedTitle,
      coverPath: coverUrl,
      chapters: [
        for (final chapter in chapters)
          ComicZipChapter(
            uuid: chapter.uuid,
            name: chapter.name,
            index: chapter.index,
            pages: chapter.pages,
          ),
      ],
    );
    if (result.chapters.isEmpty) throw const ComicZipException('empty');
    final comicDir = _comicDirectory(pathWord);
    await _prepareImportedComicDir(pathWord, comicDir);
    return _storeImportedComic(pathWord, result);
  }
}

class RemoteComicChapter {
  final String uuid;
  final String name;
  final int index;
  final List<String> pages;

  const RemoteComicChapter({
    required this.uuid,
    required this.name,
    required this.index,
    required this.pages,
  });
}
