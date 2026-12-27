part of '../browse_history_page.dart';

enum _ComicHistorySource {
  local,
  hotmanga,
  jmcomic;

  String get label => switch (this) {
    _ComicHistorySource.local => '本地',
    _ComicHistorySource.hotmanga => '热辣',
    _ComicHistorySource.jmcomic => 'JMComic',
  };

  String get emptyHint => switch (this) {
    _ComicHistorySource.local => '暂无本地漫画浏览记录',
    _ComicHistorySource.hotmanga => '暂无热辣漫画浏览记录',
    _ComicHistorySource.jmcomic => '暂无 JMComic 浏览记录',
  };

  IconData get icon => switch (this) {
    _ComicHistorySource.local => Icons.folder_rounded,
    _ComicHistorySource.hotmanga => Icons.local_fire_department_rounded,
    _ComicHistorySource.jmcomic => Icons.auto_stories_rounded,
  };

  Color accentColor(ColorScheme cs) => switch (this) {
    _ComicHistorySource.local => const Color(0xFF60A5FA),
    _ComicHistorySource.hotmanga => cs.primary,
    _ComicHistorySource.jmcomic => const Color(0xFFA78BFA),
  };
}

class _LocalReadingHistoryTab extends ConsumerStatefulWidget {
  const _LocalReadingHistoryTab({
    super.key,
    required this.novel,
    required this.searchQuery,
    this.onCountChanged,
  });

  final bool novel;
  final String searchQuery;
  final ValueChanged<int>? onCountChanged;

  @override
  ConsumerState<_LocalReadingHistoryTab> createState() =>
      _LocalReadingHistoryTabState();
}

