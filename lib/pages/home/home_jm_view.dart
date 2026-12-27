import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';

import '../../api/api_client.dart';
import '../../l10n/app_localizations.dart';
import '../../models/comic.dart' hide Theme;
import '../../routing/app_router.dart';
import '../../sources/jm/jm_api_client.dart';
import '../../theme/app_icon_sizes.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/first_light_dark_theme.dart';
import '../../utils/app_logger.dart';
import '../../utils/network_error.dart';
import '../../widgets/branch_bottom_slack.dart';
import '../../widgets/comic_hero_tags.dart';
import '../../widgets/error_retry_view.dart';
import '../../widgets/home_panel_kit.dart';
import '../../widgets/load_more_footer.dart';
import '../../widgets/shimmer_skeleton.dart';
import '../../widgets/studio_motion.dart';
import '../home_page.dart' show ComicCard;

/// JMComic 内置源首页视图：分类筛选、排行排序、关键词/车号搜索与无限分页。
class HomeJmView extends StatefulWidget {
  const HomeJmView({super.key, this.jmClient});

  final JmApiClient? jmClient;

  @override
  State<HomeJmView> createState() => _HomeJmViewState();
}

class _HomeJmViewState extends State<HomeJmView> {
  late final JmApiClient _jm = widget.jmClient ?? ApiClient().jmManga;
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();

  String _category = JmApiClient.categories.first.slug;
  String _ordering = JmApiClient.orderings.first.value;
  String _activeQuery = '';

  List<Comic> _comics = <Comic>[];
  int _total = 0;
  int _page = 1;
  bool _loading = true;
  bool _refreshing = false;
  bool _loadingMore = false;
  String? _error;
  String? _loadMoreError;
  int _requestEpoch = 0;

  bool get _hasMore => _comics.isNotEmpty && _comics.length < _total;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    unawaited(_load(reset: true));
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onScroll() {
    _maybeLoadMoreForViewport();
  }

