part of '../reader_page.dart';

class _CatalogChapterItem {
  final String uuid;
  final String name;
  final int pageCount;
  final int order;

  const _CatalogChapterItem({
    required this.uuid,
    required this.name,
    this.pageCount = 0,
    this.order = 0,
  });
}

class _ReaderCatalogDialog extends StatefulWidget {
  final String pathWord;
  final String? comicName;
  final String currentChapterUuid;
  final String? initialGroup;
  final VoidCallback onOpenDetail;

  const _ReaderCatalogDialog({
    required this.pathWord,
    required this.comicName,
    required this.currentChapterUuid,
    required this.initialGroup,
    required this.onOpenDetail,
  });

  @override
  State<_ReaderCatalogDialog> createState() => _ReaderCatalogDialogState();
}

class _ReaderCatalogDialogState extends State<_ReaderCatalogDialog> {
  final _api = ApiClient();
  final _downloads = DownloadManager();
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();

  List<_CatalogChapterItem> _chapters = const [];
  Map<String, String> _groupLabels = const {};
  String _selectedGroup = 'default';
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _reversed = false;
  bool _isLocalOnly = false;
  String? _error;
  String _query = '';
  String _resolvedComicName = '';
  Set<String> _downloadedIds = const {};
  Map<String, List<_CatalogChapterItem>> _localGrouped = const {};

  @override
  void initState() {
    super.initState();
    _resolvedComicName = widget.comicName?.trim() ?? '';
    _selectedGroup =
        (widget.initialGroup != null && widget.initialGroup!.trim().isNotEmpty)
        ? widget.initialGroup!.trim()
        : 'default';
    _downloadedIds = _downloads.downloadedChapterIds(widget.pathWord);
    _loadInitial();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    final downloadedGrouped = _downloads.downloadedChaptersGrouped(
      widget.pathWord,
    );
    final localMap = <String, List<_CatalogChapterItem>>{};
    for (final entry in downloadedGrouped) {
      localMap[entry.group] = entry.chapters
          .map(
            (c) => _CatalogChapterItem(
              uuid: c.chapterUuid,
              name: c.chapterName,
              pageCount: c.pageCount,
              order: c.sortOrder,
            ),
          )
          .toList(growable: false);
    }
    _localGrouped = localMap;

    // 1. 先读详情缓存，优先秒开
    ComicDetailData? cached;
    try {
      cached = await ComicDetailRepository(widget.pathWord).loadFromCache();
    } catch (_) {
      cached = null;
    }

    if (!mounted) return;

    if (cached != null) {
      if (_resolvedComicName.isEmpty && cached.comic.name.trim().isNotEmpty) {
        _resolvedComicName = cached.comic.name.trim();
      }
      final groups = <String, String>{};
      cached.comic.groups?.forEach((key, g) {
        final label = g.name.trim().isNotEmpty ? g.name.trim() : key;
        groups[key] = label;
      });
      if (groups.isNotEmpty) {
        _groupLabels = groups;
        if (!groups.containsKey(_selectedGroup)) {
          _selectedGroup = cached.selectedGroup.isNotEmpty
              ? cached.selectedGroup
              : groups.keys.first;
        }
      }

      if (cached.chapters.isNotEmpty &&
          cached.selectedGroup == _selectedGroup) {
        final items = cached.chapters
            .map(
              (c) => _CatalogChapterItem(
                uuid: c.uuid,
                name: c.name,
                pageCount: c.size,
                order: c.ordered > 0 ? c.ordered : c.index,
              ),
            )
            .toList(growable: false);
        setState(() {
          _chapters = items;
          _total = cached!.chapterTotal > items.length
              ? cached.chapterTotal
              : items.length;
          _loading = false;
        });
        _scrollToCurrentChapter();
        return;
      }
    }

    // 2. 若有本地已下载/导入章节且无在线缓存，先展示本地章节
    if (_localGrouped.isNotEmpty && cached == null) {
      final localInfo = _downloads.getLocalComicInfo(widget.pathWord);
      if (_resolvedComicName.isEmpty &&
          localInfo != null &&
          localInfo.comic.name.trim().isNotEmpty) {
        _resolvedComicName = localInfo.comic.name.trim();
      }
      final groupKey = _localGrouped.containsKey(_selectedGroup)
          ? _selectedGroup
          : _localGrouped.keys.first;
      final groupLabels = <String, String>{
        for (final key in _localGrouped.keys)
          key: key == 'default' ? '默认' : key,
      };
      final items = _localGrouped[groupKey] ?? const [];
      setState(() {
        _selectedGroup = groupKey;
        _groupLabels = groupLabels;
        _chapters = items;
        _total = items.length;
        _isLocalOnly = true;
        _loading = false;
      });
      _scrollToCurrentChapter();

      // 对于非纯本地导入漫画，静默尝试拉取在线目录补充未下载章节
      if (!widget.pathWord.startsWith('local_') &&
          !RemoteComicSource.isRemotePathWord(widget.pathWord)) {
        unawaited(_fetchOnlineChapters(groupKey, silent: true));
      }
      return;
    }

    // 3. 在线拉取目录
    await _fetchOnlineChapters(_selectedGroup, silent: false);
  }

