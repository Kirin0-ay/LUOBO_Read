part of '../download_manager.dart';

extension DownloadManagerContentDownloadPart on DownloadManager {
  /// 从已存在的 chapter.json 读取评论（重试时复用，不重新拉取）。
  Future<({List<ChapterComment> list, int total})> _loadExistingComments(
    String pathWord,
    String chapterUuid,
  ) async {
    final file = _chapterMetadataFile(pathWord, chapterUuid);
    if (!await file.exists()) {
      return (list: const <ChapterComment>[], total: 0);
    }
    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return (list: const <ChapterComment>[], total: 0);
      }
      final list =
          (decoded['comments'] as List?)
              ?.map(
                (item) => ChapterComment.fromJson(
                  Map<String, dynamic>.from(item as Map),
                ),
              )
              .toList() ??
          const <ChapterComment>[];
      final total = (decoded['comment_total'] as num?)?.toInt() ?? list.length;
      return (list: list, total: total);
    } catch (e, st) {
      unawaited(AppLogger.instance.recordWarning(e, stackTrace: st));
      return (list: const <ChapterComment>[], total: 0);
    }
  }

  /// 下载章节评论：按用户设置取前 1–5 页，不重新下载已有评论。
  Future<({List<ChapterComment> list, int total})> _downloadComments(
    String chapterUuid,
  ) async {
    final loader = _chapterCommentsLoader;
    if (loader != null) return loader(chapterUuid);
    final data = await _api.manga.getChapterCommentsPages(chapterUuid);
    return (list: data.list, total: data.total);
  }

  Future<File> _downloadImage(
    String imageUrl,
    Directory chapterDir,
    int index,
  ) async {
    final downloader = _imageDownloader;
    if (downloader != null) return downloader(imageUrl, chapterDir, index);

    Object? lastError;
    for (
      var attempt = 0;
      attempt <= DownloadManager._imageMaxRetries;
      attempt++
    ) {
      if (attempt > 0) {
        // 退避后重试；上次因 429 被限流时加倍等待。
        await Future<void>.delayed(
          DownloadManager.imageRetryDelay(
            attempt,
            rateLimited:
                lastError is _ImageStatusException &&
                lastError.statusCode == HttpStatus.tooManyRequests,
          ),
        );
      }
      try {
        return await _downloadImageOnce(imageUrl, chapterDir, index);
      } catch (e) {
        lastError = e;
        // 写到一半的文件可能不完整，删除后重试。
        final ext = _guessExtensionFromUrl(imageUrl);
        final partial = File(
          DownloadManager._joinPath([
            chapterDir.path,
            '${index.toString().padLeft(3, '0')}$ext',
          ]),
        );
        try {
          if (await partial.exists()) await partial.delete();
        } catch (e, st) {
          unawaited(AppLogger.instance.recordWarning(e, stackTrace: st));
        }
      }
    }
    throw HttpException('Image download failed after retries: $lastError');
  }

  String _guessExtensionFromUrl(String imageUrl) {
    final uri = Uri.parse(imageUrl);
    final lastSegment = uri.pathSegments.isNotEmpty
        ? uri.pathSegments.last
        : uri.path;
    final dotIndex = lastSegment.lastIndexOf('.');
    if (dotIndex > 0) {
      final ext = lastSegment.substring(dotIndex).toLowerCase();
      if (RegExp(r'^\.[a-z0-9]{1,5}$').hasMatch(ext)) return ext;
    }
    return '.jpg';
  }

  Future<File> _downloadImageOnce(
    String imageUrl,
    Directory chapterDir,
    int index,
  ) async {
    final uri = Uri.parse(imageUrl);
    final request = await _httpClient
        .getUrl(uri)
        .timeout(DownloadManager._timeout);
    final profile = SourceRegistry.instance.imageProfileForUrl(imageUrl);
    if (profile != null) {
      profile.imageHeadersFor(uri).forEach(request.headers.set);
    }
    final response = await request.close().timeout(DownloadManager._timeout);

    if (response.statusCode != HttpStatus.ok) {
      throw _ImageStatusException(response.statusCode, uri);
    }

    if (!UserManager().readerUpscaleEnabled) {
      final extension = _resolveImageExtension(uri, response);
      final file = File(
        DownloadManager._joinPath([
          chapterDir.path,
          '${index.toString().padLeft(3, '0')}$extension',
        ]),
      );
      final sink = file.openWrite();
      try {
        await sink.addStream(response);
      } finally {
        await sink.close();
      }
      return file;
    }

    // 开启实时超分：把下载到的原图交给本地 MangaJaNai 服务，成功则落盘超分结果。
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(DownloadManager._timeout)) {
      builder.add(chunk);
    }
    final original = builder.takeBytes();
    final mimeType =
        response.headers.contentType?.mimeType ?? 'application/octet-stream';
    final upscaled = await UpscaleService.upscale(
      original,
      contentType: mimeType,
    );
    final data = upscaled ?? original;
    final extension = upscaled != null
        ? (UpscaleService.mimeTypeOf(upscaled) == 'image/webp'
              ? '.webp'
              : '.png')
        : _resolveImageExtension(uri, response);
    final file = File(
      DownloadManager._joinPath([
        chapterDir.path,
        '${index.toString().padLeft(3, '0')}$extension',
      ]),
    );
    await file.writeAsBytes(data);
    return file;
  }

  String _resolveImageExtension(Uri uri, HttpClientResponse response) {
    final mimeType = response.headers.contentType?.mimeType.toLowerCase();
    if (mimeType != null &&
        DownloadManager._imageExtensions.containsKey(mimeType)) {
      return DownloadManager._imageExtensions[mimeType]!;
    }

    final lastSegment = uri.pathSegments.isNotEmpty
        ? uri.pathSegments.last
        : uri.path;
    final dotIndex = lastSegment.lastIndexOf('.');
    if (dotIndex > 0) {
      final ext = lastSegment.substring(dotIndex).toLowerCase();
      if (RegExp(r'^\.[a-z0-9]{1,5}$').hasMatch(ext)) {
        return ext;
      }
    }

    return '.jpg';
  }
}

/// 图片响应非 200：携带状态码，供重试时识别 429 限流并延长退避。
class _ImageStatusException implements Exception {
  final int statusCode;
  final Uri uri;

  const _ImageStatusException(this.statusCode, this.uri);

  @override
  String toString() => 'Image download failed ($statusCode): $uri';
}
