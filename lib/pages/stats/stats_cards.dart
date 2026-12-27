part of '../stats_page.dart';

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String text;
  const _InfoRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Row(
      children: [
        Icon(icon, size: 20, color: cs.primary),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: Text(text, style: tt.bodyMedium)),
      ],
    );
  }
}

class _OverviewCard extends StatelessWidget {
  final int books;
  final int middleCount;
  final int lastCount;
  final int words;
  final bool isNovel;
  const _OverviewCard({
    required this.books,
    required this.middleCount,
    required this.lastCount,
    required this.words,
    required this.isNovel,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final cells = [
      _StatCell(
        icon: Icons.book_outlined,
        value: _format(books),
        label: isNovel ? l10n.statsNovelsRead : l10n.statsComicsRead,
      ),
      _StatCell(
        icon: isNovel ? Icons.library_books_outlined : Icons.list_alt_rounded,
        value: _format(middleCount),
        label: isNovel ? l10n.statsNovelVolumesRead : l10n.statsChaptersRead,
      ),
      _StatCell(
        icon: isNovel ? Icons.list_alt_rounded : Icons.image_outlined,
        value: _format(lastCount),
        label: isNovel ? l10n.statsChaptersRead : l10n.statsPagesRead,
      ),
      if (isNovel)
        _StatCell(
          icon: Icons.text_fields_rounded,
          value: _format(words),
          label: l10n.statsNovelWordsRead,
        ),
    ];
    return Card(
      color: cs.surfaceBright,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
            if (constraints.maxWidth >=
                cells.length * 80 * scale.clamp(1.0, 1.5)) {
              return IntrinsicHeight(
                child: Row(
                  children: [
                    for (final (index, cell) in cells.indexed) ...[
                      if (index > 0)
                        const VerticalDivider(
                          width: 1,
                          indent: 8,
                          endIndent: 8,
                        ),
                      Expanded(child: cell),
                    ],
                  ],
                ),
              );
            }
            return Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.lg,
              children: [
                for (final cell in cells)
                  SizedBox(
                    width: (constraints.maxWidth - AppSpacing.sm) / 2,
                    child: cell,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// 千位逗号：1234 → '1,234'。统计值可能很大，逗号便于快速读取。
  static String _format(int n) {
    final s = n.toString();
    final buffer = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buffer.write(',');
      buffer.write(s[i]);
    }
    return buffer.toString();
  }
}

class _StatCell extends StatelessWidget {
  final IconData icon;
  final String value;
  final String label;
  const _StatCell({
    required this.icon,
    required this.value,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 20, color: cs.primary),
        const SizedBox(height: AppSpacing.xs),
        FittedBox(
          child: Text(
            value,
            style: tt.headlineMedium?.copyWith(
              color: cs.onSurface,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

class _TagsCard extends StatelessWidget {
  final List<TagCount> tags;
  const _TagsCard({required this.tags});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final maxCount = tags.isEmpty ? 1 : tags.first.count;
    return Card(
      color: cs.surfaceBright,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.style_outlined, size: 20, color: cs.primary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text(l10n.statsTopTags, style: tt.titleMedium)),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            if (tags.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Center(
                  child: Text(
                    l10n.statsNoTags,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              )
            else
              for (final t in tags)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: _TagBar(name: t.name, count: t.count, max: maxCount),
                ),
          ],
        ),
      ),
    );
  }
}

class _TagBar extends StatelessWidget {
  final String name;
  final int count;
  final int max;
  const _TagBar({required this.name, required this.count, required this.max});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final ratio = max <= 0 ? 0.0 : count / max;
    return Row(
      children: [
        SizedBox(
          width: 72,
          child: Text(
            name,
            style: tt.bodySmall,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: ClipRRect(
            borderRadius: AppRadius.xsR,
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 10,
              backgroundColor: cs.surfaceContainerHighest,
              valueColor: AlwaysStoppedAnimation(cs.primary),
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Text(
          '$count',
          style: tt.labelSmall?.copyWith(color: cs.onSurface),
          textAlign: TextAlign.end,
        ),
      ],
    );
  }
}

/// 阅读活跃度图表卡片。
///
/// 根据 [ReaderSettings.readingStatsChartStyle] 渲染热力图或条形图；
/// 图例同步切换。卡片标题保持"阅读活跃度"。
class _ActivityChartCard extends StatelessWidget {
  final Map<String, int> daily;
  final DateTime? since;
  final bool isNovel;
  const _ActivityChartCard({
    required this.daily,
    required this.isNovel,
    this.since,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final reader = ReaderSettings();
    final style = isNovel
        ? reader.novelReadingStatsChartStyle
        : reader.readingStatsChartStyle;
    final useBar = style == 1;
    final countLabel = isNovel
        ? l10n.statsNovelWordsOnDate
        : l10n.statsPagesOnDate;
    return Card(
      color: cs.surfaceBright,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  useBar
                      ? Icons.bar_chart_rounded
                      : Icons.calendar_month_outlined,
                  size: 20,
                  color: cs.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(l10n.statsActivityHeatmap, style: tt.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            useBar
                ? BarChartGrid(dailyCounts: daily, countLabel: countLabel)
                : HeatmapGrid(
                    dailyCounts: daily,
                    countLabel: countLabel,
                    thresholds: isNovel
                        ? const [1000, 5000, 10000]
                        : const [50, 150, 300],
                  ),
            const SizedBox(height: AppSpacing.sm),
            if (!useBar)
              const Align(
                alignment: Alignment.centerRight,
                child: HeatmapLegend(),
              ),
            if (since != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  l10n.statsRecordingSince(_formatDate(since!)),
                  style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 设置抽屉里"显示组件"节的可拖拽列表。
///
/// 三行顺序由 [ReaderSettings.readingStatsSectionOrder] 决定；长按行首把手拖动
/// 重排，松手后调 [onReorder] 写回。每行右侧的显示开关走 [onToggle]，关闭
/// 最后一个时会由父级弹出"至少保留一个"提示。
class _SectionReorderList extends StatelessWidget {
  final BuildContext ctx;
  final void Function(void Function()) setSheetState;
  final Future<void> Function(
    BuildContext sheetCtx,
    void Function(void Function()) setSheetState, {
    required String sectionId,
    required bool next,
  })
  onToggle;
  final Future<void> Function(List<String> newOrder) onReorder;
  final List<String> order;
  final Map<String, bool> visibility;

  const _SectionReorderList({
    required this.ctx,
    required this.setSheetState,
    required this.onToggle,
    required this.onReorder,
    required this.order,
    required this.visibility,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final meta = <String, ({IconData icon, String label, bool value})>{
      'overview': (
        icon: Icons.book_outlined,
        label: l10n.statsSectionOverview,
        value: visibility['overview']!,
      ),
      'tags': (
        icon: Icons.style_outlined,
        label: l10n.statsSectionTags,
        value: visibility['tags']!,
      ),
      'activity': (
        icon: Icons.calendar_month_outlined,
        label: l10n.statsSectionActivity,
        value: visibility['activity']!,
      ),
    };

    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: order.length,
      onReorderItem: (oldIndex, newIndex) {
        // onReorderItem 已对 newIndex 做过校正（移除 oldIndex 处的项后），
        // 直接 remove+insert 即可。
        final next = List<String>.of(order);
        final item = next.removeAt(oldIndex);
        next.insert(newIndex, item);
        onReorder(next);
      },
      proxyDecorator: (child, _, _) => Material(
        color: Colors.transparent,
        elevation: 2,
        borderRadius: BorderRadius.circular(8),
        child: child,
      ),
      itemBuilder: (context, i) {
        final id = order[i];
        final m = meta[id]!;
        return Padding(
          key: ValueKey(id),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          child: Row(
            children: [
              // 拖拽把手：长按启动拖动
              ReorderableDragStartListener(
                index: i,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: Icon(
                    Icons.drag_handle_rounded,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              Icon(m.icon, color: cs.primary),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  m.label,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
              LiquidGlassSwitch(
                value: m.value,
                onChanged: (v) =>
                    onToggle(ctx, setSheetState, sectionId: id, next: v),
              ),
            ],
          ),
        );
      },
    );
  }
}

String _formatDate(DateTime t) =>
    '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