  Future<void> _fetchOnlineChapters(String group, {required bool silent}) async {
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final res = await _api.manga.getChapterList(
        widget.pathWord,
        group: group,
      );
      if (!mounted) return;
      final items = res.list
          .map(
            (c) => _CatalogChapterItem(
              uuid: c.uuid,
              name: c.name,
              pageCount: c.size,
              order: c.ordered > 0 ? c.ordered : c.index,
            ),
          )
          .toList(growable: false);
      if (items.isNotEmpty || !silent) {
        setState(() {
          _selectedGroup = group;
          _chapters = items;
          _total = res.total > items.length ? res.total : items.length;
          _isLocalOnly = false;
          _loading = false;
          _error = null;
        });
        _scrollToCurrentChapter();
      }
    } catch (e) {
      if (!mounted || silent) return;
      // 失败时回退到本地章节
      if (_localGrouped.isNotEmpty) {
        final fallbackGroup = _localGrouped.containsKey(group)
            ? group
            : _localGrouped.keys.first;
        final items = _localGrouped[fallbackGroup] ?? const [];
        setState(() {
          _selectedGroup = fallbackGroup;
          _chapters = items;
          _total = items.length;
          _isLocalOnly = true;
          _loading = false;
          _error = null;
        });
        _scrollToCurrentChapter();
        return;
      }
      setState(() {
        _loading = false;
        _error = NetworkError.isRateLimited(e)
            ? NetworkError.rateLimitMessage(AppLocalizations.of(context))
            : e.toString();
      });
    }
  }

  Future<void> _loadMoreOnline() async {
    if (_loadingMore || _isLocalOnly || _chapters.length >= _total) return;
    setState(() => _loadingMore = true);
    try {
      final res = await _api.manga.getChapterList(
        widget.pathWord,
        group: _selectedGroup,
        offset: _chapters.length,
      );
      if (!mounted) return;
      final existing = _chapters.map((e) => e.uuid).toSet();
      final appended = res.list
          .where((c) => !existing.contains(c.uuid))
          .map(
            (c) => _CatalogChapterItem(
              uuid: c.uuid,
              name: c.name,
              pageCount: c.size,
              order: c.ordered > 0 ? c.ordered : c.index,
            ),
          );
      final merged = [..._chapters, ...appended];
      setState(() {
        _chapters = merged;
        _total = res.total > merged.length ? res.total : merged.length;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _selectGroup(String group) {
    if (group == _selectedGroup) return;
    if (_isLocalOnly && _localGrouped.containsKey(group)) {
      final items = _localGrouped[group] ?? const [];
      setState(() {
        _selectedGroup = group;
        _chapters = items;
        _total = items.length;
      });
      _scrollToCurrentChapter();
      return;
    }
    unawaited(_fetchOnlineChapters(group, silent: false));
  }

  List<_CatalogChapterItem> get _visibleChapters {
    final q = _query.trim().toLowerCase();
    var list = _chapters;
    if (q.isNotEmpty) {
      list = list
          .where((c) => c.name.toLowerCase().contains(q))
          .toList(growable: false);
    }
    if (_reversed) {
      return list.reversed.toList(growable: false);
    }
    return list;
  }

  void _scrollToCurrentChapter() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final list = _visibleChapters;
      final index = list.indexWhere((c) => c.uuid == widget.currentChapterUuid);
      if (index < 0) return;
      final isWide = MediaQuery.sizeOf(context).width >= 560;
      final columns = isWide ? 2 : 1;
      final row = index ~/ columns;
      const estimatedRowExtent = 58.0;
      final maxExtent = _scrollController.position.maxScrollExtent;
      final target = (row * estimatedRowExtent - 96.0).clamp(0.0, maxExtent);
      _scrollController.jumpTo(target);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isAmoled = isDark && cs.surface == Colors.black;
    final size = MediaQuery.sizeOf(context);
    final isWide = size.width >= 560;

    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.08);
    final panelDecoration = BoxDecoration(
      color: isDark
          ? (isAmoled ? Colors.black.withValues(alpha: 0.88) : null)
          : Colors.white.withValues(alpha: 0.94),
      gradient: isDark && !isAmoled
          ? LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [
                const Color(0xFF2A212C).withValues(alpha: 0.84),
                const Color(0xFF1A1E2A).withValues(alpha: 0.86),
                const Color(0xFF161924).withValues(alpha: 0.88),
              ],
            )
          : null,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: borderColor),
    );
    final fieldFill = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.04);

    final visible = _visibleChapters;
    final hasMore = !_isLocalOnly && _chapters.length < _total && _query.isEmpty;

    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: isWide ? 28 : 14,
          vertical: isWide ? 36 : 24,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 620,
            maxHeight: math.min(680, size.height * 0.84),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: isDark ? 0.48 : 0.18,
                    ),
                    blurRadius: 36,
                    offset: const Offset(0, 14),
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
                        // 顶部标题栏
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 14, 10, 12),
                          child: Row(
                            children: [
                              Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: cs.primary.withValues(
                                    alpha: isDark ? 0.16 : 0.12,
                                  ),
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Icon(
                                  Icons.format_list_bulleted_rounded,
                                  size: 18,
                                  color: cs.primary,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _resolvedComicName.isNotEmpty
                                          ? _resolvedComicName
                                          : l10n.chapterCommentsCatalog,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: tt.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.2,
                                      ),
                                    ),
                                    if (!_loading)
                                      Text(
                                        '共 ${_total > 0 ? _total : _chapters.length} 话',
                                        style: tt.bodySmall?.copyWith(
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              IconButton(
                                onPressed: () =>
                                    setState(() => _reversed = !_reversed),
                                tooltip: _reversed ? '切换为正序' : '切换为倒序',
                                style: IconButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  foregroundColor: cs.onSurfaceVariant,
                                ),
                                icon: Icon(
                                  _reversed
                                      ? Icons.arrow_upward_rounded
                                      : Icons.arrow_downward_rounded,
                                  size: 18,
                                ),
                              ),
                              IconButton(
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  widget.onOpenDetail();
                                },
                                tooltip: '打开漫画详情页',
                                style: IconButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  foregroundColor: cs.onSurfaceVariant,
                                ),
                                icon: const Icon(
                                  Icons.open_in_new_rounded,
                                  size: 18,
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
                        // 搜索框与分组筛选
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                height: 38,
                                child: TextField(
                                  controller: _searchController,
                                  onChanged: (v) => setState(() => _query = v),
                                  style: tt.bodyMedium,
                                  decoration: InputDecoration(
                                    hintText: '搜索章节名称...',
                                    hintStyle: tt.bodyMedium?.copyWith(
                                      color: cs.onSurfaceVariant.withValues(
                                        alpha: 0.72,
                                      ),
                                    ),
                                    prefixIcon: Icon(
                                      Icons.search_rounded,
                                      size: 18,
                                      color: cs.onSurfaceVariant,
                                    ),
                                    suffixIcon: _query.isNotEmpty
                                        ? IconButton(
                                            icon: const Icon(
                                              Icons.close_rounded,
                                              size: 16,
                                            ),
                                            onPressed: () {
                                              _searchController.clear();
                                              setState(() => _query = '');
                                            },
                                          )
                                        : null,
                                    filled: true,
                                    fillColor: fieldFill,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(11),
                                      borderSide: BorderSide(
                                        color: borderColor,
                                      ),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(11),
                                      borderSide: BorderSide(
                                        color: borderColor,
                                      ),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(11),
                                      borderSide: BorderSide(
                                        color: cs.primary.withValues(
                                          alpha: 0.65,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (_groupLabels.length > 1) ...[
                                const SizedBox(height: 10),
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: _groupLabels.entries.map((entry) {
                                      final selected =
                                          entry.key == _selectedGroup;
                                      return Padding(
                                        padding: const EdgeInsets.only(
                                          right: 8,
                                        ),
                                        child: ChoiceChip(
                                          label: Text(entry.value),
                                          selected: selected,
                                          visualDensity: VisualDensity.compact,
                                          onSelected: (_) =>
                                              _selectGroup(entry.key),
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        // 章节列表主体
                        Expanded(
                          child: _buildBody(
                            cs: cs,
                            tt: tt,
                            isDark: isDark,
                            borderColor: borderColor,
                            isWide: isWide,
                            visible: visible,
                            hasMore: hasMore,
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
      ),
    );
  }

  Widget _buildBody({
    required ColorScheme cs,
    required TextTheme tt,
    required bool isDark,
    required Color borderColor,
    required bool isWide,
    required List<_CatalogChapterItem> visible,
    required bool hasMore,
  }) {
    if (_loading) {
      return const Center(child: ExpressiveLoadingIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_rounded,
                size: 36,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(height: 10),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 14),
              FilledButton.tonal(
                onPressed: () =>
                    _fetchOnlineChapters(_selectedGroup, silent: false),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (visible.isEmpty) {
      return Center(
        child: Text(
          _query.isNotEmpty ? '没有匹配的章节' : '暂无章节',
          style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
        ),
      );
    }

    final columns = isWide ? 2 : 1;

    return Scrollbar(
      controller: _scrollController,
      child: CustomScrollView(
        controller: _scrollController,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                mainAxisExtent: 50,
              ),
              delegate: SliverChildBuilderDelegate((context, index) {
                final chapter = visible[index];
                final isCurrent = chapter.uuid == widget.currentChapterUuid;
                final isDownloaded = _downloadedIds.contains(chapter.uuid);
                return _buildChapterTile(
                  chapter: chapter,
                  isCurrent: isCurrent,
                  isDownloaded: isDownloaded,
                  cs: cs,
                  tt: tt,
                  isDark: isDark,
                  borderColor: borderColor,
                );
              }, childCount: visible.length),
            ),
          ),
          if (hasMore)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Center(
                  child: _loadingMore
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : OutlinedButton.icon(
                          onPressed: _loadMoreOnline,
                          icon: const Icon(Icons.expand_more_rounded, size: 18),
                          label: Text(
                            '加载更多（${_chapters.length} / $_total）',
                          ),
                        ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildChapterTile({
    required _CatalogChapterItem chapter,
    required bool isCurrent,
    required bool isDownloaded,
    required ColorScheme cs,
    required TextTheme tt,
    required bool isDark,
    required Color borderColor,
  }) {
    final bg = isCurrent
        ? cs.primary.withValues(alpha: isDark ? 0.20 : 0.12)
        : (isDark
              ? Colors.white.withValues(alpha: 0.045)
              : Colors.black.withValues(alpha: 0.03));
    final tileBorder = isCurrent
        ? cs.primary.withValues(alpha: 0.65)
        : borderColor;

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: BorderSide(color: tileBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).pop(chapter.uuid),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              if (isCurrent) ...[
                Icon(
                  Icons.play_arrow_rounded,
                  size: 16,
                  color: cs.primary,
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  chapter.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodyMedium?.copyWith(
                    fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                    color: isCurrent ? cs.primary : cs.onSurface,
                  ),
                ),
              ),
              if (isDownloaded && !isCurrent) ...[
                const SizedBox(width: 6),
                Icon(
                  Icons.offline_pin_rounded,
                  size: 14,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.65),
                ),
              ],
              if (chapter.pageCount > 0) ...[
                const SizedBox(width: 6),
                Text(
                  '${chapter.pageCount}P',
                  style: tt.labelSmall?.copyWith(
                    color: isCurrent
                        ? cs.primary.withValues(alpha: 0.85)
                        : cs.onSurfaceVariant.withValues(alpha: 0.72),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
