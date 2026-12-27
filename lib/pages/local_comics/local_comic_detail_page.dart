part of '../local_comics_page.dart';

class LocalComicDetailPage extends StatefulWidget {
  final String pathWord;
  final DownloadManager? downloads;

  const LocalComicDetailPage({
    super.key,
    required this.pathWord,
    this.downloads,
  });

  @override
  State<LocalComicDetailPage> createState() => _LocalComicDetailPageState();
}

class _LocalComicDetailPageState extends State<LocalComicDetailPage> {
  static const _continueReadingNameMaxLength = 10;
  static const _nextChapterNameMaxLength = 10;
  static const _locateBottomPadding = 80.0;

  late final _downloads = widget.downloads ?? DownloadManager();
  final _localFavorites = LocalComicFavoriteStore();
  final _readerSettings = ReaderSettings();
  final _chapterGridKey = GlobalKey();
  final Set<String> _selectedChapterIds = {};
  bool _selectionMode = false;
  bool _reversed = false;
  bool _didPopAfterDeletion = false;
  bool _briefExpanded = false;
  bool _savingAutoLocate = false;
  String? _selectedGroup;
  String? _historyGroup;
  int _locateRequest = 0;
  String? _locateHighlightedId;
  Timer? _locateHighlightTimer;
  String? _lastBrowseId;
  String? _lastBrowseName;
  int _lastBrowsePage = 1;
  int _lastBrowseTotalPage = 0;
  Set<String> _readChapterUuids = const <String>{};

  @override
  void initState() {
    super.initState();
    _downloads.addListener(_handleChanged);
    _localFavorites.addListener(_handleFavoriteChanged);
    unawaited(_localFavorites.init());
  }

  @override
  void dispose() {
    _locateHighlightTimer?.cancel();
    _downloads.removeListener(_handleChanged);
    _localFavorites.removeListener(_handleFavoriteChanged);
    super.dispose();
  }

  void _handleFavoriteChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _toggleLocalFavorite(
    LocalComicInfo info,
    int chapterCount,
  ) async {
    final added = await _localFavorites.toggle(
      pathWord: widget.pathWord,
      name: info.comic.name,
      coverPath: info.coverPath,
      chapterCount: chapterCount,
    );
    if (!mounted) return;
    showToast(context, added ? '已添加到本地收藏' : '已取消本地收藏');
  }

  void _handleChanged() {
    if (!mounted) return;
    final info = _downloads.getLocalComicInfo(widget.pathWord);
    if (info == null ||
        _downloads.downloadedChapters(widget.pathWord).isEmpty) {
      if (_didPopAfterDeletion) return;
      _didPopAfterDeletion = true;
      Navigator.pop(context);
      return;
    }
    final validIds = _downloads
        .downloadedChapters(widget.pathWord)
        .map((item) => item.chapterUuid)
        .toSet();
    _selectedChapterIds.removeWhere((id) => !validIds.contains(id));
    if (_selectedChapterIds.isEmpty) {
      _selectionMode = false;
    }
    setState(() {});
  }

  Future<void> _loadHistory({
    String? group,
    bool locateAfterLoad = false,
  }) async {
    final targetGroup = group ?? _selectedGroup ?? ReadingHistory.defaultGroup;
    final record = await ReadingHistory.get(
      widget.pathWord,
      group: targetGroup,
    );
    if (!mounted || targetGroup != _selectedGroup) return;
    setState(() {
      _lastBrowseId = record?.chapterUuid;
      _lastBrowseName = record?.chapterName;
      _lastBrowsePage = record?.page ?? 1;
      _lastBrowseTotalPage = record?.totalPage ?? 0;
      _readChapterUuids = <String>{...?record?.readChapterUuids};
    });
    if (locateAfterLoad) _scheduleLastReadLocation();
  }

  void _reloadHistoryAfterReading() {
    unawaited(
      _loadHistory(
        group: _selectedGroup,
        locateAfterLoad: _readerSettings.autoLocateLastReadChapter,
      ),
    );
  }

