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
  static const int _onlinePrefetchLookahead = 6;

  bool get _isMobilePlatform => AppPlatform.isAndroid || AppPlatform.isIOS;

  /// 手机端降为 2x 超采样（上限 2400px），桌面端保持 4x（上限 4096px），
  /// 兼顾抗摩尔纹清晰度与手机端解码速度/内存占用。
  int get _decodeOversampleFactor => _isMobilePlatform ? 2 : 4;

  int get _maxDecodeDim => _isMobilePlatform ? 2400 : 4096;

  /// 按与实际展示一致的 ResizeImage + 去水印/裁边/高质量缩放链路预热在线图片，
  /// 翻页时直接同步命中 ImageCache 避免二次解码白屏。
  Future<void> _precacheOnlinePage(
    String url, {
    Map<String, String>? headers,
    VoidCallback? onError,
  }) async {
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
    final networkProvider = CachedNetworkImageProvider(
      url,
      cacheManager: _readerImageCacheManager,
      headers: headers,
    );
    final resized = ResizeImage.resizeIfNeeded(
      cacheWidth,
      cacheHeight,
      networkProvider,
    );
    final provider = _wrapAutoCropProvider(
      resized,
      url,
      viewport: viewport,
      mode: mode,
    );
    await precacheImage(provider, context, onError: (_, _) => onError?.call());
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

  void _startPrefetch(
    List<String> urls, {
    int priorityBase = 0,
    bool replaceWindow = true,
  }) {
    if (urls.isEmpty) return;
    final throttledUpscale = _user.readerUpscaleEnabled;
    if (throttledUpscale) {
      _prefetchQueue.addWindow(
        urls,
        priorityBase: priorityBase,
        replaceWindow: replaceWindow,
      );
      // 150ms 快翻防抖：连续跳过多页时只向电脑下发停驻页的预取窗口，
      // 避免把已跳过的中间页塞进 GPU 队列；桌面端走本机 18765 或进程内引擎时
      // 同样走限流队列，避免一口气并发 6 页把 GPU 队列堵死。
      _onlinePrefetchDebounceTimer?.cancel();
      _onlinePrefetchDebounceTimer = Timer(
        const Duration(milliseconds: 150),
        () {
          _onlinePrefetchDebounceTimer = null;
          if (!mounted) return;
          if (_user.hasReaderUpscaleServerAddress) {
            final snapshot = _prefetchQueue.desiredUrls();
            if (snapshot.isNotEmpty) {
              unawaited(UpscaleService.prefetchUrls(snapshot));
            }
          }
          _pumpRemotePrefetch();
        },
      );
      return;
    }
    for (final url in urls) {
      unawaited(_precacheOnlinePage(url));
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
      await _precacheOnlinePage(
        task.url,
        headers: const {'X-Upscale-Prefetch': '1'},
        onError: () => failed = true,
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
    for (var d = 1; d <= _onlinePrefetchLookahead; d++) {
      final i = centerIndex + d;
      if (i >= count) break;
      urls.add(_detail!.contents[i]);
    }
    _startPrefetch(urls);
  }

  /// 连续阅读预加载：顺序收集后续 6 页（跨章不取前页）交给电脑或本地全链路预取。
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
    for (var d = 1; d <= _onlinePrefetchLookahead; d++) {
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
      if (chapter.isDownloaded) {
        final rawProvider = localReaderImageProvider(
          source,
          upscale: _user.readerUpscaleEnabled,
        );
        unawaited(rawProvider.evict());
      } else {
        unawaited(
          CachedNetworkImageProvider(
            source,
            cacheManager: _readerImageCacheManager,
          ).evict(),
        );
      }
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
      if (wasWide != isWide && mounted) {
        if (_user.readerSplitWideSpreads) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _setState(() {});
          });
        }
        if (_isDoublePageMode &&
            _user.readerDoublePageCoverMode == DoublePageCoverMode.auto) {
          _onWideImageSetChangedForSource(source);
        }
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
    final needSample = _shouldSampleDoublePageEdge(source);
    if (_imageNaturalSizes.containsKey(source) && !needSample) {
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
        if (_shouldSampleDoublePageEdge(source)) {
          _sampleDoublePageEdgeFromImage(info.image, source);
        }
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
}
