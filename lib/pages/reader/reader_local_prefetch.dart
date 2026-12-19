part of '../reader_page.dart';

extension _ReaderLocalPrefetch on _ReaderPageState {
  static const int _localUpscaleLookahead = 49;
  static const int _phoneLookahead = 10;
  static const int _remoteWebpPcLookahead = 50;
  static const int _remoteUpscalePcLookahead = 10;

  void _restartLocalPrefetchSession() {
    _localPrefetchStartTimer?.cancel();
    _localPrefetchStartTimer = null;
    _localPrefetchToken = LocalUpscaleSession.begin();
    _localPrefetchPending.clear();
    _localPrefetchDone.clear();
  }

  void _cancelLocalPrefetchSession() {
    _localPrefetchStartTimer?.cancel();
    _localPrefetchStartTimer = null;
    LocalUpscaleSession.cancel(_localPrefetchToken);
    _localPrefetchPending.clear();
    _localPrefetchDone.clear();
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
      _localPrefetchPending.clear();
      return;
    }
    if (_localPrefetchUpscaleMode != upscale) {
      _localPrefetchUpscaleMode = upscale;
      _restartLocalPrefetchSession();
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

    final desired = _collectPrefetchWindow(
      chapterIndex,
      currentLocal,
      limit: _phoneLocalPrefetch ? _phoneLookahead : _localUpscaleLookahead,
      includeCurrent: _phoneLocalPrefetch,
    );

    // 手机端电脑书库页：通知电脑提前按顺序读取并生成 WebP。
    // 不超分时窗口为当前页起 50 页；开启超分时沿用 10 页窗口。
    if (_remotePagePrefetch) {
      final pcWindow = _collectPrefetchWindow(
        chapterIndex,
        currentLocal,
        limit: upscale ? _remoteUpscalePcLookahead : _remoteWebpPcLookahead,
        includeCurrent: true,
      );
      if (pcWindow.isNotEmpty) {
        unawaited(RemoteLibraryPrefetch.schedule(pcWindow, upscale: upscale));
      }
    }

    // 预取窗口滑动：只保留仍在窗口内的完成记录，翻到下一页时只补新页。
    final windowSet = desired.toSet();
    _localPrefetchDone.removeWhere((source) => !windowSet.contains(source));

    final active = _localPrefetchActive;
    _localPrefetchPending
      ..clear()
      ..addAll(
        desired.where(
          (source) => source != active && !_localPrefetchDone.contains(source),
        ),
      );
    _scheduleLocalPrefetchPump();
  }

  /// 延后一点再开始预取，先让当前页的请求发出去，避免预取抢占电脑端
  /// 超分/转码队列导致当前页变慢。
  void _scheduleLocalPrefetchPump() {
    if (_localPrefetchRunning) return;
    _localPrefetchStartTimer?.cancel();
    _localPrefetchStartTimer = Timer(const Duration(milliseconds: 150), () {
      _localPrefetchStartTimer = null;
      if (!mounted) return;
      unawaited(_pumpLocalUpscalePrefetch());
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
    const maxDecodeDim = 4096;
    if (_isHorizontalScrollMode) {
      final scale = _user.reader.horizontalImageScale;
      viewport = Size(screen.width, screen.height * scale);
      mode = MangaCropViewportMode.fitHeight;
      cacheWidth = null;
      cacheHeight = math.min(
        maxDecodeDim,
        math.max(1, (screen.height * scale * dpr * 4).round()),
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
        math.max(1, (logicalWidth * dpr * 4).round()),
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
        math.max(1, (logicalWidth * dpr * 4).round()),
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
    if (cacheWidth != null || cacheHeight != null) {
      final innerKey = await resized.obtainKey(ImageConfiguration.empty);
      PaintingBinding.instance.imageCache.evict(innerKey);
    }
  }

  /// 严格按队列顺序逐页处理：等待当前页下载、解码、裁剪并放入缓存后，
  /// 才开始队列里的下一页，保证手机预取窗口按 1、2、3… 的顺序完成。
  Future<void> _pumpLocalUpscalePrefetch() async {
    if (_localPrefetchRunning) return;
    _localPrefetchRunning = true;
    final token = _localPrefetchToken;
    try {
      while (_localPrefetchAllowed && LocalUpscaleSession.isActive(token)) {
        if (_localPrefetchPending.isEmpty) break;
        final source = _localPrefetchPending.removeAt(0);
        if (source == _localPrefetchActive) continue;
        if (_localPrefetchDone.contains(source)) continue;
        _localPrefetchActive = source;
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
        }
        if (_localPrefetchActive == source) _localPrefetchActive = null;
        if (!_localPrefetchAllowed || !LocalUpscaleSession.isActive(token)) {
          break;
        }
        _localPrefetchDone.add(source);
      }
    } finally {
      _localPrefetchRunning = false;
    }
    if (_localPrefetchAllowed &&
        _localPrefetchPending.isNotEmpty &&
        LocalUpscaleSession.isActive(_localPrefetchToken)) {
      unawaited(_pumpLocalUpscalePrefetch());
    }
  }
}