class _LocalReadingHistoryTabState
    extends ConsumerState<_LocalReadingHistoryTab>
    with AutomaticKeepAliveClientMixin {
  late final NovelReadingStore _novelStore = ref.read(
    novelReadingStoreProvider,
  );
  List<_LocalHistoryEntry> _items = [];
  Object? _error;
  bool _loading = true;
  bool _deleting = false;
  bool _opening = false;
  int _generation = 0;
  bool _allExpanded = true;
  bool _allSectionCollapsed = false;
  final Set<_ComicHistorySource> _collapsedSources = {
    ..._ComicHistorySource.values,
  };
  _ComicHistorySource? _selectedSource;

  @override
  bool get wantKeepAlive => true;

  Future<void> clearAll() => _remove();

  @override
  void initState() {
    super.initState();
    (widget.novel ? NovelReadingStore.changes : ReadingHistory.changes)
        .addListener(_onHistoryChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    (widget.novel ? NovelReadingStore.changes : ReadingHistory.changes)
        .removeListener(_onHistoryChanged);
    super.dispose();
  }

  void _onHistoryChanged() {
    // 阅读器返回和删除完成时会统一刷新，避免翻页时反复扫描整个历史库。
    if (_opening || _deleting) return;
    unawaited(_load());
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = <_LocalHistoryEntry>[];
      if (widget.novel) {
        for (final progress in await _novelStore.readRecent(limit: null)) {
          items.add(
            _LocalHistoryEntry(
              pathWord: progress.pathWord,
              name: progress.name.isEmpty ? progress.pathWord : progress.name,
              novel: progress,
            ),
          );
        }
      } else {
        final downloads = DownloadManager();
        await downloads.init();
        for (final entry in await ReadingHistory.readRecent()) {
          final localInfo = downloads.getLocalComicInfo(entry.pathWord);
          var name = entry.record.comicName;
          if (name.trim().isEmpty) {
            name = localInfo?.comic.name ?? '';
          }
          if (name.trim().isEmpty) {
            // 旧进度没有书名，只补已有缓存，不为展示记录发网络请求。
            try {
              final cached = await ComicDetailRepository(
                entry.pathWord,
              ).loadFromCache();
              name = cached?.comic.name ?? '';
            } catch (error, stack) {
              _log(error, stack, 'cached_name');
            }
          }
          String? localCoverPath;
          final infoCover = localInfo?.coverPath?.trim() ?? '';
          if (infoCover.isNotEmpty && LocalImageSource.exists(infoCover)) {
            localCoverPath = infoCover;
          } else {
            final recordCover = entry.record.cover.trim();
            final isHttp =
                recordCover.startsWith('http://') ||
                recordCover.startsWith('https://');
            if (recordCover.isNotEmpty &&
                !isHttp &&
                LocalImageSource.exists(recordCover)) {
              localCoverPath = recordCover;
            }
          }
          final comicSource = _resolveComicSource(entry.pathWord, localInfo);
          items.add(
            _LocalHistoryEntry(
              pathWord: entry.pathWord,
              name: name.trim().isEmpty ? entry.pathWord : name,
              comic: entry.record,
              localCoverPath: localCoverPath,
              comicSource: comicSource,
            ),
          );
        }
      }
      if (!mounted || generation != _generation) return;
      setState(() => _items = items);
      widget.onCountChanged?.call(items.length);
    } catch (error, stack) {
      _log(error, stack, 'load');
      if (mounted && generation == _generation) {
        setState(() => _error = error);
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  _ComicHistorySource _resolveComicSource(
    String pathWord,
    LocalComicInfo? localInfo,
  ) {
    if (JmMangaSource.isJmPathWord(pathWord)) {
      return _ComicHistorySource.jmcomic;
    }
    if (pathWord.startsWith('zip_') ||
        RemoteComicSource.isRemotePathWord(pathWord) ||
        (localInfo != null &&
            (localInfo.importRoot != null || localInfo.sourceFolder != null))) {
      return _ComicHistorySource.local;
    }
    return _ComicHistorySource.hotmanga;
  }

  void _log(Object error, StackTrace stack, String action) {
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'local_reading_history.$action',
      ),
    );
  }

  Future<void> _open(_LocalHistoryEntry entry) async {
    if (_opening || _deleting) return;
    _opening = true;
    FocusScope.of(context).unfocus();
    try {
      if (widget.novel) {
        // 导航前读取最新进度，列表更新尚未完成时也不恢复旧卷。
        final latest = await _novelStore.readProgress(entry.pathWord);
        if (!mounted) return;
        if (latest != null) {
          await context.pushNamed(
            AppRoutes.novelReader,
            pathParameters: {
              'pathWord': latest.pathWord,
              'volumeId': latest.volumeId,
            },
            extra: NovelReaderExtra(
              name: latest.name,
              cover: latest.cover,
              entryIndex: latest.entryIndex,
              resume: true,
              noDetailBelow: true,
            ),
          );
        }
      } else {
        final latest = await ReadingHistory.latestForComic(entry.pathWord);
        if (!mounted) return;
        if (latest != null && latest.chapterUuid.isNotEmpty) {
          await context.pushNamed(
            AppRoutes.reader,
            pathParameters: {
              'pathWord': entry.pathWord,
              'chapterUuid': latest.chapterUuid,
            },
            extra: ReaderExtra(
              comicName: entry.name,
              group: latest.group,
              chapterName: latest.chapterName,
              chapterListPage: latest.chapterListPage,
              initialPage: latest.page,
              noCatalogBelow: true,
            ),
          );
        }
      }
    } catch (error, stack) {
      _log(error, stack, 'open');
      if (mounted) {
        final l10n = AppLocalizations.of(context)!;
        showToast(
          context,
          novelErrorMessage(error, fallback: l10n.novelHistoryFailed),
          isError: true,
        );
      }
    } finally {
      _opening = false;
      if (mounted) await _load();
    }
  }

  Future<void> _remove({_LocalHistoryEntry? entry}) async {
    if (_deleting || _opening) return;
    setState(() => _deleting = true);
    final l10n = AppLocalizations.of(context)!;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            entry == null ? l10n.novelClearHistory : l10n.novelRemoveHistory,
          ),
          content: Text(
            entry == null
                ? l10n.localHistoryClearConfirm(
                    widget.novel ? l10n.historyTabNovel : l10n.historyTabComic,
                  )
                : l10n.localHistoryRemoveConfirm(entry.name),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.cancelButton),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                entry == null ? l10n.cacheClearButton : l10n.novelRemoveHistory,
              ),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      if (widget.novel) {
        if (entry == null) {
          await _novelStore.clear();
        } else {
          await _novelStore.removeProgress(entry.pathWord);
        }
      } else if (entry == null) {
        await ReadingHistory.clear();
      } else {
        await ReadingHistory.removeProgress(entry.pathWord);
      }
      if (mounted) await _load();
    } catch (error, stack) {
      _log(error, stack, 'remove');
      if (mounted) {
        showToast(
          context,
          l10n.novelHistoryDeleteFailedDetail(
            NetworkError.message(error, l10n: l10n),
          ),
          isError: true,
        );
        await _load();
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = AppLocalizations.of(context)!;
    final hp = ScreenLayout.horizontalPadding(MediaQuery.sizeOf(context).width);
    final query = widget.searchQuery.trim().toLowerCase();
    final groupTitles =
        query.isNotEmpty &&
            widget.novel &&
            _items.any((item) => EpubLibrary.isBookId(item.pathWord))
        ? ref.watch(epubGroupsByBookProvider)
        : const <String, EpubBookGroup>{};
    final visible = _items.where((item) {
      return query.isEmpty ||
          item.name.toLowerCase().contains(query) ||
          (groupTitles[item.pathWord]?.title.toLowerCase().contains(query) ??
              false);
    }).toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        key: PageStorageKey(
          'local_history_${widget.novel ? 'novel' : 'comic'}',
        ),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_loading && _items.isEmpty)
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hp, 4, hp, AppSpacing.lg),
              sliver: _HistoryResponsiveSliverGrid(
                minCardWidth: 320,
                spacing: 12,
                itemCount: 6,
                itemBuilder: (context, _) => const ShimmerShell(
                  child: ShimmerBox(height: 112, radius: 16),
                ),
              ),
            )
          else if (_error != null && _items.isEmpty)
            SliverErrorRetryView(
              message: novelErrorMessage(
                _error,
                fallback: l10n.novelHistoryFailed,
              ),
              onRetry: _load,
            )
          else ...[
            if (_error != null)
              SliverToBoxAdapter(
                child: ErrorRetryView(
                  message: novelErrorMessage(
                    _error,
                    fallback: l10n.novelHistoryFailed,
                  ),
                  onRetry: _load,
                ),
              ),
            if (visible.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: NovelEmptyView(
                  message: query.isEmpty
                      ? l10n.novelEmptyHistory
                      : l10n.localHistorySearchEmpty,
                  icon: query.isEmpty
                      ? Icons.history_rounded
                      : Icons.search_rounded,
                ),
              )
            else if (widget.novel)
              _buildGlassSectionPanel(
                context: context,
                hp: hp,
                sectionKey: 'novel_all',
                icon: Icons.history_rounded,
                accent: Theme.of(context).colorScheme.primary,
                title: '总浏览记录',
                count: visible.length,
                collapsed: _allSectionCollapsed,
                onToggleCollapse: () => setState(
                  () => _allSectionCollapsed = !_allSectionCollapsed,
                ),
                items: visible,
                showSourceBadge: false,
              )
            else ..._buildComicCategorizedSlivers(
              context: context,
              hp: hp,
              visible: visible,
              hasQuery: query.isNotEmpty,
            ),
          ],
          SliverToBoxAdapter(
            child: SizedBox(
              height: AppSpacing.lg + NavBarInset.of(context),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildComicCategorizedSlivers({
    required BuildContext context,
    required double hp,
    required List<_LocalHistoryEntry> visible,
    required bool hasQuery,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isDark = cs.brightness == Brightness.dark;

    const previewLimit = 6;
    final canExpandAll = !hasQuery && visible.length > previewLimit;
    final topItems = (canExpandAll && !_allExpanded)
        ? visible.take(previewLimit).toList(growable: false)
        : visible;

    final grouped = <_ComicHistorySource, List<_LocalHistoryEntry>>{
      for (final src in _ComicHistorySource.values) src: <_LocalHistoryEntry>[],
    };
    for (final item in visible) {
      final src = item.comicSource ?? _ComicHistorySource.hotmanga;
      grouped[src]!.add(item);
    }

    final sourcesToShow = _selectedSource != null
        ? <_ComicHistorySource>[_selectedSource!]
        : _ComicHistorySource.values;

    return <Widget>[
      _buildGlassSectionPanel(
        context: context,
        hp: hp,
        sectionKey: 'all',
        icon: Icons.history_rounded,
        accent: cs.primary,
        title: '总浏览记录',
        count: visible.length,
        collapsed: _allSectionCollapsed,
        onToggleCollapse: () => setState(
          () => _allSectionCollapsed = !_allSectionCollapsed,
        ),
        trailingAction: canExpandAll && !_allSectionCollapsed
            ? _buildSectionTextAction(
                context: context,
                label: _allExpanded ? '收起' : '展开全部 (${visible.length})',
                onTap: () => setState(() => _allExpanded = !_allExpanded),
              )
            : null,
        items: topItems,
        showSourceBadge: true,
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(hp, 18, hp, 10),
        sliver: SliverToBoxAdapter(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.category_rounded,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '按来源分类',
                    style: tt.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.1,
                      color: cs.onSurface.withValues(alpha: 0.92),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 4),
              _buildSourceFilterChip(
                cs: cs,
                tt: tt,
                isDark: isDark,
                label: '全部',
                count: visible.length,
                accent: cs.primary,
                selected: _selectedSource == null,
                onTap: () => setState(() => _selectedSource = null),
              ),
              for (final src in _ComicHistorySource.values)
                _buildSourceFilterChip(
                  cs: cs,
                  tt: tt,
                  isDark: isDark,
                  label: src.label,
                  count: grouped[src]!.length,
                  accent: src.accentColor(cs),
                  selected: _selectedSource == src,
                  onTap: () => setState(() {
                    if (_selectedSource == src) {
                      _selectedSource = null;
                    } else {
                      _selectedSource = src;
                      _collapsedSources.remove(src);
                    }
                  }),
                ),
            ],
          ),
        ),
      ),
      for (var i = 0; i < sourcesToShow.length; i++) ...[
        _buildGlassSectionPanel(
          context: context,
          hp: hp,
          sectionKey: 'src_${sourcesToShow[i].name}',
          icon: sourcesToShow[i].icon,
          accent: sourcesToShow[i].accentColor(cs),
          title: sourcesToShow[i].label,
          count: grouped[sourcesToShow[i]]!.length,
          collapsed: _collapsedSources.contains(sourcesToShow[i]),
          onToggleCollapse: () => setState(() {
            final src = sourcesToShow[i];
            if (_collapsedSources.contains(src)) {
              _collapsedSources.remove(src);
            } else {
              _collapsedSources.add(src);
            }
          }),
          items: grouped[sourcesToShow[i]]!,
          emptyHint: sourcesToShow[i].emptyHint,
          showSourceBadge: false,
        ),
        if (i < sourcesToShow.length - 1)
          const SliverToBoxAdapter(child: SizedBox(height: 12)),
      ],
    ];
  }

  Widget _buildSourceFilterChip({
    required ColorScheme cs,
    required TextTheme tt,
    required bool isDark,
    required String label,
    required int count,
    required Color accent,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final bg = selected
        ? accent.withValues(alpha: isDark ? 0.22 : 0.14)
        : (isDark
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.white.withValues(alpha: 0.65));
    final border = selected
        ? accent.withValues(alpha: isDark ? 0.55 : 0.45)
        : (isDark
              ? Colors.white.withValues(alpha: 0.1)
              : cs.outlineVariant.withValues(alpha: 0.55));
    return Material(
      color: bg,
      shape: StadiumBorder(side: BorderSide(color: border, width: 0.9)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: tt.labelSmall?.copyWith(
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? (isDark ? Colors.white : accent)
                      : cs.onSurface.withValues(alpha: 0.85),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '$count',
                style: tt.labelSmall?.copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: selected
                      ? (isDark ? accent : accent.withValues(alpha: 0.85))
                      : cs.onSurfaceVariant.withValues(alpha: 0.8),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSectionTextAction({
    required BuildContext context,
    required String label,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isDark = cs.brightness == Brightness.dark;
    return Material(
      color: isDark
          ? Colors.white.withValues(alpha: 0.06)
          : cs.surfaceContainerHighest.withValues(alpha: 0.65),
      shape: StadiumBorder(
        side: BorderSide(
          color: isDark
              ? Colors.white.withValues(alpha: 0.1)
              : cs.outlineVariant.withValues(alpha: 0.45),
          width: 0.85,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          child: Text(
            label,
            style: tt.labelSmall?.copyWith(
              color: cs.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGlassSectionPanel({
    required BuildContext context,
    required double hp,
    required String sectionKey,
    required IconData icon,
    required Color accent,
    required String title,
    required int count,
    required bool collapsed,
    required VoidCallback onToggleCollapse,
    required List<_LocalHistoryEntry> items,
    required bool showSourceBadge,
    Widget? trailingAction,
    String? emptyHint,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isDark = cs.brightness == Brightness.dark;
    final panelBg = isDark
        ? Colors.white.withValues(alpha: 0.042)
        : Colors.white.withValues(alpha: 0.66);
    final panelBorder = isDark
        ? Colors.white.withValues(alpha: 0.085)
        : cs.outlineVariant.withValues(alpha: 0.5);

    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: hp),
      sliver: DecoratedSliver(
        decoration: BoxDecoration(
          color: panelBg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: panelBorder),
        ),
        sliver: SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: InkWell(
                onTap: onToggleCollapse,
                borderRadius: BorderRadius.vertical(
                  top: const Radius.circular(20),
                  bottom: Radius.circular(collapsed ? 20 : 0),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
                  child: Row(
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: isDark ? 0.18 : 0.12),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(
                            color: accent.withValues(
                              alpha: isDark ? 0.3 : 0.22,
                            ),
                            width: 0.85,
                          ),
                        ),
                        child: Icon(icon, size: 16, color: accent),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        title,
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.1,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.07)
                              : cs.surfaceContainerHighest.withValues(
                                  alpha: 0.72,
                                ),
                          borderRadius: AppRadius.fullR,
                        ),
                        child: Text(
                          '$count',
                          style: tt.labelSmall?.copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const Spacer(),
                      if (trailingAction != null) ...[
                        trailingAction,
                        const SizedBox(width: 8),
                      ],
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.05)
                              : cs.surfaceContainerHighest.withValues(
                                  alpha: 0.55,
                                ),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          collapsed
                              ? Icons.keyboard_arrow_down_rounded
                              : Icons.keyboard_arrow_up_rounded,
                          size: 18,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (!collapsed) ...[
              SliverToBoxAdapter(
                child: Divider(
                  height: 1,
                  thickness: 1,
                  indent: 16,
                  endIndent: 16,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : cs.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
              if (items.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 18,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          icon,
                          size: 15,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          emptyHint ?? '暂无浏览记录',
                          style: tt.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant.withValues(alpha: 0.78),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                  sliver: _HistoryResponsiveSliverGrid(
                    minCardWidth: 320,
                    spacing: 12,
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final entry = items[index];
                      return _LocalHistoryCard(
                        key: ValueKey(
                          '${widget.novel ? 'novel' : 'comic'}_${sectionKey}_${entry.pathWord}',
                        ),
                        sectionKey: sectionKey,
                        entry: entry,
                        showSourceBadge: showSourceBadge,
                        onRead: () => _open(entry),
                        onRemove: _deleting
                            ? null
                            : () => _remove(entry: entry),
                      );
                    },
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LocalHistoryEntry {
  const _LocalHistoryEntry({
    required this.pathWord,
    required this.name,
    this.comic,
    this.novel,
    this.localCoverPath,
    this.comicSource,
  });

  final String pathWord;
  final String name;
  final ReadingRecord? comic;
  final NovelReadingProgress? novel;
  final String? localCoverPath;
  final _ComicHistorySource? comicSource;
}

class _LocalHistoryCard extends ConsumerStatefulWidget {
  const _LocalHistoryCard({
    super.key,
    required this.sectionKey,
    required this.entry,
    required this.onRead,
    required this.onRemove,
    this.showSourceBadge = false,
  });

  final String sectionKey;
  final _LocalHistoryEntry entry;
  final VoidCallback onRead;
  final Future<void> Function()? onRemove;
  final bool showSourceBadge;

  @override
  ConsumerState<_LocalHistoryCard> createState() => _LocalHistoryCardState();
}

class _LocalHistoryCardState extends ConsumerState<_LocalHistoryCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isDark = cs.brightness == Brightness.dark;
    final comic = widget.entry.comic;
    final novel = widget.entry.novel;
    var title = widget.entry.name;
    var volume = novel?.volumeName ?? '';
    var chapter = novel?.chapterName ?? comic?.chapterName ?? '';
    if (novel != null && EpubLibrary.isBookId(novel.pathWord)) {
      (book: title, volume: volume, chapter: chapter) = watchEpubHistoryLabels(
        ref,
        novel,
        l10n,
      );
    }
    final location = novel == null
        ? chapter
        : novelHistoryLocation(
            bookName: title,
            volumeName: volume,
            chapterName: chapter,
          );
    final updatedAt = novel?.updatedAt ?? comic?.updatedAt;
    final double? ratio = novel == null
        ? (comic != null && comic.totalPage > 0
              ? (comic.page / comic.totalPage).clamp(0.0, 1.0)
              : null)
        : novel.progress.clamp(0.0, 1.0);
    final progress = novel == null
        ? (comic != null && comic.totalPage > 0
              ? l10n.localHistoryPageProgress(comic.page, comic.totalPage)
              : '')
        : '${novel.progress >= 1 ? 100 : (novel.progress * 100).floor()}%';

    final cardBg = isDark
        ? Colors.white.withValues(alpha: _hovered ? 0.088 : 0.052)
        : Colors.white.withValues(alpha: _hovered ? 0.94 : 0.78);
    final cardBorder = isDark
        ? (_hovered
              ? cs.primary.withValues(alpha: 0.45)
              : Colors.white.withValues(alpha: 0.09))
        : (_hovered
              ? cs.primary.withValues(alpha: 0.35)
              : cs.outlineVariant.withValues(alpha: 0.52));

    final fallbackCover = Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            cs.primary.withValues(alpha: isDark ? 0.16 : 0.12),
            cs.surfaceContainerHighest.withValues(alpha: isDark ? 0.55 : 0.85),
          ],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.menu_book_rounded,
          color: cs.onSurfaceVariant.withValues(alpha: 0.65),
          size: 24,
        ),
      ),
    );

    final localCoverPath = widget.entry.localCoverPath;
    final coverWidget = novel != null
        ? NovelCover(url: novel.cover)
        : (localCoverPath != null && localCoverPath.isNotEmpty)
        ? CoverBrightnessFilter(
            child: Image(
              image: LocalImageSource.provider(localCoverPath),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => fallbackCover,
            ),
          )
        : (comic?.cover.trim().isNotEmpty ?? false)
        ? _HistoryCover(
            imageUrl: comic!.cover,
            icon: Icons.menu_book_rounded,
          )
        : fallbackCover;

    final source = widget.showSourceBadge ? widget.entry.comicSource : null;

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Dismissible(
        key: ValueKey(
          '${novel == null ? 'comic' : 'novel'}_${widget.sectionKey}_dismiss_${widget.entry.pathWord}',
        ),
        direction: widget.onRemove == null
            ? DismissDirection.none
            : DismissDirection.endToStart,
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: AppSpacing.xl),
          color: cs.errorContainer,
          child: Icon(Icons.delete_outline_rounded, color: cs.onErrorContainer),
        ),
        confirmDismiss: (_) async {
          await widget.onRemove?.call();
          return false;
        },
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cardBorder, width: 1),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: widget.onRead,
                borderRadius: BorderRadius.circular(16),
                hoverColor: Colors.transparent,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        width: 64,
                        height: 88,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.black.withValues(alpha: 0.06),
                            width: 0.8,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: coverWidget,
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: tt.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      height: 1.25,
                                    ),
                                  ),
                                ),
                                if (widget.onRemove != null) ...[
                                  const SizedBox(width: 6),
                                  AnimatedOpacity(
                                    duration: const Duration(milliseconds: 140),
                                    opacity: _hovered ? 0.92 : 0.35,
                                    child: Tooltip(
                                      message: l10n.novelRemoveHistory,
                                      child: InkWell(
                                        onTap: () => widget.onRemove?.call(),
                                        borderRadius: AppRadius.fullR,
                                        child: Padding(
                                          padding: const EdgeInsets.all(3),
                                          child: Icon(
                                            Icons.close_rounded,
                                            size: 16,
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            if (location.isNotEmpty) ...[
                              const SizedBox(height: 5),
                              Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: '${l10n.browseHistorySeenLabel} ',
                                      style: AppTypography.meta(tt)?.copyWith(
                                        color: cs.onSurfaceVariant.withValues(
                                          alpha: 0.8,
                                        ),
                                      ),
                                    ),
                                    TextSpan(
                                      text: location,
                                      style: tt.bodySmall?.copyWith(
                                        color: cs.onSurface.withValues(
                                          alpha: 0.88,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                            const SizedBox(height: 10),
                            if (ratio != null) ...[
                              ClipRRect(
                                borderRadius: AppRadius.fullR,
                                child: LinearProgressIndicator(
                                  value: ratio,
                                  minHeight: 3.5,
                                  backgroundColor: isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : cs.outlineVariant.withValues(
                                          alpha: 0.4,
                                        ),
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    cs.primary.withValues(alpha: 0.88),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                            ],
                            Row(
                              children: [
                                if (source != null) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: source
                                          .accentColor(cs)
                                          .withValues(
                                            alpha: isDark ? 0.18 : 0.12,
                                          ),
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(
                                        color: source
                                            .accentColor(cs)
                                            .withValues(
                                              alpha: isDark ? 0.34 : 0.24,
                                            ),
                                        width: 0.7,
                                      ),
                                    ),
                                    child: Text(
                                      source.label,
                                      style: tt.labelSmall?.copyWith(
                                        fontSize: 10,
                                        height: 1.2,
                                        fontWeight: FontWeight.w600,
                                        color: isDark
                                            ? source.accentColor(cs)
                                            : source.accentColor(cs),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                if (progress.isNotEmpty)
                                  Expanded(
                                    child: Text(
                                      progress,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTypography.meta(tt)?.copyWith(
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  )
                                else
                                  const Spacer(),
                                if (updatedAt != null)
                                  Text(
                                    TimeFormat.relative(updatedAt, l10n),
                                    maxLines: 1,
                                    style: AppTypography.meta(tt)?.copyWith(
                                      color: cs.onSurfaceVariant.withValues(
                                        alpha: 0.82,
                                      ),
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
              ),
            ),
          ),
        ),
      ),
    );
  }
}
