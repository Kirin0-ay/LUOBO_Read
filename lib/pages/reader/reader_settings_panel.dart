part of '../reader_page.dart';

class _ReaderSettingsPanel extends StatefulWidget {
  final VoidCallback onChanged;
  final VoidCallback onAutoScrollVisibilityChanged;
  final ValueListenable<int> desktopSizeRevision;
  final int? Function(ReaderDesktopImageSize) desktopImageSize;
  final void Function(ReaderDesktopImageSize, int?) onDesktopSizePreview;
  final Future<void> Function(ReaderDesktopImageSize) onDesktopSizeSave;
  final bool isDesktopPanel;

  const _ReaderSettingsPanel({
    required this.onChanged,
    required this.onAutoScrollVisibilityChanged,
    required this.desktopSizeRevision,
    required this.desktopImageSize,
    required this.onDesktopSizePreview,
    required this.onDesktopSizeSave,
    this.isDesktopPanel = false,
  });

  @override
  State<_ReaderSettingsPanel> createState() => _ReaderSettingsPanelState();
}

class _ReaderSettingsPanelState extends State<_ReaderSettingsPanel> {
  final _user = UserManager();
  final _stats = ImageLoadStats();
  late final TextEditingController _upscaleLanController;
  late final TextEditingController _upscaleRemoteController;
  bool _isDraggingBrightness = false;
  bool _autoScrollExpanded = false;
  bool _zoomExpanded = false;
  bool _checkingUpscaleEndpoint = false;

  @override
  void initState() {
    super.initState();
    _stats.addListener(_onStatsChanged);
    _upscaleLanController = TextEditingController(
      text: _user.readerUpscaleServerLanUrl,
    );
    _upscaleRemoteController = TextEditingController(
      text: _user.readerUpscaleServerRemoteUrl,
    );
    UpscaleService.syncEndpointConfig();
    UpscaleService.endpointSwitcher.addListener(_onEndpointChanged);
    unawaited(_refreshUpscaleEndpoint());
  }

  @override
  void dispose() {
    _stats.removeListener(_onStatsChanged);
    UpscaleService.endpointSwitcher.removeListener(_onEndpointChanged);
    _upscaleLanController.dispose();
    _upscaleRemoteController.dispose();
    super.dispose();
  }

  void _onStatsChanged() {
    if (mounted) setState(() {});
  }

  void _onEndpointChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshUpscaleEndpoint({bool force = false}) async {
    if (!_user.hasReaderUpscaleServerAddress) return;
    await UpscaleService.resolveEndpoint(force: force);
    if (mounted) setState(() {});
  }

  Future<void> _detectUpscaleEndpoint() async {
    if (_checkingUpscaleEndpoint) return;
    setState(() => _checkingUpscaleEndpoint = true);
    try {
      await UpscaleService.refreshEndpoint();
      if (_user.hasReaderUpscaleServerAddress) {
        await UpscaleService.resolveEndpoint();
      }
    } finally {
      if (mounted) setState(() => _checkingUpscaleEndpoint = false);
    }
  }

  void _saveUpscaleEndpoints() {
    _user.setReaderUpscaleServerLanUrl(_upscaleLanController.text.trim());
    _user.setReaderUpscaleServerRemoteUrl(_upscaleRemoteController.text.trim());
    UpscaleService.syncEndpointConfig();
    setState(() {});
    unawaited(_refreshUpscaleEndpoint(force: true));
  }

  String _upscaleModeLabel(AppLocalizations l10n) {
    switch (UpscaleService.endpointSwitcher.mode) {
      case EndpointMode.lan:
        return l10n.readerUpscaleModeLan;
      case EndpointMode.remote:
        return l10n.readerUpscaleModeRemote;
      case EndpointMode.unknown:
        return l10n.readerUpscaleModeUnknown;
    }
  }

  Widget _details({required bool expanded, required Widget child}) =>
      CollapsibleContent(
        expanded: expanded,
        child: Padding(
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: child,
        ),
      );

