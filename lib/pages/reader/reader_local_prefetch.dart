part of '../reader_page.dart';

extension _ReaderLocalPrefetch on _ReaderPageState {
  static const int _localUpscaleLookahead = 8;
  static const int _phoneLookahead = 14;
  static const int _phoneRemoteBytesLookahead = 24;
  static const int _phonePrefetchConcurrency = 3;
  static const int _remoteBytesPrefetchConcurrency = 2;
  static const int _remoteWebpPcLookahead = 50;
  static const int _remoteUpscalePcLookahead = 6;

  void _restartLocalPrefetchSession() {
    _localPrefetchStartTimer?.cancel();
    _localPrefetchStartTimer = null;
    _remotePcPrefetchDebounceTimer?.cancel();
    _remotePcPrefetchDebounceTimer = null;
    _localPrefetchToken = LocalUpscaleSession.begin();
    _localPrefetchPending.clear();
    _localPrefetchDone.clear();
    _localPrefetchActive.clear();
    _remoteBytesPrefetchPending.clear();
    _remoteBytesPrefetchDone.clear();
    _remoteBytesPrefetchActive.clear();
  }

  void _cancelLocalPrefetchSession() {
    _localPrefetchStartTimer?.cancel();
    _localPrefetchStartTimer = null;
    _remotePcPrefetchDebounceTimer?.cancel();
    _remotePcPrefetchDebounceTimer = null;
    LocalUpscaleSession.cancel(_localPrefetchToken);
    _localPrefetchPending.clear();
    _localPrefetchDone.clear();
    _localPrefetchActive.clear();
    _remoteBytesPrefetchPending.clear();
    _remoteBytesPrefetchDone.clear();
    _remoteBytesPrefetchActive.clear();
    if (_hasRemoteLibraryPages) {
      unawaited(RemoteLibraryPrefetch.cancel());
    } else if (_user.readerUpscaleEnabled) {
      unawaited(UpscaleService.cancelServerUpscale());
    }
  }

  /// 手机端统一使用 10 页预取并全部解码缓存；电脑端本地超分维持 50 页窗口。
  bool get _phoneLocalPrefetch =>
      _hasRemoteLibraryPages || AppPlatform.isAndroid || AppPlatform.isIOS;

  bool get _remotePagePrefetch => _phoneLocalPrefetch && _hasRemoteLibraryPages;

  bool get _localPrefetchAllowed =>
      mounted && (_user.readerUpscaleEnabled || _phoneLocalPrefetch);

  /// 从当前页开始按阅读顺序收集 [limit] 页（可跨已下载的下一话）。
  List<String> _collectPrefetchWindow(
    int chapterIndex,
    int currentLocal, {
    required int limit,
    required bool includeCurrent,
  }) {
    final result = <String>[];
    var ci = chapterIndex;
    var start = includeCurrent ? currentLocal : currentLocal + 1;
    while (result.length < limit && ci < _chain.length) {
      final chapter = _chain[ci];
      if (ci > chapterIndex && !chapter.isDownloaded) break;
      if (ci == chapterIndex) {
        start = start.clamp(0, chapter.contents.length);
      } else {
        start = 0;
      }
      for (
        var i = start;
        i < chapter.contents.length && result.length < limit;
        i++
      ) {
        result.add(chapter.contents[i]);
      }
      ci++;
    }
    return result;
  }

