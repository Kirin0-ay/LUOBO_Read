part of '../home_page.dart';

extension _HomeDataPart on _HomePageState {
  void _onReadingHistoryChanged() {
    unawaited(_loadLastRead());
  }

  Future<void> _loadLastRead() async {
    final recent = await ReadingHistory.readRecent();
    if (!mounted) return;
    if (recent.isEmpty) {
      _updateState(() => _lastRead = null);
      return;
    }
    final downloads = ref.read(comicDownloadManagerProvider);
    try {
      await downloads.init();
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'home_page.load_last_read_local_check',
        ),
      );
    }
    if (!mounted) return;

    ({String pathWord, ReadingRecord record})? latestOnline;
    for (final item in recent) {
      if (downloads.getLocalComicInfo(item.pathWord) == null) {
        latestOnline = item;
        break;
      }
    }
    if (latestOnline == null) {
      _updateState(() => _lastRead = null);
      return;
    }

    final record = latestOnline.record;
    var comicName = record.comicName.trim();
    if (comicName.isEmpty) {
      try {
        final cached = await ComicDetailRepository(
          latestOnline.pathWord,
        ).loadFromCache();
        comicName = cached?.comic.name.trim() ?? '';
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'home_page.load_last_read_cache',
          ),
        );
      }
    }
    if (comicName.isEmpty) comicName = latestOnline.pathWord;
    if (!mounted) return;
    _updateState(() {
      _lastRead = (
        pathWord: latestOnline!.pathWord,
        record: record,
        comicName: comicName,
      );
    });
  }

  String _lastReadTooltip(AppLocalizations l10n) {
    final entry = _lastRead;
    if (entry == null) return l10n.lastReadPosition;
    final record = entry.record;
    final chapter = record.chapterName.trim().isEmpty
        ? l10n.continueReadingChapterFallback
        : record.chapterName.trim();
    return '${entry.comicName} · $chapter · '
        '${l10n.continueReadingPageLabel(record.page)}';
  }

  Future<void> _openLastRead() async {
    final entry = _lastRead;
    if (entry == null || !mounted) return;
    final record = entry.record;
    await context.pushNamed(
      AppRoutes.reader,
      pathParameters: {
        'pathWord': entry.pathWord,
        'chapterUuid': record.chapterUuid,
      },
      extra: ReaderExtra(
        comicName: entry.comicName.isEmpty ? null : entry.comicName,
        group: record.group,
        chapterName: record.chapterName,
        chapterListPage: record.chapterListPage,
        initialPage: record.page,
        noCatalogBelow: true,
      ),
    );
    if (mounted) await _loadLastRead();
  }

  bool get _isCopySource => _user.mangaHomeSource == 'copy';
  bool get _isJmSource => _user.mangaHomeSource == JmMangaSource.sourceId;
  bool get _isFinished => _ordering == _MangaHomeOrdering.finished;

  /// 是否走带筛选条件的分页列表接口（拷贝源统一走此通道，热辣源在选了标签/国家/已完结时走此通道）。
  bool get _usesFilteredQuery =>
      _isCopySource ||
      _selectedTag.isNotEmpty ||
      _selectedCountry.isNotEmpty ||
      _isFinished;

  String? get _effectiveTop {
    if (_isFinished) return 'finish';
    if (_selectedCountry.isNotEmpty) return _selectedCountry;
    return null;
  }

  List<Comic> get _activeComics {
    if (_usesFilteredQuery) return _filteredComics;
    return _ordering == _MangaHomeOrdering.popular
        ? _popularRanking
        : _recentUpdates;
  }

  int get _activeTotal {
    if (_usesFilteredQuery) return _filteredTotal;
    return _ordering == _MangaHomeOrdering.popular
        ? _popularTotal
        : _recentTotal;
  }

  bool get _hasMore {
    final items = _activeComics;
    return items.isNotEmpty && items.length < _activeTotal;
  }

  bool get _canRequestMore =>
      !_loading && !_filteredLoading && !_loadingMore && _hasMore;
  bool get _canLoadMore => _canRequestMore && _loadMoreError == null;

  String? get _activeTagName {
    if (_selectedTag.isEmpty) return null;
    for (final tag in _tags) {
      if (tag.pathWord == _selectedTag) return tag.name;
    }
    return null;
  }

  String? get _activeCountryName {
    if (_selectedCountry.isEmpty) return null;
    for (final option in _defaultCountryOptions) {
      if (option.value == _selectedCountry) return option.label;
    }
    return null;
  }

  Future<({List<Comic> list, int total})> _fetchFilteredPage({
    required int limit,
    int offset = 0,
    String? tag,
    String? top,
    _MangaHomeOrdering? ordering,
  }) {
    final effectiveOrdering = ordering ?? _ordering;
    final effectiveTag = (tag ?? _selectedTag).isEmpty
        ? null
        : (tag ?? _selectedTag);
    final effectiveTop = top ?? _effectiveTop;
    // 拷贝源或需要按国家/已完结筛选时，走支持 `top` 参数的拷贝列表接口；
    // 热辣源仅按题材筛选时走热辣列表接口。
    if (_isCopySource || effectiveTop != null) {
      return _api.manga.getCopyComicList(
        ordering: effectiveOrdering.apiValue,
        theme: effectiveTag,
        top: effectiveTop,
        limit: limit,
        offset: offset,
      );
    }
    return _api.manga.getComicList(
      ordering: effectiveOrdering.apiValue,
      theme: effectiveTag,
      limit: limit,
      offset: offset,
    );
  }

  Future<void> _loadTags() async {
    final isCopy = _isCopySource;
    try {
      var tags = isCopy
          ? await _api.manga.getCopyComicTags()
          : await _api.manga.getComicTags();
      if (tags.isEmpty && isCopy) {
        tags = await _api.manga.getComicTags();
      }
      final sorted = List<m.Theme>.of(tags)
        ..sort((a, b) => b.count.compareTo(a.count));
      if (!mounted || isCopy != _isCopySource) return;
      _updateState(() => _tags = sorted);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'home_page.load_tags',
        ),
      );
    }
  }

  Future<void> _loadFromCache() async {
    if (_isCopySource) return;
    final cached = await _repo.loadAFromCache();
    if (!mounted || cached == null || !_loading) return;
    _updateState(() {
      _home = cached.home;
      _popularRanking = List<Comic>.of(cached.popularRanking);
      _popularTotal = cached.popularTotal ?? cached.popularRanking.length;
      _recentUpdates = List<Comic>.of(cached.recentUpdates);
      _recentTotal = cached.recentTotal ?? cached.recentUpdates.length;
      _loading = false;
    });
  }

  Future<void> _load({bool forceRefresh = false}) async {
    if (_usesFilteredQuery) {
      return _loadFiltered(keepItems: _filteredComics.isNotEmpty);
    }
    final hasData = _home != null;
    if (!hasData) {
      _updateState(() {
        _loading = true;
        _error = null;
      });
    } else {
      _updateState(() {
        _refreshing = true;
        _loadMoreError = null;
      });
    }
    try {
      final data = await _repo.loadA();
      if (!mounted) return;
      _updateState(() {
        _home = data.home;
        _popularRanking = List<Comic>.of(data.popularRanking);
        _popularTotal = data.popularTotal ?? data.popularRanking.length;
        _recentUpdates = List<Comic>.of(data.recentUpdates);
        _recentTotal = data.recentTotal ?? data.recentUpdates.length;
        _loading = false;
        _refreshing = false;
        _error = null;
        _loadMoreError = null;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'home_page.load',
        ),
      );
      if (!mounted) return;
      _updateState(() {
        _loading = false;
        _refreshing = false;
        _error = NetworkError.message(e, l10n: AppLocalizations.of(context)!);
      });
    }
  }

  Future<void> _loadFiltered({bool keepItems = false}) async {
    final epoch = ++_filterEpoch;
    _updateState(() {
      if (keepItems && _filteredComics.isNotEmpty) {
        _refreshing = true;
      } else {
        _filteredLoading = true;
        _filteredComics = [];
      }
      _loading = false;
      _filteredError = null;
      _loadMoreError = null;
    });
    try {
      final page = await _fetchFilteredPage(limit: 32);
      if (!mounted || epoch != _filterEpoch) return;
      _updateState(() {
        _filteredComics = List<Comic>.of(page.list);
        _filteredTotal = page.total;
        _loading = false;
        _filteredLoading = false;
        _refreshing = false;
        _filteredError = null;
        _error = null;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'home_page.load_filtered',
        ),
      );
      if (!mounted || epoch != _filterEpoch) return;
      _updateState(() {
        _loading = false;
        _filteredLoading = false;
        _refreshing = false;
        _filteredError = NetworkError.message(
          e,
          l10n: AppLocalizations.of(context)!,
        );
      });
    }
  }

  Future<void> _loadMore({bool retry = false}) async {
    if (!_canRequestMore || (_loadMoreError != null && !retry)) return;
    final currentSource = _user.mangaHomeSource;
    final currentTag = _selectedTag;
    final currentCountry = _selectedCountry;
    final currentOrdering = _ordering;
    final useFiltered = _usesFilteredQuery;
    final currentTop = _effectiveTop;
    final currentList = _activeComics;
    final offset = currentList.length;
    _updateState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final ({List<Comic> list, int total}) page;
      if (useFiltered) {
        page = await _fetchFilteredPage(
          limit: 24,
          offset: offset,
          tag: currentTag,
          top: currentTop,
          ordering: currentOrdering,
        );
      } else if (currentOrdering == _MangaHomeOrdering.popular) {
        page = await _repo.loadPopularPage(offset: offset, limit: 24);
      } else {
        page = await _repo.loadRecentPage(offset: offset, limit: 24);
      }
      if (!mounted ||
          currentSource != _user.mangaHomeSource ||
          currentTag != _selectedTag ||
          currentCountry != _selectedCountry ||
          currentOrdering != _ordering) {
        return;
      }
      final existing = currentList.map((c) => c.pathWord).toSet();
      final appended = [
        for (final c in page.list)
          if (existing.add(c.pathWord)) c,
      ];
      _updateState(() {
        if (useFiltered) {
          _filteredComics = [..._filteredComics, ...appended];
          _filteredTotal = appended.isEmpty
              ? _filteredComics.length
              : page.total;
        } else if (currentOrdering == _MangaHomeOrdering.popular) {
          _popularRanking = [..._popularRanking, ...appended];
          _popularTotal = page.total;
        } else {
          _recentUpdates = [..._recentUpdates, ...appended];
          _recentTotal = page.total;
        }
        _loadingMore = false;
        _loadMoreError = null;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'home_page.load_more',
        ),
      );
      if (!mounted) return;
      _updateState(() {
        _loadingMore = false;
        _loadMoreError = NetworkError.message(
          e,
          l10n: AppLocalizations.of(context)!,
        );
      });
    }
  }

  Future<void> _selectOrdering(_MangaHomeOrdering ordering) async {
    if (_ordering == ordering) return;
    _updateState(() {
      _ordering = ordering;
      // 服务端 top 参数单选，切到「已完结」时清空国家筛选以保证筛选结果准确。
      if (ordering == _MangaHomeOrdering.finished) {
        _selectedCountry = '';
      }
      _loadMoreError = null;
      _filteredError = null;
    });
    if (_usesFilteredQuery) {
      await _loadFiltered();
    }
    if (mounted) unawaited(_scrollToTop());
  }

  Future<void> _selectTag(String tag) async {
    if (_tagListExpanded) {
      _updateState(() => _tagListExpanded = false);
    }
    if (_selectedTag == tag) return;
    _updateState(() {
      _selectedTag = tag;
      _loadMoreError = null;
      _filteredError = null;
    });
    if (_usesFilteredQuery) {
      await _loadFiltered();
    }
    if (mounted) unawaited(_scrollToTop());
  }

  Future<void> _selectCountry(String country) async {
    if (_selectedCountry == country) return;
    _updateState(() {
      _selectedCountry = country;
      // 选择国家时若当前在「已完结」，自动切回「更新」以立即按国家筛选。
      if (country.isNotEmpty && _ordering == _MangaHomeOrdering.finished) {
        _ordering = _MangaHomeOrdering.updated;
      }
      _loadMoreError = null;
      _filteredError = null;
    });
    if (_usesFilteredQuery) {
      await _loadFiltered();
    }
    if (mounted) unawaited(_scrollToTop());
  }

  void _resetFilters() {
    if (_selectedTag.isEmpty &&
        _selectedCountry.isEmpty &&
        _ordering == _MangaHomeOrdering.updated) {
      return;
    }
    _updateState(() {
      _selectedTag = '';
      _selectedCountry = '';
      _ordering = _MangaHomeOrdering.updated;
      _tagListExpanded = false;
      _filteredError = null;
      _loadMoreError = null;
    });
    if (_usesFilteredQuery) {
      unawaited(_loadFiltered());
    }
    unawaited(_scrollToTop());
  }

  void _toggleTagList() {
    _updateState(() => _tagListExpanded = !_tagListExpanded);
  }

  Future<void> _scrollToTop() async {
    if (!_scrollController.hasClients) return;
    await _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _openComic(Comic comic, String heroTagBase) {
    context.pushNamed(
      AppRoutes.comicDetail,
      pathParameters: {'pathWord': comic.pathWord},
      extra: ComicDetailExtra(initialComic: comic, heroTagBase: heroTagBase),
    );
  }
}
