import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/novel/novel_api.dart' show novelErrorMessage;
import '../l10n/app_localizations.dart';
import '../models/novel.dart';
import '../models/novel_reading_progress.dart';
import '../providers/novel_providers.dart';
import '../repositories/epub_library.dart';
import '../repositories/novel_home_repository.dart';
import '../routing/app_router.dart';
import '../routing/branch_activation.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../theme/liquid_glass_tokens.dart';
import '../utils/app_logger.dart';
import '../utils/novel_reading_store.dart';
import '../widgets/back_to_top_button.dart';
import '../widgets/branch_bottom_slack.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/filter_chip_row.dart';
import '../widgets/home_panel_kit.dart';
import '../widgets/hover_marquee_text.dart';
import '../widgets/liquid_glass_kit.dart';
import '../widgets/load_more_footer.dart';
import '../widgets/nav_bar_inset.dart';
import '../widgets/novel_hero_tags.dart';
import '../widgets/novel_paged_controller.dart';
import '../widgets/novel_widgets.dart';
import '../widgets/result_scroll_listener.dart';
import '../widgets/section_header.dart';
import '../widgets/shimmer_skeleton.dart';
import '../widgets/studio_motion.dart';

part 'novel_search/novel_search_data.dart';
part 'novel_search/novel_search_header.dart';

enum _NovelOrdering {
  updated('-datetime_updated'),
  popular('-popular'),
  finished('-datetime_updated');

  const _NovelOrdering(this.value);

  final String value;

  String label(AppLocalizations l10n) => switch (this) {
    _NovelOrdering.popular => l10n.popularOrder,
    _NovelOrdering.updated => l10n.updateOrder,
    _NovelOrdering.finished => l10n.novelCompleted,
  };
}

/// 轻小说标签页：与漫画首页统一的清爽现代二次元风布局（顶栏标题 + 右侧胶囊搜索/刷新 +
/// 柔和圆角分区面板 + 宽屏铺满网格），同时完整保留体裁筛选、热度/更新切换与站内搜索。
class NovelSearchTab extends ConsumerStatefulWidget {
  const NovelSearchTab({super.key});

  @override
  ConsumerState<NovelSearchTab> createState() => _NovelSearchTabState();
}

