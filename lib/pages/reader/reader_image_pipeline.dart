part of '../reader_page.dart';

extension _ReaderImagePipeline on _ReaderPageState {
  CacheManager get _readerImageCacheManager {
    final seconds = _user.imageLoadTimeout;
    final upscale = _user.readerUpscaleEnabled;
    if (_ReaderPageState._cachedImageManager == null ||
        _ReaderPageState._cachedImageManagerTimeout != seconds ||
        _ReaderPageState._cachedImageManagerUpscale != upscale) {
      if (upscale && !_ReaderPageState._oldUpscaleCacheCleaned) {
        _ReaderPageState._oldUpscaleCacheCleaned = true;
        unawaited(() async {
          try {
            await CacheManager(Config('readerImageCacheUpscale')).emptyCache();
          } catch (_) {}
        }());
      }
      _ReaderPageState._cachedImageManager = CacheManager(
        Config(
          // 超分结果单独一份磁盘缓存，开关切换时不会互相污染；
          // v2 键名用于一次性丢弃旧版本可能缓存进去的原图。
          upscale ? 'readerImageCacheUpscale2' : 'readerImageCache',
          // 只保留最近 100 张页面图片，超出后按最久未使用淘汰。
          maxNrOfCacheObjects: 100,
          fileService: _ReaderImageFileService(
            Duration(seconds: seconds),
            upscale: upscale,
          ),
        ),
      );
      _ReaderPageState._cachedImageManagerTimeout = seconds;
      _ReaderPageState._cachedImageManagerUpscale = upscale;
    }
    return _ReaderPageState._cachedImageManager!;
  }

  // ── 图片预加载 ──

  /// 远端模式：把后续页面 URL 交给电脑预取（电脑顺序下载原图 + 低优先级超分），
  /// 同时按优先级缓存在手机端（并发 2，失败有限重试）。
  ///
  /// [priorityBase] 越小越先处理；[replaceWindow] 为 true 时丢弃不在本次
  /// 窗口内的旧任务，避免跳页/换章后仍下载过期页面。下一话预取传 false，
  /// 使其不会被普通翻页窗口误清。
  void _startPrefetch(
    List<String> urls, {
    int priorityBase = 0,
    bool replaceWindow = true,
  }) {
    if (urls.isEmpty) return;
    final remote =
        _user.readerUpscaleEnabled && _user.hasReaderUpscaleServerAddress;
    if (remote) {
      _prefetchQueue.addWindow(
        urls,
        priorityBase: priorityBase,
        replaceWindow: replaceWindow,
      );
      final snapshot = _prefetchQueue.desiredUrls();
      if (snapshot.isNotEmpty) {
        unawaited(UpscaleService.prefetchUrls(snapshot));
      }
      _pumpRemotePrefetch();
      return;
    }
    for (final url in urls) {
      precacheImage(
        CachedNetworkImageProvider(url, cacheManager: _readerImageCacheManager),
        context,
        onError: (_, _) {},
      );
    }
  }

  void _pumpRemotePrefetch() {
    if (!mounted) return;
    while (true) {
      final task = _prefetchQueue.takeNext();
      if (task == null) return;
      unawaited(_runPrefetchTask(task));
    }
  }