  void _maybeLoadMoreForViewport() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.extentAfter < 420 &&
        _hasMore &&
        !_loading &&
        !_loadingMore &&
        _loadMoreError == null) {
      unawaited(_loadMore());
    }
  }

  void _scheduleAutoFillCheck() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _maybeLoadMoreForViewport();
    });
  }

  Future<void> _load({bool reset = false}) async {
    final epoch = ++_requestEpoch;
    setState(() {
      if (reset || _comics.isEmpty) {
        _loading = true;
        _error = null;
      } else {
        _refreshing = true;
      }
      _loadMoreError = null;
      _page = 1;
    });

    try {
      final result = _activeQuery.isNotEmpty
          ? await _jm.search(_activeQuery, ordering: _ordering)
          : await _jm.getCategoryPage(category: _category, ordering: _ordering);
      if (!mounted || epoch != _requestEpoch) return;
      setState(() {
        _comics = List<Comic>.of(result.list);
        _total = result.total;
        _page = 1;
        _loading = false;
        _refreshing = false;
        _error = null;
      });
      _scheduleAutoFillCheck();
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'home_jm_view.load',
        ),
      );
      if (!mounted || epoch != _requestEpoch) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _error = NetworkError.message(e, l10n: AppLocalizations.of(context)!);
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    final epoch = _requestEpoch;
    final nextPage = _page + 1;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final result = _activeQuery.isNotEmpty
          ? await _jm.search(_activeQuery, page: nextPage, ordering: _ordering)
          : await _jm.getCategoryPage(
              category: _category,
              ordering: _ordering,
              page: nextPage,
            );
      if (!mounted || epoch != _requestEpoch) return;
      final existing = _comics.map((c) => c.pathWord).toSet();
      final appended = [
        for (final comic in result.list)
          if (existing.add(comic.pathWord)) comic,
      ];
      setState(() {
        _comics = [..._comics, ...appended];
        _total = appended.isEmpty ? _comics.length : result.total;
        _page = nextPage;
        _loadingMore = false;
        _loadMoreError = null;
      });
      _scheduleAutoFillCheck();
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'home_jm_view.load_more',
        ),
      );
      if (!mounted || epoch != _requestEpoch) return;
      setState(() {
        _loadingMore = false;
        _loadMoreError = NetworkError.message(
          e,
          l10n: AppLocalizations.of(context)!,
        );
      });
    }
  }

  void _clearSearch() {
    _searchController.clear();
    if (_activeQuery.isEmpty) return;
    setState(() => _activeQuery = '');
    unawaited(_load(reset: true));
  }

  void _selectCategory(String slug) {
    if (_category == slug && _activeQuery.isEmpty) return;
    _searchController.clear();
    setState(() {
      _category = slug;
      _activeQuery = '';
    });
    unawaited(_load(reset: true));
  }

  void _selectOrdering(String value) {
    if (_ordering == value) return;
    setState(() => _ordering = value);
    unawaited(_load(reset: true));
  }

  void _openComic(Comic comic, int index) {
    final heroTagBase = ComicHeroTags.base(
      scope: 'jm-home-$_category-$_ordering',
      pathWord: comic.pathWord,
      index: index,
    );
    context.pushNamed(
      AppRoutes.comicDetail,
      pathParameters: {'pathWord': comic.pathWord},
      extra: ComicDetailExtra(initialComic: comic, heroTagBase: heroTagBase),
    );
  }

  /// 与轻小说和主站漫画首页保持一致的响应式卡片密度。
  SliverGridDelegateWithFixedCrossAxisCount _gridDelegate(double width) =>
      ResponsiveCoverGrid.mangaDelegate(width);

  Widget _buildSearchField(ColorScheme cs, TextTheme tt, {required bool wide}) {
    final pill = StudioPressScale(
      child: Material(
        color: cs.surfaceContainerLow,
        shape: StadiumBorder(side: BorderSide(color: cs.outlineVariant)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.pushNamed(AppRoutes.search),
          child: SizedBox(
            height: wide ? 40 : 42,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  AppSvgIcon(
                    AppIcons.search,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      '搜索 JMComic 或输入车号（如 422866）',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                  if (wide)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: cs.brightness == Brightness.dark
                            ? FirstLightDarkTheme.luminousFill
                            : cs.surfaceContainerLow,
                        borderRadius: AppRadius.xsR,
                        border: Border.all(color: cs.outlineVariant),
                      ),
                      child: Text(
                        'SEARCH',
                        style: tt.labelSmall?.copyWith(
                          fontSize: 9.5,
                          letterSpacing: 0.8,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return wide ? SizedBox(width: 316, child: pill) : pill;
  }

  Widget _buildHeader(AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return SliverToBoxAdapter(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 720;
          final hPad = wide ? 28.0 : 16.0;
          return Padding(
            padding: EdgeInsets.fromLTRB(hPad, wide ? 18 : 10, hPad, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Text(
                            'JMComic',
                            style: (wide ? tt.headlineMedium : tt.headlineSmall)
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.5,
                                  color: cs.onSurface,
                                ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainer,
                              borderRadius: AppRadius.fullR,
                            ),
                            child: Text(
                              '内置源',
                              style: tt.labelSmall?.copyWith(
                                color: cs.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (wide) ...[
                      _buildSearchField(cs, tt, wide: true),
                      const SizedBox(width: 8),
                    ],
                    StudioPressScale(
                      child: Material(
                        color: cs.surfaceContainer,
                        shape: const CircleBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: _refreshing ? null : _load,
                          child: const SizedBox(
                            width: 38,
                            height: 38,
                            child: Icon(Icons.refresh_rounded, size: 19),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (!wide)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: _buildSearchField(cs, tt, wide: false),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildFilterBar() {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_activeQuery.isEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final cat in JmApiClient.categories) ...[
                      ChoiceChip(
                        label: Text(cat.label),
                        selected: _category == cat.slug,
                        onSelected: (_) => _selectCategory(cat.slug),
                        visualDensity: VisualDensity.compact,
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 16, color: cs.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '搜索结果：“$_activeQuery”',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _clearSearch,
                      child: const Text('返回分类'),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final ord in JmApiClient.orderings) ...[
                    FilterChip(
                      label: Text(ord.label),
                      selected: _ordering == ord.value,
                      showCheckmark: false,
                      onSelected: (_) => _selectOrdering(ord.value),
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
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

    return Scaffold(
      body: StudioAmbientBackdrop(
        child: SafeArea(
          bottom: false,
        child: RefreshIndicator(
          onRefresh: _load,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (notification) {
              if (notification.depth == 0 &&
                  notification.metrics.axis == Axis.vertical &&
                  notification.metrics.extentAfter < 420) {
                _scheduleAutoFillCheck();
              }
              return false;
            },
            child: CustomScrollView(
              controller: _scrollController,
              slivers: [
                _buildHeader(l10n),
                _buildFilterBar(),
                if (_loading && _comics.isEmpty)
                  SliverLayoutBuilder(
                    builder: (context, constraints) {
                      final gridWidth = (constraints.crossAxisExtent - 32)
                          .clamp(1.0, double.infinity);
                      return SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                        sliver: ComicCoverSkeletonGrid(
                          count: 12,
                          gridDelegate: _gridDelegate(gridWidth),
                        ),
                      );
                    },
                  )
                else if (_error != null && _comics.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: ErrorRetryView(
                      message: _error!,
                      onRetry: () => _load(reset: true),
                    ),
                  )
                else if (_comics.isEmpty)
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
                          const SizedBox(height: AppSpacing.md),
                          Text('暂无漫画结果', style: tt.titleMedium),
                        ],
                      ),
                    ),
                  )
                else ...[
                  if (_refreshing)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: Center(
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: ExpressiveLoadingIndicator(),
                          ),
                        ),
                      ),
                    ),
                  SliverLayoutBuilder(
                    builder: (context, constraints) {
                      final gridWidth = (constraints.crossAxisExtent - 32)
                          .clamp(1.0, double.infinity);
                      return SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                        sliver: SliverGrid(
                          gridDelegate: _gridDelegate(gridWidth),
                          delegate: SliverChildBuilderDelegate((context, i) {
                            final comic = _comics[i];
                            final heroTagBase = ComicHeroTags.base(
                              scope: 'jm-home-$_category-$_ordering',
                              pathWord: comic.pathWord,
                              index: i,
                            );
                            return DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: AppRadius.mdR,
                              ),
                              child: ComicCard(
                                comic: comic,
                                heroTagBase: heroTagBase,
                                onTap: () => _openComic(comic, i),
                              ),
                            );
                          }, childCount: _comics.length),
                        ),
                      );
                    },
                  ),
                  if (_hasMore)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: LoadMoreFooter(
                          loading: _loadingMore,
                          onPressed: _loadMore,
                          label: _loadMoreError == null
                              ? l10n.loadMore
                              : l10n.retryButton,
                          detail: _loadMoreError,
                          horizontalPadding: 16,
                        ),
                      ),
                    ),
                ],
                const SliverToBoxAdapter(child: BranchBottomSlack()),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}
