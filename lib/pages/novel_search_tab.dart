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
import '../theme/app_shadows.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/app_logger.dart';
import '../utils/novel_reading_store.dart';
import '../widgets/back_to_top_button.dart';
import '../widgets/branch_bottom_slack.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/filter_chip_row.dart';
import '../widgets/hover_marquee_text.dart';
import '../widgets/load_more_footer.dart';
import '../widgets/nav_bar_inset.dart';
import '../widgets/novel_hero_tags.dart';
import '../widgets/novel_paged_controller.dart';
import '../widgets/novel_widgets.dart';
import '../widgets/result_scroll_listener.dart';
import '../widgets/section_header.dart';
import '../widgets/shimmer_skeleton.dart';

enum _NovelOrdering {
  updated('-datetime_updated'),
  popular('-popular');

  const _NovelOrdering(this.value);

  final String value;

  String label(AppLocalizations l10n) => switch (this) {
    _NovelOrdering.popular => l10n.popularOrder,
    _NovelOrdering.updated => l10n.updateOrder,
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
      setState(() => _lastRead = matched);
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
    if (mounted) setState(() {});
  }

  void _onSearchTextChanged() {
    final hasText = _searchController.text.isNotEmpty;
    if (!mounted || hasText == _hasSearchText) return;
    setState(() => _hasSearchText = hasText);
  }