  Future<void> _runPrefetchTask(PrefetchTask task) async {
    var failed = false;
    try {
      await precacheImage(
        CachedNetworkImageProvider(
          task.url,
          cacheManager: _readerImageCacheManager,
          headers: const {'X-Upscale-Prefetch': '1'},
        ),
        context,
        onError: (_, _) => failed = true,
      );
    } catch (_) {
      failed = true;
    }
    if (!mounted) {
      _prefetchQueue.complete(task, failed: true);
      return;
    }
    final retry = _prefetchQueue.complete(task, failed: failed);
    if (retry) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (!mounted) return;
      _prefetchQueue.requeue(task);
    }
    _pumpRemotePrefetch();
  }

  void _preloadImages(int centerIndex) {
    if (_detail == null || _detail!.isDownloaded) return;
    final count = _detail!.contents.length;
    final urls = <String>[];
    for (var d = 1; d <= 4; d++) {
      final i = centerIndex + d;
      if (i >= count) break;
      urls.add(_detail!.contents[i]);
    }
    _startPrefetch(urls);
  }

  /// 连续阅读预加载：顺序收集后续 4 页（跨章不取前页）交给电脑预取。
  void _preloadChainImages(
    int chapterIndex,
    int localIndex, {
    int range = 2,
    int priorityBase = 0,
    bool replaceWindow = true,
  }) {
    if (_chain.isEmpty) return;
    final urls = <String>[];
    var ci = chapterIndex.clamp(0, _chain.length - 1);
    var li = localIndex;
    for (var d = 1; d <= 4; d++) {
      li += 1;
      while (li >= _chain[ci].contents.length && ci < _chain.length - 1) {
        if (_chain[ci].isDownloaded) break;
        li -= _chain[ci].contents.length;
        ci++;
      }
      if (li < 0 || li >= _chain[ci].contents.length) break;
      final chap = _chain[ci];
      if (chap.isDownloaded) break;
      urls.add(chap.contents[li]);
    }
    _startPrefetch(
      urls,
      priorityBase: priorityBase,
      replaceWindow: replaceWindow,
    );
  }

  /// 非连续阅读（滚动模式关闭连续阅读）临近章节末尾时，后台读取下一话详情并预取开头几页。
  /// 只预取图片，不修改当前章节链/列表，避免破坏非连续阅读的独立章节视图。
  void _maybePrefetchNextChapterForNonContinuous(int page, int imageCount) {
    if (_continuousReading || _detail == null) return;
    final nextUuid = _detail!.next;
    if (nextUuid == null || imageCount <= 0) return;
    if (page < imageCount - 3) return;
    if (!_prefetchedNextChapterUuids.add(nextUuid)) return;
    final remaining = imageCount - page < 0 ? 0 : imageCount - page;
    unawaited(_prefetchNextChapterStart(nextUuid, remaining));
  }

  Future<void> _prefetchNextChapterStart(
    String chapterUuid,
    int remainingPages,
  ) async {
    try {
      final detail =
          (await _downloads.getDownloadedChapterDetail(
            widget.pathWord,
            chapterUuid,
          )) ??
          await _api.manga.getChapterDetail(widget.pathWord, chapterUuid);
      if (!mounted || detail.contents.isEmpty || detail.isDownloaded) return;
      _startPrefetch(
        detail.contents.take(4).toList(),
        priorityBase: remainingPages,
        replaceWindow: false,
      );
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'reader.prefetch_next_chapter',
        ),
      );
    }
  }

  // ── 公共图片组件 ──
  //
  // 为支持连续阅读拼接多章图片，图片构建方法以 (chapter, localIndex) 定位图片，
  // 以 retryKey（非连续时等于 localIndex，连续时为全局索引）作为重试/版本状态键，
  // 避免不同章节的同名索引互相覆盖重试状态。

  void _retryImage(ChapterDetail chapter, int localIndex, int retryKey) {
    // 手动重试是解除「尺寸解析失败」的唯一入口：重新允许请求真实尺寸。
    if (localIndex >= 0 && localIndex < chapter.contents.length) {
      final source = chapter.contents[localIndex];
      _spreadSizeFailures.remove(source);
      _spreadSizePending.remove(source);
    }
    _setState(() {
      _imageRetryCounts.remove(retryKey);
      _imageRetryTokens.remove(retryKey);
      _imageReloadVersions[retryKey] =
          (_imageReloadVersions[retryKey] ?? 0) + 1;
    });
  }

  void _clearImageRetryState(int retryKey) {
    if (!_imageRetryCounts.containsKey(retryKey) &&
        !_imageRetryTokens.containsKey(retryKey)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _setState(() {
        _imageRetryCounts.remove(retryKey);
        _imageRetryTokens.remove(retryKey);
      });
    });
  }

  /// 记录单张图片的原始尺寸，供占位符/错误 Widget 估算高度。
  void _recordImageNaturalSize(String source, Size size) {
    if (size.isEmpty) return;
    _spreadSizeFailures.remove(source);
    _spreadSizePending.remove(source);
    // 宽图判定单独成集：尺寸缓存是 120 条 LRU，长会话里旧图会被淘汰，
    // 若宽图判定也依赖它，跨页编号与配对会在中途漂移。
    // `#right/#left` 是拆分后的半页尺寸，不能拿它反推原图是否宽图。
    if (!source.contains('#right') && !source.contains('#left')) {
      final wasWide = _wideImageSources.contains(source);
      final isWide =
          size.width / size.height >= DoublePageLayout.wideAspectThreshold;
      if (isWide) {
        _wideImageSources.add(source);
      } else {
        _wideImageSources.remove(source);
      }
      if (wasWide != isWide && _user.readerSplitWideSpreads && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _setState(() {});
        });
      }
    }
    // 重新插入可刷新插入序，避免活跃图片被 LRU 误淘汰。
    _imageNaturalSizes.remove(source);
    _imageNaturalSizes[source] = size;
    while (_imageNaturalSizes.length > _ReaderPageState._maxImageNaturalSizes) {
      _imageNaturalSizes.remove(_imageNaturalSizes.keys.first);
    }
  }

  /// 解析并缓存图片原始尺寸，完成后释放 ImageInfo / listener。
  ///
  /// [onResolved] 在拿到尺寸后回调（含尺寸已命中缓存的情况，供调用方清理
  /// pending 登记）。[onFailed] 在解析失败（404 / 断网 / 本地文件缺失）时回调，
  /// 由调用方决定是否重试——不能把失败当成「已解析」再触发一次重建，
  /// 否则失败会形成「重建 → 重新请求 → 再失败」的无界循环。
  void _resolveAndCacheImageSize(
    ImageProvider provider,
    String source, {
    VoidCallback? onResolved,
    VoidCallback? onFailed,
  }) {
    // 尺寸已在缓存里：不再重复解析，但要通知调用方「这次已经拿到尺寸了」，
    // 否则跨页那边预先登记的 pending 键会永远留在集合里，等这条尺寸被 LRU
    // 淘汰后，同一张图就再也不会被请求解析，宽高比一直停在兜底值。
    if (_imageNaturalSizes.containsKey(source)) {
      onResolved?.call();
      return;
    }
    late final ImageStreamListener listener;
    final stream = provider.resolve(ImageConfiguration.empty);
    listener = ImageStreamListener(
      (info, _) {
        stream.removeListener(listener);
        final size = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        info.dispose();
        _recordImageNaturalSize(source, size);
        onResolved?.call();
      },
      onError: (_, _) {
        stream.removeListener(listener);
        onFailed?.call();
      },
    );
    stream.addListener(listener);
  }

  /// 从已加载的图片中统计出最常见的宽高比（频率最高的桶）。
  /// 返回 null 表示尚无数据。
  double? get _typicalImageAspectRatio {
    if (_imageNaturalSizes.isEmpty) return null;
    // 按宽高比分桶（精度 0.01），取出现次数最多的桶的中位数。
    const bucketStep = 0.01;
    final buckets = <int, List<double>>{};
    for (final size in _imageNaturalSizes.values) {
      if (size.width <= 0) continue;
      final ratio = size.height / size.width;
      final bucket = (ratio / bucketStep).round();
      buckets.putIfAbsent(bucket, () => []).add(ratio);
    }
    if (buckets.isEmpty) return null;
    int maxCount = 0;
    int? maxBucket;
    for (final entry in buckets.entries) {
      if (entry.value.length > maxCount) {
        maxCount = entry.value.length;
        maxBucket = entry.key;
      }
    }
    if (maxBucket == null) return null;
    // 返回该桶中所有比例的均值
    final ratios = buckets[maxBucket]!;
    return ratios.fold(0.0, (sum, r) => sum + r) / ratios.length;
  }

  /// 在竖向滚动模式下，为指定图片源返回占位符的预估高度。
  /// 如果该图片自身已有缓存尺寸直接用；否则用当前最常见宽高比估算；
  /// 最后兜底返回屏幕高度 × 1.35（典型竖图比例）。
  double _estimatedPlaceholderHeight(String imageSource, double imageWidth) {
    final cached = _imageNaturalSizes[imageSource];
    if (cached != null && cached.width > 0) {
      return imageWidth * (cached.height / cached.width);
    }
    final typicalRatio = _typicalImageAspectRatio;
    if (typicalRatio != null && typicalRatio > 0) {
      return imageWidth * typicalRatio;
    }
    // 兜底：典型竖图宽高比约 1.35
    return imageWidth * 1.35;
  }

  /// 在横向滚动模式下，为指定图片源返回占位符的预估宽度。
  /// 高度由外层 SizedBox 约束为视口高度 × 横向图片大小（scale），宽度
  /// 无约束——占位符会塌缩成加载指示器的宽度，图片加载完成后宽度突变
  /// 导致页面跳动。预估必须与实际渲染高度同基准（乘上 scale）：scale < 1
  /// 时若仍按整屏高度估算，每个 item 都偏大 (1/scale - 1) 倍，回滑已读
  /// 区时图片加载完成后逐一塌缩，列表会一顿一顿地反向跳动。
  /// 与竖向模式同理：优先用该图缓存尺寸，其次用最常见宽高比估算，
  /// 兜底为渲染高度 ÷ 1.35（典型竖图比例）。
  double _estimatedPlaceholderWidth(String imageSource) {
    final renderedHeight =
        MediaQuery.sizeOf(context).height * _user.reader.horizontalImageScale;
    final cached = _imageNaturalSizes[imageSource];
    if (cached != null && cached.height > 0) {
      return renderedHeight * (cached.width / cached.height);
    }
    final typicalRatio = _typicalImageAspectRatio;
    if (typicalRatio != null && typicalRatio > 0) {
      return renderedHeight / typicalRatio;
    }
    // 兜底：典型竖图宽高比约 1.35
    return renderedHeight / 1.35;
  }

  void _scheduleImageRetry(int retryKey) {
    final attempts = _imageRetryCounts[retryKey] ?? 0;
    final retryLimit = _user.imageRetryCount;
    if (attempts >= retryLimit) return;

    final version = _imageReloadVersions[retryKey] ?? 0;
    final token = '$version-$attempts';
    if (_imageRetryTokens[retryKey] == token) return;
    _imageRetryTokens[retryKey] = token;

    Future<void>.delayed(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      final currentVersion = _imageReloadVersions[retryKey] ?? 0;
      if (currentVersion != version) return;

      _setState(() {
        _imageRetryCounts[retryKey] = attempts + 1;
        _imageRetryTokens.remove(retryKey);
        _imageReloadVersions[retryKey] = currentVersion + 1;
      });
    });
  }

  Future<void> _copyImageUrl(ChapterDetail chapter, int localIndex) async {
    final imageSource = localIndex < chapter.contents.length
        ? chapter.contents[localIndex]
        : null;
    if (imageSource == null || imageSource.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: imageSource));
    if (!mounted) return;
    showToast(
      context,
      chapter.isDownloaded
          ? AppLocalizations.of(context)!.readerImagePathCopied
          : AppLocalizations.of(context)!.readerImageUrlCopied,
    );
  }

  Future<void> _openImageViewer(ChapterDetail chapter, int localIndex) async {
    if (localIndex < 0 || localIndex >= chapter.contents.length) return;

    // 打开图片查看器期间暂停自动滚动，与设置面板/评论面板保持一致
    _pauseAutoScrollForOverlay();
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => ReaderImageViewer(
          imageSource: chapter.contents[localIndex],
          isDownloaded: chapter.isDownloaded,
          cacheManager: _readerImageCacheManager,
          pageNumber: localIndex + 1,
          pageCount: chapter.contents.length,
        ),
      ),
    );
    if (!mounted) return;
    _resumeAutoScrollAfterOverlay();
    _systemUi.setToolbarVisible(_showToolbar);
  }

  Widget _buildReaderImageGesture(
    ChapterDetail chapter,
    int localIndex, {
    int? retryKey,
    bool zoomActive = true,
    bool enablePinchZoom = true,
    bool enableLongPressZoom = true,
    double? verticalImageWidth,
    WideSpreadHalf? splitHalfOverride,
  }) {
    final key = retryKey ?? localIndex;
    Widget image = _buildImage(
      chapter,
      localIndex,
      retryKey: key,
      verticalImageWidth: verticalImageWidth,
      splitHalfOverride: splitHalfOverride,
    );
    if (_isPageMode && enablePinchZoom) {
      // 双击进查看器的手势在缩放层外，不受缩放影响。
      image = _buildPageZoomSurface(
        identity: (chapter.uuid, localIndex),
        active: zoomActive,
        contentBounds: (size) =>
            _desktopSinglePageBounds(size, chapter.contents[localIndex]),
        child: image,
      );
    }
    final imageGesture = _ReaderImageGesture(
      key: ValueKey('reader-image-${chapter.uuid}-$localIndex'),
      onSingleTap: _isPageMode
          ? _handlePageModeTapAt
          : _handleReadingSurfaceTap,
      onDoubleTap: () => _openImageViewer(chapter, localIndex),
      child: image,
    );
    if (!enableLongPressZoom ||
        readerLongPressZoomTargetForMode(isPageMode: _isPageMode) !=
            ReaderLongPressZoomTarget.page) {
      return imageGesture;
    }
    return _buildLongPressZoomSurface(
      imageGesture,
      active: zoomActive && !_pageImageZoomed,
    );
  }

  String _wideSplitKey(ChapterDetail chapter, int index) =>
      '${chapter.uuid}::$index';

  /// 当前页是否属于“双页跨页图拆成单页显示”模式。
  bool _isWideSplitPage(ChapterDetail chapter, int index) {
    if (!_isPageMode ||
        _isDoublePageMode ||
        !_user.readerSplitWideSpreads ||
        index < 0 ||
        index >= chapter.contents.length) {
      return false;
    }
    return _wideImageSources.contains(chapter.contents[index]);
  }

  WideSpreadHalf? _splitHalfFor(ChapterDetail chapter, int index) {
    if (!_isWideSplitPage(chapter, index)) return null;
    final half = _wideSplitHalfState[_wideSplitKey(chapter, index)] ?? 0;
    return half == 1 ? WideSpreadHalf.left : WideSpreadHalf.right;
  }

  /// 当前宽图页面需要由手动拖动/点击翻页，而不是让 PageView 直接滑走，
  /// 以便先在右半、左半之间切换后再进入下一张图。
  bool get _splitWideTurnManual {
    if (!_isPageMode ||
        _isDoublePageMode ||
        !_user.readerSplitWideSpreads ||
        _chain.isEmpty ||
        _chainIndex < 0 ||
        _chainIndex >= _chain.length) {
      return false;
    }
    return _isWideSplitPage(_chain[_chainIndex], _currentPage - 1);
  }

  ImageProvider<Object> _wrapAutoCropProvider(
    ImageProvider<Object> provider,
    String imageSource, {
    required Size viewport,
    required MangaCropViewportMode mode,
    int reloadVersion = 0,
  }) {
    var result = provider;
    final key =
        '$imageSource|$reloadVersion|${_user.readerUpscaleEnabled ? 1 : 0}|'
        '${viewport.width.round()}x${viewport.height.round()}|${mode.name}';
    if (_user.readerAutoCropMargins) {
      result = AutoCropImageProvider(
        inner: result,
        analysisKey: key,
        viewportSize: viewport,
        mode: mode,
      );
    }
    return HighQualityResizeImageProvider(
      inner: result,
      analysisKey: key,
      viewportSize: viewport,
      mode: mode,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
  }

  bool _isSplitScrollWide(String imageSource) =>
      !_isPageMode &&
      !_isHorizontalScrollMode &&
      _user.readerSplitWideSpreads &&
      _wideImageSources.contains(imageSource);

  ImageProvider<Object> _splitHalfDisplayProvider({
    required ImageProvider<Object> baseProvider,
    required String imageSource,
    required WideSpreadHalf half,
    required int reloadVersion,
    required Size viewport,
    required MangaCropViewportMode mode,
  }) {
    final sizeSource = '$imageSource#${half.name}';
    final halfProvider = WideHalfImageProvider(
      inner: baseProvider,
      half: half,
      analysisKey:
          '$imageSource|$reloadVersion|'
          '${_user.readerUpscaleEnabled ? 1 : 0}|${half.name}',
    );
    return _wrapAutoCropProvider(
      halfProvider,
      sizeSource,
      viewport: viewport,
      mode: mode,
      reloadVersion: reloadVersion,
    );
  }

  Widget _buildScrollSplitHalf({
    required ImageProvider<Object> provider,
    required String sizeSource,
    required double placeholderHeight,
    required bool isLocal,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Image(
      image: provider,
      fit: BoxFit.fitWidth,
      filterQuality: FilterQuality.high,
      width: double.infinity,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (frame == 0 && !_imageNaturalSizes.containsKey(sizeSource)) {
          _resolveAndCacheImageSize(provider, sizeSource);
        }
        if (frame == null) {
          return Container(
            width: double.infinity,
            height: placeholderHeight,
            color: ReaderChrome.surface,
          );
        }
        return child;
      },
      errorBuilder: (_, _, _) => Container(
        width: double.infinity,
        height: placeholderHeight,
        color: cs.surfaceContainerHighest.withValues(alpha: 0.3),
        child: Center(
          child: Icon(Icons.broken_image, color: cs.onSurfaceVariant, size: 40),
        ),
      ),
    );
  }

  Widget _buildImage(
    ChapterDetail chapter,
    int localIndex, {
    required int retryKey,
    double? verticalImageWidth,
    WideSpreadHalf? splitHalfOverride,
  }) {
    final cs = Theme.of(context).colorScheme;
    final key = retryKey;
    final imageSource = chapter.contents[localIndex];
    final splitHalf =
        splitHalfOverride ??
        (_isWideSplitPage(chapter, localIndex)
            ? _splitHalfFor(chapter, localIndex)
            : null);
    final splitScrollWide = _isSplitScrollWide(imageSource);
    final sizeSource = splitHalf == null
        ? imageSource
        : '$imageSource#${splitHalf.name}';
    final useFullViewport = _isPageMode || _isHorizontalScrollMode;
    final imageFit = _isHorizontalScrollMode
        ? BoxFit.fitHeight
        : (useFullViewport ? BoxFit.contain : BoxFit.fitWidth);
    final screenSize = MediaQuery.sizeOf(context);
    final VoidCallback? onSizeResolved = _isDoublePageMode
        ? _scheduleSpreadSizeRebuild
        : _isPageMode && AppPlatform.supportsDesktopReaderInput
        ? _scheduleDesktopPageBoundsRebuild
        : null;
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    final doublePageHalf =
        _isDoublePageMode && !_wideImageSources.contains(imageSource);
    final Size resizeViewport;
    final MangaCropViewportMode resizeMode;
    if (_isHorizontalScrollMode) {
      resizeViewport = Size(
        screenSize.width,
        screenSize.height * _user.reader.horizontalImageScale,
      );
      resizeMode = MangaCropViewportMode.fitHeight;
    } else if (!_isPageMode) {
      resizeViewport = Size(
        verticalImageWidth ?? screenSize.width,
        screenSize.height,
      );
      resizeMode = MangaCropViewportMode.fitWidth;
    } else {
      resizeViewport = doublePageHalf
          ? Size(screenSize.width / 2, screenSize.height)
          : screenSize;
      resizeMode = MangaCropViewportMode.contain;
    }
    const maxDecodeDim = 4096;
    final splitDecodeFactor = (splitHalf != null || splitScrollWide) ? 2 : 1;
    final int cacheWidth;
    final int? cacheHeight;
    if (_isHorizontalScrollMode) {
      cacheWidth = 1;
      cacheHeight = math.min(
        maxDecodeDim,
        math.max(
          1,
          (screenSize.height *
                  _user.reader.horizontalImageScale *
                  devicePixelRatio *
                  4 *
                  splitDecodeFactor)
              .round(),
        ),
      );
    } else {
      cacheHeight = null;
      final logicalWidth = resizeViewport.width;
      // 统一解码为约 4 倍视口像素尺寸（上限 4096），再由
      // HighQualityResizeImageProvider 用面积平均缩到实际显示尺寸；放大采样
      // 是为了让宽幅双页等大图尽量按原尺寸解码，避免 Flutter 引擎按 2 倍
      // 目标低质量预缩放产生摩尔纹，同时不依赖解码后的自然尺寸，避免窗口
      // 变化或尺寸回调后重复解码。
      final clampedWidth = logicalWidth.clamp(1.0, screenSize.width);
      cacheWidth = math.min(
        maxDecodeDim,
        math.max(
          1,
          (clampedWidth * devicePixelRatio * 4 * splitDecodeFactor).round(),
        ),
      );
    }

    // 竖向滚动模式下，占位符使用预估高度以防页面跳动；翻页模式占满
    // viewport 不需要估算。横向滚动模式高度虽由外层 SizedBox 约束，
    // 但宽度无约束，占位符会塌缩成加载指示器的宽度，图片加载完成后
    // 宽度突变导致页面跳动，因此需要预估宽度。
    final basePlaceholderH = !useFullViewport
        ? _estimatedPlaceholderHeight(
            imageSource,
            verticalImageWidth ?? screenSize.width,
          )
        : null;
    final estimatedPlaceholderH = basePlaceholderH == null
        ? null
        : basePlaceholderH * (splitScrollWide ? 4 : 1);
    final halfPlaceholderH = estimatedPlaceholderH == null
        ? 400.0
        : estimatedPlaceholderH / 2;
    final estimatedPlaceholderW = _isHorizontalScrollMode
        ? _estimatedPlaceholderWidth(imageSource)
        : null;

    Widget image;

    if (chapter.isDownloaded) {
      _clearImageRetryState(key);
      final rawLocalProvider = localReaderImageProvider(
        imageSource,
        upscale: _user.readerUpscaleEnabled,
      );
      final baseLocalProvider = ResizeImage.resizeIfNeeded(
        _isHorizontalScrollMode ? null : cacheWidth,
        cacheHeight,
        rawLocalProvider,
      );
      if (splitScrollWide) {
        final reloadVersion = _imageReloadVersions[key] ?? 0;
        final rightProvider = _splitHalfDisplayProvider(
          baseProvider: baseLocalProvider,
          imageSource: imageSource,
          half: WideSpreadHalf.right,
          reloadVersion: reloadVersion,
          viewport: resizeViewport,
          mode: resizeMode,
        );
        final leftProvider = _splitHalfDisplayProvider(
          baseProvider: baseLocalProvider,
          imageSource: imageSource,
          half: WideSpreadHalf.left,
          reloadVersion: reloadVersion,
          viewport: resizeViewport,
          mode: resizeMode,
        );
        image = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildScrollSplitHalf(
              provider: rightProvider,
              sizeSource: '$imageSource#right',
              placeholderHeight: halfPlaceholderH,
              isLocal: true,
            ),
            _buildScrollSplitHalf(
              provider: leftProvider,
              sizeSource: '$imageSource#left',
              placeholderHeight: halfPlaceholderH,
              isLocal: true,
            ),
          ],
        );
      } else {
        final displayBase = splitHalf == null
            ? baseLocalProvider
            : WideHalfImageProvider(
                inner: baseLocalProvider,
                half: splitHalf,
                analysisKey:
                    '$imageSource|${_imageReloadVersions[key] ?? 0}|'
                    '${_user.readerUpscaleEnabled ? 1 : 0}|${splitHalf.name}',
              );
        final localProvider = _wrapAutoCropProvider(
          displayBase,
          sizeSource,
          viewport: resizeViewport,
          mode: resizeMode,
          reloadVersion: _imageReloadVersions[key] ?? 0,
        );
        image = Image(
          image: localProvider,
          fit: imageFit,
          filterQuality: FilterQuality.high,
          width: _isHorizontalScrollMode ? null : double.infinity,
          height: useFullViewport ? double.infinity : null,
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
            // 图片首帧渲染后，异步解析原始尺寸并缓存。
            if (frame == 0 && !_imageNaturalSizes.containsKey(sizeSource)) {
              _resolveAndCacheImageSize(
                localProvider,
                sizeSource,
                onResolved: onSizeResolved,
              );
            }
            // 解码是异步的：首帧前本地图片尺寸为 0，而 0 尺寸 item 不会
            // 消耗列表的缓存预算，整章 item 会被一次性构建并解码，滚动位置的
            // 估算随之失真，快速滑动时被连续修正推到远超手势距离的页码。
            // 与网络图占位同理，首帧前用预估尺寸占位。
            if (frame == null) {
              return Container(
                width: _isHorizontalScrollMode
                    ? estimatedPlaceholderW
                    : double.infinity,
                height: useFullViewport
                    ? double.infinity
                    : (estimatedPlaceholderH ?? 400),
                // 与背景同色即视觉隐形；保留 ColoredBox 是为了让加载区域
                // 维持点击热区（透明时点击会穿透到列表手势）。
                color: ReaderChrome.surface,
              );
            }
            return child;
          },
          errorBuilder: (_, _, _) => Container(
            width: estimatedPlaceholderW,
            height: estimatedPlaceholderH ?? 400,
            color: cs.surfaceContainerHighest.withValues(alpha: 0.3),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.broken_image,
                    color: cs.onSurfaceVariant,
                    size: 48,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    AppLocalizations.of(context)!.readerLocalImageMissing,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  FilledButton.tonalIcon(
                    onPressed: () => _copyImageUrl(chapter, localIndex),
                    icon: const Icon(Icons.copy_all_outlined, size: 18),
                    label: Text(
                      AppLocalizations.of(context)!.readerCopyImagePath,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }
    } else {
      image = CachedNetworkImage(
        key: ValueKey(
          '${chapter.uuid}-$localIndex-${_imageReloadVersions[key] ?? 0}',
        ),
        imageUrl: imageSource,
        cacheManager: _readerImageCacheManager,
        fit: imageFit,
        memCacheWidth: _isHorizontalScrollMode ? null : cacheWidth,
        memCacheHeight: cacheHeight,
        width: _isHorizontalScrollMode ? null : double.infinity,
        height: useFullViewport ? double.infinity : null,
        // 交叉淡出期间 octo_image 会把真图居中叠在占位区域上，占位尺寸
        // 估算偏大时已读侧留缝、淡出结束尺寸骤变引发跳动。过渡缩短到
        // 250ms 减少灰罩停留，并配合过渡撑块让真图贴住已读侧边缘，
        // 尺寸纠正只落在未读侧（见 _imageRevealAlignment）。
        fadeInDuration: _ReaderPageState._imageTransitionDuration,
        fadeOutDuration: _ReaderPageState._imageTransitionDuration,
        imageBuilder: (_, imageProvider) {
          _clearImageRetryState(key);
          final reloadVersion = _imageReloadVersions[key] ?? 0;
          // imageBuilder 回调拿到的是未缩放的原始 CachedNetworkImageProvider；
          // 这里主动按目标显示尺寸解码，与 OctoImage 的缩放 provider 共用缓存，
          // 避免整张原图被解码成超大纹理后在 GPU 上强行缩放。
          final resizedNetworkProvider = ResizeImage.resizeIfNeeded(
            _isHorizontalScrollMode ? null : cacheWidth,
            cacheHeight,
            imageProvider,
          );
          if (splitScrollWide) {
            final rightProvider = _splitHalfDisplayProvider(
              baseProvider: resizedNetworkProvider,
              imageSource: imageSource,
              half: WideSpreadHalf.right,
              reloadVersion: reloadVersion,
              viewport: resizeViewport,
              mode: resizeMode,
            );
            final leftProvider = _splitHalfDisplayProvider(
              baseProvider: resizedNetworkProvider,
              imageSource: imageSource,
              half: WideSpreadHalf.left,
              reloadVersion: reloadVersion,
              viewport: resizeViewport,
              mode: resizeMode,
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildScrollSplitHalf(
                  provider: rightProvider,
                  sizeSource: '$imageSource#right',
                  placeholderHeight: halfPlaceholderH,
                  isLocal: false,
                ),
                _buildScrollSplitHalf(
                  provider: leftProvider,
                  sizeSource: '$imageSource#left',
                  placeholderHeight: halfPlaceholderH,
                  isLocal: false,
                ),
              ],
            );
          }
          final displayBase = splitHalf == null
              ? resizedNetworkProvider
              : WideHalfImageProvider(
                  inner: resizedNetworkProvider,
                  half: splitHalf,
                  analysisKey:
                      '$imageSource|$reloadVersion|'
                      '${_user.readerUpscaleEnabled ? 1 : 0}|${splitHalf.name}',
                );
          final displayProvider = _wrapAutoCropProvider(
            displayBase,
            sizeSource,
            viewport: resizeViewport,
            mode: resizeMode,
            reloadVersion: reloadVersion,
          );
          // 图片加载成功后，异步解析其原始尺寸并缓存。
          // 双页模式下若此前尺寸解析失败（如首轮网络抖动），自动重试成功后
          // 补一次重排，避免宽高比和宽图分组停留在兜底值。
          if (!_imageNaturalSizes.containsKey(sizeSource)) {
            _resolveAndCacheImageSize(
              displayProvider,
              sizeSource,
              onResolved: onSizeResolved,
            );
          }
          final loadedImage = Image(
            image: displayProvider,
            fit: imageFit,
            filterQuality: FilterQuality.high,
            width: _isHorizontalScrollMode ? null : double.infinity,
            height: useFullViewport ? double.infinity : null,
            frameBuilder: _user.readerAutoCropMargins
                ? (context, child, frame, wasSynchronouslyLoaded) {
                    if (wasSynchronouslyLoaded || frame != null) return child;
                    // 自动裁边需要额外检测与裁剪时间，期间保持占位避免闪空。
                    return Container(
                      width: estimatedPlaceholderW,
                      height: useFullViewport
                          ? double.infinity
                          : estimatedPlaceholderH,
                      color: ReaderChrome.surface,
                    );
                  }
                : null,
          );
          // 翻页模式图片占满视口、尺寸恒定，无需过渡撑块。
          if (estimatedPlaceholderW == null && estimatedPlaceholderH == null) {
            return loadedImage;
          }
          return ImageRevealHold(
            alignment: _imageRevealAlignment,
            holdWidth: estimatedPlaceholderW,
            holdHeight: estimatedPlaceholderH,
            holdDuration: _ReaderPageState._imageTransitionDuration,
            child: loadedImage,
          );
        },
        placeholder: (_, _) => Container(
          width: estimatedPlaceholderW,
          height: estimatedPlaceholderH ?? 400,
          // 与背景同色即视觉隐形；保留 ColoredBox 是为了让加载区域
          // 维持点击热区（透明时点击会穿透到列表手势）。
          color: ReaderChrome.surface,
          child: const Center(child: ExpressiveLoadingIndicator()),
        ),
        errorWidget: (_, _, error) {
          final attempts = _imageRetryCounts[key] ?? 0;
          final retryLimit = _user.imageRetryCount;
          final canAutoRetry = attempts < retryLimit;
          if (canAutoRetry) {
            _scheduleImageRetry(key);
          }
          final pageLabel = '${chapter.name} · ${localIndex + 1}';
          final failedLabel =
              '${AppLocalizations.of(context)!.loadingFailed}：'
              '${NetworkError.message(error)}\n$pageLabel';

          return Container(
            width: estimatedPlaceholderW,
            height: estimatedPlaceholderH ?? 400,
            color: cs.surfaceContainerHighest.withValues(alpha: 0.3),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.broken_image,
                    color: cs.onSurfaceVariant,
                    size: 48,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    canAutoRetry
                        ? AppLocalizations.of(
                            context,
                          )!.readerImageRetrying(attempts + 1, retryLimit)
                        : failedLabel,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                  ),
                  if (!canAutoRetry) ...[
                    const SizedBox(height: AppSpacing.md),
                    FilledButton.tonalIcon(
                      onPressed: () => _retryImage(chapter, localIndex, key),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: Text(
                        AppLocalizations.of(context)!.readerReloadImage,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    FilledButton.tonalIcon(
                      onPressed: () => _copyImageUrl(chapter, localIndex),
                      icon: const Icon(Icons.copy_all_outlined, size: 18),
                      label: Text(
                        AppLocalizations.of(context)!.readerCopyImageUrl,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      );
    }
    // 深色模式亮度遮罩
    if (_isDarkMode && _user.readerDimming > 0) {
      image = Stack(
        children: [
          image,
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                color: ReaderChrome.dimOverlay(_user.readerDimming),
              ),
            ),
          ),
        ],
      );
    }
    return image;
  }
}
