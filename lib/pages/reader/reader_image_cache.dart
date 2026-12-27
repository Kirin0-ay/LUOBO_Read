part of '../reader_page.dart';

class _ReaderImageFileService extends FileService {
  _ReaderImageFileService(this.timeout, {this.upscale = false})
    : _httpClient = HttpClient()
        ..connectionTimeout = timeout
        ..idleTimeout = const Duration(seconds: 60)
        ..maxConnectionsPerHost = 6;

  final Duration timeout;
  final bool upscale;
  final HttpClient _httpClient;

  static const _defaultHeaders = {
    'user-agent':
        'Mozilla/5.0 (Linux; Android 12; 23117RK66C Build/V417IR; wv) '
        'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
        'Chrome/110.0.5481.154 Mobile Safari/537.36',
    'accept':
        'image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8',
    'x-requested-with': 'com.manga2020.app',
    'sec-fetch-site': 'cross-site',
    'sec-fetch-mode': 'no-cors',
    'sec-fetch-dest': 'image',
    'accept-encoding': 'gzip, deflate',
    'accept-language': 'zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7',
  };

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    final stopwatch = Stopwatch()..start();
    // 命中缓存不会走到这里；只有真实网络请求才有归属，供阅读统计埋点反查。
    final statsOwner = _statsImageOwnerByUrl[url];

    final isJmPhoto = JmImageDescrambler.parsePhotoUrl(url) != null;

    final isPrefetch =
        headers != null &&
        headers.entries.any(
          (e) =>
              e.key.toLowerCase() == 'x-upscale-prefetch' && e.value == '1',
        );

    if (upscale && !isJmPhoto) {
      // 远端模式：手机只发 URL，由电脑下载原图并超分后返回，手机不再下载/上传原图。
      // JM 章节图需先切片反混淆，故跳过远端 URL 直拉，改为本机下载反混淆后再超分。
      final remote = await UpscaleService.upscaleFromUrl(
        url,
        lowPriority: isPrefetch,
      );
      if (remote != null) {
        return _BytesFileServiceResponse(
          remote,
          HttpStatus.ok,
          UpscaleService.mimeTypeOf(remote),
          stopwatch,
          statsOwner,
        );
      }
      // 远端模式失败时不再回退原图、也不把原图写入超分缓存；
      // 直接抛出错误交给 Kira 的图片重试逻辑重新请求，避免原图被永久缓存。
      if (UserManager().hasReaderUpscaleServerAddress) {
        throw HttpException('远端超分失败: $url');
      }
    }

    final request = await _httpClient.getUrl(Uri.parse(url)).timeout(timeout);
    final profile = SourceRegistry.instance.imageProfileForUrl(url);
    final imageHeaders = profile != null
        ? profile.imageHeadersFor(Uri.parse(url))
        : _defaultHeaders;
    imageHeaders.forEach(request.headers.set);
    headers?.forEach(request.headers.add);
    final response = await request.close().timeout(timeout);

    if ((!upscale && !isJmPhoto) || response.statusCode != HttpStatus.ok) {
      return _ReaderImageFileServiceResponse(
        response,
        timeout,
        stopwatch,
        statsOwner,
      );
    }

    // 读完原图字节：JM 章节图先在 Isolate 中反混淆切片，再决定是否超分。
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(timeout)) {
      builder.add(chunk);
    }
    var original = builder.takeBytes();
    if (isJmPhoto) {
      original = await Isolate.run(
        () => descrambleJmImageIfNeeded(original, url),
      );
    }
    final mimeType = isJmPhoto
        ? UpscaleService.mimeTypeOf(original)
        : (response.headers.contentType?.mimeType ??
              'application/octet-stream');
    if (!upscale) {
      return _BytesFileServiceResponse(
        original,
        response.statusCode,
        mimeType,
        stopwatch,
        statsOwner,
      );
    }
    if (UserManager().readerRemoveWatermark) {
      final cleaned = await Isolate.run(
        () => removeBottomRightWatermarkFromImageBytes(original),
      );
      if (cleaned != null && cleaned.isNotEmpty) original = cleaned;
    }
    final upscaled = await UpscaleService.upscale(
      original,
      contentType: mimeType,
      lowPriority: isPrefetch,
    );
    if (upscaled != null) {
      return _BytesFileServiceResponse(
        upscaled,
        HttpStatus.ok,
        UpscaleService.mimeTypeOf(upscaled),
        stopwatch,
        statsOwner,
      );
    }
    return _BytesFileServiceResponse(
      original,
      response.statusCode,
      mimeType,
      stopwatch,
      statsOwner,
    );
  }
}

class _ReaderImageFileServiceResponse implements FileServiceResponse {
  static const Map<String, String> _imageExtensions = {
    'image/jpeg': '.jpg',
    'image/png': '.png',
    'image/gif': '.gif',
    'image/webp': '.webp',
    'image/bmp': '.bmp',
    'image/svg+xml': '.svg',
    'image/tiff': '.tiff',
    'image/vnd.microsoft.icon': '.ico',
  };

