import 'dart:async';
import 'dart:math' as math;
import 'dart:math' show Random;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/comic.dart' hide Theme;
import '../models/user_manager.dart';
import '../repositories/popular_top_comics_repository.dart';
import '../routing/app_router.dart';
import '../sources/builtin/jm_manga_source.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../utils/adaptive_motion.dart';
import '../utils/app_logger.dart';
import '../utils/app_platform.dart';
import '../utils/network_error.dart';
import '../utils/personalized_recommender.dart';
import '../widgets/back_to_top_button.dart';
import '../widgets/branch_bottom_slack.dart';
import '../widgets/comic_card_skeleton.dart';
import '../widgets/comic_hero_tags.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/load_more_footer.dart';
import '../widgets/nav_bar_inset.dart';
import '../widgets/result_scroll_listener.dart';
import '../widgets/sliver_comic_grid_skeleton.dart';
import '../widgets/studio_motion.dart';
import 'home_page.dart' show ComicCard;

part 'search/search_widgets.dart';

const int _recommendationCount = 30;

/// 搜索页：严格按当前漫画源（热辣 / 拷贝 / JMComic）执行搜索与随机推荐。
/// 未输入关键词时，读取本地收藏标签并在当前源库中按高低人气混排推荐。
class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    this.api,
    this.recommendationRepository,
    this.random,
    this.sourceId,
  });

  final ApiClient? api;
  final PopularTopComicsRepository? recommendationRepository;
  final Random? random;
  final String? sourceId;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  late final ApiClient _api = widget.api ?? ApiClient();
  late final PopularTopComicsRepository? _injectedRecommendationRepository =
      widget.recommendationRepository;
  late final String _sourceId =
      widget.sourceId ?? UserManager().mangaHomeSource;

  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  final _scrollController = ScrollController();
  late final Random _random = widget.random ?? Random();

  List<Comic> _recommendations = [];
  List<String> _matchedTagNames = const [];
  bool _recommendationsLoading = true;
  bool _recommendationsFailed = false;
  Object? _recommendationsError;
  int _recommendationsEpoch = 0;
  int _jmPage = 1;

  List<Comic> _comics = [];
  bool _searching = false;
  bool _searchFailed = false;
  Object? _searchError;
  bool _loadingMore = false;
  bool _loadMoreFailed = false;
  Object? _loadMoreError;
  bool _hasMore = false;
  bool _hasSearchText = false;
  bool _canScrollUp = false;
  int _offset = 0;
  int _total = 0;
  int _resultsEpoch = 0;
  String? _searchQuery;

  bool get _idle => _searchQuery == null;
  bool get _hasResults => _comics.isNotEmpty;
  bool get _canLoadMore =>
      !_idle &&
      _hasResults &&
      _hasMore &&
      !_searching &&
      !_loadingMore &&
      !_loadMoreFailed;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchTextChanged);
    unawaited(_loadRecommendations());
    if (AppPlatform.supportsDesktopReaderInput) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (ModalRoute.of(context)?.isCurrent == false) return;
        _searchFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchTextChanged);
    _searchController.dispose();
    _searchFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onSearchTextChanged() {
    final hasText = _searchController.text.isNotEmpty;
    if (!mounted || hasText == _hasSearchText) return;
    setState(() => _hasSearchText = hasText);
  }

  bool get _isCopySource => _sourceId == 'copy';
  bool get _isJmSource => _sourceId == JmMangaSource.sourceId;

  String get _sourceDisplayName => switch (_sourceId) {
    'copy' => '拷贝漫画',
    JmMangaSource.sourceId => 'JMComic',
    _ => '热辣漫画',
  };

  Future<({List<Comic> list, int total})> _searchBySource(
    String query, {
    int offset = 0,
    int jmPage = 1,
  }) {
    if (_isJmSource) {
      return _api.jmManga.search(query, page: jmPage);
    }
    if (_isCopySource) {
      return _api.manga.searchCopyComics(query, offset: offset);
    }
    return _api.manga.searchComics(query, offset: offset);
  }

  Future<void> _loadRecommendations({bool forceRefresh = false}) async {
    final epoch = ++_recommendationsEpoch;
    setState(() {
      _recommendationsLoading = true;
      _recommendationsFailed = false;
      _recommendationsError = null;
    });
    try {
      final injectedRepo = _injectedRecommendationRepository;
      if (injectedRepo != null) {
        final pool = forceRefresh
            ? await injectedRepo.forceRefreshApi()
            : await injectedRepo.load();
        if (!mounted || epoch != _recommendationsEpoch) return;
        final shuffled = List<Comic>.of(pool)..shuffle(_random);
        setState(() {
          _recommendations = shuffled.take(_recommendationCount).toList();
          _matchedTagNames = const [];
          _recommendationsLoading = false;
        });
        return;
      }
      final rec = await PersonalizedRecommender.recommendComics(
        sourceId: _sourceId,
        api: _api,
        random: _random,
        forceRefresh: forceRefresh,
      );
      if (!mounted || epoch != _recommendationsEpoch) return;
      setState(() {
        _recommendations = rec.items;
        _matchedTagNames = rec.matchedTagNames;
        _recommendationsLoading = false;
      });
    } catch (error, stack) {
      if (!mounted || epoch != _recommendationsEpoch) return;
      _recordWarning(error, stack, 'load_recommendations');
      setState(() {
        _recommendationsLoading = false;
        _recommendationsFailed = true;
        _recommendationsError = error;
      });
    }
  }

  bool _isCurrentResult(int epoch) => mounted && epoch == _resultsEpoch;

  Future<void> _doSearch(String query) async {
    final keyword = query.trim();
    if (keyword.isEmpty) return;
    // 即使同词再次提交，也是一轮新搜索；旧分页和旧首屏不能回写。
    final epoch = ++_resultsEpoch;
    _searchFocus.unfocus();
    setState(() {
      _searching = true;
      _searchFailed = false;
      _loadingMore = false;
      _loadMoreFailed = false;
      _loadMoreError = null;
      _hasMore = false;
      _searchQuery = keyword;
      _comics = [];
      _offset = 0;
      _jmPage = 1;
      _total = 0;
      _canScrollUp = false;
    });
    _resetScroll();

    try {
      final result = await _searchBySource(keyword);
      if (!_isCurrentResult(epoch)) return;
      setState(() {
        _comics = List.of(result.list);
        _total = result.total;
        _offset = result.list.length;
        _hasMore = result.list.isNotEmpty && _offset < _total;
      });
    } catch (error, stack) {
      if (!_isCurrentResult(epoch)) return;
      _recordWarning(error, stack, 'search');
      setState(() {
        _searchFailed = true;
        _searchError = error;
      });
    } finally {
      if (_isCurrentResult(epoch)) {
        setState(() => _searching = false);
      }
    }
  }

  Future<void> _loadMore({bool retry = false}) async {
    final query = _searchQuery;
    if (_searching ||
        _loadingMore ||
        (_loadMoreFailed && !retry) ||
        query == null ||
        !_hasResults ||
        !_hasMore) {
      return;
    }
    final epoch = _resultsEpoch;
    final offset = _offset;
    setState(() {
      _loadingMore = true;
      _loadMoreFailed = false;
      _loadMoreError = null;
    });
    final nextJmPage = _jmPage + 1;
    try {
      final result = await _searchBySource(
        query,
        offset: offset,
        jmPage: nextJmPage,
      );
      if (!_isCurrentResult(epoch)) return;
      setState(() {
        _comics.addAll(result.list);
        _offset = offset + result.list.length;
        if (_isJmSource) _jmPage = nextJmPage;
        _total = result.total;
        // 服务端 total 可能滞后，空分页必须停止后续请求。
        _hasMore = result.list.isNotEmpty && _offset < _total;
      });
    } catch (error, stack) {
      if (!_isCurrentResult(epoch)) return;
      _recordWarning(error, stack, 'load_more');
      setState(() {
        _loadMoreFailed = true;
        _loadMoreError = error;
      });
    } finally {
      if (_isCurrentResult(epoch)) {
        setState(() => _loadingMore = false);
      }
    }
  }

  void _clearSearch() {
    _resultsEpoch++;
    _searchController.clear();
    setState(() {
      _searchQuery = null;
      _comics = [];
      _offset = 0;
      _total = 0;
      _searching = false;
      _searchFailed = false;
      _loadingMore = false;
      _loadMoreFailed = false;
      _loadMoreError = null;
      _hasMore = false;
      _canScrollUp = false;
    });
    _resetScroll();
  }

  Future<void> _refresh() async {
    final query = _searchQuery;
    if (query != null) {
      await _doSearch(query);
    } else {
      await _loadRecommendations(forceRefresh: true);
    }
  }

  void _resetScroll() {
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(_scrollController.position.minScrollExtent);
    }
  }

  Future<void> _scrollToTop() async {
    if (!_scrollController.hasClients) return;
    await _scrollController.animateTo(
      _scrollController.position.minScrollExtent,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _recordWarning(Object error, StackTrace stack, String action) {
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'search_page.$action',
      ),
    );
  }

  void _goBack() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.goNamed(AppRoutes.home);
    }
  }

  void _focusSearch() {
    _searchFocus.requestFocus();
    _searchController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _searchController.text.length,
    );
  }

  ({double hp, double contentWidth, double cardExtent}) _layoutFor(
    double screenWidth,
  ) {
    const maxContentWidth = 1800.0;
    final contentWidth = math.min(screenWidth, maxContentWidth);
    final hp = (screenWidth - contentWidth) / 2 + AppSpacing.md;
    final cardExtent = contentWidth >= 1400
        ? 170.0
        : contentWidth >= 720
        ? 150.0
        : 130.0;
    return (hp: hp, contentWidth: contentWidth, cardExtent: cardExtent);
  }

  Widget _buildRecommendationsSection(AppLocalizations l10n, double hp) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final subtitle = _injectedRecommendationRepository != null
        ? l10n.randomRecommendSubtitle
        : _matchedTagNames.isNotEmpty
        ? '$_sourceDisplayName · 收藏标签「${_matchedTagNames.join(' · ')}」高低人气混排'
        : '$_sourceDisplayName · 高低人气混排推荐';
    return SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.fromLTRB(hp, AppSpacing.sm, hp, AppSpacing.sm),
        child: Row(
          children: [
            AppSvgIcon(
              AppIcons.random,
              size: AppIconSize.lg,
              color: cs.primary,
            ),
            const SizedBox(width: AppSpacing.sm),
            Text(
              l10n.randomRecommendTitle,
              style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            TextButton.icon(
              onPressed: _recommendationsLoading
                  ? null
                  : () => unawaited(_loadRecommendations(forceRefresh: true)),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              icon: const Icon(Icons.shuffle_rounded, size: 16),
              label: const Text('换一批'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final layout = _layoutFor(screenWidth);
    final hp = layout.hp;
    final cardExtent = layout.cardExtent;
    final desktop = AppPlatform.supportsDesktopReaderInput;

    final body = Stack(
      children: [
        Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(hp, AppSpacing.sm, hp, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    onPressed: _goBack,
                    icon: AppSvgIcon(AppIcons.back, color: cs.onSurface),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    l10n.searchTabLabel,
                    style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                hp,
                AppSpacing.sm,
                hp,
                AppSpacing.sm,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: layout.contentWidth >= 840 ? 760 : 9999,
                  ),
                  child: ListenableBuilder(
                    listenable: _searchFocus,
                    builder: (context, _) {
                      final focused = _searchFocus.hasFocus;
                      return AnimatedContainer(
                        duration: adaptiveDuration(
                          context,
                          const Duration(milliseconds: 160),
                        ),
                        curve: Curves.easeOutCubic,
                        decoration: BoxDecoration(
                          color: cs.surfaceBright.withValues(alpha: 0.84),
                          borderRadius: AppRadius.fullR,
                          border: Border.all(
                            color: focused ? cs.primary : cs.outlineVariant,
                            width: focused ? 1.5 : 1,
                          ),
                          boxShadow: focused
                              ? [
                                  BoxShadow(
                                    color: cs.primary.withValues(alpha: 0.18),
                                    blurRadius: 10,
                                    spreadRadius: 1,
                                  ),
                                ]
                              : null,
                        ),
                        child: SearchBarTheme(
                          data: const SearchBarThemeData(
                            elevation: WidgetStatePropertyAll(0),
                            backgroundColor: WidgetStatePropertyAll(
                              Colors.transparent,
                            ),
                            side: WidgetStatePropertyAll(BorderSide.none),
                            shape: WidgetStatePropertyAll(StadiumBorder()),
                          ),
                          child: SearchBar(
                            controller: _searchController,
                            focusNode: _searchFocus,
                            hintText: _isJmSource
                                ? '搜索 JMComic 或输入车号（如 422866）'
                                : l10n.searchHint(l10n.comicLabel),
                            leading: Padding(
                              padding: const EdgeInsets.only(
                                left: AppSpacing.sm,
                              ),
                              child: AppSvgIcon(
                                AppIcons.search,
                                size: 20,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            trailing: _hasSearchText || !_idle
                                ? [
                                    IconButton(
                                      icon: const Icon(Icons.clear),
                                      tooltip: l10n.searchClearTooltip,
                                      onPressed: _clearSearch,
                                    ),
                                  ]
                                : null,
                            onSubmitted: _doSearch,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _refresh,
                child: ResultScrollListener(
                  canScrollUp: _canScrollUp,
                  onCanScrollUpChanged: (value) =>
                      setState(() => _canScrollUp = value),
                  onLoadMore: _canLoadMore ? _loadMore : null,
                  child: CustomScrollView(
                    controller: _scrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      if (_searching)
                        SliverComicGridSkeleton(
                          horizontalPadding: hp,
                          cardExtent: cardExtent,
                        ),
                      if (_idle) ...[
                        if (_recommendationsLoading && _recommendations.isEmpty)
                          SliverComicGridSkeleton(
                            horizontalPadding: hp,
                            cardExtent: cardExtent,
                          ),
                        if (_recommendationsFailed)
                          SliverErrorRetryView(
                            message: _recommendationsError == null
                                ? null
                                : NetworkError.message(_recommendationsError!),
                            onRetry: () =>
                                _loadRecommendations(forceRefresh: true),
                          ),
                        if (!_recommendationsLoading &&
                            !_recommendationsFailed &&
                            _recommendations.isNotEmpty) ...[
                          _buildRecommendationsSection(l10n, hp),
                          _ComicGrid(
                            comics: _recommendations,
                            hp: hp,
                            cardExtent: cardExtent,
                            loadingMore: false,
                            scope: 'search-random',
                            onOpen: (comic, heroTagBase) => context.pushNamed(
                              AppRoutes.comicDetail,
                              pathParameters: {'pathWord': comic.pathWord},
                              extra: ComicDetailExtra(
                                initialComic: comic,
                                heroTagBase: heroTagBase,
                              ),
                            ),
                          ),
                        ],
                        if (!_recommendationsLoading &&
                            !_recommendationsFailed &&
                            _recommendations.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: Padding(
                              padding: EdgeInsets.all(hp),
                              child: Center(
                                child: Text(
                                  l10n.noContent,
                                  style: tt.bodyMedium?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                      if (!_idle && !_searching && _searchFailed)
                        SliverErrorRetryView(
                          message: _searchError == null
                              ? l10n.searchRequestFailed
                              : NetworkError.message(_searchError!),
                          onRetry: () => _doSearch(_searchQuery!),
                        ),
                      if (!_idle &&
                          !_searching &&
                          !_searchFailed &&
                          !_hasResults)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            padding: EdgeInsets.all(hp),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.search_off_rounded,
                                    size: AppIconSize.empty,
                                    color: cs.onSurfaceVariant,
                                  ),
                                  const SizedBox(height: AppSpacing.lg),
                                  Text(
                                    l10n.searchEmptyResults,
                                    style: tt.titleMedium,
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if (!_idle && _hasResults) ...[
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              hp,
                              AppSpacing.sm,
                              hp,
                              AppSpacing.md,
                            ),
                            child: Text(
                              l10n.searchResultSummary(
                                _searchQuery!,
                                _total,
                                l10n.comicLabel,
                              ),
                              style: tt.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                        _ComicGrid(
                          comics: _comics,
                          hp: hp,
                          cardExtent: cardExtent,
                          loadingMore: _loadingMore,
                          scope: 'search',
                          onOpen: (comic, heroTagBase) => context.pushNamed(
                            AppRoutes.comicDetail,
                            pathParameters: {'pathWord': comic.pathWord},
                            extra: ComicDetailExtra(
                              initialComic: comic,
                              heroTagBase: heroTagBase,
                            ),
                          ),
                        ),
                        if (_loadMoreFailed)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.all(hp),
                              child: Column(
                                children: [
                                  Text(
                                    l10n.loadMoreFailed,
                                    style: tt.bodyMedium?.copyWith(
                                      color: cs.error,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                  if (_loadMoreError != null) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      NetworkError.describe(_loadMoreError!),
                                      style: tt.bodySmall?.copyWith(
                                        color: cs.error,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                  const SizedBox(height: AppSpacing.sm),
                                  OutlinedButton.icon(
                                    onPressed: () => _loadMore(retry: true),
                                    icon: const Icon(Icons.refresh_rounded),
                                    label: Text(l10n.retryButton),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else if (_hasMore)
                          SliverToBoxAdapter(
                            child: LoadMoreFooter(
                              loading: _loadingMore,
                              onPressed: _loadMore,
                              label: l10n.loadMoreProgress(_offset, _total),
                              horizontalPadding: hp,
                            ),
                          ),
                      ],
                      // 底部留白：让开悬浮底栏，并给右下角回到顶部按钮让位。
                      const SliverToBoxAdapter(
                        child: BranchBottomSlack(extra: 72),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        if (_canScrollUp)
          Positioned(
            right: AppSpacing.lg,
            // 叠加悬浮导航栏高度，底栏隐藏时按钮落到屏幕底部。
            bottom: AppSpacing.lg + NavBarInset.of(context),
            child: BackToTopButton(onPressed: _scrollToTop),
          ),
      ],
    );

    return PopScope<Object?>(
      canPop: !_hasSearchText && _idle,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _searchFocus.unfocus();
        _clearSearch();
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.escape) {
            _goBack();
            return KeyEventResult.handled;
          }
          final keyboard = HardwareKeyboard.instance;
          if ((keyboard.isControlPressed || keyboard.isMetaPressed) &&
              event.logicalKey == LogicalKeyboardKey.keyF) {
            _focusSearch();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: Scaffold(
            body: StudioAmbientBackdrop(
              child: SafeArea(bottom: false, child: body),
            ),
          ),
        ),
      ),
    );
  }
}
