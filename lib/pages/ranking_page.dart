import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/api_ordering.dart';
import '../models/comic.dart' as m show Theme;
import '../models/comic.dart' hide Theme;
import '../routing/app_router.dart';
import '../sources/builtin/jm_manga_source.dart';
import '../theme/app_icons.dart';
import '../theme/app_spacing.dart';
import '../utils/app_logger.dart';
import '../utils/network_error.dart';
import '../utils/screen_layout.dart';
import '../widgets/back_to_top_button.dart';
import '../widgets/comic_card_skeleton.dart';
import '../widgets/comic_hero_tags.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/filter_chip_row.dart';
import '../widgets/section_header.dart';
import 'home_page.dart';

/// 漫画排行完整列表页，支持排序切换、题材标签与国家筛选
class RankingPage extends StatefulWidget {
  final String? authorPathWord;
  final String? authorName;
  final String? themePathWord;
  final String? themeName;
  final String? sourceId;
  final String? initialOrdering;
  final ApiClient? api;

  const RankingPage({
    super.key,
    this.authorPathWord,
    this.authorName,
    this.themePathWord,
    this.themeName,
    this.sourceId,
    this.initialOrdering,
    this.api,
  });

  const RankingPage.author({
    super.key,
    required this.authorPathWord,
    required this.authorName,
    this.sourceId,
  }) : themePathWord = null,
       themeName = null,
       initialOrdering = null,
       api = null;

  const RankingPage.theme({
    super.key,
    required this.themePathWord,
    required this.themeName,
    this.sourceId,
  }) : authorPathWord = null,
       authorName = null,
       initialOrdering = null,
       api = null;

  @override
  State<RankingPage> createState() => _RankingPageState();
}

class _RankingPageState extends State<RankingPage> {
  late final _api = widget.api ?? ApiClient();
  List<Comic> _comics = [];
  List<m.Theme> _tags = [];
  List<({m.Theme top, int count})> _countries = [];
  bool _filtersLoading = true;
  bool _tagsExpanded = false;
  String? _selectedTag;
  String? _selectedTop;
  bool _loading = true;
  String? _error;
  int _offset = 0;
  int _total = 0;
  int _jmPage = 1;
  bool _loadingMore = false;
  String? _loadMoreError;
  late String _ordering;
  int _loadEpoch = 0;