  _ReaderImageFileServiceResponse(
    this._response,
    this._timeout,
    this._stopwatch,
    this._statsOwner,
  );

  final HttpClientResponse _response;
  final Duration _timeout;
  final Stopwatch _stopwatch;
  final DateTime _receivedTime = DateTime.now();

  /// 该图片 URL 登记的归属（漫画 + 章节）。未登记（非章节图/异常）为 null。
  final ({String pathWord, String chapterUuid})? _statsOwner;

  bool _recorded = false;

  @override
  Stream<List<int>> get content {
    return _response
        .timeout(_timeout)
        .transform(
          StreamTransformer<List<int>, List<int>>.fromHandlers(
            handleDone: (sink) {
              if (!_recorded) {
                _recorded = true;
                _stopwatch.stop();
                ImageLoadStats().record(_stopwatch.elapsed);
                // 阅读统计：与 ImageLoadStats 同口径，仅真实网络请求计入。
                final owner = _statsOwner;
                if (owner != null) {
                  final meta = _statsComicMetaByPath[owner.pathWord];
                  unawaited(
                    ReadingStats.recordImageLoad(
                      pathWord: owner.pathWord,
                      chapterUuid: owner.chapterUuid,
                      comicName: meta?.name,
                      tags: meta?.tags,
                    ),
                  );
                }
              }
              sink.close();
            },
            handleError: (error, stackTrace, sink) {
              _recorded = true;
              sink.addError(error, stackTrace);
            },
          ),
        );
  }

  @override
  int? get contentLength =>
      _response.contentLength >= 0 ? _response.contentLength : null;

  @override
  int get statusCode => _response.statusCode;

  @override
  DateTime get validTill {
    var ageDuration = const Duration(days: 7);
    final controlHeader = _response.headers.value(
      HttpHeaders.cacheControlHeader,
    );
    if (controlHeader != null) {
      final controlSettings = controlHeader.split(',');
      for (final setting in controlSettings) {
        final sanitizedSetting = setting.trim().toLowerCase();
        if (sanitizedSetting == 'no-cache') {
          ageDuration = Duration.zero;
        }
        if (sanitizedSetting.startsWith('max-age=')) {
          final validSeconds =
              int.tryParse(sanitizedSetting.split('=')[1]) ?? 0;
          if (validSeconds > 0) {
            ageDuration = Duration(seconds: validSeconds);
          }
        }
      }
    }

    return _receivedTime.add(ageDuration);
  }

  @override
  String? get eTag => _response.headers.value(HttpHeaders.etagHeader);

  @override
  String get fileExtension {
    final contentTypeHeader = _response.headers.value(
      HttpHeaders.contentTypeHeader,
    );
    if (contentTypeHeader == null) return '';

    try {
      final contentType = ContentType.parse(contentTypeHeader);
      return _imageExtensions[contentType.mimeType] ??
          '.${contentType.subType}';
    } catch (_) {
      return '';
    }
  }
}

/// 以内存字节形式返回的图片响应（实时超分后的 WebP 或回退的原图）。
class _BytesFileServiceResponse implements FileServiceResponse {
  _BytesFileServiceResponse(
    this._bytes,
    this._statusCode,
    this._mimeType,
    this._stopwatch,
    this._statsOwner,
  );

  final Uint8List _bytes;
  final int _statusCode;
  final String? _mimeType;
  final Stopwatch _stopwatch;
  final DateTime _receivedTime = DateTime.now();
  final ({String pathWord, String chapterUuid})? _statsOwner;
  bool _recorded = false;

  void _recordLoad() {
    if (_recorded) return;
    _recorded = true;
    _stopwatch.stop();
    ImageLoadStats().record(_stopwatch.elapsed);
    final owner = _statsOwner;
    if (owner != null) {
      final meta = _statsComicMetaByPath[owner.pathWord];
      unawaited(
        ReadingStats.recordImageLoad(
          pathWord: owner.pathWord,
          chapterUuid: owner.chapterUuid,
          comicName: meta?.name,
          tags: meta?.tags,
        ),
      );
    }
  }

  @override
  Stream<List<int>> get content async* {
    try {
      yield _bytes;
    } finally {
      _recordLoad();
    }
  }

  @override
  int? get contentLength => _bytes.length;

  @override
  int get statusCode => _statusCode;

  @override
  DateTime get validTill => _receivedTime.add(const Duration(days: 7));

  @override
  String? get eTag => null;

  @override
  String get fileExtension {
    final mime = _mimeType;
    if (mime == null) return '';
    final ext = _ReaderImageFileServiceResponse._imageExtensions[mime];
    if (ext != null) return ext;
    final sub = mime.split('/').last;
    return '.$sub';
  }
}