  /// 按当前阅读位置刷新预取窗口：
  /// 手机端 10 页（当前页起，严格顺序下载并解码缓存）；
  /// 电脑端电脑书库页 50 页（当前页起，严格顺序预生成 WebP 并缓存）。
  void _scheduleLocalUpscalePrefetch() {
    if (!mounted) return;
    final upscale = _user.readerUpscaleEnabled;
    if (!upscale && !_phoneLocalPrefetch) {
      if (_localPrefetchUpscaleMode == true) {
        _localPrefetchUpscaleMode = false;
        LocalUpscaleSession.cancel(_localPrefetchToken);
        unawaited(UpscaleService.cancelServerUpscale());
      }
      _localPrefetchPending.clear();
      _remoteBytesPrefetchPending.clear();
      return;
    }
    final wasUpscale = _localPrefetchUpscaleMode;
    if (_localPrefetchUpscaleMode != upscale) {
      _localPrefetchUpscaleMode = upscale;
      _restartLocalPrefetchSession();
      if (wasUpscale == true && !upscale) {
        if (_hasRemoteLibraryPages) {
          unawaited(RemoteLibraryPrefetch.cancel());
        } else {
          unawaited(UpscaleService.cancelServerUpscale());
        }
      }
    }
    if (!LocalUpscaleSession.isActive(_localPrefetchToken)) {
      _localPrefetchToken = LocalUpscaleSession.begin();
    }
    final detail = _detail;
    if (detail == null || !detail.isDownloaded || _chain.isEmpty) return;

    var chapterIndex = _chainIndex.clamp(0, _chain.length - 1);
    if (_chain[chapterIndex].uuid != detail.uuid) {
      final found = _chain.indexWhere((chapter) => chapter.uuid == detail.uuid);
      if (found < 0) return;
      chapterIndex = found;
    }
    final currentChapter = _chain[chapterIndex];
    if (currentChapter.contents.isEmpty) return;
    final currentLocal = (_currentPage - 1).clamp(
      0,
      currentChapter.contents.length - 1,
    );

    // 手机端跳过当前页（当前页由 PageView/ListView 立即加载），直接从后一页起
    // 并发预取并解码到 ImageCache，避免预取被当前页阻塞导致快速翻页白屏。
    final desired = _collectPrefetchWindow(
      chapterIndex,
      currentLocal,
      limit: _phoneLocalPrefetch ? _phoneLookahead : _localUpscaleLookahead,
      includeCurrent: false,
    );

    // 同步手机端屏幕目标宽度（1.5x 屏宽像素）与超分前去水印开关。
    if (_phoneLocalPrefetch) {
      final screen = MediaQuery.sizeOf(context);
      final dpr = MediaQuery.devicePixelRatioOf(context);
      RemoteLibraryEndpoints.targetMaxWidth = (screen.width * dpr * 1.5)
          .round()
          .clamp(1080, 2400);
      RemoteLibraryEndpoints.removeWatermarkEnabled =
          _user.readerRemoveWatermark;
    }

    // 手机端电脑书库页：通知电脑提前按顺序读取/超分，带 150ms 快翻防抖避免跳过页刷爆队列。
    // 不超分时窗口为当前页起 50 页；开启超分时沿用 10 页窗口。
    if (_remotePagePrefetch) {
      final pcWindow = _collectPrefetchWindow(
        chapterIndex,
        currentLocal,
        limit: upscale ? _remoteUpscalePcLookahead : _remoteWebpPcLookahead,
        includeCurrent: true,
      );
      if (pcWindow.isNotEmpty) {
        _remotePcPrefetchDebounceTimer?.cancel();
        _remotePcPrefetchDebounceTimer = Timer(
          const Duration(milliseconds: 150),
          () {
            _remotePcPrefetchDebounceTimer = null;
            if (!mounted) return;
            unawaited(
              RemoteLibraryPrefetch.schedule(pcWindow, upscale: upscale),
            );
          },
        );
      }
    }

    // 预取窗口滑动：保留前方窗口以及当前页与前 2 页回翻窗口，往回翻 1-2 页 0ms 命中。
    final windowSet = desired.toSet();
    final backStart = math.max(0, currentLocal - 2);
    for (var i = backStart; i <= currentLocal; i++) {
      windowSet.add(currentChapter.contents[i]);
    }
    _localPrefetchDone.removeWhere((source) => !windowSet.contains(source));

    _localPrefetchPending
      ..clear()
      ..addAll(
        desired.where(
          (source) =>
              !_localPrefetchActive.contains(source) &&
              !_localPrefetchDone.contains(source),
        ),
      );

    // 非超分远程书库：在解码窗口之外再提前把后续 24 页 WebP 字节拉进手机磁盘缓存，
    // 连续快速翻页时免去网络往返等待。
    if (_remotePagePrefetch && !upscale) {
      final bytesWindow = _collectPrefetchWindow(
        chapterIndex,
        currentLocal,
        limit: _phoneRemoteBytesLookahead,
        includeCurrent: false,
      );
      final bytesWindowSet = bytesWindow.toSet();
      _remoteBytesPrefetchDone.removeWhere(
        (source) => !bytesWindowSet.contains(source),
      );
      _remoteBytesPrefetchPending
        ..clear()
        ..addAll(
          bytesWindow.where(
            (source) =>
                !_remoteBytesPrefetchActive.contains(source) &&
                !_remoteBytesPrefetchDone.contains(source) &&
                !_localPrefetchDone.contains(source),
          ),
        );
    } else {
      _remoteBytesPrefetchPending.clear();
    }
    _scheduleLocalPrefetchPump();
  }

