part of '../stats_page.dart';

extension _StatsSettingsSheetPart on _StatsPageState {
  void _showSettingsSheet() {
    final l10n = AppLocalizations.of(context)!;
    final tt = Theme.of(context).textTheme;
    var isNovel = false;
    showAppSheet<void>(
      context,
      maxHeightFactor: 0.7,
      child: StatefulBuilder(
        builder: (ctx, setSheetState) => SingleChildScrollView(
          key: PageStorageKey('stats-${isNovel ? 'novel' : 'comic'}-settings'),
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.statsSettings, style: tt.titleMedium),
              const SizedBox(height: AppSpacing.sm),
              SettingsSection(
                child: LiquidGlassSwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.insights_rounded),
                  title: Text(l10n.statsDisableButton),
                  value: _reader.readingStatsEnabled,
                  onChanged: (value) async {
                    if (!value) {
                      await _reader.setReadingStatsEnabled(false);
                      if (!ctx.mounted) return;
                      setSheetState(() {});
                      if (!mounted) return;
                      _updateState(() {
                        _snapshot = null;
                        _loading = false;
                        _error = null;
                      });
                      Navigator.pop(ctx);
                    }
                    // 开启在未开启态的 body 内处理，此抽屉仅在已开启态可见。
                  },
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              SegmentedButton<bool>(
                key: const ValueKey('stats-settings-tabs'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: false,
                    label: Text(
                      l10n.comicTabLabel,
                      key: const ValueKey('stats-settings-comic-tab'),
                    ),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text(
                      l10n.novelTitle,
                      key: const ValueKey('stats-settings-novel-tab'),
                    ),
                  ),
                ],
                selected: {isNovel},
                onSelectionChanged: (selection) =>
                    setSheetState(() => isNovel = selection.single),
              ),
              const SizedBox(height: AppSpacing.sm),
              ..._buildDomainSettings(ctx, setSheetState, isNovel: isNovel),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildDomainSettings(
    BuildContext ctx,
    StateSetter setSheetState, {
    required bool isNovel,
  }) {
    final l10n = AppLocalizations.of(ctx)!;
    final cs = Theme.of(ctx).colorScheme;
    final tt = Theme.of(ctx).textTheme;
    final domain = isNovel ? 'novel' : 'comic';
    return [
      LiquidGlassSwitchListTile(
        key: ValueKey('stats-$domain-visible'),
        contentPadding: EdgeInsets.zero,
        title: Text(isNovel ? l10n.novelTitle : l10n.comicTabLabel),
        subtitle: Text(l10n.statsVisibilityHint, style: tt.bodySmall),
        value: isNovel
            ? _reader.readingStatsShowNovels
            : _reader.readingStatsShowComics,
        onChanged: (value) async {
          final otherVisible = isNovel
              ? _reader.readingStatsShowComics
              : _reader.readingStatsShowNovels;
          if (!value && !otherVisible) {
            showToast(ctx, l10n.statsKeepAtLeastOneType, isError: true);
            return;
          }
          await _saveStatsSetting(
            ctx,
            setSheetState,
            () => isNovel
                ? _reader.setReadingStatsShowNovels(value)
                : _reader.setReadingStatsShowComics(value),
          );
        },
      ),
      SettingsSection(
        key: ValueKey(
          isNovel
              ? 'stats-novel-section-settings-card'
              : 'stats-section-settings-card',
        ),
        child: Column(
          children: [
            // 显示组件：概览 / 常看类型 / 阅读活跃度，至少保留一个。
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    l10n.statsShowSections,
                    style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  Text(
                    l10n.statsDragToReorder,
                    style: tt.labelSmall?.copyWith(color: cs.outline),
                  ),
                ],
              ),
            ),
            // 可拖拽排序 + 显示开关。拖拽把手在行首，长按拖动。
            _SectionReorderList(
              ctx: ctx,
              setSheetState: setSheetState,
              order: _sectionOrder(isNovel),
              visibility: _sectionVisibility(isNovel),
              onToggle:
                  (sheetCtx, update, {required sectionId, required next}) =>
                      _toggleSection(
                        sheetCtx,
                        update,
                        isNovel: isNovel,
                        sectionId: sectionId,
                        next: next,
                      ),
              onReorder: (newOrder) => _saveStatsSetting(
                ctx,
                setSheetState,
                () => isNovel
                    ? _reader.setNovelReadingStatsSectionOrder(newOrder)
                    : _reader.setReadingStatsSectionOrder(newOrder),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      SettingsSection(
        key: ValueKey(
          isNovel
              ? 'stats-novel-chart-settings-card'
              : 'stats-chart-settings-card',
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 图表样式：热力图 / 条形图
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Text(
                l10n.statsChartStyle,
                style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            RadioGroup<int>(
              groupValue: isNovel
                  ? _reader.novelReadingStatsChartStyle
                  : _reader.readingStatsChartStyle,
              onChanged: (value) async {
                if (value == null) return;
                await _saveStatsSetting(
                  ctx,
                  setSheetState,
                  () => isNovel
                      ? _reader.setNovelReadingStatsChartStyle(value)
                      : _reader.setReadingStatsChartStyle(value),
                );
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RadioListTile<int>(
                    value: 0,
                    title: Text(l10n.statsChartStyleHeatmap),
                    subtitle: Text(
                      l10n.statsChartStyleHeatmapDesc,
                      style: tt.bodySmall,
                    ),
                    dense: true,
                  ),
                  RadioListTile<int>(
                    value: 1,
                    title: Text(l10n.statsChartStyleBar),
                    subtitle: Text(
                      isNovel
                          ? l10n.statsNovelChartStyleBarDesc
                          : l10n.statsChartStyleBarDesc,
                      style: tt.bodySmall,
                    ),
                    dense: true,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      SettingsSection(
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.delete_sweep_outlined),
          key: ValueKey('stats-$domain-clear'),
          title: Text(l10n.statsClearButton),
          onTap: () {
            Navigator.pop(ctx);
            _clearData(isNovel: isNovel);
          },
        ),
      ),
    ];
  }

  List<String> _sectionOrder(bool isNovel) => isNovel
      ? _reader.novelReadingStatsSectionOrder
      : _reader.readingStatsSectionOrder;

  Map<String, bool> _sectionVisibility(bool isNovel) => {
    'overview': isNovel
        ? _reader.novelReadingStatsShowOverview
        : _reader.readingStatsShowOverview,
    'tags': isNovel
        ? _reader.novelReadingStatsShowTags
        : _reader.readingStatsShowTags,
    'activity': isNovel
        ? _reader.novelReadingStatsShowActivityChart
        : _reader.readingStatsShowActivityChart,
  };

  /// 切换某个统计组件的显示开关。
  ///
  /// 关闭时若其余可见组件为 0，则拒绝并提示"至少保留一个"，保持开关回弹到开。
  ///
  /// [sectionId] 为 `overview` / `tags` / `activity`，借此解析当前值、其余可见
  /// 数与对应 setter，避免调用方手算。
}
