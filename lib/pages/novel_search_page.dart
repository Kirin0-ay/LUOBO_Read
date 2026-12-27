import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/novel/novel_api.dart' show novelErrorMessage;
import '../l10n/app_localizations.dart';
import '../models/novel.dart';
import '../providers/novel_providers.dart';
import '../routing/app_router.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../utils/adaptive_motion.dart';
import '../utils/app_logger.dart';
import '../utils/app_platform.dart';
import '../utils/personalized_recommender.dart';
import '../widgets/back_to_top_button.dart';
import '../widgets/branch_bottom_slack.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/load_more_footer.dart';
import '../widgets/nav_bar_inset.dart';
import '../widgets/novel_hero_tags.dart';
import '../widgets/novel_paged_controller.dart';
import '../widgets/novel_widgets.dart';
import '../widgets/result_scroll_listener.dart';
import '../widgets/sliver_comic_grid_skeleton.dart';
import '../widgets/studio_motion.dart';

/// 轻小说搜索页：与漫画搜索页保持一致的交互体验，未输入关键词时基于轻小说收藏
/// 标签在轻小说库中按高低人气混排随机推荐。
class NovelSearchPage extends ConsumerStatefulWidget {
  const NovelSearchPage({super.key, this.random});

  final math.Random? random;

  @override
  ConsumerState<NovelSearchPage> createState() => _NovelSearchPageState();
}

class _NovelSearchPageState extends ConsumerState<NovelSearchPage> {
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  final _scrollController = ScrollController();
  late final math.Random _random = widget.random ?? math.Random();
  late final NovelPagedController<NovelBook> _results;

  List<NovelBook> _recommendations = [];
  List<String> _matchedTagNames = const [];
  bool _recommendationsLoading = true;
  bool _recommendationsFailed = false;
  Object? _recommendationsError;
  int _recommendationsEpoch = 0;

  String? _query;
  bool _hasSearchText = false;
  bool _canScrollUp = false;