  /// 默认条件（全部题材 + 热度）的 offset 0 首屏在分支首次激活时走仓库
  /// 缓存（TTL 1 天，标志消费一次即失效）；切题材/排序/重置/下拉刷新/
  /// 加载更多一律直连 API，保证用户主动操作总能看到最新列表。
  Future<NovelPage<NovelBook>> _loadBookPage(int offset) async {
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
    setState(() {
      _themesLoading = true;
      _themesFailed = false;
    });
    try {
      final themes = useCache
          ? (await _themesRepo.load()).themes
          : await ref.read(novelApiProvider).getThemes();
      if (!mounted || epoch != _themesEpoch) return;
      setState(() => _themes = themes);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'novel_search.themes',
        ),
      );
      if (mounted && epoch == _themesEpoch) {
        setState(() {
          _themesFailed = true;
          _themesError = e;
        });
      }
    } finally {
      if (mounted && epoch == _themesEpoch) {
        setState(() => _themesLoading = false);
      }
    }
  }

  Future<void> _restoreBodyState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _tagListExpanded = prefs.getBool(_kBodyExpanded) ?? false;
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
      await prefs.setBool(_kBodyExpanded, _tagListExpanded);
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
    setState(() => _tagListExpanded = !_tagListExpanded);
    unawaited(_persistBodyState());
  }

  Future<void> _doSearch(String query) async {
    final keyword = query.trim();
    if (keyword.isEmpty) return;
    _searchFocus.unfocus();
    setState(() {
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
    setState(() => _query = null);
  }

  Future<void> _selectTheme(String theme) async {
    // 展开的题材网格中选中后收起，让结果列表直接可见。
    if (_tagListExpanded) {
      setState(() => _tagListExpanded = false);
      unawaited(_persistBodyState());
    }
    if (_theme == theme) return;
    setState(() => _theme = theme);
    await _books.refresh();
    if (mounted) unawaited(_scrollToTop());
  }

  Future<void> _selectOrdering(_NovelOrdering ordering) async {
    if (_ordering == ordering) return;
    setState(() => _ordering = ordering);
    await _books.refresh();
    if (mounted) unawaited(_scrollToTop());
  }

  void _resetFilters() {
    if (_theme.isEmpty && _ordering == _NovelOrdering.updated) return;
    setState(() {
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

  /// 顶栏胶囊搜索输入框，与漫画首页顶部右侧搜索胶囊视觉保持一致。
  Widget _buildSearchCapsule(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt, {
    required bool wide,
  }) {
    final box = Container(
      height: wide ? 36 : 40,
      decoration: BoxDecoration(
        color: cs.surfaceContainer.withValues(alpha: 0.85),
        borderRadius: AppRadius.fullR,
        border: Border.all(color: cs.outlineVariant),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          AppSvgIcon(AppIcons.search, size: 18, color: cs.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocus,
              textInputAction: TextInputAction.search,
              onSubmitted: _doSearch,
              style: tt.bodySmall?.copyWith(color: cs.onSurface),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: l10n.novelSearchHint,
                hintStyle: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ),
          if (_hasSearchText || !_idle)
            InkWell(
              onTap: _clearSearch,
              borderRadius: AppRadius.fullR,
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
    return wide ? SizedBox(width: 280, child: box) : box;
  }

  /// 与漫画首页 `_buildHomeHeader` 同构的顶部标题栏。
  Widget _buildNovelHeader(AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return SliverToBoxAdapter(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 720;
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    AppSvgIcon(
                      AppIcons.navNovelFilled,
                      color: cs.primary,
                      size: 22,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      l10n.novelTitle,
                      style: tt.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Spacer(),
                    if (wide) ...[
                      _buildSearchCapsule(l10n, cs, tt, wide: true),
                      const SizedBox(width: 4),
                    ],
                    IconButton(
                      tooltip: l10n.refreshButton,
                      onPressed: _isRefreshing ? null : _refresh,
                      icon: const AppSvgIcon(AppIcons.refresh),
                    ),
                  ],
                ),
                if (!wide)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 6, 8, 4),
                    child: _buildSearchCapsule(l10n, cs, tt, wide: false),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// 分区面板头部：左侧图标徽章 + 标题/副标题，右侧排序胶囊切换（热度/更新）或清除搜索。
  Widget _buildPanelHeader(
    AppLocalizations l10n, {
    required Color accentColor,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isDark = cs.brightness == Brightness.dark;
    final hasCustomFilter =
        _theme.isNotEmpty || _ordering != _NovelOrdering.updated;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.14),
              borderRadius: AppRadius.mdR,
            ),
            alignment: Alignment.center,
            child: Icon(icon, color: accentColor, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (_idle) ...[
            if (hasCustomFilter) ...[
              TextButton.icon(
                onPressed: _resetFilters,
                style: TextButton.styleFrom(
                  foregroundColor: cs.onSurfaceVariant,
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: const StadiumBorder(),
                ),
                icon: const Icon(Icons.restart_alt_rounded, size: 16),
                label: Text(l10n.resetButton),
              ),
              const SizedBox(width: 4),
            ],
            Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: isDark
                    ? cs.surfaceContainerHigh
                    : accentColor.withValues(alpha: 0.10),
                borderRadius: AppRadius.fullR,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final ordering in _NovelOrdering.values)
                    _OrderingPillButton(
                      label: ordering.label(l10n),
                      selected: _ordering == ordering,
                      accentColor: accentColor,
                      onTap: () => unawaited(_selectOrdering(ordering)),
                    ),
                ],
              ),
            ),
          ] else
            TextButton.icon(
              onPressed: _clearSearch,
              style: TextButton.styleFrom(
                backgroundColor: accentColor.withValues(alpha: 0.12),
                foregroundColor: accentColor,
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: const StadiumBorder(),
              ),
              icon: const Icon(Icons.close_rounded, size: 16),
              label: Text(l10n.searchClearTooltip),
            ),
        ],
      ),
    );
  }

  /// 面板内的题材筛选区（横向胶囊行 / 展开后的全部标签网格）。
  Widget _buildThemeFilters(AppLocalizations l10n) {
    if (!_idle) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_themesFailed)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: InlineRetryNotice(
                message: novelErrorMessage(
                  _themesError,
                  fallback: l10n.novelThemesFailed,
                ),
                onRetry: () => unawaited(_loadThemes()),
              ),
            ),
          if (_themes.isNotEmpty && !_tagListExpanded)
            FilterChipRow(
              options: _themeOptions(l10n),
              onTap: (option) => unawaited(_selectTheme(option.value)),
              trailing: FilterTagsToggleButton(
                expanded: false,
                onPressed: _toggleTagList,
              ),
            ),
          if (_themes.isNotEmpty && _tagListExpanded) ...[
            SectionHeader(
              title: l10n.allTagsTitle,
              trailing: FilterTagsToggleButton(
                expanded: true,
                onPressed: _toggleTagList,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            AllTagsGrid(
              tags: [
                for (final theme in _themes)
                  FilterTagOption(
                    name: theme.name,
                    pathWord: theme.pathWord,
                    count: theme.count,
                  ),
              ],
              selectedTag: _theme.isEmpty ? null : _theme,
              onSelected: (value) => unawaited(_selectTheme(value ?? '')),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isDark = cs.brightness == Brightness.dark;

    // 与漫画首页 _HomePanelSection 保持一致的配色与语义：
    // 热度 = 樱粉，更新 = 薄荷绿，搜索 = 晴空蓝。
    final Color rawAccent;
    final Color lightBg;
    final IconData panelIcon;
    final String panelTitle;
    final String panelSubtitle;

    if (!_idle) {
      rawAccent = const Color(0xFF38BDF8);
      lightBg = const Color(0xFFEEF7FF);
      panelIcon = Icons.search_rounded;
      panelTitle = l10n.searchResultSummary(
        _query!,
        _results.items.length,
        l10n.novelTitle,
      );
      panelSubtitle = l10n.novelTitle;
    } else if (_ordering == _NovelOrdering.popular) {
      rawAccent = const Color(0xFFFF6B8B);
      lightBg = const Color(0xFFFFF1F4);
      panelIcon = Icons.local_fire_department_rounded;
      panelTitle = _activeThemeName ?? l10n.popularRankingTitle;
      panelSubtitle = _activeThemeName != null
          ? '${l10n.novelTitle} · ${l10n.popularOrder}'
          : l10n.popularRankingSubtitle;
    } else {
      rawAccent = const Color(0xFF34D399);
      lightBg = const Color(0xFFEDFAF5);
      panelIcon = Icons.update_rounded;
      panelTitle = _activeThemeName ?? l10n.recentUpdatesTitle;
      panelSubtitle = _activeThemeName != null
          ? '${l10n.novelTitle} · ${l10n.updateOrder}'
          : l10n.recentUpdatesSubtitle;
    }

    final panelColor = isDark ? cs.surfaceContainerLow : lightBg;
    final accentColor = isDark ? cs.primary : rawAccent;
    final showRank =
        _idle && _ordering == _NovelOrdering.popular && _theme.isEmpty;

    final panelSlivers = <Widget>[
      SliverToBoxAdapter(
        child: _buildPanelHeader(
          l10n,
          accentColor: accentColor,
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
                _buildNovelHeader(l10n),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  sliver: DecoratedSliver(
                    decoration: BoxDecoration(
                      color: panelColor,
                      borderRadius: AppRadius.xlR,
                      border: Border.all(
                        color: accentColor.withValues(
                          alpha: isDark ? 0.25 : 0.18,
                        ),
                      ),
                      boxShadow: AppShadows.sm(cs),
                    ),
                    sliver: SliverMainAxisGroup(slivers: panelSlivers),
                  ),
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
                  FloatingActionButton.extended(
                    heroTag: 'novel_last_read',
                    onPressed: _openLastRead,
                    tooltip: _lastReadTooltip(l10n),
                    icon: const Icon(
                      Icons.history_rounded,
                      size: AppIconSize.lg,
                    ),
                    label: HoverMarqueeText(
                      text: _lastRead!.name.trim().isEmpty
                          ? _lastRead!.pathWord
                          : _lastRead!.name.trim(),
                      style: AppTypography.fabLabel(
                        Theme.of(context).textTheme,
                      ),
                      maxWidth: math.min(
                        MediaQuery.sizeOf(context).width / 2,
                        240,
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

class _OrderingPillButton extends StatelessWidget {
  const _OrderingPillButton({
    required this.label,
    required this.selected,
    required this.accentColor,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Material(
      color: selected ? cs.surfaceBright : Colors.transparent,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: Text(
            label,
            style: tt.labelMedium?.copyWith(
              color: selected ? accentColor : cs.onSurfaceVariant,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
