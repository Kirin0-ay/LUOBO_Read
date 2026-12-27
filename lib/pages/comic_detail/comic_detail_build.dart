part of '../comic_detail_page.dart';

extension _ComicDetailUiBuilders on _ComicDetailPageState {
  Future<void> _refresh() async {
    _exitSelectionMode();
    _chapterPageCache.clear();
    await _loadLocalHistory();
    await _loadComic();
  }

  Widget _buildGroupSegments(Comic comic) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final entries = comic.groups!.entries.toList();

    return Align(
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < entries.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Builder(
                builder: (context) {
                  final entry = entries[i];
                  final selected = entry.key == _selectedGroup;
                  final fgColor = selected ? cs.primary : cs.onSurfaceVariant;
                  return LiquidGlassButton(
                    onPressed: selected
                        ? () {}
                        : () async {
                            final group = entry.key;
                            _setState(() => _selectedGroup = group);
                            await _loadLocalHistory(group: group);
                            await _loadChapterPageForHistory(group: group);
                          },
                    selected: selected,
                    tint: selected ? cs.primary : null,
                    foregroundColor: fgColor,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          entry.value.name,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: fgColor,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${entry.value.count}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: fgColor.withValues(alpha: 0.76),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildChapterListActions(ColorScheme cs) => Padding(
    padding: const EdgeInsets.only(left: AppSpacing.sm),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildSortButton(cs),
        const SizedBox(width: 8),
        _buildAutoLocateButton(cs),
      ],
    ),
  );

  Widget _buildAutoLocateButton(ColorScheme cs) => ListenableBuilder(
    listenable: _readerSettings,
    builder: (context, _) {
      final l10n = AppLocalizations.of(context)!;
      final enabled = _readerSettings.autoLocateLastReadChapter;
      return Tooltip(
        message: enabled
            ? l10n.comicDetailDisableAutoLocate
            : l10n.comicDetailEnableAutoLocate,
        child: Semantics(
          toggled: enabled,
          child: LiquidGlassButton(
            onPressed: _savingAutoLocate ? null : _toggleAutoLocate,
            selected: enabled,
            tint: enabled ? cs.primary : null,
            foregroundColor: enabled ? cs.primary : cs.onSurface,
            minWidth: 38,
            minHeight: 38,
            padding: EdgeInsets.zero,
            pressedScale: 1.09,
            child: Icon(
              enabled ? Icons.my_location : Icons.location_searching,
              size: AppIconSize.lg,
            ),
          ),
        ),
      );
    },
  );

  Widget _buildSortButton(ColorScheme cs) {
    return Tooltip(
      message: _reversed
          ? AppLocalizations.of(context)!.sortReverse
          : AppLocalizations.of(context)!.sortNormal,
      child: LiquidGlassButton(
        onPressed: () => _setState(() => _reversed = !_reversed),
        selected: _reversed,
        tint: _reversed ? cs.primary : null,
        foregroundColor: _reversed ? cs.primary : cs.onSurface,
        minWidth: 38,
        minHeight: 38,
        padding: EdgeInsets.zero,
        pressedScale: 1.09,
        child: Icon(
          _reversed ? Icons.arrow_downward : Icons.arrow_upward,
          size: 20,
        ),
      ),
    );
  }

  Widget _buildDownloadToolbar() {
    final pendingCount = _downloads.pendingCountForComic(widget.pathWord);
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: _selectionMode
          ? Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton(
                  onPressed: _displayChapters.any(_isChapterSelectable)
                      ? _selectAllVisibleDownloadable
                      : null,
                  child: Text(AppLocalizations.of(context)!.selectAll),
                ),
                FilledButton(
                  onPressed: _selectedChapterIds.isEmpty
                      ? null
                      : _downloadSelectedChapters,
                  child: Text(
                    AppLocalizations.of(
                      context,
                    )!.comicDetailDownloadSelectedCount(
                      _selectedChapterIds.length,
                    ),
                  ),
                ),
                OutlinedButton(
                  onPressed: _showDownloadSettings,
                  child: Text(
                    AppLocalizations.of(context)!.downloadSettingsTitle,
                  ),
                ),
              ],
            )
          : Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (pendingCount > 0)
                  ActionChip(
                    avatar: SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: cs.primary,
                      ),
                    ),
                    label: Text(
                      AppLocalizations.of(
                        context,
                      )!.comicDetailSequentialDownloading(pendingCount),
                    ),
                    onPressed: () => context
                        .pushNamed(
                          AppRoutes.downloadCenter,
                          queryParameters: {'tab': '2'},
                        )
                        .then((_) => _handleDownloadChanged()),
                  ),
              ],
            ),
    );
  }

  Widget _buildChapterCard(Chapter chapter, {bool desktopStyle = false}) {
    final isLastRead = _lastBrowseId == chapter.uuid;
    final isRead = _readChapterUuids.contains(chapter.uuid);
    final isDownloaded = _isChapterDownloaded(chapter.uuid);
    final isQueued = _isChapterQueued(chapter.uuid);
    final isDownloading = _downloads.isDownloading(
      widget.pathWord,
      chapter.uuid,
    );
    final progress = _downloads.progressOf(widget.pathWord, chapter.uuid);
    final isSelected = _selectedChapterIds.contains(chapter.uuid);

    // 已下载时右上角有勾选徽标，副标题仍显示页数即可
    final subtitle = isDownloading && progress != null
        ? AppLocalizations.of(
            context,
          )!.comicDetailDownloadProgress(progress.completed, progress.total)
        : isQueued
        ? AppLocalizations.of(context)!.comicDetailQueued
        : '${chapter.size}P';

    return ChapterCard(
      name: chapter.name,
      subtitle: subtitle,
      isSelected: isSelected,
      isLastRead: isLastRead,
      isLocateHighlighted: isLastRead && _locateHighlightedId == chapter.uuid,
      isRead: isRead,
      isDownloaded: isDownloaded,
      desktopStyle: desktopStyle,
      progressRatio: isDownloading && progress != null ? progress.ratio : null,
      onTap: () {
        if (_selectionMode) {
          _toggleChapterSelection(chapter);
          return;
        }
        _openReader(chapter);
      },
      onLongPress: _selectionMode || !_isChapterSelectable(chapter)
          ? null
          : () => _enterSelectionMode(chapter.uuid),
    );
  }

  Widget _hero(String Function(String base) tagOf, Widget child) {
    final base = widget.heroTagBase;
    if (base == null) return child;
    return AppHero(
      tag: tagOf(base),
      createRectTween: ComicHeroTags.createRectTween,
      placeholderBuilder: _buildHeroPlaceholder,
      child: child,
    );
  }

  Widget _buildHeroPlaceholder(
    BuildContext context,
    Size heroSize,
    Widget child,
  ) {
    return SizedBox(width: heroSize.width, height: heroSize.height);
  }

  Widget _buildDetailActions(Comic comic) {
    final cs = Theme.of(context).colorScheme;

    Widget buildActionPill({
      required VoidCallback? onPressed,
      required IconData icon,
      required String label,
      bool active = false,
    }) {
      return LiquidGlassButton(
        onPressed: onPressed,
        selected: active,
        tint: active ? cs.primary : null,
        foregroundColor: active ? cs.primary : cs.onSurface,
        minHeight: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        pressedScale: 1.06,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Row(
      children: [
        Expanded(
          child: buildActionPill(
            onPressed:
                _selectionMode || _displayChapters.any(_isChapterSelectable)
                ? _toggleDownloadSelectionMode
                : null,
            icon: _selectionMode
                ? Icons.close
                : Icons.download_for_offline_outlined,
            label: _selectionMode
                ? AppLocalizations.of(context)!.cancelButton
                : AppLocalizations.of(context)!.downloadActionButton,
            active: _selectionMode,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: buildActionPill(
            onPressed: comic.uuid == null || comic.uuid!.isEmpty
                ? null
                : _showComicComments,
            icon: Icons.forum_outlined,
            label: AppLocalizations.of(context)!.chapterCommentsComment,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: StudioClickSpark(
            sparkRadius: 22,
            child: buildActionPill(
              onPressed: _collectStateLoading || _collecting
                  ? null
                  : _toggleCollect,
              // 用爱心区分「收藏」（本地漫画收藏）与右上角的「书签」（阅读进度书签）。
              icon: _isCollected ? Icons.favorite : Icons.favorite_border,
              label: _isCollected
                  ? AppLocalizations.of(context)!.alreadyCollectedLabel
                  : AppLocalizations.of(context)!.collectButton,
              active: _isCollected,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildGlassPane(
    BuildContext context, {
    required Widget child,
    double borderRadius = 24,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = prefersReducedMotion(context);
    final radius = BorderRadius.circular(borderRadius);

    final surface = DecoratedBox(
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.055)
            : Colors.white.withValues(alpha: 0.72),
        borderRadius: radius,
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.10)
              : Colors.white.withValues(alpha: 0.88),
        ),
      ),
      child: child,
    );

    return ClipRRect(
      borderRadius: radius,
      child: reduceMotion
          ? surface
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: surface,
            ),
    );
  }

  Widget _buildDesktopHeroCard(ColorScheme cs, TextTheme tt, Comic comic) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final authors = comic.authors
        .where((author) => author.name.trim().isNotEmpty)
        .toList();
    final selectedGroupCount =
        comic.groups?[_selectedGroup]?.count ?? _chapters.length;
    final downloadedCount = _downloads.downloadedChapterIds(widget.pathWord).length;
    final readCount = _readChapterUuids.length;
    final canStartReading = _canShowLastBrowseAction || _chapters.isNotEmpty;
    final primaryReadLabel = _canShowLastBrowseAction
        ? _continueReadingLabel()
        : (_chapters.isNotEmpty
              ? '开始阅读 · ${_chapters.first.name}'
              : '开始阅读');

    ButtonStyle glassPillStyle({bool active = false}) {
      return FilledButton.styleFrom(
        backgroundColor: active
            ? cs.primary.withValues(alpha: isDark ? 0.24 : 0.15)
            : Colors.white.withValues(alpha: isDark ? 0.08 : 0.78),
        foregroundColor: active ? cs.primary : cs.onSurface,
        disabledBackgroundColor: Colors.white.withValues(
          alpha: isDark ? 0.04 : 0.40,
        ),
        disabledForegroundColor: cs.onSurface.withValues(alpha: 0.38),
        elevation: 0,
        shadowColor: Colors.transparent,
        side: BorderSide(
          color: active
              ? cs.primary.withValues(alpha: isDark ? 0.48 : 0.36)
              : Colors.white.withValues(alpha: isDark ? 0.13 : 0.90),
          width: 0.85,
        ),
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: const StadiumBorder(),
      );
    }

    Widget statPill(IconData icon, String label, {Color? iconColor}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: isDark ? 0.055 : 0.62),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: Colors.white.withValues(alpha: isDark ? 0.08 : 0.82),
            width: 0.85,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: iconColor ?? cs.onSurfaceVariant),
            const SizedBox(width: 5),
            Text(
              label,
              style: tt.labelSmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.82),
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      );
    }

    return _buildGlassPane(
      context,
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _hero(
              ComicHeroTags.cover,
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: isDark ? 0.18 : 0.92),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.42 : 0.16,
                      ),
                      blurRadius: 28,
                      offset: const Offset(0, 14),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(15),
                  child: CoverBrightnessFilter(
                    child: CoverImage(
                      url: comic.cover,
                      width: 214,
                      height: 294,
                      placeholder: ColoredBox(
                        color: cs.surfaceContainerHighest,
                      ),
                      errorWidget: Container(
                        color: cs.surfaceContainerHighest,
                        child: Icon(
                          Icons.broken_image,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 30),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    comic.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: tt.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (authors.isNotEmpty ||
                      comic.status != null ||
                      comic.region != null ||
                      comic.themes.isNotEmpty)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final author in authors)
                          AuthorChip(
                            author: author,
                            onTap: () => _openAuthorWorks(author),
                          ),
                        if (comic.status != null)
                          InfoChip(
                            icon: Icons.timelapse,
                            label: comic.status!['display'] ?? '',
                            color: cs.primary.withValues(alpha: 0.16),
                            textColor: cs.primary,
                          ),
                        if (comic.region != null)
                          InfoChip(
                            icon: Icons.public,
                            label: comic.region!['display'] ?? '',
                            color: cs.secondary.withValues(alpha: 0.16),
                            textColor: cs.secondary,
                          ),
                        for (final theme in comic.themes)
                          ThemeChip(
                            theme: theme,
                            onTap: () => _openThemeWorks(theme),
                            color: cs.tertiary.withValues(alpha: 0.16),
                            textColor: cs.tertiary,
                          ),
                      ],
                    ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      if (comic.popular > 0)
                        statPill(
                          Icons.local_fire_department_rounded,
                          formatPopularCount(context, comic.popular),
                          iconColor: cs.primary,
                        ),
                      if (comic.datetimeUpdated != null)
                        statPill(
                          Icons.schedule_rounded,
                          TimeFormat.relativeOf(
                            comic.datetimeUpdated!,
                            AppLocalizations.of(context)!,
                          ),
                        ),
                      if (selectedGroupCount > 0)
                        statPill(
                          Icons.menu_book_rounded,
                          '共 $selectedGroupCount 话',
                        ),
                      if (readCount > 0)
                        statPill(
                          Icons.check_circle_outline_rounded,
                          '已读 $readCount 话',
                          iconColor: cs.primary,
                        ),
                      if (downloadedCount > 0)
                        statPill(
                          Icons.download_done_rounded,
                          '已缓存 $downloadedCount 话',
                        ),
                    ],
                  ),
                  if (comic.brief != null && comic.brief!.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Divider(
                        height: 1,
                        color: cs.outlineVariant.withValues(alpha: 0.22),
                      ),
                    ),
                    BookBrief(
                      text: comic.brief!,
                      expanded: true,
                      onToggle: () =>
                          _setState(() => _briefExpanded = !_briefExpanded),
                    ),
                  ],
                  const SizedBox(height: 22),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      StudioPressScale(
                        child: FilledButton.icon(
                          onPressed: !canStartReading
                              ? null
                              : () {
                                  if (_canShowLastBrowseAction) {
                                    _continueReading();
                                  } else if (_chapters.isNotEmpty) {
                                    _openReader(_chapters.first);
                                  }
                                },
                          icon: const Icon(Icons.play_arrow_rounded, size: 22),
                          label: Text(
                            primaryReadLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14.5,
                            ),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: cs.primary,
                            foregroundColor: cs.onPrimary,
                            elevation: 0,
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            shape: const StadiumBorder(),
                          ),
                        ),
                      ),
                      StudioClickSpark(
                        sparkRadius: 24,
                        child: StudioPressScale(
                          child: FilledButton.tonalIcon(
                            onPressed: _collectStateLoading || _collecting
                                ? null
                                : _toggleCollect,
                            icon: Icon(
                              _isCollected
                                  ? Icons.favorite
                                  : Icons.favorite_border,
                              size: 18,
                            ),
                            label: Text(
                              _isCollected
                                  ? AppLocalizations.of(
                                      context,
                                    )!.alreadyCollectedLabel
                                  : AppLocalizations.of(context)!.collectButton,
                            ),
                            style: glassPillStyle(active: _isCollected),
                          ),
                        ),
                      ),
                      StudioPressScale(
                        child: FilledButton.tonalIcon(
                          onPressed:
                              _selectionMode ||
                                  _displayChapters.any(_isChapterSelectable)
                              ? _toggleDownloadSelectionMode
                              : null,
                          icon: Icon(
                            _selectionMode
                                ? Icons.close
                                : Icons.download_for_offline_outlined,
                            size: 18,
                          ),
                          label: Text(
                            _selectionMode
                                ? AppLocalizations.of(context)!.cancelButton
                                : AppLocalizations.of(
                                    context,
                                  )!.downloadActionButton,
                          ),
                          style: glassPillStyle(active: _selectionMode),
                        ),
                      ),
                      StudioPressScale(
                        child: FilledButton.tonalIcon(
                          onPressed: comic.uuid == null || comic.uuid!.isEmpty
                              ? null
                              : _showComicComments,
                          icon: const Icon(Icons.forum_outlined, size: 18),
                          label: Text(
                            AppLocalizations.of(
                              context,
                            )!.chapterCommentsComment,
                          ),
                          style: glassPillStyle(),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 电脑端/横屏（宽 > 高且 ≥640）采用居中 1220px 画报式布局：
  /// 顶部大封面 Hero 信息横幅 + 下方自适应高度毛玻璃章节目录，彻底消除大屏空旷感；
  /// 竖屏维持原单列滚动布局。
  Widget _buildBody(ColorScheme cs, TextTheme tt) {
    final comic = _comic!;
    final size = MediaQuery.sizeOf(context);
    final isWide = comicDetailUsesTwoPane(size);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (!isWide) {
      final comicInfo = _buildComicInfo(cs, tt, comic);
      final chapterControls = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildDetailActionRow(comic),
          ..._buildChapterControls(cs, comic),
        ],
      );
      final chapterSlivers = _buildChapterSlivers();

      // 封面和简介先随手势滚出，章节工具栏留在顶部，网格用满下方空间。
      return RefreshIndicator(
        onRefresh: _refresh,
        child: RawScrollbar(
          controller: _detailScrollController,
          thumbColor: cs.onSurfaceVariant.withValues(alpha: 0.28),
          thickness: 3,
          radius: const Radius.circular(AppRadius.full),
          crossAxisMargin: AppSpacing.xs,
          child: CustomScrollView(
            controller: _detailScrollController,
            scrollBehavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            slivers: [
              SliverToBoxAdapter(key: _comicInfoKey, child: comicInfo),
              PinnedHeaderSliver(
                key: _chapterControlsKey,
                child: AnimatedBuilder(
                  animation: _detailScrollController,
                  child: chapterControls,
                  builder: (context, child) {
                    final offset = _detailScrollController.hasClients
                        ? _detailScrollController.offset
                        : 0.0;
                    // 静止在顶部时完全透明，消除暗黑横条断层；仅在滚动吸顶覆盖章节网格时柔和渐入磨砂层。
                    final pinT = ((offset - 44.0) / 72.0).clamp(0.0, 1.0);
                    if (pinT <= 0.005) {
                      return child!;
                    }
                    final reduceMotion = prefersReducedMotion(context);
                    final veilColor =
                        (isDark
                                ? const Color(0xFF0E121D)
                                : const Color(0xFFF2F4F9))
                            .withValues(alpha: (isDark ? 0.56 : 0.68) * pinT);
                    Widget surface = DecoratedBox(
                      decoration: BoxDecoration(
                        color: veilColor,
                        border: Border(
                          bottom: BorderSide(
                            color: (isDark ? Colors.white : Colors.black)
                                .withValues(
                                  alpha: (isDark ? 0.08 : 0.06) * pinT,
                                ),
                            width: 0.6,
                          ),
                        ),
                      ),
                      child: child,
                    );
                    if (!reduceMotion && pinT > 0.08) {
                      surface = ClipRect(
                        child: BackdropFilter(
                          filter: ImageFilter.blur(
                            sigmaX: 14.0 * pinT,
                            sigmaY: 14.0 * pinT,
                          ),
                          child: surface,
                        ),
                      );
                    }
                    return surface;
                  },
                ),
              ),
              ...chapterSlivers,
            ],
          ),
        ),
      );
    }

    final horizontalInset = ((size.width - 1220) / 2).clamp(24.0, 320.0);
    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        controller: _detailScrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              horizontalInset,
              6,
              horizontalInset,
              20,
            ),
            sliver: SliverToBoxAdapter(
              key: _comicInfoKey,
              child: _buildDesktopHeroCard(cs, tt, comic),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              horizontalInset,
              0,
              horizontalInset,
              _readingActionsBottomPadding + 16,
            ),
            sliver: DecoratedSliver(
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.055)
                    : Colors.white.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.10)
                      : Colors.white.withValues(alpha: 0.88),
                ),
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    key: _chapterControlsKey,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ..._buildChapterControls(
                            cs,
                            comic,
                            showDesktopHeading: true,
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                            child: Divider(
                              height: 1,
                              color: cs.outlineVariant.withValues(alpha: 0.20),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ..._buildChapterSlivers(desktopStyle: true),
                  const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