  Widget _slider({
    required String title,
    required String valueText,
    required double value,
    double min = 0,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    ValueChanged<double>? onChangeStart,
    ValueChanged<double>? onChangeEnd,
    String Function(double)? semanticFormatterCallback,
    Widget? leading,
  }) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (leading != null) ...[leading, const SizedBox(width: 6)],
                Flexible(child: Text(title, style: theme.textTheme.bodyMedium)),
              ],
            ),
            Text(
              valueText,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        Semantics(
          label: title,
          child: Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            label: valueText,
            semanticFormatterCallback: semanticFormatterCallback,
            onChanged: onChanged,
            onChangeStart: onChangeStart,
            onChangeEnd: onChangeEnd,
          ),
        ),
      ],
    );
  }

  Widget _buildLongPressZoomHoldDuration(AppLocalizations l10n) {
    var duration = _user.reader.longPressZoomHoldDurationMs.toDouble();
    return StatefulBuilder(
      builder: (context, setSliderState) => Padding(
        key: const ValueKey('reader-long-press-zoom-duration-control'),
        padding: const EdgeInsets.only(left: AppSpacing.xl),
        child: _slider(
          title: l10n.readerLongPressZoomHoldDuration,
          valueText: '${duration.round()} ms',
          value: duration,
          min: ReaderSettings.minLongPressZoomHoldDurationMs.toDouble(),
          max: ReaderSettings.maxLongPressZoomHoldDurationMs.toDouble(),
          divisions:
              (ReaderSettings.maxLongPressZoomHoldDurationMs -
                  ReaderSettings.minLongPressZoomHoldDurationMs) ~/
              ReaderSettings.longPressZoomHoldDurationStepMs,
          onChanged: (value) => setSliderState(() => duration = value),
          onChangeEnd: (value) async {
            try {
              await _user.reader.setLongPressZoomHoldDurationMs(value.round());
            } catch (error, stack) {
              unawaited(
                AppLogger.instance.recordWarning(
                  error,
                  stackTrace: stack,
                  source: 'reader.long_press_zoom_duration',
                ),
              );
              if (!context.mounted) return;
              setSliderState(
                () => duration = _user.reader.longPressZoomHoldDurationMs
                    .toDouble(),
              );
              showToast(
                context,
                l10n.readerTapSaveFailed(error.toString()),
                isError: true,
              );
              return;
            }
            if (!mounted) return;
            setState(() {});
            widget.onChanged();
          },
        ),
      ),
    );
  }

  Future<void> _setHorizontalImageScale(double value) async {
    try {
      await _user.reader.setHorizontalImageScale(value);
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'reader.horizontal_image_size',
        ),
      );
      if (!mounted) return;
      showToast(
        context,
        AppLocalizations.of(
          context,
        )!.readerImageSizeSaveFailed(error.toString()),
        isError: true,
      );
      return;
    }
    if (!mounted) return;
    setState(() {});
    widget.onChanged();
  }

  Widget _buildDesktopSizeSetting(
    AppLocalizations l10n,
    ReaderDesktopImageSize kind,
  ) {
    final isWidth = kind == ReaderDesktopImageSize.scrollWidth;
    final title = isWidth
        ? l10n.readerDesktopScrollWidth
        : l10n.readerDesktopPageScale;
    final defaultValue = isWidth
        ? null
        : ReaderDesktopImageSize.defaultPageScale;
    String formatValue(int? value) => value == null
        ? l10n.readerDesktopFollowWindow
        : (isWidth ? '$value px' : '$value%');

    void commit(int? value) {
      widget.onDesktopSizePreview(kind, value);
      unawaited(widget.onDesktopSizeSave(kind));
    }

    return ValueListenableBuilder<int>(
      key: ValueKey(kind),
      valueListenable: widget.desktopSizeRevision,
      builder: (context, _, _) {
        final value = widget.desktopImageSize(kind);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _slider(
              title: title,
              valueText: formatValue(value),
              value: (value ?? kind.snap(MediaQuery.sizeOf(context).width))
                  .toDouble(),
              min: kind.min.toDouble(),
              max: kind.max.toDouble(),
              divisions: kind.divisions,
              semanticFormatterCallback: (v) => formatValue(kind.snap(v)),
              onChanged: (v) => widget.onDesktopSizePreview(kind, kind.snap(v)),
              onChangeEnd: (v) => commit(kind.snap(v)),
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: value == defaultValue
                    ? null
                    : () => commit(defaultValue),
                child: Text(l10n.readerDesktopSizeReset),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildAutoScrollSettings(AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _slider(
          title: l10n.readerAutoScrollDistance,
          valueText: '${(_user.readerAutoScrollDistance * 100).round()}%',
          value: _user.readerAutoScrollDistance,
          min: 0.2,
          max: 1,
          divisions: 16,
          onChanged: (v) {
            _user.setReaderAutoScrollDistance(v);
            setState(() {});
          },
        ),
        _slider(
          title: l10n.readerAutoScrollPause,
          valueText: l10n.readerSeconds(
            _user.readerAutoScrollPause.toStringAsFixed(1),
          ),
          value: _user.readerAutoScrollPause,
          min: 0.5,
          max: 8,
          divisions: 15,
          onChanged: (v) {
            _user.setReaderAutoScrollPause(v);
            setState(() {});
          },
        ),
        LiquidGlassSwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.readerAutoResume),
          subtitle: Text(l10n.readerAutoResumeDesc),
          value: _user.readerAutoScrollResume,
          onChanged: (v) {
            _user.setReaderAutoScrollResume(v);
            setState(() {});
          },
        ),
        if (_user.readerAutoScrollResume)
          _slider(
            title: l10n.readerAutoResumeDelay,
            valueText: l10n.readerSeconds(
              _user.readerAutoScrollResumeDelay.toStringAsFixed(1),
            ),
            value: _user.readerAutoScrollResumeDelay.clamp(1.0, 5.0),
            min: 1,
            max: 5,
            divisions: 8,
            onChanged: (v) {
              _user.setReaderAutoScrollResumeDelay(v);
              setState(() {});
            },
          ),
      ],
    );
  }

  Widget _buildImageLoadingSettings(AppLocalizations l10n) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final avg = _stats.averageMs;
    Widget highlight({required bool active, required Widget child}) {
      return AnimatedContainer(
        duration: adaptiveDuration(context, const Duration(milliseconds: 180)),
        padding: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(
          borderRadius: AppRadius.lgR,
          color: active ? cs.onSurface : cs.outlineVariant,
        ),
        child: Material(
          color: cs.surfaceBright,
          borderRadius: AppRadius.lgR,
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      );
    }

    return ReaderSettingsFold(
      key: const ValueKey('reader-image-loading-settings'),
      title: l10n.readerImageLoadingSection,
      icon: Icons.image_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _slider(
            title: l10n.readerTimeout,
            valueText: '${_user.imageLoadTimeout} s',
            value: _user.imageLoadTimeout.toDouble(),
            min: 3,
            max: 60,
            divisions: 57,
            onChanged: (v) {
              _user.setImageLoadTimeout(v.round());
              setState(() {});
              widget.onChanged();
            },
          ),
          Text(
            l10n.readerTimeoutDesc,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (avg != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              l10n.readerRecentLoadStats(
                _stats.sampleCount,
                (avg / 1000).toStringAsFixed(1),
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          _slider(
            title: l10n.readerRetryCount,
            valueText: _user.imageRetryCount == 0
                ? l10n.offButton
                : l10n.readerTimes(_user.imageRetryCount),
            value: _user.imageRetryCount.toDouble(),
            max: 5,
            divisions: 5,
            onChanged: (v) {
              _user.setImageRetryCount(v.round());
              setState(() {});
              widget.onChanged();
            },
          ),
          const SizedBox(height: AppSpacing.md),
          highlight(
            active: _user.readerUpscaleEnabled,
            child: LiquidGlassSwitchListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
              ),
              secondary: AppSvgIcon(
                AppIcons.upscaleAi,
                size: 20,
                color: _user.readerUpscaleEnabled
                    ? cs.primary
                    : cs.onSurfaceVariant,
              ),
              title: Text(l10n.readerUpscale),
              subtitle: Text(l10n.readerUpscaleDesc),
              value: _user.readerUpscaleEnabled,
              onChanged: (v) {
                _user.setReaderUpscaleEnabled(v);
                setState(() {});
                widget.onChanged();
              },
            ),
          ),
          if (_user.readerUpscaleEnabled)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _upscaleLanController,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: l10n.readerUpscaleServerLan,
                      hintText: l10n.readerUpscaleServerLanHint,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _saveUpscaleEndpoints(),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  TextField(
                    controller: _upscaleRemoteController,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: l10n.readerUpscaleServerRemote,
                      hintText: l10n.readerUpscaleServerRemoteHint,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _saveUpscaleEndpoints(),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  LiquidGlassSwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(l10n.readerUpscaleServerAutoSwitch),
                    subtitle: Text(l10n.readerUpscaleServerAutoSwitchDesc),
                    value: _user.readerUpscaleServerAutoSwitch,
                    onChanged: (v) {
                      _user.setReaderUpscaleServerAutoSwitch(v);
                      UpscaleService.syncEndpointConfig();
                      setState(() {});
                      if (v) unawaited(_refreshUpscaleEndpoint(force: true));
                    },
                  ),
                  if (_user.hasReaderUpscaleServerAddress)
                    Container(
                      padding: const EdgeInsets.only(top: AppSpacing.xs),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _upscaleModeLabel(l10n),
                                  style: Theme.of(context).textTheme.labelMedium
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: _checkingUpscaleEndpoint
                                    ? null
                                    : () => unawaited(_detectUpscaleEndpoint()),
                                icon: _checkingUpscaleEndpoint
                                    ? const SizedBox.square(
                                        dimension: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.sync_rounded, size: 16),
                                label: Text(l10n.readerUpscaleDetectNow),
                              ),
                            ],
                          ),
                          if (UpscaleService
                              .endpointSwitcher
                              .activeUrl
                              .isNotEmpty)
                            SelectableText(
                              l10n.readerUpscaleActiveAddress(
                                UpscaleService.endpointSwitcher.activeUrl,
                              ),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: cs.onSurfaceVariant,
                                    fontFamily: 'monospace',
                                  ),
                            ),
                        ],
                      ),
                    ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.tonal(
                      onPressed: () {
                        _saveUpscaleEndpoints();
                        FocusScope.of(context).unfocus();
                      },
                      child: Text(l10n.readerUpscaleServerSave),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: AppSpacing.md),
          LiquidGlassSwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: AppSvgIcon(
              AppIcons.autoCrop,
              size: 20,
              color: cs.onSurfaceVariant,
            ),
            title: Text(l10n.readerAutoCropMargins),
            subtitle: Text(l10n.readerAutoCropMarginsDesc),
            value: _user.readerAutoCropMargins,
            onChanged: (v) {
              _user.setReaderAutoCropMargins(v);
              AutoCropImageProvider.clearCropCache();
              PaintingBinding.instance.imageCache.clear();
              PaintingBinding.instance.imageCache.clearLiveImages();
              setState(() {});
              widget.onChanged();
            },
          ),
          LiquidGlassSwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: Icon(
              Icons.auto_fix_high_rounded,
              size: 20,
              color: cs.onSurfaceVariant,
            ),
            title: Text(l10n.readerRemoveWatermark),
            subtitle: Text(l10n.readerRemoveWatermarkDesc),
            value: _user.readerRemoveWatermark,
            onChanged: (v) {
              _user.setReaderRemoveWatermark(v);
              RemoteLibraryEndpoints.removeWatermarkEnabled = v;
              WatermarkRemovalImageProvider.clearCache();
              AutoCropImageProvider.clearCropCache();
              PaintingBinding.instance.imageCache.clear();
              PaintingBinding.instance.imageCache.clearLiveImages();
              setState(() {});
              widget.onChanged();
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final isPageMode = _user.readerMode == 1;
    final disableTopToBottom = isPageMode && _user.readerDoublePage;
    final selectedDirection =
        disableTopToBottom && _user.readerScrollDirection == 2
        ? 0
        : _user.readerScrollDirection;
    final isHorizontalScroll = !isPageMode && _user.readerScrollDirection != 2;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isAmoled = isDark && cs.surface == Colors.black;

    final bodyContent = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.isDesktopPanel) ...[
          Text(
            l10n.readerSettingsTitle,
            style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: AppSpacing.xl),
        ],
        SettingsSection(
                key: const ValueKey('reader-mode-card'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LiquidGlassSegmented<int>(
                      expand: true,
                      height: 40,
                      padding: 3.0,
                      value: _user.readerMode,
                      items: [
                        LiquidGlassSegmentedItem<int>(
                          value: 0,
                          icon: Icons.swap_vert_rounded,
                          label: l10n.readerScrollMode,
                        ),
                        LiquidGlassSegmentedItem<int>(
                          value: 1,
                          icon: Icons.menu_book_rounded,
                          label: l10n.readerPageMode,
                        ),
                      ],
                      onChanged: (v) {
                        _user.setReaderMode(v);
                        if (v == 1 &&
                            _user.readerDoublePage &&
                            _user.readerScrollDirection == 2) {
                          _user.setReaderScrollDirection(0);
                        }
                        setState(() {});
                        widget.onChanged();
                      },
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    LiquidGlassSegmented<int>(
                      expand: true,
                      height: 40,
                      padding: 3.0,
                      value: selectedDirection,
                      items: [
                        LiquidGlassSegmentedItem<int>(
                          value: 0,
                          icon: Icons.east_rounded,
                          label: l10n.readerLeftToRight,
                        ),
                        LiquidGlassSegmentedItem<int>(
                          value: 1,
                          icon: Icons.west_rounded,
                          label: l10n.readerRightToLeft,
                        ),
                        LiquidGlassSegmentedItem<int>(
                          value: 2,
                          enabled: !disableTopToBottom,
                          icon: Icons.south_rounded,
                          label: l10n.readerTopToBottom,
                        ),
                      ],
                      onChanged: (v) {
                        _user.setReaderScrollDirection(v);
                        setState(() {});
                        widget.onChanged();
                      },
                    ),
                    if (isPageMode) ...[
                      const SizedBox(height: AppSpacing.xs),
                      LiquidGlassSwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        secondary: AppSvgIcon(
                          AppIcons.readDouble,
                          size: 20,
                          color: cs.primary,
                        ),
                        title: Text(l10n.readerDoublePage),
                        value: _user.readerDoublePage,
                        onChanged: (v) {
                          _user.setReaderDoublePage(v);
                          if (v && _user.readerScrollDirection == 2) {
                            _user.setReaderScrollDirection(0);
                          }
                          setState(() {});
                          widget.onChanged();
                        },
                      ),
                      if (_user.readerDoublePage) ...[
                        const SizedBox(height: AppSpacing.xs),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    l10n.readerDoublePageCoverAlone,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodyLarge,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '自动模式按每话装订中缝留白与跨页特征智能对齐',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: cs.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        LiquidGlassSegmented<DoublePageCoverMode>(
                          expand: true,
                          height: 40,
                          padding: 3.0,
                          value: _user.readerDoublePageCoverMode,
                          items: const [
                            LiquidGlassSegmentedItem<DoublePageCoverMode>(
                              value: DoublePageCoverMode.auto,
                              label: '自动',
                            ),
                            LiquidGlassSegmentedItem<DoublePageCoverMode>(
                              value: DoublePageCoverMode.always,
                              label: '开',
                            ),
                            LiquidGlassSegmentedItem<DoublePageCoverMode>(
                              value: DoublePageCoverMode.never,
                              label: '关',
                            ),
                          ],
                          onChanged: (v) {
                            _user.setReaderDoublePageCoverMode(v);
                            setState(() {});
                            widget.onChanged();
                          },
                        ),
                        const SizedBox(height: AppSpacing.xs),
                      ],
                      LiquidGlassSwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(l10n.readerSplitWideSpreads),
                        subtitle: Text(l10n.readerSplitWideSpreadsDesc),
                        value: _user.readerSplitWideSpreads,
                        onChanged: (v) {
                          _user.setReaderSplitWideSpreads(v);
                          setState(() {});
                          widget.onChanged();
                        },
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              if (isDark) ...[
                SettingsSection(
                  child: _slider(
                    leading: AppSvgIcon(
                      AppIcons.brightnessDim,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    ),
                    title: l10n.readerDimming,
                    valueText: '${(_user.readerDimming * 100).round()}%',
                    value: _user.readerDimming,
                    max: 0.7,
                    divisions: 14,
                    onChangeStart: (_) =>
                        setState(() => _isDraggingBrightness = true),
                    onChangeEnd: (_) =>
                        setState(() => _isDraggingBrightness = false),
                    onChanged: (v) {
                      _user.setReaderDimming(v);
                      setState(() {});
                      widget.onChanged();
                    },
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              if (!isPageMode) ...[
                SettingsSection(
                  key: const ValueKey('reader-scroll-card'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _slider(
                        title: l10n.readerImageGap,
                        valueText: '${_user.readerImageGap.round()} px',
                        value: _user.readerImageGap,
                        max: 20,
                        divisions: 20,
                        onChanged: (v) {
                          _user.setReaderImageGap(v);
                          setState(() {});
                          widget.onChanged();
                        },
                      ),
                      if (AppPlatform.supportsDesktopReaderInput &&
                          !isHorizontalScroll)
                        _buildDesktopSizeSetting(
                          l10n,
                          ReaderDesktopImageSize.scrollWidth,
                        ),
                      if (isHorizontalScroll)
                        _slider(
                          title: l10n.readerHorizontalImageScale,
                          valueText:
                              '${(_user.reader.horizontalImageScale * 100).round()}%',
                          value: _user.reader.horizontalImageScale,
                          min: ReaderSettings.horizontalImageScaleMin,
                          max: ReaderSettings.horizontalImageScaleMax,
                          divisions: 10,
                          onChanged: _setHorizontalImageScale,
                        ),
                      LiquidGlassSwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(l10n.readerContinuousReading),
                        subtitle: Text(l10n.readerContinuousReadingDesc),
                        value: _user.readerContinuousReading,
                        onChanged: (v) {
                          _user.setReaderContinuousReading(v);
                          setState(() {});
                          widget.onChanged();
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                SettingsSection(
                  key: const ValueKey('reader-auto-scroll-card'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CollapsibleSwitchTile(
                        title: l10n.readerAutoScroll,
                        subtitle: l10n.readerAutoScrollDesc,
                        switchKey: const ValueKey('reader-auto-scroll-switch'),
                        expandKey: const ValueKey(
                          'reader-auto-scroll-details-toggle',
                        ),
                        value: _user.readerAutoScrollEnabled,
                        expanded: _autoScrollExpanded,
                        onChanged: (v) {
                          _user.setReaderAutoScrollEnabled(v);
                          setState(() {});
                          widget.onAutoScrollVisibilityChanged();
                        },
                        onToggleExpanded: () => setState(
                          () => _autoScrollExpanded = !_autoScrollExpanded,
                        ),
                      ),
                      _details(
                        expanded: _autoScrollExpanded,
                        child: _buildAutoScrollSettings(l10n),
                      ),
                    ],
                  ),
                ),
              ],
              if (isPageMode)
                SettingsSection(
                  key: const ValueKey('reader-page-turn-card'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (AppPlatform.supportsDesktopReaderInput)
                        _buildDesktopSizeSetting(
                          l10n,
                          ReaderDesktopImageSize.pageScale,
                        ),
                      if (AppPlatform.supportsReaderVolumeKeys)
                        LiquidGlassSwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(l10n.readerVolumeKeyPageTurn),
                          subtitle: Text(l10n.readerVolumeKeyPageTurnDesc),
                          value: _user.readerVolumeKey,
                          onChanged: (v) {
                            _user.setReaderVolumeKey(v);
                            setState(() {});
                            widget.onChanged();
                          },
                        ),
                      LiquidGlassSwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(l10n.readerInstantPageTurn),
                        value: _user.readerInstantPageTurn,
                        onChanged: (v) {
                          _user.setReaderInstantPageTurn(v);
                          setState(() {});
                          widget.onChanged();
                        },
                      ),
                    ],
                  ),
                ),
              if (!AppPlatform.supportsDesktopReaderInput) ...[
                const SizedBox(height: AppSpacing.sm),
                SettingsSection(
                  key: const ValueKey('reader-long-press-zoom-card'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CollapsibleSwitchTile(
                        title: l10n.readerLongPressZoom,
                        subtitle: l10n.readerLongPressZoomDesc,
                        switchKey: const ValueKey(
                          'reader-long-press-zoom-switch',
                        ),
                        expandKey: const ValueKey(
                          'reader-long-press-zoom-details-toggle',
                        ),
                        value: _user.reader.longPressZoomEnabled,
                        expanded: _zoomExpanded,
                        onChanged: (value) async {
                          await _user.reader.setLongPressZoomEnabled(value);
                          if (!mounted) return;
                          setState(() {});
                          widget.onChanged();
                        },
                        onToggleExpanded: () =>
                            setState(() => _zoomExpanded = !_zoomExpanded),
                      ),
                      _details(
                        expanded: _zoomExpanded,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ReaderLongPressZoomSensitivityControl(
                              title: l10n.readerLongPressZoomPanSensitivity,
                              value: _user.reader.longPressZoomPanSensitivity,
                              onCommitted: (value) async {
                                await _user.reader
                                    .setLongPressZoomPanSensitivity(value);
                                if (!mounted) return;
                                widget.onChanged();
                              },
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            _buildLongPressZoomHoldDuration(l10n),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                SettingsSection(
                  child: SwitchListTile.adaptive(
                    key: const ValueKey('reader-keep-screen-on'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.novelReaderKeepScreenOn),
                    value: _user.reader.keepScreenOn,
                    onChanged: (value) async {
                      await _user.reader.setKeepScreenOn(value);
                      if (!mounted) return;
                      setState(() {});
                    },
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
              ReaderStatusSettingsSection(onChanged: widget.onChanged),
              const SizedBox(height: AppSpacing.sm),
              _buildImageLoadingSettings(l10n),
            ],
          );

    if (widget.isDesktopPanel) {
      final borderColor = isDark
          ? Colors.white.withValues(alpha: 0.12)
          : Colors.black.withValues(alpha: 0.08);
      final panelDecoration = BoxDecoration(
        color: isDark
            ? (isAmoled ? Colors.black.withValues(alpha: 0.86) : null)
            : Colors.white.withValues(alpha: 0.93),
        gradient: isDark && !isAmoled
            ? LinearGradient(
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
                colors: [
                  const Color(0xFF2A212C).withValues(alpha: 0.82),
                  const Color(0xFF1A1E2A).withValues(alpha: 0.84),
                  const Color(0xFF161924).withValues(alpha: 0.86),
                ],
              )
            : null,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor),
      );
      final panelTheme = Theme.of(context).copyWith(
        colorScheme: cs.copyWith(
          surfaceContainerLow: isDark
              ? Colors.white.withValues(alpha: 0.055)
              : Colors.black.withValues(alpha: 0.03),
          surfaceContainer: isDark
              ? Colors.white.withValues(alpha: 0.07)
              : Colors.black.withValues(alpha: 0.045),
          surfaceContainerHigh: isDark
              ? Colors.white.withValues(alpha: 0.095)
              : Colors.black.withValues(alpha: 0.06),
        ),
        segmentedButtonTheme: SegmentedButtonThemeData(
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) {
                return cs.primary.withValues(alpha: isDark ? 0.24 : 0.16);
              }
              return isDark
                  ? Colors.white.withValues(alpha: 0.045)
                  : Colors.black.withValues(alpha: 0.03);
            }),
            foregroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) {
                return isDark ? const Color(0xFFFFDCE3) : cs.primary;
              }
              return cs.onSurfaceVariant;
            }),
            side: WidgetStatePropertyAll(
              BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : Colors.black.withValues(alpha: 0.08),
              ),
            ),
          ),
        ),
      );

      return AnimatedOpacity(
        duration: adaptiveDuration(context, const Duration(milliseconds: 200)),
        opacity: _isDraggingBrightness ? 0.08 : 1.0,
        child: Material(
          type: MaterialType.transparency,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.16),
                  blurRadius: 32,
                  offset: const Offset(-4, 12),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: DecoratedBox(
                  decoration: panelDecoration,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 14, 10, 12),
                        child: Row(
                          children: [
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: cs.primary.withValues(
                                  alpha: isDark ? 0.18 : 0.12,
                                ),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Icon(
                                Icons.tune_rounded,
                                size: 17,
                                color: cs.primary,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                l10n.readerSettingsTitle,
                                style: tt.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: () => Navigator.of(context).pop(),
                              tooltip: MaterialLocalizations.of(
                                context,
                              ).closeButtonTooltip,
                              style: IconButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                foregroundColor: cs.onSurfaceVariant,
                              ),
                              icon: const Icon(Icons.close_rounded, size: 19),
                            ),
                          ],
                        ),
                      ),
                      Divider(height: 1, thickness: 1, color: borderColor),
                      Expanded(
                        child: Theme(
                          data: panelTheme,
                          child: Scrollbar(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                14,
                                16,
                                18,
                              ),
                              child: bodyContent,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final mobilePanelTheme = Theme.of(context).copyWith(
      colorScheme: cs.copyWith(
        surfaceContainerLow: isDark
            ? Colors.white.withValues(alpha: 0.055)
            : Colors.white.withValues(alpha: 0.62),
        surfaceContainer: isDark
            ? Colors.white.withValues(alpha: 0.075)
            : Colors.white.withValues(alpha: 0.72),
        surfaceContainerHigh: isDark
            ? Colors.white.withValues(alpha: 0.10)
            : Colors.white.withValues(alpha: 0.80),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return cs.primary.withValues(alpha: isDark ? 0.24 : 0.14);
            }
            return isDark
                ? Colors.white.withValues(alpha: 0.05)
                : Colors.white.withValues(alpha: 0.55);
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return isDark ? const Color(0xFFFFDCE3) : cs.primary;
            }
            return cs.onSurfaceVariant;
          }),
          side: WidgetStatePropertyAll(
            BorderSide(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.black.withValues(alpha: 0.07),
            ),
          ),
        ),
      ),
    );

    return AnimatedOpacity(
      duration: adaptiveDuration(context, const Duration(milliseconds: 200)),
      opacity: _isDraggingBrightness ? 0 : 1.0,
      child: AppSheet(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        child: Theme(
          data: mobilePanelTheme,
          child: SingleChildScrollView(child: bodyContent),
        ),
      ),
    );
  }
}