  bool get _idle => _query == null;
  bool get _canLoadMore =>
      !_idle &&
      !_results.loading &&
      _results.items.isNotEmpty &&
      _results.hasMore &&
      _results.error == null &&
      _results.refreshError == null;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchTextChanged);
    _results = NovelPagedController<NovelBook>(
      loadPage: (offset) => ref
          .read(novelApiProvider)
          .searchBooks(keyword: _query ?? '', offset: offset),
      keyOf: (book) => book.pathWord,
    )..addListener(_rebuild);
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
    _results.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  void _onSearchTextChanged() {
    final hasText = _searchController.text.isNotEmpty;
    if (!mounted || hasText == _hasSearchText) return;
    setState(() => _hasSearchText = hasText);
  }

  Future<void> _loadRecommendations({bool forceRefresh = false}) async {
    final epoch = ++_recommendationsEpoch;
    setState(() {
      _recommendationsLoading = true;
      _recommendationsFailed = false;
      _recommendationsError = null;
    });
    try {
      final rec = await PersonalizedRecommender.recommendNovels(
        api: ref.read(novelApiProvider),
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
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'novel_search_page.load_recommendations',
        ),
      );
      setState(() {
        _recommendationsLoading = false;
        _recommendationsFailed = true;
        _recommendationsError = error;
      });
    }
  }

  Future<void> _doSearch(String raw) async {
    final keyword = raw.trim();
    if (keyword.isEmpty) return;
    _searchFocus.unfocus();
    setState(() {
      _query = keyword;
      _canScrollUp = false;
    });
    _resetScroll();
    await _results.refresh();
  }

  void _clearSearch() {
    _results.clear();
    _searchController.clear();
    setState(() {
      _query = null;
      _canScrollUp = false;
    });
    _resetScroll();
  }

  Future<void> _refresh() async {
    if (!_idle) {
      await _results.refresh(keepItems: true);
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

  void _goBack() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.goNamed(AppRoutes.novelHome);
    }
  }

  void _focusSearch() {
    _searchFocus.requestFocus();
    _searchController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _searchController.text.length,
    );
  }

  Future<void> _openBook(NovelBook book, String heroTagBase) =>
      context.pushNamed(
        AppRoutes.novelDetail,
        pathParameters: {'pathWord': book.pathWord},
        extra: NovelDetailExtra(initialBook: book, heroTagBase: heroTagBase),
      );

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
    final subtitle = _matchedTagNames.isNotEmpty
        ? '${l10n.novelTitle} · 收藏标签「${_matchedTagNames.join(' · ')}」高低人气混排'
        : '${l10n.novelTitle} · 高低人气混排推荐';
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

  Widget _buildNovelGrid({
    required List<NovelBook> books,
    required double hp,
    required double cardExtent,
    required String scope,
  }) {
    const aspect = 1.0 / (4 / 3 + 0.34);
    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: hp),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: cardExtent,
          crossAxisSpacing: AppSpacing.sm,
          mainAxisSpacing: AppSpacing.md,
          childAspectRatio: aspect,
        ),
        delegate: SliverChildBuilderDelegate((context, index) {
          final book = books[index];
          final heroTagBase = NovelHeroTags.base(
            scope: scope,
            pathWord: book.pathWord,
            index: index,
          );
          return NovelBookCard(
            book: book,
            heroTagBase: heroTagBase,
            onTap: () => unawaited(_openBook(book, heroTagBase)),
          );
        }, childCount: books.length),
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
                    '${l10n.novelTitle}${l10n.searchTabLabel}',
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
                            hintText: l10n.novelSearchHint,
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
                  onLoadMore: _canLoadMore
                      ? () => unawaited(_results.loadMore())
                      : null,
                  child: CustomScrollView(
                    controller: _scrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      if (!_idle && _results.loading && _results.items.isEmpty)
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
                            message: novelErrorMessage(
                              _recommendationsError,
                              fallback: l10n.novelLoadFailed,
                            ),
                            onRetry: () =>
                                _loadRecommendations(forceRefresh: true),
                          ),
                        if (!_recommendationsLoading &&
                            !_recommendationsFailed &&
                            _recommendations.isNotEmpty) ...[
                          _buildRecommendationsSection(l10n, hp),
                          _buildNovelGrid(
                            books: _recommendations,
                            hp: hp,
                            cardExtent: cardExtent,
                            scope: 'novel-search-random',
                          ),
                        ],
                        if (!_recommendationsLoading &&
                            !_recommendationsFailed &&
                            _recommendations.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: Center(
                              child: Text(
                                l10n.noContent,
                                style: tt.bodyMedium?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                      ],
                      if (!_idle &&
                          !_results.loading &&
                          _results.items.isEmpty &&
                          _results.error != null)
                        SliverErrorRetryView(
                          message: novelErrorMessage(
                            _results.error,
                            fallback: l10n.novelSearchFailed,
                          ),
                          onRetry: () => unawaited(_results.refresh()),
                        ),
                      if (!_idle &&
                          !_results.loading &&
                          _results.items.isEmpty &&
                          _results.error == null)
                        SliverFillRemaining(
                          hasScrollBody: false,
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
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (!_idle && _results.items.isNotEmpty) ...[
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
                                _query!,
                                _results.total,
                                l10n.novelTitle,
                              ),
                              style: tt.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                        _buildNovelGrid(
                          books: _results.items,
                          hp: hp,
                          cardExtent: cardExtent,
                          scope: 'novel-search-results',
                        ),
                        if (_results.error != null)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.all(hp),
                              child: Column(
                                children: [
                                  Text(
                                    novelErrorMessage(
                                      _results.error,
                                      fallback: l10n.novelSearchFailed,
                                    ),
                                    style: tt.bodyMedium?.copyWith(
                                      color: cs.error,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: AppSpacing.sm),
                                  OutlinedButton.icon(
                                    onPressed: () =>
                                        unawaited(_results.loadMore()),
                                    icon: const Icon(Icons.refresh_rounded),
                                    label: Text(l10n.retryButton),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else if (_results.hasMore)
                          SliverToBoxAdapter(
                            child: LoadMoreFooter(
                              loading: _results.loading,
                              onPressed: () => unawaited(_results.loadMore()),
                              label: l10n.loadMoreProgress(
                                _results.items.length,
                                _results.total,
                              ),
                              horizontalPadding: hp,
                            ),
                          ),
                      ],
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
            bottom: AppSpacing.lg + NavBarInset.of(context),
            child: BackToTopButton(onPressed: _scrollToTop),
          ),
      ],
    );

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _goBack,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _focusSearch,
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
            _focusSearch,
      },
      child: Scaffold(
        body: StudioAmbientBackdrop(
          child: SafeArea(bottom: false, child: body),
        ),
      ),
    );
  }
}