  final _scrollController = ScrollController();
  bool _showBackToTop = false;

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pixels = _scrollController.position.pixels;
    final shouldShow = pixels > 400;
    if (shouldShow != _showBackToTop) {
      setState(() => _showBackToTop = shouldShow);
    }
    _autoLoadMore();
  }

  /// 滚动到接近底部时自动加载下一页；首屏不足一屏时也会继续补满。
  void _autoLoadMore() {
    if (!mounted ||
        _loading ||
        _loadingMore ||
        _offset >= _total ||
        _loadMoreError != null ||
        !_scrollController.hasClients) {
      return;
    }
    if (_scrollController.position.extentAfter < 400) {
      unawaited(_loadMore());
    }
  }

  void _scheduleAutoLoadCheck() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _autoLoadMore();
    });
  }

  Future<void> _scrollToTop() async {
    if (!_scrollController.hasClients) return;
    await _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  bool get _isAuthorMode => widget.authorPathWord?.isNotEmpty == true;
  bool get _isThemeMode => widget.themePathWord?.isNotEmpty == true;
  bool get _isJmSource => widget.sourceId == JmMangaSource.sourceId;
  bool get _isFilteredMode => _isAuthorMode || _isThemeMode;
  bool get _showFilters => !_isFilteredMode;
  bool get _hasActiveFilters => _selectedTag != null || _selectedTop != null;

  String _title(AppLocalizations l10n) => _isAuthorMode
      ? (widget.authorName?.isNotEmpty == true
            ? widget.authorName!
            : l10n.rankingAuthorWorks)
      : _isThemeMode
      ? (widget.themeName?.isNotEmpty == true
            ? widget.themeName!
            : l10n.rankingThemeWorks)
      : l10n.comicRanking;
  String get _scope => _isAuthorMode
      ? 'author-${widget.authorPathWord}'
      : _isThemeMode
      ? 'theme-${widget.themePathWord}'
      : 'ranking';
  String _emptyText(AppLocalizations l10n) => _isAuthorMode
      ? l10n.rankingNoAuthorWorks
      : _isThemeMode
      ? l10n.rankingNoThemeWorks
      : l10n.rankingNoComics;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _ordering = _isFilteredMode
        ? ApiOrdering.popular
        : switch (widget.initialOrdering) {
            'popular' => ApiOrdering.popular,
            'updated' => ApiOrdering.datetimeUpdated,
            _ => ApiOrdering.datetimeUpdated,
          };
    if (_showFilters) unawaited(_loadFilters());
    _load();
  }

  Future<void> _loadFilters() async {
    try {
      final (tags, options) = await (
        _api.manga.getComicTags(),
        _api.manga.getCopyFilterOptions(),
      ).wait;
      final sortedTags = List<m.Theme>.of(tags)
        ..sort((a, b) => b.count.compareTo(a.count));
      final tops = options.tops
          .where((t) => t.pathWord.isNotEmpty && t.pathWord != 'finish')
          .toList();
      final counts = await Future.wait(
        tops.map((t) async {
          try {
            final page = await _api.manga.getCopyComicList(
              top: t.pathWord,
              limit: 1,
            );
            return page.total;
          } catch (e, stack) {
            unawaited(
              AppLogger.instance.recordWarning(
                e,
                stackTrace: stack,
                source: 'ranking_page.country_count',
              ),
            );
            return 0;
          }
        }),
      );
      final countries = <({m.Theme top, int count})>[
        for (var i = 0; i < tops.length; i++) (top: tops[i], count: counts[i]),
      ]..sort((a, b) => b.count.compareTo(a.count));
      if (!mounted) return;
      setState(() {
        _tags = sortedTags;
        _countries = countries;
        _filtersLoading = false;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'ranking_page.load_filters',
        ),
      );
      if (mounted) setState(() => _filtersLoading = false);
    }
  }

  void _selectTag(String? tag) {
    setState(() => _selectedTag = tag);
    unawaited(_load());
    unawaited(_scrollToTop());
  }

  void _selectTop(String? top) {
    setState(() => _selectedTop = top);
    unawaited(_load());
    unawaited(_scrollToTop());
  }

  void _resetFilters() {
    setState(() {
      _selectedTag = null;
      _selectedTop = null;
    });
    unawaited(_load());
    unawaited(_scrollToTop());
  }

  void _toggleTagsExpanded() {
    setState(() => _tagsExpanded = !_tagsExpanded);
  }

  String? get _activeTheme =>
      widget.themePathWord ?? (_showFilters ? _selectedTag : null);
  String? get _activeTop => _showFilters ? _selectedTop : null;

  /// 热辣接口会忽略 `top`，选择国家时改用支持国家筛选的拷贝接口；
  /// JMComic 标签/作者则走 JMComic 搜索接口并映射热度(`mv`)/更新(`mr`)排序。
  Future<({List<Comic> list, int total})> _fetchPage({int offset = 0}) {
    if (_isJmSource) {
      final query =
          (_isThemeMode
                  ? (widget.themeName ?? widget.themePathWord)
                  : (widget.authorName ?? widget.authorPathWord))
              ?.trim() ??
          '';
      if (query.isEmpty) {
        return Future<({List<Comic> list, int total})>.value((
          list: const <Comic>[],
          total: 0,
        ));
      }
      final jmOrdering = _ordering == ApiOrdering.datetimeUpdated ? 'mr' : 'mv';
      final page = offset <= 0 ? 1 : _jmPage + 1;
      return _api.jmManga.search(query, page: page, ordering: jmOrdering);
    }
    final theme = _activeTheme;
    final top = _activeTop;
    if (top != null) {
      return _api.manga.getCopyComicList(
        ordering: _ordering,
        offset: offset,
        theme: theme,
        top: top,
      );
    }
    return _api.manga.getComicList(
      ordering: _ordering,
      offset: offset,
      author: widget.authorPathWord,
      theme: theme,
    );
  }

  Future<void> _load() async {
    final epoch = ++_loadEpoch;
    setState(() {
      _loading = true;
      _error = null;
      _loadMoreError = null;
      _comics = [];
      _offset = 0;
      _total = 0;
      _jmPage = 1;
      _loadingMore = false;
    });
    try {
      final data = await _fetchPage();
      if (!mounted || epoch != _loadEpoch) return;
      setState(() {
        _comics = data.list;
        _total = data.total;
        _offset = data.list.length;
        _loading = false;
      });
      _scheduleAutoLoadCheck();
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'ranking_page.load',
        ),
      );
      if (mounted && epoch == _loadEpoch) {
        setState(() {
          _loading = false;
          _error = NetworkError.message(e);
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _offset >= _total) return;
    final epoch = _loadEpoch;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final data = await _fetchPage(offset: _offset);
      if (!mounted || epoch != _loadEpoch) return;
      setState(() {
        if (_isJmSource) {
          final existing = _comics.map((c) => c.pathWord).toSet();
          final appended = [
            for (final comic in data.list)
              if (existing.add(comic.pathWord)) comic,
          ];
          _comics.addAll(appended);
          _jmPage++;
          _total = appended.isEmpty ? _comics.length : data.total;
          _offset = _comics.length;
        } else {
          _comics.addAll(data.list);
          _offset = _comics.length;
        }
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'ranking_page.load_more',
        ),
      );
      if (mounted && epoch == _loadEpoch) {
        setState(() => _loadMoreError = NetworkError.message(e));
      }
    }
    if (mounted && epoch == _loadEpoch) {
      setState(() => _loadingMore = false);
      if (_loadMoreError == null) _scheduleAutoLoadCheck();
    } else {
      _loadingMore = false;
    }
  }

  List<FilterChipOption> _tagOptions(AppLocalizations l10n) => [
    FilterChipOption(
      label: l10n.searchFilterAll,
      value: '',
      icon: Icons.local_offer_outlined,
      selected: _selectedTag == null,
    ),
    for (final t in _tags)
      FilterChipOption(
        label: t.name,
        value: t.pathWord,
        selected: _selectedTag == t.pathWord,
      ),
  ];

  List<FilterChipOption> _countryOptions(AppLocalizations l10n) => [
    FilterChipOption(
      label: l10n.searchFilterAll,
      value: '',
      icon: Icons.public,
      selected: _selectedTop == null,
    ),
    for (final country in _countries)
      FilterChipOption(
        label: country.top.name,
        value: country.top.pathWord,
        selected: _selectedTop == country.top.pathWord,
      ),
  ];

  Widget _buildFilterContent(BuildContext context, AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_filtersLoading) const LinearProgressIndicator(minHeight: 2),
        if (_tags.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          if (!_tagsExpanded)
            FilterChipRow(
              options: _tagOptions(l10n),
              onTap: (o) => _selectTag(o.value.isEmpty ? null : o.value),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_hasActiveFilters)
                    FilterRowResetButton(
                      icon: Icons.restart_alt,
                      label: l10n.resetButton,
                      onPressed: _resetFilters,
                    ),
                  if (_hasActiveFilters) const SizedBox(width: AppSpacing.sm),
                  FilterTagsToggleButton(
                    expanded: false,
                    onPressed: _toggleTagsExpanded,
                  ),
                ],
              ),
            )
          else ...[
            SectionHeader(
              title: l10n.allTagsTitle,
              icon: Icons.local_offer_outlined,
              trailing: FilterTagsToggleButton(
                expanded: true,
                onPressed: _toggleTagsExpanded,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            AllTagsGrid(
              tags: [
                for (final t in _tags)
                  FilterTagOption(
                    name: t.name,
                    pathWord: t.pathWord,
                    count: t.count,
                  ),
              ],
              selectedTag: _selectedTag,
              onSelected: _selectTag,
            ),
            if (_hasActiveFilters) ...[
              const SizedBox(height: AppSpacing.sm),
              Align(
                alignment: Alignment.centerRight,
                child: FilterRowResetButton(
                  icon: Icons.restart_alt,
                  label: l10n.resetButton,
                  onPressed: _resetFilters,
                ),
              ),
            ],
          ],
        ],
        if (_countries.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Icon(Icons.public, size: 18, color: cs.primary),
              const SizedBox(width: AppSpacing.xs),
              Text(
                l10n.rankingCountryFilter,
                style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          FilterChipRow(
            options: _countryOptions(l10n),
            onTap: (o) => _selectTop(o.value.isEmpty ? null : o.value),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final screenWidth = MediaQuery.of(context).size.width;
    const hp = 16.0;
    final cardExtent = screenWidth >= ScreenLayout.wideBreakpoint
        ? ScreenLayout.wideCardExtent
        : ScreenLayout.compactCardExtent;

    final gridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: cardExtent,
      childAspectRatio: 0.55,
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
    );

    final showFilterBar =
        _showFilters &&
        (_filtersLoading || _tags.isNotEmpty || _countries.isNotEmpty);

    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppSvgIcon(AppIcons.ranking, size: 22, color: cs.primary),
            const SizedBox(width: AppSpacing.sm),
            Flexible(
              child: Text(
                _title(l10n),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: SegmentedButton<String>(
              segments: [
                ButtonSegment(
                  value: ApiOrdering.popular,
                  label: Text(l10n.popularOrder),
                  icon: const Icon(Icons.whatshot, size: 16),
                ),
                ButtonSegment(
                  value: ApiOrdering.datetimeUpdated,
                  label: Text(l10n.updateOrder),
                  icon: const Icon(Icons.schedule, size: 16),
                ),
              ],
              selected: {_ordering},
              onSelectionChanged: (v) {
                _ordering = v.first;
                _load();
              },
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: _showBackToTop
          ? BackToTopButton(onPressed: _scrollToTop)
          : null,
      body: _loading
          ? CustomScrollView(
              slivers: [
                if (showFilterBar)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(hp, 8, hp, 4),
                      child: _buildFilterContent(context, l10n),
                    ),
                  ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(hp, 12, hp, 12),
                  sliver: SliverGrid(
                    gridDelegate: gridDelegate,
                    delegate: SliverChildBuilderDelegate(
                      (_, _) => const ComicCardSkeleton(),
                      childCount: 21,
                    ),
                  ),
                ),
              ],
            )
          : CustomScrollView(
              controller: _scrollController,
              slivers: [
                if (showFilterBar)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(hp, 8, hp, 4),
                      child: _buildFilterContent(context, l10n),
                    ),
                  ),
                if (_comics.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _error == null
                        ? Center(child: Text(_emptyText(l10n)))
                        : ErrorRetryView(message: _error, onRetry: _load),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(hp, 12, hp, 0),
                    sliver: SliverGrid(
                      gridDelegate: gridDelegate,
                      delegate: SliverChildBuilderDelegate((_, i) {
                        if (i >= _comics.length) {
                          return const ComicCardSkeleton();
                        }
                        final comic = _comics[i];
                        final heroTagBase = ComicHeroTags.base(
                          scope: _scope,
                          pathWord: comic.pathWord,
                          index: i,
                        );
                        return ComicCard(
                          comic: comic,
                          rank: i + 1,
                          heroTagBase: heroTagBase,
                          onTap: () => context.pushNamed(
                            AppRoutes.comicDetail,
                            pathParameters: {'pathWord': comic.pathWord},
                            extra: ComicDetailExtra(
                              initialComic: comic,
                              heroTagBase: heroTagBase,
                            ),
                          ),
                        );
                      }, childCount: _comics.length + (_loadingMore ? 6 : 0)),
                    ),
                  ),
                if (_comics.isNotEmpty && _offset < _total)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(hp, 8, hp, 12),
                      child: Center(
                        child: _loadingMore
                            ? const SizedBox.square(
                                dimension: 28,
                                child: ExpressiveLoadingIndicator(),
                              )
                            : _loadMoreError != null
                            ? Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _loadMoreError!,
                                    maxLines: 4,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.error,
                                        ),
                                  ),
                                  const SizedBox(height: 4),
                                  OutlinedButton.icon(
                                    onPressed: _loadMore,
                                    icon: const Icon(Icons.refresh_rounded),
                                    label: Text(l10n.retryButton),
                                  ),
                                ],
                              )
                            : const SizedBox(height: 28),
                      ),
                    ),
                  ),
                const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
              ],
            ),
    );
  }
}
