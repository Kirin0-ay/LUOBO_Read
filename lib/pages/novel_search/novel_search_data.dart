part of '../novel_search_tab.dart';

extension _NovelSearchDataPart on _NovelSearchTabState {
  void _onReadingHistoryChanged() {
    unawaited(_loadLastRead());
  }

  Future<void> _loadLastRead() async {
    try {
      final recent = await _readingStore.readRecent(limit: null);
      if (!mounted) return;
      NovelReadingProgress? matched;
      for (final item in recent) {
        if (!EpubLibrary.isBookId(item.pathWord)) {
          matched = item;
          break;
        }
      }
      _updateState(() => _lastRead = matched);
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'novel_search.load_last_read',
        ),
      );
    }
  }

  String _lastReadTooltip(AppLocalizations l10n) {
    final entry = _lastRead;
    if (entry == null) return l10n.lastReadPosition;
    final title = entry.name.trim().isEmpty
        ? entry.pathWord
        : entry.name.trim();
    final part = entry.chapterName.trim().isNotEmpty
        ? entry.chapterName.trim()
        : entry.volumeName.trim();
    return part.isEmpty ? title : '$title · $part';
  }

  Future<void> _openLastRead() async {
    final entry = _lastRead;
    if (entry == null || !mounted) return;
    await context.pushNamed(
      AppRoutes.novelReader,
      pathParameters: {'pathWord': entry.pathWord, 'volumeId': entry.volumeId},
      extra: NovelReaderExtra(
        name: entry.name,
        cover: entry.cover,
        entryIndex: entry.entryIndex,
        resume: true,
        noDetailBelow: true,
      ),
    );
    if (mounted) await _loadLastRead();
  }

  void _rebuild() {
    if (mounted) _updateState(() {});
  }

  void _onSearchTextChanged() {
    final hasText = _searchController.text.isNotEmpty;
    if (!mounted || hasText == _hasSearchText) return;
    _updateState(() => _hasSearchText = hasText);
  }

  /// 默认条件（全部题材 + 热度）的 offset 0 首屏在分支首次激活时走仓库
  /// 缓存（TTL 1 天，标志消费一次即失效）；切题材/排序/重置/下拉刷新/
  /// 加载更多一律直连 API，保证用户主动操作总能看到最新列表。
  Future<NovelPage<NovelBook>> _loadBookPage(int offset) async {
    if (_ordering == _NovelOrdering.finished) {
      return ref
          .read(novelApiProvider)
          .getFinishedBooks(
            theme: _theme,
            ordering: _ordering.value,
            offset: offset,
          );
    }
    final isDefaultQuery =
        _theme.isEmpty && _ordering == _NovelOrdering.popular;
    if (offset == 0 && _initialListLoad && isDefaultQuery) {
      _initialListLoad = false;
      final data = await _popularListRepo.load();
      return NovelPage<NovelBook>(
        list: data.list,
        total: data.total,
        limit: 18,
        offset: 0,
      );
    }
    return ref
        .read(novelApiProvider)
        .getBooks(theme: _theme, ordering: _ordering.value, offset: offset);
  }

  /// [useCache] 仅在分支首次激活时为 true：TTL 内直接读缓存不发请求。
  /// 下拉刷新等后续操作直连 API。
  Future<void> _loadThemes({bool useCache = false}) async {
    final epoch = ++_themesEpoch;
    _updateState(() {
      _themesLoading = true;
      _themesFailed = false;
    });
    try {
      final themes = useCache
          ? (await _themesRepo.load()).themes
          : await ref.read(novelApiProvider).getThemes();
      if (!mounted || epoch != _themesEpoch) return;
      _updateState(() => _themes = themes);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'novel_search.themes',
        ),
      );
      if (mounted && epoch == _themesEpoch) {
        _updateState(() {
          _themesFailed = true;
          _themesError = e;
        });
      }
    } finally {
      if (mounted && epoch == _themesEpoch) {
        _updateState(() => _themesLoading = false);
      }
    }
  }

  Future<void> _restoreBodyState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      _updateState(() {
        _tagListExpanded = prefs.getBool(_NovelSearchTabState._kBodyExpanded) ?? false;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'novel_search.restore_state',
        ),
      );
    }
  }

  Future<void> _persistBodyState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_NovelSearchTabState._kBodyExpanded, _tagListExpanded);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'novel_search.save_state',
        ),
      );
    }
  }

  void _toggleTagList() {
    _updateState(() => _tagListExpanded = !_tagListExpanded);
    unawaited(_persistBodyState());
  }

  Future<void> _doSearch(String query) async {
    final keyword = query.trim();
    if (keyword.isEmpty) return;
    _searchFocus.unfocus();
    _updateState(() {
      _query = keyword;
      _tagListExpanded = false;
    });
    await _results.refresh();
    if (mounted) unawaited(_scrollToTop());
  }

  void _clearSearch() {
    // 浏览列表不受搜索请求影响，无需丢弃它的分页状态。
    _results.clear();
    _searchController.clear();
    _updateState(() => _query = null);
  }

  Future<void> _selectTheme(String theme) async {
    // 展开的题材网格中选中后收起，让结果列表直接可见。
    if (_tagListExpanded) {
      _updateState(() => _tagListExpanded = false);
      unawaited(_persistBodyState());
    }
    if (_theme == theme) return;
    _updateState(() => _theme = theme);
    await _books.refresh();
    if (mounted) unawaited(_scrollToTop());
  }

  Future<void> _selectOrdering(_NovelOrdering ordering) async {
    if (_ordering == ordering) return;
    _updateState(() => _ordering = ordering);
    await _books.refresh();
    if (mounted) unawaited(_scrollToTop());
  }

  void _resetFilters() {
    if (_theme.isEmpty && _ordering == _NovelOrdering.updated) return;
    _updateState(() {
      _theme = '';
      _ordering = _NovelOrdering.updated;
      _tagListExpanded = false;
    });
    unawaited(_books.refresh());
    unawaited(_scrollToTop());
  }

  Future<void> _refresh() async {
    if (!_idle) {
      await _results.refresh(keepItems: true);
      return;
    }
    await Future.wait([_books.refresh(keepItems: true), _loadThemes()]);
  }

  Future<void> _loadMore({bool retry = false}) async {
    if (!_canRequestMore || (_visible.error != null && !retry)) return;
    await _visible.loadMore();
  }

  Future<void> _scrollToTop() async {
    if (!_scrollController.hasClients) return;
    await _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _openBook(NovelBook book, String? heroTagBase) =>
      context.pushNamed(
        AppRoutes.novelDetail,
        pathParameters: {'pathWord': book.pathWord},
        extra: NovelDetailExtra(initialBook: book, heroTagBase: heroTagBase),
      );

  String? get _activeThemeName {
    if (_theme.isEmpty) return null;
    for (final tag in _themes) {
      if (tag.pathWord == _theme) return tag.name;
    }
    return null;
  }

  List<FilterChipOption> _themeOptions(AppLocalizations l10n) => [
    FilterChipOption(
      label: l10n.novelAllThemes,
      value: '',
      icon: Icons.local_offer_outlined,
      selected: _theme.isEmpty,
    ),
    for (final theme in _themes)
      FilterChipOption(
        label: theme.name,
        value: theme.pathWord,
        selected: _theme == theme.pathWord,
      ),
  ];
}