  /// 开启超分时延后 150ms 再开始预取，让当前页先进入电脑 GPU 队列；
  /// 普通 WebP/本地模式无需等待，当前帧结束后立即并发启动预取。
  void _scheduleLocalPrefetchPump() {
    if (_user.readerUpscaleEnabled) {
      if (_localPrefetchWorkers > 0) return;
      _localPrefetchStartTimer?.cancel();
      _localPrefetchStartTimer = Timer(const Duration(milliseconds: 150), () {
        _localPrefetchStartTimer = null;
        if (!mounted) return;
        _pumpLocalUpscalePrefetch();
      });
      return;
    }
    _localPrefetchStartTimer?.cancel();
    _localPrefetchStartTimer = null;
    scheduleMicrotask(() {
      if (!mounted) return;
      _pumpLocalUpscalePrefetch();
      _pumpRemoteBytesPrefetch();
    });
  }

  bool get _hasRemoteLibraryPages {
    if (RemoteComicSource.isRemotePathWord(widget.pathWord)) return true;
    final detail = _detail;
    return detail != null &&
        detail.isDownloaded &&
        detail.contents.isNotEmpty &&
        detail.contents.every(RemoteComicSource.isRemote);
  }

  /// 手机端本地/电脑书库页面按当前显示链路提前下载、解码并放入图片缓存，
  /// 翻页时可直接出图。预取宽度与实际显示一致，命中缓存；内存里只保留
  /// 最终显示尺寸的图片，内层高分辨率解码结果在预取完成后立即释放。
  Future<void> _precacheRemoteLibraryPage(String source) async {
    if (!mounted) return;
    final screen = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final Size viewport;
    final MangaCropViewportMode mode;
    final int? cacheWidth;
    final int? cacheHeight;
    final maxDecodeDim = _maxDecodeDim;
    final oversample = _decodeOversampleFactor;
    if (_isHorizontalScrollMode) {
      final scale = _user.reader.horizontalImageScale;
      viewport = Size(screen.width, screen.height * scale);
      mode = MangaCropViewportMode.fitHeight;
      cacheWidth = null;
      cacheHeight = math.min(
        maxDecodeDim,
        math.max(1, (screen.height * scale * dpr * oversample).round()),
      );
    } else if (!_isPageMode) {
      final verticalWidth = AppPlatform.supportsDesktopReaderInput
          ? _desktopScrollWidthFor(screen.width)
          : null;
      viewport = Size(verticalWidth ?? screen.width, screen.height);
      mode = MangaCropViewportMode.fitWidth;
      cacheHeight = null;
      final logicalWidth = viewport.width.clamp(1.0, screen.width);
      cacheWidth = math.min(
        maxDecodeDim,
        math.max(1, (logicalWidth * dpr * oversample).round()),
      );
    } else {
      viewport = _isDoublePageMode
          ? Size(screen.width / 2, screen.height)
          : screen;
      mode = MangaCropViewportMode.contain;
      cacheHeight = null;
      final logicalWidth = viewport.width.clamp(1.0, screen.width);
      cacheWidth = math.min(
        maxDecodeDim,
        math.max(1, (logicalWidth * dpr * oversample).round()),
      );
    }
    final ImageProvider<Object> rawProvider = localReaderImageProvider(
      source,
      upscale: _user.readerUpscaleEnabled,
      lowPriority: true,
    );
    final resized = ResizeImage.resizeIfNeeded(
      cacheWidth,
      cacheHeight,
      rawProvider,
    );
    final provider = _wrapAutoCropProvider(
      resized,
      source,
      viewport: viewport,
      mode: mode,
    );
    await precacheImage(provider, context, onError: (_, _) {});
    if (provider is HighQualityResizeImageProvider) {
      ImageProvider<Object> cur = provider.inner;
      while (cur is AutoCropImageProvider ||
          cur is WatermarkRemovalImageProvider) {
        PaintingBinding.instance.imageCache.evict(cur);
        cur = cur is AutoCropImageProvider
            ? cur.inner
            : (cur as WatermarkRemovalImageProvider).inner;
      }
    }
    if (cacheWidth != null || cacheHeight != null) {
      final innerKey = await resized.obtainKey(ImageConfiguration.empty);
      PaintingBinding.instance.imageCache.evict(innerKey);
    }
  }