  void _selectGroup(String group) {
    if (group == _selectedGroup) return;
    _locateRequest++;
    _locateHighlightTimer?.cancel();
    setState(() {
      _selectedGroup = group;
      _historyGroup = group;
      _lastBrowseId = null;
      _lastBrowseName = null;
      _lastBrowsePage = 1;
      _lastBrowseTotalPage = 0;
      _readChapterUuids = const <String>{};
      _locateHighlightedId = null;
    });
    unawaited(
      _loadHistory(
        group: group,
        locateAfterLoad: _readerSettings.autoLocateLastReadChapter,
      ),
    );
  }

  DownloadedChapterSummary? _chapterByUuid(String id) {
    for (final entry in _downloads.downloadedChaptersGrouped(widget.pathWord)) {
      if (entry.group != _selectedGroup) continue;
      for (final chapter in entry.chapters) {
        if (chapter.chapterUuid == id) return chapter;
      }
    }
    return null;
  }

  Future<void> _toggleAutoLocate() async {
    if (_savingAutoLocate) return;
    final enabled = !_readerSettings.autoLocateLastReadChapter;
    setState(() => _savingAutoLocate = true);
    try {
      await _readerSettings.setAutoLocateLastReadChapter(enabled);
      if (!mounted) return;
      if (enabled) {
        _scheduleLastReadLocation();
      } else {
        _locateRequest++;
        _locateHighlightTimer?.cancel();
        if (_locateHighlightedId != null) {
          setState(() => _locateHighlightedId = null);
        }
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'local_comic.auto_locate',
        ),
      );
      if (!mounted) return;
      showToast(
        context,
        NetworkError.message(error, l10n: AppLocalizations.of(context)),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _savingAutoLocate = false);
    }
  }

  void _scheduleLastReadLocation() {
    final id = _lastBrowseId;
    if (id == null ||
        !_readerSettings.autoLocateLastReadChapter ||
        _selectionMode ||
        _chapterByUuid(id) == null) {
      return;
    }
    final request = ++_locateRequest;
    final group = _selectedGroup;
    bool isCurrent() =>
        mounted &&
        request == _locateRequest &&
        _readerSettings.autoLocateLastReadChapter &&
        _lastBrowseId == id &&
        _selectedGroup == group &&
        !_selectionMode &&
        (ModalRoute.of(context)?.isCurrent ?? true);

    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (!isCurrent()) return;
      // 下一帧再定位，等网格与底栏完成布局，避免目标卡片高度未定。
      binding.addPostFrameCallback((_) {
        if (isCurrent()) unawaited(_locateLastReadChapter(id, isCurrent));
      });
      binding.scheduleFrame();
    });
  }

  Future<void> _locateLastReadChapter(
    String id,
    bool Function() isCurrent,
  ) async {
    final gridContext = _chapterGridKey.currentContext;
    final grid = gridContext?.findRenderObject();
    if (gridContext == null || grid is! RenderSliverGrid || !grid.attached) {
      return;
    }
    final position = Scrollable.maybeOf(
      gridContext,
      axis: Axis.vertical,
    )?.position;
    if (position == null || !position.hasContentDimensions) return;

    final reversed = _reversed;
    final group = _selectedGroup;
    final chapters = _downloads
        .downloadedChaptersGrouped(widget.pathWord)
        .where((entry) => entry.group == group)
        .expand((entry) => entry.chapters)
        .toList(growable: false);
    final displayChapters = reversed
        ? chapters.reversed.toList(growable: false)
        : chapters;
    final index = displayChapters.indexWhere(
      (chapter) => chapter.chapterUuid == id,
    );
    if (index < 0) return;
    // 使用网格实际布局计算目标行，不要求离屏卡片已构建。
    final tile = grid.gridDelegate
        .getLayout(grid.constraints)
        .getGeometryForChildIndex(index);
    final gridStart = RenderAbstractViewport.of(
      grid,
    ).getOffsetToReveal(grid, 0).offset;
    final visibleExtent = (position.viewportDimension - _locateBottomPadding)
        .clamp(0.0, position.viewportDimension);
    final top = gridStart + tile.scrollOffset;
    final bottom = top + tile.mainAxisExtent;
    final current = position.pixels;
    if (top < current || bottom > current + visibleExtent) {
      final inset = ((visibleExtent - tile.mainAxisExtent) / 2).clamp(
        0.0,
        position.viewportDimension,
      );
      final offset = (top - inset).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      final duration = adaptiveDuration(
        context,
        const Duration(milliseconds: 240),
      );
      if (duration == Duration.zero) {
        position.jumpTo(offset);
      } else {
        await position.animateTo(
          offset,
          duration: duration,
          curve: Curves.easeOutCubic,
        );
      }
      // 手势打断滚动、切换分组或排序时，不在旧位置高亮。
      if (!gridContext.mounted ||
          !isCurrent() ||
          _reversed != reversed ||
          !identical(_chapterGridKey.currentContext, gridContext) ||
          (position.pixels - offset).abs() > 1) {
        return;
      }
    }

    _locateHighlightTimer?.cancel();
    setState(() => _locateHighlightedId = id);
    _locateHighlightTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _locateHighlightedId = null);
    });
  }

  bool get _isLastBrowseComplete {
    if (_lastBrowseTotalPage <= 0) return false;
    final unreadThreshold = _lastBrowseTotalPage <= 1
        ? 1
        : _lastBrowseTotalPage - 1;
    return _lastBrowsePage >= unreadThreshold;
  }

  String _continueReadingLabel() {
    final name = _truncateContinueReadingName(_lastBrowseName ?? '');
    if (_lastBrowseTotalPage > 1) {
      return name.isEmpty
          ? '$_lastBrowsePage/$_lastBrowseTotalPage'
          : '$name · $_lastBrowsePage/$_lastBrowseTotalPage';
    }
    return name;
  }

  String _truncateContinueReadingName(String name) =>
      _truncateChapterName(name, maxLength: _continueReadingNameMaxLength);

  String _truncateNextChapterName(String name) =>
      _truncateChapterName(name, maxLength: _nextChapterNameMaxLength);

  String _truncateChapterName(String name, {required int maxLength}) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '';
    final chars = trimmed.characters;
    if (chars.length <= maxLength) return trimmed;
    return '${chars.take(maxLength).toString()}...';
  }

  /// 在已下载章节中查找当前章节的下一章，未找到返回 null
  DownloadedChapterSummary? _findNextDownloadedChapter(
    List<DownloadedChapterSummary> chapters,
  ) {
    if (_lastBrowseId == null) return null;
    final index = chapters.indexWhere(
      (item) => item.chapterUuid == _lastBrowseId,
    );
    if (index < 0 || index + 1 >= chapters.length) return null;
    return chapters[index + 1];
  }

  /// 将 group key 映射为显示名（默认分组显示「本地」，其余优先取漫画分组表）。
  String _groupDisplayName(Comic comic, String group) {
    if (group == ReadingHistory.defaultGroup) {
      return AppLocalizations.of(context)!.historyModeLocal;
    }
    final named = comic.groups?[group]?.name;
    if (named != null && named.trim().isNotEmpty) return named;
    return group;
  }

  void _openAuthorWorks(comic_model.Author author) {
    final authorPathWord = author.pathWord.trim();
    if (authorPathWord.isEmpty) {
      showToast(
        context,
        AppLocalizations.of(context)!.comicDetailAuthorUnavailable,
        isError: true,
      );
      return;
    }

    final authorName = author.name.trim().isEmpty
        ? authorPathWord
        : author.name.trim();
    final sourceId = JmMangaSource.isJmPathWord(widget.pathWord)
        ? JmMangaSource.sourceId
        : null;
    context.pushNamed(
      AppRoutes.ranking,
      extra: RankingExtra(
        authorPathWord: authorPathWord,
        authorName: authorName,
        sourceId: sourceId,
      ),
    );
  }

  void _openThemeWorks(comic_model.Theme theme) {
    final themePathWord = theme.pathWord.trim();
    if (themePathWord.isEmpty) {
      showToast(
        context,
        AppLocalizations.of(context)!.comicDetailThemeUnavailable,
        isError: true,
      );
      return;
    }

    final themeName = theme.name.trim().isEmpty
        ? themePathWord
        : theme.name.trim();
    final sourceId = JmMangaSource.isJmPathWord(widget.pathWord)
        ? JmMangaSource.sourceId
        : null;
    context.pushNamed(
      AppRoutes.ranking,
      extra: RankingExtra(
        themePathWord: themePathWord,
        themeName: themeName,
        sourceId: sourceId,
      ),
    );
  }

  Widget _buildGroupSegments(
    Comic comic,
    List<({String group, List<DownloadedChapterSummary> chapters})> grouped,
    ColorScheme cs,
  ) {
    return Align(
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < grouped.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Builder(
                builder: (context) {
                  final entry = grouped[i];
                  final selected = entry.group == _selectedGroup;
                  final fgColor = selected ? cs.primary : cs.onSurfaceVariant;
                  return LiquidGlassButton(
                    key: i == 0 ? const ValueKey('local-comic-group') : null,
                    onPressed: selected
                        ? () {}
                        : () => _selectGroup(entry.group),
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
                          _groupDisplayName(comic, entry.group),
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
                          '${entry.chapters.length}',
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

  Widget _buildSortButton(ColorScheme cs) {
    final l10n = AppLocalizations.of(context)!;
    return Tooltip(
      message: _reversed ? l10n.sortReverse : l10n.sortNormal,
      child: LiquidGlassButton(
        key: const ValueKey('local-comic-sort'),
        onPressed: () => setState(() => _reversed = !_reversed),
        foregroundColor: cs.onSurface,
        minWidth: 38,
        minHeight: 38,
        padding: EdgeInsets.zero,
        pressedScale: 1.09,
        child: Icon(
          _reversed ? Icons.arrow_downward : Icons.arrow_upward,
          size: AppIconSize.lg,
        ),
      ),
    );
  }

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
            key: const ValueKey('local-comic-locate'),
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

  /// 渲染当前选中分组的章节网格。
  Widget _buildSelectedGroupChapterSliver(
    List<DownloadedChapterSummary> groupChapters,
    Comic comic,
    ColorScheme cs,
    TextTheme tt,
  ) {
    final displayChapters = _reversed
        ? groupChapters.reversed.toList()
        : groupChapters;
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      sliver: SliverGrid(
        key: _chapterGridKey,
        delegate: SliverChildBuilderDelegate((_, index) {
          final chapter = displayChapters[index];
          final selected = _selectedChapterIds.contains(chapter.chapterUuid);
          final isLastRead = _lastBrowseId == chapter.chapterUuid;
          final isRead = _readChapterUuids.contains(chapter.chapterUuid);
          return _LocalChapterCard(
            summary: chapter,
            selected: selected,
            isLastRead: isLastRead,
            isLocateHighlighted:
                isLastRead && _locateHighlightedId == chapter.chapterUuid,
            isRead: isRead,
            selectionMode: _selectionMode,
            onRetry: () => _retryChapter(chapter.chapterUuid),
            onTap: () {
              if (_selectionMode) {
                setState(() {
                  if (selected) {
                    _selectedChapterIds.remove(chapter.chapterUuid);
                  } else {
                    _selectedChapterIds.add(chapter.chapterUuid);
                  }
                  if (_selectedChapterIds.isEmpty) {
                    _selectionMode = false;
                  }
                });
                return;
              }
              context
                  .pushNamed(
                    AppRoutes.reader,
                    pathParameters: {
                      'pathWord': widget.pathWord,
                      'chapterUuid': chapter.chapterUuid,
                    },
                    extra: ReaderExtra(
                      comicName: comic.name,
                      group: _selectedGroup,
                      chapterName: chapter.chapterName,
                    ),
                  )
                  .then((_) => _reloadHistoryAfterReading());
            },
            onLongPress: () => setState(() {
              _selectionMode = true;
              _selectedChapterIds.add(chapter.chapterUuid);
            }),
          );
        }, childCount: displayChapters.length),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 120,
          mainAxisExtent: chapterTileExtent(
            MediaQuery.textScalerOf(context).scale(1),
          ),
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
        ),
      ),
    );
  }

  Future<void> _deleteSelected() async {
    if (_selectedChapterIds.isEmpty) return;
    final count = _selectedChapterIds.length;
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.deleteLocalChaptersTitle),
        content: Text(l10n.deleteChaptersConfirm(count)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancelButton),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.deleteButton),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await _downloads.deleteChapters(widget.pathWord, _selectedChapterIds);
    if (!mounted) return;
    showToast(context, l10n.deletedChaptersCount(count));
    final remain = _downloads.downloadedChapters(widget.pathWord);
    if (remain.isEmpty) {
      return;
    }
    setState(() {
      _selectedChapterIds.clear();
      _selectionMode = false;
    });
  }

  Future<void> _retryChapter(String chapterUuid) async {
    final l10n = AppLocalizations.of(context)!;
    final queued = await _downloads.retryChapter(widget.pathWord, chapterUuid);
    if (!mounted) return;
    if (queued) showToast(context, l10n.retryButton);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final info = _downloads.getLocalComicInfo(widget.pathWord);
    final chapters = _downloads.downloadedChapters(widget.pathWord);
    final grouped = _downloads.downloadedChaptersGrouped(widget.pathWord);

    if (info == null || chapters.isEmpty) {
      return const Scaffold(body: Center(child: ExpressiveLoadingIndicator()));
    }

    final comic = info.comic;

    // 分组排序：默认分组固定置顶，其余按漫画分组表定义顺序，
    // 未登记在 groups 中的分组追加到末尾（按章节数倒序次要排序）。
    final groupOrder = comic.groups?.keys.toList(growable: false) ?? const [];
    int groupRank(String g) {
      if (g == ReadingHistory.defaultGroup) return -1;
      final idx = groupOrder.indexOf(g);
      return idx == -1 ? groupOrder.length : idx;
    }

    grouped.sort((a, b) {
      final ra = groupRank(a.group);
      final rb = groupRank(b.group);
      if (ra != rb) return ra.compareTo(rb);
      return b.chapters.length.compareTo(a.chapters.length);
    });

    // 初始化/校正当前选中分组：保持上次选择，否则回退到第一个分组。
    final groupKeys = grouped.map((e) => e.group).toSet();
    if (_selectedGroup == null || !groupKeys.contains(_selectedGroup)) {
      _selectedGroup = grouped.isNotEmpty
          ? grouped.first.group
          : ReadingHistory.defaultGroup;
    }
    final selectedGroup = _selectedGroup!;
    final selectedGroupChapters = grouped
        .firstWhere(
          (e) => e.group == selectedGroup,
          orElse: () => grouped.first,
        )
        .chapters;
    final nextChapter = _findNextDownloadedChapter(selectedGroupChapters);

    // 首次进入或删除导致分组变化时，按当前分组重新读取阅读记录。
    if (_historyGroup != selectedGroup) {
      _historyGroup = selectedGroup;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            _historyGroup != selectedGroup ||
            _selectedGroup != selectedGroup) {
          return;
        }
        unawaited(
          _loadHistory(
            group: selectedGroup,
            locateAfterLoad: _readerSettings.autoLocateLastReadChapter,
          ),
        );
      });
    }

    final l10n = AppLocalizations.of(context)!;
    // 宽屏（横屏/宽窗口）与漫画详情页同款双栏：左侧封面信息 + 简介，
    // 右侧章节标题/分组/网格，避免宽屏下内容被整行拉满。
    final size = MediaQuery.sizeOf(context);
    final isWide = comicDetailUsesTwoPane(size);
    final authors = comic.authors
        .where((author) => author.name.trim().isNotEmpty)
        .toList();

    final infoSlivers = <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          // 信息卡与漫画详情页同款：作者/状态/地区/主题 chips、热度、更新时间；
          // 以下载的 comic.json 实际包含的字段为准，缺失的行不显示。
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: AppRadius.lgR,
                  boxShadow: AppShadows.md(cs),
                ),
                child: ClipRRect(
                  borderRadius: AppRadius.lgR,
                  child: SizedBox(
                    width: 120,
                    height: 160,
                    child:
                        info.coverPath != null &&
                            LocalImageSource.exists(info.coverPath!)
                        ? CoverBrightnessFilter(
                            child: Image(
                              image: LocalImageSource.provider(info.coverPath!),
                              fit: BoxFit.cover,
                            ),
                          )
                        : Container(
                            color: cs.surfaceContainerHighest,
                            child: Icon(
                              Icons.broken_image,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (authors.isNotEmpty ||
                        comic.status != null ||
                        comic.region != null ||
                        comic.themes.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final author in authors)
                            AuthorChip(
                              author: author,
                              onTap: () => _openAuthorWorks(author),
                            ),
                          if (comic.status != null)
                            InfoChip(
                              icon: Icons.timelapse,
                              label: comic.status!['display']?.toString() ?? '',
                              color: cs.primary.withValues(alpha: 0.12),
                              textColor: cs.primary,
                            ),
                          if (comic.region != null)
                            InfoChip(
                              icon: Icons.public,
                              label: comic.region!['display']?.toString() ?? '',
                              color: cs.secondary.withValues(alpha: 0.12),
                              textColor: cs.secondary,
                            ),
                          for (final theme in comic.themes)
                            ThemeChip(
                              theme: theme,
                              onTap: () => _openThemeWorks(theme),
                              color: cs.tertiary.withValues(alpha: 0.12),
                              textColor: cs.tertiary,
                            ),
                        ],
                      ),
                    if (comic.popular > 0) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(
                            Icons.local_fire_department,
                            size: 14,
                            color: cs.primary,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Text(
                            formatPopularCount(context, comic.popular),
                            style: tt.labelSmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (comic.datetimeUpdated != null &&
                        comic.datetimeUpdated!.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Row(
                        children: [
                          Icon(
                            Icons.update,
                            size: 14,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Text(
                            TimeFormat.relativeOf(comic.datetimeUpdated!, l10n),
                            style: tt.labelSmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      if (comic.brief != null && comic.brief!.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            // 与漫画详情页一致：竖屏默认折叠 3 行，点击展开/收起；
            // 宽屏左栏空间充裕，默认展开。
            child: Builder(
              builder: (context) {
                final expanded =
                    _briefExpanded ||
                    comicDetailUsesTwoPane(MediaQuery.sizeOf(context));
                return GestureDetector(
                  onTap: () => setState(() => _briefExpanded = !_briefExpanded),
                  child: Text(
                    comic.brief!,
                    maxLines: expanded ? null : 3,
                    overflow: expanded ? null : TextOverflow.ellipsis,
                    style: tt.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Builder(
            builder: (context) {
              final isFav = _localFavorites.isFavorited(widget.pathWord);
              final fg = isFav ? cs.primary : cs.onSurface;
              return Row(
                children: [
                  LiquidGlassButton(
                    key: const ValueKey('local-comic-favorite'),
                    onPressed: () =>
                        unawaited(_toggleLocalFavorite(info, chapters.length)),
                    selected: isFav,
                    tint: isFav ? cs.primary : null,
                    foregroundColor: fg,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 10,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isFav
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          size: 18,
                          color: fg,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          isFav ? '已收藏' : '收藏',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: fg,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ];

    final chapterSlivers = <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
          child: Row(
            children: [
              Expanded(child: _buildGroupSegments(comic, grouped, cs)),
              _buildChapterListActions(cs),
            ],
          ),
        ),
      ),
      _buildSelectedGroupChapterSliver(selectedGroupChapters, comic, cs, tt),
    ];

    final Widget bodyContent;
    if (isWide) {
      final leftWidth = comicDetailInfoPaneWidth(size);
      bodyContent = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: leftWidth,
            child: CustomScrollView(slivers: infoSlivers),
          ),
          VerticalDivider(
            width: 1,
            thickness: 1,
            color: cs.outlineVariant.withValues(alpha: 0.24),
          ),
          Expanded(child: CustomScrollView(slivers: chapterSlivers)),
        ],
      );
    } else {
      bodyContent = CustomScrollView(
        slivers: [...infoSlivers, ...chapterSlivers],
      );
    }

    return StudioAmbientBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            _selectionMode
                ? l10n.selectedCount(_selectedChapterIds.length, l10n.chapterUnit)
                : comic.name,
          ),
          actions: [
            if (!_selectionMode)
              IconButton(
                onPressed: () =>
                    unawaited(_toggleLocalFavorite(info, chapters.length)),
                icon: Icon(
                  _localFavorites.isFavorited(widget.pathWord)
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: _localFavorites.isFavorited(widget.pathWord)
                      ? cs.primary
                      : null,
                ),
                tooltip: _localFavorites.isFavorited(widget.pathWord)
                    ? '取消本地收藏'
                    : '收藏本地漫画',
              ),
            if (!_selectionMode)
              IconButton(
                onPressed: () => context.pushNamed(
                  AppRoutes.comicDetail,
                  pathParameters: {'pathWord': widget.pathWord},
                  extra: ComicDetailExtra(initialComic: comic),
                ),
                icon: const Icon(Icons.public),
                tooltip: l10n.viewOnlineDetail,
              ),
            if (!_selectionMode)
              IconButton(
                onPressed: () => setState(() => _selectionMode = true),
                icon: const Icon(Icons.checklist),
                tooltip: l10n.manageChapters,
              ),
            if (_selectionMode) ...[
              IconButton(
                onPressed: () => setState(() {
                  _selectedChapterIds
                    ..clear()
                    ..addAll(chapters.map((item) => item.chapterUuid));
                }),
                icon: const Icon(Icons.select_all),
                tooltip: l10n.selectAll,
              ),
              IconButton(
                onPressed: _selectedChapterIds.isEmpty ? null : _deleteSelected,
                icon: const Icon(Icons.delete_outline),
                tooltip: l10n.deleteButton,
              ),
              IconButton(
                onPressed: () => setState(() {
                  _selectionMode = false;
                  _selectedChapterIds.clear();
                }),
                icon: const Icon(Icons.close),
                tooltip: l10n.cancelButton,
              ),
            ],
          ],
        ),
        body: Stack(
          children: [
            bodyContent,
            if (_lastBrowseId != null)
              Positioned(
                right: 16,
                bottom: 16,
                child: Wrap(
                  spacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.end,
                  children: [
                    if (nextChapter != null && _isLastBrowseComplete)
                      FloatingActionButton.extended(
                        heroTag: 'local_next_chapter',
                        onPressed: () => context
                            .pushNamed(
                              AppRoutes.reader,
                              pathParameters: {
                                'pathWord': widget.pathWord,
                                'chapterUuid': nextChapter.chapterUuid,
                              },
                              extra: ReaderExtra(
                                comicName: comic.name,
                                group: selectedGroup,
                                chapterName: nextChapter.chapterName,
                              ),
                            )
                            .then((_) => _reloadHistoryAfterReading()),
                        icon: const Icon(Icons.skip_next, size: 20),
                        label: Text(
                          _truncateNextChapterName(nextChapter.chapterName),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    FloatingActionButton.extended(
                      heroTag: 'local_continue_reading',
                      onPressed: () => context
                          .pushNamed(
                            AppRoutes.reader,
                            pathParameters: {
                              'pathWord': widget.pathWord,
                              'chapterUuid': _lastBrowseId!,
                            },
                            extra: ReaderExtra(
                              comicName: comic.name,
                              group: selectedGroup,
                              chapterName: _lastBrowseName ?? '',
                              initialPage: _lastBrowsePage,
                            ),
                          )
                          .then((_) => _reloadHistoryAfterReading()),
                      icon: const Icon(Icons.play_arrow, size: 20),
                      label: Text(
                        _continueReadingLabel(),
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
