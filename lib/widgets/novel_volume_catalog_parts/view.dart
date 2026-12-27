part of '../novel_volume_catalog.dart';

extension _NovelCatalogView on _NovelVolumeCatalogState {
  Widget _action({
    required String keyName,
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
    bool active = false,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final style = widget.desktopStyle
        ? FilledButton.styleFrom(
            backgroundColor: active
                ? cs.primary.withValues(alpha: isDark ? 0.22 : 0.14)
                : (isDark
                      ? Colors.white.withValues(alpha: 0.065)
                      : Colors.white.withValues(alpha: 0.78)),
            foregroundColor: active ? cs.primary : cs.onSurfaceVariant,
            elevation: 0,
            shadowColor: Colors.transparent,
            minimumSize: const Size(36, 36),
            maximumSize: const Size(36, 36),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(
                color: active
                    ? cs.primary.withValues(alpha: isDark ? 0.45 : 0.34)
                    : (isDark
                          ? Colors.white.withValues(alpha: 0.10)
                          : Colors.black.withValues(alpha: 0.08)),
                width: 0.85,
              ),
            ),
          )
        : chapterListActionStyle(cs, active: active);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        label: tooltip,
        toggled: active,
        child: Padding(
          padding: EdgeInsets.only(left: widget.desktopStyle ? 6 : 0),
          child: FilledButton.tonal(
            key: ValueKey(keyName),
            onPressed: onPressed,
            style: style,
            child: Icon(icon, size: AppIconSize.lg),
          ),
        ),
      ),
    );
  }

  Widget _buildCatalog() {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final isDark = theme.brightness == Brightness.dark;
    final volumes = _displayVolumes;
    final rows = _listLayout ? _rows() : const <_CatalogRow>[];
    final horizontalPad = widget.desktopStyle ? 24.0 : AppSpacing.lg;

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              widget.desktopStyle ? 18 : AppSpacing.md,
              widget.desktopStyle ? 24 : AppSpacing.sm,
              widget.desktopStyle ? 10 : AppSpacing.sm,
            ),
            child: Row(
              children: [
                if (widget.desktopStyle) ...[
                  Text(
                    '章节目录',
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: widget.groupLabel == null
                      ? const SizedBox.shrink()
                      : Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            key: const ValueKey('novel-catalog-group'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: cs.primary.withValues(
                                alpha: isDark ? 0.22 : 0.14,
                              ),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: cs.primary.withValues(
                                  alpha: isDark ? 0.45 : 0.34,
                                ),
                                width: 0.85,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  widget.groupLabel!,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: cs.primary,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${volumes.length}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: cs.primary.withValues(alpha: 0.72),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                ),
                if (widget.refreshing)
                  const SizedBox.square(
                    key: ValueKey('novel-catalog-refreshing'),
                    dimension: 38,
                    child: Center(
                      child: SizedBox.square(
                        dimension: 22,
                        child: ExpressiveLoadingIndicator(),
                      ),
                    ),
                  ),
                const SizedBox(width: AppSpacing.sm),
                _action(
                  keyName: 'novel-catalog-layout',
                  tooltip: _listLayout
                      ? l10n.novelDetailGridLayout
                      : l10n.novelDetailListLayout,
                  icon: _listLayout ? Icons.grid_view : Icons.view_list,
                  onPressed: _saving
                      ? null
                      : () => unawaited(
                          _saveSetting(
                            () => _settings.setNovelDetailListLayout(
                              !_listLayout,
                            ),
                          ),
                        ),
                ),
                _action(
                  keyName: 'novel-catalog-sort',
                  tooltip: _reversed ? l10n.sortReverse : l10n.sortNormal,
                  icon: _reversed ? Icons.arrow_downward : Icons.arrow_upward,
                  onPressed: () {
                    _setState(() => _reversed = !_reversed);
                    _scheduleLocation();
                  },
                ),
                _action(
                  keyName: 'novel-catalog-locate',
                  tooltip: _autoLocate
                      ? l10n.comicDetailDisableAutoLocate
                      : l10n.comicDetailEnableAutoLocate,
                  icon: _autoLocate
                      ? Icons.my_location
                      : Icons.location_searching,
                  active: _autoLocate,
                  onPressed: _saving
                      ? null
                      : () => unawaited(
                          _saveSetting(
                            () => _settings.setNovelAutoLocateLastReadChapter(
                              !_autoLocate,
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
        if (widget.desktopStyle)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 2, 24, 14),
              child: Divider(
                height: 1,
                color: cs.outlineVariant.withValues(alpha: 0.20),
              ),
            ),
          ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            horizontalPad,
            0,
            horizontalPad,
            widget.bottomPadding,
          ),
          sliver: _listLayout
              ? SliverLayoutBuilder(
                  builder: (context, constraints) {
                    _listWidth = constraints.crossAxisExtent;
                    return SliverVariedExtentList(
                      key: _contentKey,
                      itemExtentBuilder: (index, _) => index < rows.length
                          ? _rowExtent(context, rows[index])
                          : null,
                      delegate: SliverChildBuilderDelegate(
                        (_, index) => _buildRow(rows[index]),
                        childCount: rows.length,
                      ),
                    );
                  },
                )
              : SliverGrid(
                  key: _contentKey,
                  delegate: SliverChildBuilderDelegate(
                    (context, index) =>
                        widget.gridItemBuilder(context, volumes[index]),
                    childCount: volumes.length,
                  ),
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: widget.desktopStyle ? 235 : 150,
                    mainAxisExtent: widget.desktopStyle
                        ? 74
                        : chapterTileExtent(
                            MediaQuery.textScalerOf(context).scale(1),
                          ),
                    mainAxisSpacing: widget.desktopStyle ? 12 : 6,
                    crossAxisSpacing: widget.desktopStyle ? 12 : 6,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildRow(_CatalogRow row) {
    final volume = row.volume;
    final l10n = AppLocalizations.of(context)!;
    final detail = _details[volume.id];
    if (row.kind == _CatalogRowKind.status) {
      if (_errors[volume.id] case final error?) {
        return SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.sm),
            child: ErrorRetryView(
              icon: Icons.error_outline,
              message:
                  widget.errorMessage?.call(error) ?? novelErrorMessage(error),
              onRetry: () => unawaited(_loadDetail(volume.id)),
            ),
          ),
        );
      }
      return Center(
        child: detail == null
            ? const ExpressiveLoadingIndicator()
            : Text(l10n.novelReaderEmptyVolume),
      );
    }
    final isVolume = row.kind == _CatalogRowKind.volume;
    final isIllustrations = row.kind == _CatalogRowKind.illustrations;
    final currentChapter =
        volume.id == widget.lastReadVolumeId && detail != null
        ? _currentChapter(detail)
        : null;
    final selected = isVolume
        ? volume.id == widget.lastReadVolumeId
        : !isIllustrations && currentChapter == row.number;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final chapterCount = detail == null ? 0 : _chapters(detail).length;
    final hasIllustrations =
        detail?.volume.contents.any((e) => e.isImage) == true;
    final isFirstInPanel =
        (row.number == 0 && !isIllustrations) ||
        (isIllustrations && chapterCount == 0);
    final isLastInPanel =
        isIllustrations || (row.number == chapterCount - 1 && !hasIllustrations);
    final panelRadius = BorderRadius.vertical(
      top: isFirstInPanel ? const Radius.circular(AppRadius.lg) : Radius.zero,
      bottom: isLastInPanel ? const Radius.circular(AppRadius.lg) : Radius.zero,
    );
    final title = isVolume
        ? volume.name
        : isIllustrations
        ? l10n.novelReaderIllustration
        : _chapterTitle(context, row);
    final chapterCountBadge = isVolume && detail != null
        ? l10n.novelDetailChapterCount(_chapters(detail).length)
        : '';
    final subtitle = isVolume
        ? [
            if (volume.subtitle?.isNotEmpty == true) volume.subtitle!,
            if (!widget.desktopStyle && chapterCountBadge.isNotEmpty)
              chapterCountBadge,
          ].join(' · ')
        : isIllustrations && detail!.isLocked
        ? l10n.novelReaderLocked
        : '';
    final available =
        widget.enabled &&
        volume.enabled &&
        (!isIllustrations ||
            (widget.loadImageBytes != null && !detail!.isLocked));
    final target = row.chapter?.target;
    final key = isVolume
        ? 'novel-volume-${volume.id}'
        : isIllustrations
        ? 'novel-illustrations-${volume.id}'
        : 'novel-chapter-${volume.id}-${target!.entryIndex}-${target.paragraphIndex}';

    final glassBorder = isDark
        ? Colors.white.withValues(alpha: 0.09)
        : Colors.black.withValues(alpha: 0.07);
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.055)
        : Colors.black.withValues(alpha: 0.055);
    final volumeBg = selected
        ? cs.primary.withValues(alpha: isDark ? 0.16 : 0.11)
        : (isDark
              ? Colors.white.withValues(alpha: 0.065)
              : Colors.white.withValues(alpha: 0.80));
    final panelBg = isDark
        ? Colors.white.withValues(alpha: 0.032)
        : Colors.black.withValues(alpha: 0.025);
    final rowFill = selected
        ? cs.primary.withValues(alpha: isDark ? 0.16 : 0.11)
        : Colors.transparent;
    final hoverFill = isDark
        ? Colors.white.withValues(alpha: 0.065)
        : Colors.black.withValues(alpha: 0.045);

    return Padding(
      padding: EdgeInsets.symmetric(vertical: isVolume ? AppSpacing.xs : 0),
      child: ClipRRect(
        borderRadius: isVolume ? AppRadius.lgR : panelRadius,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isVolume ? volumeBg : panelBg,
            borderRadius: isVolume ? AppRadius.lgR : panelRadius,
            border: isVolume
                ? Border.all(
                    color: selected
                        ? cs.primary.withValues(alpha: isDark ? 0.42 : 0.32)
                        : glassBorder,
                    width: 0.85,
                  )
                : Border(
                    left: BorderSide(color: glassBorder, width: 0.85),
                    right: BorderSide(color: glassBorder, width: 0.85),
                    top: isFirstInPanel
                        ? BorderSide(color: glassBorder, width: 0.85)
                        : (isIllustrations
                              ? BorderSide(color: dividerColor, width: 0.85)
                              : BorderSide.none),
                    bottom: isLastInPanel
                        ? BorderSide(color: glassBorder, width: 0.85)
                        : BorderSide(color: dividerColor, width: 0.75),
                  ),
          ),
          child: Semantics(
            selected: selected || (isVolume && volume.isSelected),
            expanded: isVolume ? _expanded.contains(volume.id) : null,
            child: Material(
              key: ValueKey(key),
              color: isVolume ? Colors.transparent : rowFill,
              borderRadius: isVolume ? AppRadius.lgR : panelRadius,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                hoverColor: hoverFill,
                onTap: !available
                    ? null
                    : isVolume
                    ? () => _toggleVolume(volume.id)
                    : widget.selectionMode
                    ? () => widget.onVolumeTap?.call(volume.id)
                    : isIllustrations
                    ? () => unawaited(_showIllustrations(volume, detail!))
                    : () => widget.onChapterTap(volume.id, target!, selected),
                onLongPress:
                    available && isVolume && widget.onVolumeLongPress != null
                    ? () => widget.onVolumeLongPress!(volume.id)
                    : null,
                child: Padding(
                  padding: EdgeInsetsDirectional.only(
                    start:
                        (widget.desktopStyle ? 16.0 : AppSpacing.md) +
                        (isVolume
                            ? 0
                            : AppSpacing.sm *
                                  (row.chapter?.depth ?? 0).clamp(0, 4)),
                    end: widget.desktopStyle ? 16.0 : AppSpacing.md,
                  ),
                  child: Row(
                    children: [
                      if (isVolume || isIllustrations)
                        Container(
                          width: widget.desktopStyle ? 30 : 24,
                          height: widget.desktopStyle ? 30 : 24,
                          alignment: Alignment.center,
                          decoration: widget.desktopStyle
                              ? BoxDecoration(
                                  color: (selected || isIllustrations)
                                      ? cs.primary.withValues(
                                          alpha: isDark ? 0.18 : 0.12,
                                        )
                                      : (isDark
                                            ? Colors.white.withValues(
                                                alpha: 0.06,
                                              )
                                            : Colors.black.withValues(
                                                alpha: 0.04,
                                              )),
                                  borderRadius: BorderRadius.circular(8),
                                )
                              : null,
                          child: Icon(
                            isIllustrations
                                ? Icons.collections_outlined
                                : widget.selectionMode
                                ? volume.isSelected
                                      ? Icons.check_circle
                                      : Icons.radio_button_unchecked
                                : selected
                                ? Icons.bookmark_rounded
                                : Icons.menu_book_outlined,
                            size: widget.desktopStyle ? 16 : AppIconSize.lg,
                            color: (selected || isIllustrations)
                                ? cs.primary
                                : cs.onSurfaceVariant,
                          ),
                        )
                      else
                        Container(
                          width: 30,
                          height: 22,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: selected
                                ? cs.primary.withValues(
                                    alpha: isDark ? 0.24 : 0.16,
                                  )
                                : (isDark
                                      ? Colors.white.withValues(alpha: 0.06)
                                      : Colors.black.withValues(alpha: 0.045)),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '${row.number + 1}'.padLeft(2, '0'),
                            style: tt.labelSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: selected
                                  ? cs.primary
                                  : cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: isVolume || isIllustrations ? 1 : null,
                              overflow: isVolume || isIllustrations
                                  ? TextOverflow.ellipsis
                                  : null,
                              style: tt.bodyMedium?.copyWith(
                                fontWeight: (isVolume || selected)
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: !available
                                    ? cs.onSurface.withValues(alpha: 0.38)
                                    : selected
                                    ? cs.primary
                                    : cs.onSurface,
                              ),
                            ),
                            if (subtitle.isNotEmpty)
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tt.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            if (isVolume && volume.progressRatio != null) ...[
                              const SizedBox(height: 5),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  minHeight: 3,
                                  value: volume.progressRatio,
                                  backgroundColor: isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : Colors.black.withValues(alpha: 0.06),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (widget.desktopStyle &&
                          isVolume &&
                          chapterCountBadge.isNotEmpty) ...[
                        const SizedBox(width: AppSpacing.sm),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.06)
                                : Colors.black.withValues(alpha: 0.045),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            chapterCountBadge,
                            style: tt.labelSmall?.copyWith(
                              color: cs.onSurfaceVariant,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                      if (!isVolume && !isIllustrations && selected) ...[
                        const SizedBox(width: AppSpacing.sm),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: cs.primary.withValues(
                              alpha: isDark ? 0.18 : 0.12,
                            ),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.play_arrow_rounded,
                                size: 13,
                                color: cs.primary,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                '阅读中',
                                style: tt.labelSmall?.copyWith(
                                  color: cs.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (widget.desktopStyle && isIllustrations && available) ...[
                        const SizedBox(width: AppSpacing.sm),
                        Text(
                          '查看插图',
                          style: tt.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (isVolume && volume.trailing != null) volume.trailing!,
                      if (isVolume && volume.isDownloaded) ...[
                        const SizedBox(width: AppSpacing.sm),
                        Icon(
                          Icons.download_done,
                          size: AppIconSize.sm,
                          color: cs.primary,
                        ),
                      ],
                      if (!widget.selectionMode &&
                          (isVolume || isIllustrations)) ...[
                        const SizedBox(width: 6),
                        Icon(
                          isIllustrations
                              ? Icons.chevron_right_rounded
                              : _expanded.contains(volume.id)
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: AppIconSize.lg,
                          color: cs.onSurfaceVariant,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
