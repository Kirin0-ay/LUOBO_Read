part of '../reader_page.dart';

extension _ReaderImageBuilder on _ReaderPageState {
  Widget _buildReaderImageGesture(
    ChapterDetail chapter,
    int localIndex, {
    int? retryKey,
    bool zoomActive = true,
    bool enablePinchZoom = true,
    bool enableLongPressZoom = true,
    double? verticalImageWidth,
    WideSpreadHalf? splitHalfOverride,
    AlignmentGeometry imageAlignment = Alignment.center,
  }) {
    final key = retryKey ?? localIndex;
    Widget image = _buildImage(
      chapter,
      localIndex,
      retryKey: key,
      verticalImageWidth: verticalImageWidth,
      splitHalfOverride: splitHalfOverride,
      imageAlignment: imageAlignment,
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
        '${_user.readerRemoveWatermark ? 1 : 0}|'
        '${_user.readerAutoCropMargins ? 1 : 0}|'
        '${viewport.width.round()}x${viewport.height.round()}|${mode.name}';
    if (_user.readerRemoveWatermark) {
      result = WatermarkRemovalImageProvider(
        inner: result,
        analysisKey:
            '$imageSource|$reloadVersion|${_user.readerUpscaleEnabled ? 1 : 0}',
      );
    }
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
      gaplessPlayback: true,
      width: double.infinity,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (frame == 0 && !_imageNaturalSizes.containsKey(sizeSource)) {
          _resolveAndCacheImageSize(provider, sizeSource);
        }
        if (frame == null) {
          return Container(
            width: double.infinity,
            height: placeholderHeight,
            color: ReaderChrome.of(context).placeholderFill,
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
    AlignmentGeometry imageAlignment = Alignment.center,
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
    final maxDecodeDim = _maxDecodeDim;
    final oversample = _decodeOversampleFactor;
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
                  oversample *
                  splitDecodeFactor)
              .round(),
        ),
      );
    } else {
      cacheHeight = null;
      final logicalWidth = resizeViewport.width;
      // 桌面端解码为 4 倍视口像素（上限 4096），手机端降为 2 倍（上限 2400），
      // 再由 HighQualityResizeImageProvider 用面积平均缩到实际显示尺寸，
      // 既抑制摩尔纹又避免手机端超大纹理解码卡顿。
      final clampedWidth = logicalWidth.clamp(1.0, screenSize.width);
      cacheWidth = math.min(
        maxDecodeDim,
        math.max(
          1,
          (clampedWidth * devicePixelRatio * oversample * splitDecodeFactor)
              .round(),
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
        final reloadVersion = _imageReloadVersions[key] ?? 0;
        final localProvider = _wrapAutoCropProvider(
          displayBase,
          sizeSource,
          viewport: resizeViewport,
          mode: resizeMode,
          reloadVersion: reloadVersion,
        );
        ImageProvider<Object>? progressiveFallbackProvider;
        if (_user.readerUpscaleEnabled &&
            RemoteComicSource.isRemote(imageSource)) {
          final rawFallback = localReaderImageProvider(
            imageSource,
            upscale: false,
          );
          final resizedFallback = ResizeImage.resizeIfNeeded(
            _isHorizontalScrollMode ? null : cacheWidth,
            cacheHeight,
            rawFallback,
          );
          final fallbackBase = splitHalf == null
              ? resizedFallback
              : WideHalfImageProvider(
                  inner: resizedFallback,
                  half: splitHalf,
                  analysisKey:
                      '$imageSource|$reloadVersion|0|${splitHalf.name}',
                );
          progressiveFallbackProvider = _wrapAutoCropProvider(
            fallbackBase,
            sizeSource,
            viewport: resizeViewport,
            mode: resizeMode,
            reloadVersion: reloadVersion,
          );
        }
        final localImageWidget = Image(
          key: ValueKey('local-${chapter.uuid}-$localIndex-$reloadVersion'),
          image: localProvider,
          fit: imageFit,
          alignment: imageAlignment,
          filterQuality: FilterQuality.high,
          gaplessPlayback: true,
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
                color: ReaderChrome.of(context).placeholderFill,
              );
            }
            return child;
          },
          errorBuilder: (_, error, _) {
            final l10n = AppLocalizations.of(context)!;
            final isRemote = RemoteComicSource.isRemote(imageSource);
            final errorText = isRemote
                ? '${l10n.loadingFailed}：${NetworkError.message(error, l10n: l10n)}'
                : l10n.readerLocalImageMissing;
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
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                      ),
                      child: Text(
                        errorText,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    FilledButton.tonalIcon(
                      onPressed: () => _retryImage(chapter, localIndex, key),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: Text(l10n.readerReloadImage),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    FilledButton.tonalIcon(
                      onPressed: () => _copyImageUrl(chapter, localIndex),
                      icon: const Icon(Icons.copy_all_outlined, size: 18),
                      label: Text(
                        isRemote
                            ? l10n.readerCopyImageUrl
                            : l10n.readerCopyImagePath,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
        image = progressiveFallbackProvider == null
            ? localImageWidget
            : _ProgressiveUpscaleImage(
                key: ValueKey(
                  'prog-${chapter.uuid}-$localIndex-$reloadVersion',
                ),
                upscaledProvider: localProvider,
                fallbackProvider: progressiveFallbackProvider,
                fit: imageFit,
                width: _isHorizontalScrollMode ? null : double.infinity,
                height: useFullViewport ? double.infinity : null,
                child: localImageWidget,
              );
      }
    } else {
      final reloadVersion = _imageReloadVersions[key] ?? 0;
      final rawNetworkProvider = CachedNetworkImageProvider(
        imageSource,
        cacheManager: _readerImageCacheManager,
      );
      final resizedNetworkProvider = ResizeImage.resizeIfNeeded(
        _isHorizontalScrollMode ? null : cacheWidth,
        cacheHeight,
        rawNetworkProvider,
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
        image = Column(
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
      } else {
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
        final loadedImage = Image(
          key: ValueKey(
            'online-${chapter.uuid}-$localIndex-$reloadVersion-'
            '${_user.readerAutoCropMargins ? 1 : 0}-'
            '${_user.readerRemoveWatermark ? 1 : 0}-'
            '${_user.readerUpscaleEnabled ? 1 : 0}',
          ),
          image: displayProvider,
          fit: imageFit,
          alignment: imageAlignment,
          filterQuality: FilterQuality.high,
          gaplessPlayback: true,
          width: _isHorizontalScrollMode ? null : double.infinity,
          height: useFullViewport ? double.infinity : null,
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
            if (wasSynchronouslyLoaded || frame != null) {
              _clearImageRetryState(key);
              if ((wasSynchronouslyLoaded || frame == 0) &&
                  !_imageNaturalSizes.containsKey(sizeSource)) {
                _resolveAndCacheImageSize(
                  displayProvider,
                  sizeSource,
                  onResolved: onSizeResolved,
                );
              }
              return child;
            }
            return Container(
              width: _isHorizontalScrollMode
                  ? estimatedPlaceholderW
                  : double.infinity,
              height: useFullViewport
                  ? double.infinity
                  : (estimatedPlaceholderH ?? 400),
              // 与背景同色即视觉隐形；保留 ColoredBox 是为了让加载区域
              // 维持点击热区（透明时点击会穿透到列表手势）。
              color: ReaderChrome.of(context).placeholderFill,
              child: const Center(child: ExpressiveLoadingIndicator()),
            );
          },
          errorBuilder: (_, error, _) {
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
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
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
        // 翻页模式图片占满视口、尺寸恒定，无需过渡撑块。
        if (estimatedPlaceholderW == null && estimatedPlaceholderH == null) {
          image = loadedImage;
        } else {
          image = ImageRevealHold(
            alignment: _imageRevealAlignment,
            holdWidth: estimatedPlaceholderW,
            holdHeight: estimatedPlaceholderH,
            holdDuration: _ReaderPageState._imageTransitionDuration,
            child: loadedImage,
          );
        }
      }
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

class _ProgressiveUpscaleImage extends StatefulWidget {
  const _ProgressiveUpscaleImage({
    super.key,
    required this.upscaledProvider,
    required this.fallbackProvider,
    required this.fit,
    required this.width,
    required this.height,
    required this.child,
  });

  final ImageProvider<Object> upscaledProvider;
  final ImageProvider<Object> fallbackProvider;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget child;

  @override
  State<_ProgressiveUpscaleImage> createState() =>
      _ProgressiveUpscaleImageState();
}

class _ProgressiveUpscaleImageState extends State<_ProgressiveUpscaleImage> {
  static const Duration _fallbackDelay = Duration(milliseconds: 180);

  ImageStream? _stream;
  ImageStreamListener? _listener;
  Timer? _fallbackTimer;
  bool _upscaledReady = false;
  bool _showFallback = false;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant _ProgressiveUpscaleImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.upscaledProvider != widget.upscaledProvider) {
      _unsubscribe();
      _upscaledReady = false;
      _showFallback = false;
      _subscribe();
    }
  }

  void _subscribe() {
    final stream = widget.upscaledProvider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (info, synchronousCall) {
        _fallbackTimer?.cancel();
        _fallbackTimer = null;
        if (_upscaledReady) return;
        if (synchronousCall) {
          _upscaledReady = true;
          _showFallback = false;
        } else if (mounted) {
          setState(() {
            _upscaledReady = true;
            _showFallback = false;
          });
        }
      },
      onError: (_, _) {
        _fallbackTimer?.cancel();
        _fallbackTimer = null;
      },
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
    if (!_upscaledReady) {
      _fallbackTimer = Timer(_fallbackDelay, () {
        _fallbackTimer = null;
        if (!mounted || _upscaledReady) return;
        setState(() => _showFallback = true);
      });
    }
  }

  void _unsubscribe() {
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
    final stream = _stream;
    final listener = _listener;
    if (stream != null && listener != null) {
      stream.removeListener(listener);
    }
    _stream = null;
    _listener = null;
  }

  @override
  void dispose() {
    _unsubscribe();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_showFallback || _upscaledReady) return widget.child;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Image(
          image: widget.fallbackProvider,
          fit: widget.fit,
          filterQuality: FilterQuality.high,
          gaplessPlayback: true,
          width: widget.width,
          height: widget.height,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
        widget.child,
      ],
    );
  }
}