  /// 手机端非超分模式采用 3 并发拉取并解码到 ImageCache，让快速翻页时
  /// 后续多页同步就绪；开启超分时维持单并发严格按序，避免抢占 GPU。
  void _pumpLocalUpscalePrefetch() {
    final token = _localPrefetchToken;
    final maxWorkers = (_phoneLocalPrefetch && !_user.readerUpscaleEnabled)
        ? _phonePrefetchConcurrency
        : 1;
    while (_localPrefetchAllowed &&
        _localPrefetchWorkers < maxWorkers &&
        _localPrefetchPending.isNotEmpty &&
        LocalUpscaleSession.isActive(token)) {
      _localPrefetchWorkers++;
      unawaited(_runLocalPrefetchWorker(token));
    }
  }

  Future<void> _runLocalPrefetchWorker(int token) async {
    try {
      while (_localPrefetchAllowed && LocalUpscaleSession.isActive(token)) {
        if (_localPrefetchPending.isEmpty) break;
        final source = _localPrefetchPending.removeAt(0);
        if (_localPrefetchActive.contains(source)) continue;
        if (_localPrefetchDone.contains(source)) continue;
        _localPrefetchActive.add(source);
        try {
          if (_phoneLocalPrefetch) {
            await _precacheRemoteLibraryPage(source);
          } else {
            await loadLocalPageBytes(source, upscale: true, lowPriority: true);
          }
        } catch (error, stack) {
          unawaited(
            AppLogger.instance.recordWarning(
              error,
              stackTrace: stack,
              source: 'reader.local_prefetch',
            ),
          );
        } finally {
          _localPrefetchActive.remove(source);
        }
        if (!_localPrefetchAllowed || !LocalUpscaleSession.isActive(token)) {
          break;
        }
        _localPrefetchDone.add(source);
      }
    } finally {
      _localPrefetchWorkers--;
    }
    if (_localPrefetchAllowed &&
        _localPrefetchPending.isNotEmpty &&
        LocalUpscaleSession.isActive(_localPrefetchToken)) {
      _pumpLocalUpscalePrefetch();
    }
  }

  void _pumpRemoteBytesPrefetch() {
    if (!_remotePagePrefetch || _user.readerUpscaleEnabled) return;
    final token = _localPrefetchToken;
    while (_localPrefetchAllowed &&
        _remoteBytesPrefetchWorkers < _remoteBytesPrefetchConcurrency &&
        _remoteBytesPrefetchPending.isNotEmpty &&
        LocalUpscaleSession.isActive(token)) {
      _remoteBytesPrefetchWorkers++;
      unawaited(_runRemoteBytesPrefetchWorker(token));
    }
  }

  Future<void> _runRemoteBytesPrefetchWorker(int token) async {
    try {
      while (_localPrefetchAllowed &&
          _remotePagePrefetch &&
          !_user.readerUpscaleEnabled &&
          LocalUpscaleSession.isActive(token)) {
        if (_remoteBytesPrefetchPending.isEmpty) break;
        final source = _remoteBytesPrefetchPending.removeAt(0);
        if (_remoteBytesPrefetchActive.contains(source) ||
            _remoteBytesPrefetchDone.contains(source) ||
            _localPrefetchDone.contains(source)) {
          continue;
        }
        _remoteBytesPrefetchActive.add(source);
        try {
          await loadRemotePageBytes(source);
        } catch (_) {
          // 后台字节预热失败不影响阅读，翻到该页时仍会正常请求。
        } finally {
          _remoteBytesPrefetchActive.remove(source);
        }
        if (!_localPrefetchAllowed || !LocalUpscaleSession.isActive(token)) {
          break;
        }
        _remoteBytesPrefetchDone.add(source);
      }
    } finally {
      _remoteBytesPrefetchWorkers--;
    }
    if (_localPrefetchAllowed &&
        _remotePagePrefetch &&
        !_user.readerUpscaleEnabled &&
        _remoteBytesPrefetchPending.isNotEmpty &&
        LocalUpscaleSession.isActive(_localPrefetchToken)) {
      _pumpRemoteBytesPrefetch();
    }
  }
}