class _NovelSearchTabState extends ConsumerState<NovelSearchTab>
    with AutomaticKeepAliveClientMixin, BranchDeferredInit {
  static const _kBodyExpanded = 'novel_search_tags_expanded';

  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  final _scrollController = ScrollController();
  late final NovelPagedController<NovelBook> _books;
  late final NovelPagedController<NovelBook> _results;

  List<NovelTag> _themes = [];
  String _theme = '';
  _NovelOrdering _ordering = _NovelOrdering.updated;
  String? _query;
  bool _themesLoading = true;
  bool _themesFailed = false;
  Object? _themesError;
  bool _tagListExpanded = false;
  bool _hasSearchText = false;
  bool _canScrollUp = false;
  int _themesEpoch = 0;
  final _readingStore = NovelReadingStore();
  NovelReadingProgress? _lastRead;

  /// 仅分支首次激活的默认首屏读缓存仓库；消费一次后所有加载直连 API。
  bool _initialListLoad = true;

  late final _themesRepo = NovelThemesRepository(
    api: ref.read(novelApiProvider),
  );
  late final _popularListRepo = NovelPopularListRepository(
    api: ref.read(novelApiProvider),
  );

  bool get _idle => _query == null;

  /// 搜索态用 [_results]，浏览态用 [_books]；两者互斥显示。
  NovelPagedController<NovelBook> get _visible => _idle ? _books : _results;

  bool get _visibleEmpty => _visible.items.isEmpty;

  bool get _visibleFailed => _visible.items.isEmpty && _visible.error != null;

  bool get _canRequestMore =>
      !_visible.loading &&
      !_visibleEmpty &&
      _visible.hasMore &&
      _visible.refreshError == null;

  bool get _canLoadMore => _canRequestMore && _visible.error == null;

  bool get _isRefreshing => _visible.refreshing || _themesLoading;

  /// 切走再切回时保留关键词、筛选与滚动位置。
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchTextChanged);
    _books = NovelPagedController<NovelBook>(
      loadPage: _loadBookPage,
      keyOf: (book) => book.pathWord,
    )..addListener(_rebuild);
    _results = NovelPagedController<NovelBook>(
      loadPage: (offset) => ref
          .read(novelApiProvider)
          .searchBooks(keyword: _query ?? '', offset: offset),
      keyOf: (book) => book.pathWord,
    )..addListener(_rebuild);
    NovelReadingStore.changes.addListener(_onReadingHistoryChanged);
    NovelReadingStore.restored.addListener(_onReadingHistoryChanged);
    deferInitialLoadToBranchActivation();
    unawaited(_loadLastRead());
  }

  @override
  void onBranchFirstActivated() {
    unawaited(_loadThemes(useCache: true));
    unawaited(_restoreBodyState());
    unawaited(_books.refresh());
  }

  @override
  void dispose() {
    NovelReadingStore.changes.removeListener(_onReadingHistoryChanged);
    NovelReadingStore.restored.removeListener(_onReadingHistoryChanged);
    _searchController.removeListener(_onSearchTextChanged);
    _searchController.dispose();
    _searchFocus.dispose();
    _scrollController.dispose();
    _books.dispose();
    _results.dispose();
    super.dispose();
  }

  /// 供分片扩展方法安全更新状态。
  void _updateState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    // 与漫画首页保持一致的分区配色与语义：
    // 热度 = 樱粉，更新 = 薄荷绿，已完结 = 靛紫，搜索 = 晴空蓝。
    final HomePanelTone panelTone;
    final IconData panelIcon;
    final String panelTitle;
    final String panelSubtitle;

    if (!_idle) {
      panelTone = HomePanelTone.search;
      panelIcon = Icons.search_rounded;
      panelTitle = l10n.searchResultSummary(
        _query!,
        _results.items.length,
        l10n.novelTitle,
      );
      panelSubtitle = l10n.novelTitle;
    } else if (_ordering == _NovelOrdering.popular) {
      panelTone = HomePanelTone.popular;
      panelIcon = Icons.local_fire_department_rounded;
      panelTitle = _activeThemeName ?? l10n.popularRankingTitle;
      panelSubtitle = _activeThemeName != null
          ? '${l10n.novelTitle} · ${l10n.popularOrder}'
          : l10n.popularRankingSubtitle;
    } else if (_ordering == _NovelOrdering.finished) {
      panelTone = HomePanelTone.finished;
      panelIcon = Icons.task_alt_rounded;
      panelTitle = _activeThemeName ?? l10n.novelCompleted;
      panelSubtitle = '按最近完结时间排序';
    } else {
      panelTone = HomePanelTone.updated;
      panelIcon = Icons.update_rounded;
      panelTitle = _activeThemeName ?? l10n.recentUpdatesTitle;
      panelSubtitle = _activeThemeName != null
          ? '${l10n.novelTitle} · ${l10n.updateOrder}'
          : l10n.recentUpdatesSubtitle;
    }

    final panelStyle = HomePanelStyle.resolve(cs, panelTone);
    final showRank =
        _idle && _ordering == _NovelOrdering.popular && _theme.isEmpty;

    final panelSlivers = <Widget>[
      SliverToBoxAdapter(
        child: _buildPanelHeader(
          l10n,
          style: panelStyle,
          icon: panelIcon,
          title: panelTitle,
          subtitle: panelSubtitle,
        ),
      ),
      if (_idle) SliverToBoxAdapter(child: _buildThemeFilters(l10n)),
      if (_visible.refreshError != null)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: InlineRetryNotice(
              message: novelErrorMessage(
                _visible.refreshError,
                fallback: _idle ? l10n.novelLoadFailed : l10n.novelSearchFailed,
              ),
              onRetry: () => unawaited(_visible.refresh(keepItems: true)),
            ),
          ),
        ),
      if (_visible.loading && _visibleEmpty)
        SliverLayoutBuilder(
          builder: (context, constraints) {
            final gridWidth = (constraints.crossAxisExtent - 32).clamp(
              1.0,
              double.infinity,
            );
            return SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              sliver: ComicCoverSkeletonGrid(
                count: 12,
                gridDelegate: novelGridDelegate(context, gridWidth),
              ),
            );
          },
        )
      else if (_visibleFailed)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: ErrorRetryView(
              message: novelErrorMessage(
                _idle ? _books.error : _results.error,
                fallback: _idle ? l10n.novelLoadFailed : l10n.novelSearchFailed,
              ),
              onRetry: _idle
                  ? () => unawaited(_books.refresh())
                  : () => unawaited(_results.refresh()),
            ),
          ),
        )
      else if (_visibleEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 48),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.search_off_rounded,
                  size: AppIconSize.empty,
                  color: cs.onSurfaceVariant,
                ),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  _idle ? l10n.novelEmptyBooks : l10n.novelSearchEmpty,
                  textAlign: TextAlign.center,
                  style: tt.titleMedium,
                ),
              ],
            ),
          ),
        )
      else
        SliverLayoutBuilder(
          builder: (context, constraints) {
            final gridWidth = (constraints.crossAxisExtent - 32).clamp(
              1.0,
              double.infinity,
            );
            return SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              sliver: SliverGrid(
                gridDelegate: novelGridDelegate(context, gridWidth),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final book = _visible.items[index];
                  final heroTagBase = NovelHeroTags.base(
                    scope: 'novel-search',
                    pathWord: book.pathWord,
                    index: index,
                  );
                  return NovelBookCard(
                    book: book,
                    rank: showRank ? index + 1 : null,
                    heroTagBase: heroTagBase,
                    onTap: () => unawaited(_openBook(book, heroTagBase)),
                  );
                }, childCount: _visible.items.length),
              ),
            );
          },
        ),
      if (!_visibleEmpty &&
          _visible.hasMore &&
          !_visible.refreshing &&
          _visible.refreshError == null)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: LoadMoreFooter(
              loading: _visible.loading,
              onPressed: () => _loadMore(retry: true),
              label: _visible.error == null
                  ? l10n.loadMore
                  : l10n.novelLoadMoreFailed,
              detail: _visible.error == null
                  ? null
                  : novelErrorMessage(_visible.error),
              horizontalPadding: 16,
            ),
          ),
        ),
    ];

    final body = Stack(
      children: [
        RefreshIndicator(
          onRefresh: _refresh,
          child: ResultScrollListener(
            canScrollUp: _canScrollUp,
            onCanScrollUpChanged: (value) =>
                setState(() => _canScrollUp = value),
            onLoadMore: _canLoadMore ? _loadMore : null,
            autoFillViewport: true,
            child: CustomScrollView(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                if (_isRefreshing || (_visible.loading && !_visibleEmpty))
                  const SliverToBoxAdapter(
                    child: LinearProgressIndicator(minHeight: 2),
                  ),
                SliverPadding(
                  padding: EdgeInsets.symmetric(
                    horizontal: MediaQuery.sizeOf(context).width >= 720 ? 12 : 0,
                  ),
                  sliver: SliverMainAxisGroup(slivers: panelSlivers),
                ),
                // 底部留白：让开悬浮底栏，并给右下角回到顶部按钮让位。
                const SliverToBoxAdapter(child: BranchBottomSlack(extra: 88)),
              ],
            ),
          ),
        ),
        if (_canScrollUp || _lastRead != null)
          Positioned(
            right: AppSpacing.lg,
            // 叠加悬浮导航栏高度，底栏隐藏时按钮落到屏幕底部。
            bottom: AppSpacing.lg + NavBarInset.of(context),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (_canScrollUp) BackToTopButton(onPressed: _scrollToTop),
                if (_canScrollUp && _lastRead != null)
                  const SizedBox(height: AppSpacing.md),
                if (_lastRead != null)
                  Tooltip(
                    message: _lastReadTooltip(l10n),
                    child: StudioMagnet(
                      maxOffset: 4,
                      child: StudioPressScale(
                        pressedScale: 0.96,
                        child: StudioGlassSurface(
                          borderRadius: BorderRadius.circular(999),
                          sigma: 20,
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(999),
                              onTap: _openLastRead,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.history_rounded,
                                      size: AppIconSize.lg,
                                      color: cs.primary,
                                    ),
                                    const SizedBox(width: 8),
                                    HoverMarqueeText(
                                      text: _lastRead!.name.trim().isEmpty
                                          ? _lastRead!.pathWord
                                          : _lastRead!.name.trim(),
                                      style: AppTypography.fabLabel(
                                        Theme.of(context).textTheme,
                                      )?.copyWith(color: cs.onSurface),
                                      maxWidth: math.min(
                                        MediaQuery.sizeOf(context).width / 2,
                                        240,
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
              ],
            ),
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
      child: body,
    );
  }
}
