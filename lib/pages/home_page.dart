import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/api_ordering.dart';
import '../models/comic.dart' as m show Theme;
import '../models/comic.dart' hide Theme;
import '../models/user_manager.dart';
import '../providers/app_providers.dart';
import '../providers/local_bookshelf_providers.dart';
import '../providers/repository_providers.dart';
import '../repositories/comic_detail_repository.dart';
import '../repositories/manga_home_repository.dart';
import '../routing/app_router.dart';
import '../routing/branch_activation.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_shadows.dart';
import '../theme/app_spacing.dart';
import '../theme/app_status_colors.dart';
import '../theme/app_typography.dart';
import '../theme/light_manga_theme.dart';
import '../utils/adaptive_motion.dart';
import '../utils/app_logger.dart';
import '../utils/cover_brightness_filter.dart';
import '../utils/download_manager.dart';
import '../utils/network_error.dart';
import '../utils/reading_history.dart';
import '../utils/settings_rebuild_guard.dart';
import '../utils/time_format.dart';
import '../widgets/app_hero.dart';
import '../widgets/back_to_top_button.dart';
import '../widgets/branch_bottom_slack.dart';
import '../widgets/collapsible_content.dart';
import '../widgets/comic_card_surface.dart';
import '../widgets/comic_hero_tags.dart';
import '../widgets/cover_image.dart';
import '../widgets/crossfade_carousel.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/filter_chip_row.dart';
import '../widgets/hover_marquee_text.dart';
import '../widgets/load_more_footer.dart';
import '../widgets/nav_bar_inset.dart';
import '../widgets/result_scroll_listener.dart';
import '../widgets/section_header.dart';
import '../widgets/shimmer_skeleton.dart';

part 'home/home_banner.dart';
part 'home/home_cards.dart';
part 'home/home_copy_widgets.dart';
part 'home/home_sections.dart';

enum _MangaHomeOrdering {
  updated,
  popular;

  String get apiValue => switch (this) {
    _MangaHomeOrdering.popular => ApiOrdering.popular,
    _MangaHomeOrdering.updated => ApiOrdering.datetimeUpdated,
  };

  String label(AppLocalizations l10n) => switch (this) {
    _MangaHomeOrdering.popular => l10n.popularOrder,
    _MangaHomeOrdering.updated => l10n.updateOrder,
  };
}

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

const _mangaHomeCardWidth = 112.0;
const _mangaHomeCardAspectRatio = 0.55;
const _mangaHomeCardSpacing = 12.0;
const _mangaHomePaneCardWidth = 150.0;
const _mangaHomePaneCompactCardWidth = 120.0;

/// 卡片最大宽度随可用宽度增大：手机保持 112，宽屏（横屏/桌面窗口）
/// 提到 150，避免大屏幕上一排挤十几张小卡片。
double _mangaHomeCardMaxExtent(double availableWidth) =>
    availableWidth >= 720 ? 150.0 : _mangaHomeCardWidth;

double _mangaHomeGridCardWidth(
  double crossAxisExtent, {
  double? maxCardExtent,
}) {
  final extent = maxCardExtent ?? _mangaHomeCardWidth;
  // 列数向上取整后再均分，与 maxCrossAxisExtent 网格的铺排一致。
  final crossAxisCount = math.max(
    1,
    (crossAxisExtent / (extent + _mangaHomeCardSpacing)).ceil(),
  );
  final usableCrossAxisExtent = math.max(
    0.0,
    crossAxisExtent - _mangaHomeCardSpacing * (crossAxisCount - 1),
  );
  return usableCrossAxisExtent / crossAxisCount;
}

double _copySectionContentWidth(
  BuildContext context,
  BoxConstraints constraints,
) {
  if (constraints.maxWidth.isFinite && constraints.maxWidth > 0) {
    return constraints.maxWidth;
  }
  final screenWidth = MediaQuery.of(context).size.width;
  final contentWidth = screenWidth.clamp(0.0, 900.0).toDouble();
  return math.max(1.0, contentWidth - 56);
}

class _HomePageState extends ConsumerState<HomePage>
    with SettingsRebuildGuard<HomePage>, BranchDeferredInit {
  MangaHomeRepository get _repo => ref.read(mangaHomeRepositoryProvider);
  late final UserManager _user = ref.read(userManagerProvider);
  final _api = ApiClient();
  final _scrollController = ScrollController();

  MangaHome? _home;
  CopyMangaHome? _copyHome;
  String? _activeSource; // 当前已加载的数据源

  List<Comic> _popularRanking = [];
  int _popularTotal = 0;
  List<Comic> _recentUpdates = [];
  int _recentTotal = 0;

  // 题材筛选与排序状态（与轻小说首页同构）
  _MangaHomeOrdering _ordering = _MangaHomeOrdering.updated;
  List<m.Theme> _tags = [];
  String _selectedTag = '';
  bool _tagListExpanded = false;
  List<Comic> _filteredComics = [];
  int _filteredTotal = 0;
  bool _filteredLoading = false;
  String? _filteredError;
  int _filterEpoch = 0;

  bool _loading = true;
  bool _refreshing = false;
  bool _loadingMore = false;
  String? _loadMoreError;
  String? _error;
  bool _canScrollUp = false;
  ({String pathWord, ReadingRecord record, String comicName})? _lastRead;

  @override
  void initState() {
    super.initState();
    _user.addListener(handleSettingsChanged);
    ReadingHistory.changes.addListener(_onReadingHistoryChanged);
    _activeSource = _user.mangaHomeSource;
    deferInitialLoadToBranchActivation();
    unawaited(_loadLastRead());
  }

  @override
  void onBranchFirstActivated() {
    _loadFromCache();
    _load();
    if (!_isCopySource) {
      unawaited(_loadTags());
    }
  }

  @override
  void dispose() {
    _user.removeListener(handleSettingsChanged);
    ReadingHistory.changes.removeListener(_onReadingHistoryChanged);
    _scrollController.dispose();
    super.dispose();
  }

  void _onReadingHistoryChanged() {
    unawaited(_loadLastRead());
  }

  Future<void> _loadLastRead() async {
    final recent = await ReadingHistory.readRecent();
    if (!mounted) return;
    if (recent.isEmpty) {
      setState(() => _lastRead = null);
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
      setState(() => _lastRead = null);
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
    setState(() {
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

  /// 首页只用到这两项；其余设置（阅读器亮度等）变化时不再重建整棵树。
  @override
  Object watchedSettings() => (_user.bannerVisible, _user.mangaHomeSource);

  @override
  void onWatchedSettingsChanged() {
    if (_activeSource != _user.mangaHomeSource) {
      _activeSource = _user.mangaHomeSource;
      if (branchInitialLoadStarted) {
        _loading = true;
        _error = null;
        _home = null;
        _copyHome = null;
        _selectedTag = '';
        _filteredComics = [];
        _filteredError = null;
        _loadMoreError = null;
        _loadFromCache();
        _load();
        if (!_isCopySource && _tags.isEmpty) {
          unawaited(_loadTags());
        }
      }
    }
    setState(() {});
  }

  bool get _isCopySource => _user.mangaHomeSource == 'copy';
  bool get _isFiltered => _selectedTag.isNotEmpty;

  List<Comic> get _activeComics {
    if (_isFiltered) return _filteredComics;
    return _ordering == _MangaHomeOrdering.popular
        ? _popularRanking
        : _recentUpdates;
  }

  int get _activeTotal {
    if (_isFiltered) return _filteredTotal;
    return _ordering == _MangaHomeOrdering.popular
        ? _popularTotal
        : _recentTotal;
  }

  bool get _hasMore {
    if (_isCopySource) return false;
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

  Future<void> _loadTags() async {
    try {
      final tags = await _api.manga.getComicTags();
      final sorted = List<m.Theme>.of(tags)
        ..sort((a, b) => b.count.compareTo(a.count));
      if (!mounted) return;
      setState(() => _tags = sorted);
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
    if (_isCopySource) {
      final cached = await _repo.loadBFromCache();
      if (!mounted || cached == null || !cached.home.hasContent || !_loading) {
        return;
      }
      setState(() {
        _copyHome = cached.home;
        _loading = false;
      });
      return;
    }
    final cached = await _repo.loadAFromCache();
    if (!mounted || cached == null || !_loading) return;
    setState(() {
      _home = cached.home;
      _popularRanking = List<Comic>.of(cached.popularRanking);
      _popularTotal = cached.popularTotal ?? cached.popularRanking.length;
      _recentUpdates = List<Comic>.of(cached.recentUpdates);
      _recentTotal = cached.recentTotal ?? cached.recentUpdates.length;
      _loading = false;
    });
  }

  Future<void> _load({bool forceRefresh = false}) async {
    if (_isCopySource) return _loadCopy(forceRefresh: forceRefresh);
    if (_isFiltered) {
      return _loadFiltered(keepItems: true);
    }
    final hasData = _home != null;
    if (!hasData) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      setState(() {
        _refreshing = true;
        _loadMoreError = null;
      });
    }
    try {
      final data = await _repo.loadA();
      if (!mounted) return;
      setState(() {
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
      setState(() {
        _loading = false;
        _refreshing = false;
        _error = NetworkError.message(e, l10n: AppLocalizations.of(context)!);
      });
    }
  }

  Future<void> _loadFiltered({bool keepItems = false}) async {
    final epoch = ++_filterEpoch;
    setState(() {
      if (keepItems && _filteredComics.isNotEmpty) {
        _refreshing = true;
      } else {
        _filteredLoading = true;
        _filteredComics = [];
      }
      _filteredError = null;
      _loadMoreError = null;
    });
    try {
      final page = await _api.manga.getComicList(
        ordering: _ordering.apiValue,
        theme: _selectedTag,
        limit: 32,
      );
      if (!mounted || epoch != _filterEpoch) return;
      setState(() {
        _filteredComics = List<Comic>.of(page.list);
        _filteredTotal = page.total;
        _filteredLoading = false;
        _refreshing = false;
        _filteredError = null;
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
      setState(() {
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
    final currentTag = _selectedTag;
    final currentOrdering = _ordering;
    final currentList = _activeComics;
    final offset = currentList.length;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final ({List<Comic> list, int total}) page;
      if (currentTag.isNotEmpty) {
        page = await _api.manga.getComicList(
          ordering: currentOrdering.apiValue,
          theme: currentTag,
          limit: 24,
          offset: offset,
        );
      } else if (currentOrdering == _MangaHomeOrdering.popular) {
        page = await _repo.loadPopularPage(offset: offset, limit: 24);
      } else {
        page = await _repo.loadRecentPage(offset: offset, limit: 24);
      }
      if (!mounted ||
          currentTag != _selectedTag ||
          currentOrdering != _ordering) {
        return;
      }
      final existing = currentList.map((c) => c.pathWord).toSet();
      final appended = [
        for (final c in page.list)
          if (existing.add(c.pathWord)) c,
      ];
      setState(() {
        if (currentTag.isNotEmpty) {
          _filteredComics = [..._filteredComics, ...appended];
          _filteredTotal = page.total;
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
      setState(() {
        _loadingMore = false;
        _loadMoreError = NetworkError.message(
          e,
          l10n: AppLocalizations.of(context)!,
        );
      });
    }
  }

  Future<void> _loadCopy({bool forceRefresh = false}) async {
    final hasData = _copyHome?.hasContent ?? false;
    if (!hasData) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      setState(() => _refreshing = true);
    }
    try {
      final data = await _repo.loadB();
      if (!mounted) return;
      setState(() {
        _copyHome = data.home;
        _loading = false;
        _refreshing = false;
        _error = null;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'home_page.load_copy',
        ),
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _error = e is EmptyCopyMangaHomeException
            ? AppLocalizations.of(context)!.copyHomeEmptyResponse
            : NetworkError.message(e, l10n: AppLocalizations.of(context)!);
      });
    }
  }

  Future<void> _selectOrdering(_MangaHomeOrdering ordering) async {
    if (_ordering == ordering) return;
    setState(() {
      _ordering = ordering;
      _loadMoreError = null;
    });
    if (_isFiltered) {
      await _loadFiltered();
    }
    if (mounted) unawaited(_scrollToTop());
  }

  Future<void> _selectTag(String tag) async {
    if (_tagListExpanded) {
      setState(() => _tagListExpanded = false);
    }
    if (_selectedTag == tag) return;
    setState(() {
      _selectedTag = tag;
      _loadMoreError = null;
      _filteredError = null;
    });
    if (tag.isNotEmpty) {
      await _loadFiltered();
    }
    if (mounted) unawaited(_scrollToTop());
  }

  void _resetFilters() {
    if (_selectedTag.isEmpty && _ordering == _MangaHomeOrdering.updated) return;
    setState(() {
      _selectedTag = '';
      _ordering = _MangaHomeOrdering.updated;
      _tagListExpanded = false;
      _filteredError = null;
      _loadMoreError = null;
    });
    unawaited(_scrollToTop());
  }

  void _toggleTagList() {
    setState(() => _tagListExpanded = !_tagListExpanded);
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

  List<FilterChipOption> _tagOptions(AppLocalizations l10n) => [
    FilterChipOption(
      label: l10n.searchFilterAll,
      value: '',
      icon: Icons.local_offer_outlined,
      selected: _selectedTag.isEmpty,
    ),
    for (final tag in _tags)
      FilterChipOption(
        label: tag.name,
        value: tag.pathWord,
        selected: _selectedTag == tag.pathWord,
      ),
  ];

  Widget _buildSearchCapsule(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt, {
    required bool wide,
  }) {
    final pill = Material(
      color: cs.surfaceContainer.withValues(alpha: 0.85),
      shape: StadiumBorder(side: BorderSide(color: cs.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.pushNamed(AppRoutes.search),
        child: SizedBox(
          height: wide ? 36 : 40,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                AppSvgIcon(
                  AppIcons.search,
                  size: 18,
                  color: cs.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.searchHint(l10n.comicLabel),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return wide ? SizedBox(width: 280, child: pill) : pill;
  }

  Widget _buildHomeHeader(AppLocalizations l10n) {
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
                      AppIcons.navComicFilled,
                      color: cs.primary,
                      size: 22,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      l10n.comicTabLabel,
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
                      onPressed: _refreshing
                          ? null
                          : () => _load(forceRefresh: true),
                      icon: const _CompatSvgIcon(
                        AppIcons.refresh,
                        Icons.refresh_rounded,
                      ),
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

  Widget _buildHotPanelHeader(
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
        _selectedTag.isNotEmpty || _ordering != _MangaHomeOrdering.updated;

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
                for (final ordering in _MangaHomeOrdering.values)
                  _HomeOrderingPillButton(
                    label: ordering.label(l10n),
                    selected: _ordering == ordering,
                    accentColor: accentColor,
                    onTap: () => unawaited(_selectOrdering(ordering)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTagFilters(AppLocalizations l10n) {
    if (_tags.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!_tagListExpanded)
            FilterChipRow(
              options: _tagOptions(l10n),
              onTap: (option) => unawaited(_selectTag(option.value)),
              trailing: FilterTagsToggleButton(
                expanded: false,
                onPressed: _toggleTagList,
              ),
            )
          else ...[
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
                for (final tag in _tags)
                  FilterTagOption(
                    name: tag.name,
                    pathWord: tag.pathWord,
                    count: tag.count,
                  ),
              ],
              selectedTag: _selectedTag.isEmpty ? null : _selectedTag,
              onSelected: (value) => unawaited(_selectTag(value ?? '')),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildUnifiedHotPanel(AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isDark = cs.brightness == Brightness.dark;

    final isPopular = _ordering == _MangaHomeOrdering.popular;
    final rawAccent = isPopular
        ? const Color(0xFFFF6B8B)
        : const Color(0xFF34D399);
    final lightBg = isPopular
        ? const Color(0xFFFFF1F4)
        : const Color(0xFFEDFAF5);
    final panelColor = isDark ? cs.surfaceContainerLow : lightBg;
    final accentColor = isDark ? cs.primary : rawAccent;
    final panelIcon = isPopular
        ? Icons.local_fire_department_rounded
        : Icons.update_rounded;
    final panelTitle =
        _activeTagName ??
        (isPopular ? l10n.popularRankingTitle : l10n.recentUpdatesTitle);
    final panelSubtitle = _activeTagName != null
        ? '${l10n.comicTabLabel} · ${_ordering.label(l10n)}'
        : (isPopular
              ? l10n.popularRankingSubtitle
              : l10n.recentUpdatesSubtitle);

    final items = _activeComics;
    final showRank = isPopular && !_isFiltered;
    final scope = _isFiltered
        ? 'home-tag-$_selectedTag-${_ordering.name}'
        : (isPopular ? 'home-popular' : 'home-recent');

    final panelSlivers = <Widget>[
      SliverToBoxAdapter(
        child: _buildHotPanelHeader(
          l10n,
          accentColor: accentColor,
          icon: panelIcon,
          title: panelTitle,
          subtitle: panelSubtitle,
        ),
      ),
      if (_tags.isNotEmpty) SliverToBoxAdapter(child: _buildTagFilters(l10n)),
      if (_filteredLoading && items.isEmpty)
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
                gridDelegate: _mangaHomeGridDelegate(gridWidth),
              ),
            );
          },
        )
      else if (_isFiltered && _filteredError != null && items.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: ErrorRetryView(
              message: _filteredError!,
              onRetry: _loadFiltered,
            ),
          ),
        )
      else if (items.isEmpty)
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
                  l10n.rankingNoComics,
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
                gridDelegate: _mangaHomeGridDelegate(gridWidth),
                delegate: SliverChildBuilderDelegate((context, i) {
                  final comic = items[i];
                  final heroTagBase = ComicHeroTags.base(
                    scope: scope,
                    pathWord: comic.pathWord,
                    index: i,
                  );
                  return ComicCard(
                    comic: comic,
                    rank: showRank ? i + 1 : null,
                    heroTagBase: heroTagBase,
                    onTap: () => _openComic(comic, heroTagBase),
                  );
                }, childCount: items.length),
              ),
            );
          },
        ),
      if (items.isNotEmpty && _hasMore && !_refreshing)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: LoadMoreFooter(
              loading: _loadingMore,
              onPressed: () => _loadMore(retry: true),
              label: _loadMoreError == null ? l10n.loadMore : l10n.retryButton,
              detail: _loadMoreError,
              horizontalPadding: 16,
            ),
          ),
        ),
    ];

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      sliver: DecoratedSliver(
        decoration: BoxDecoration(
          color: panelColor,
          borderRadius: AppRadius.xlR,
          border: Border.all(
            color: accentColor.withValues(alpha: isDark ? 0.25 : 0.18),
          ),
          boxShadow: AppShadows.sm(cs),
        ),
        sliver: SliverMainAxisGroup(slivers: panelSlivers),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const hp = 16.0;
    final home = _home;
    final copyHome = _copyHome;
    final isCopy = _isCopySource;

    if (_loading) {
      return const Scaffold(body: Center(child: ExpressiveLoadingIndicator()));
    }

    final hasData = isCopy ? (copyHome?.hasContent ?? false) : home != null;
    if (!hasData && (_error != null || isCopy)) {
      return Scaffold(
        body: ErrorRetryView(
          message:
              _error ?? AppLocalizations.of(context)!.copyHomeEmptyResponse,
          onRetry: _load,
        ),
      );
    }

    final l10n = AppLocalizations.of(context)!;
    final slivers = <Widget>[
      SliverToBoxAdapter(
        child: SizedBox(height: MediaQuery.of(context).padding.top),
      ),
      if (_refreshing || _filteredLoading)
        const SliverToBoxAdapter(child: LinearProgressIndicator(minHeight: 2)),
      if (_error != null && hasData)
        SliverToBoxAdapter(
          child: MaterialBanner(
            content: Text(l10n.refreshFailedDetail(_error!)),
            actions: [
              TextButton(
                onPressed: _refreshing ? null : _load,
                child: Text(l10n.retryButton),
              ),
            ],
          ),
        ),
      _buildHomeHeader(l10n),
    ];

    if (isCopy && copyHome != null) {
      slivers.addAll(_buildCopySlivers(copyHome, hp));
    } else if (home != null) {
      slivers.add(_buildUnifiedHotPanel(l10n));
    }

    slivers.add(const SliverToBoxAdapter(child: BranchBottomSlack(extra: 88)));

    final scrollView = ResultScrollListener(
      canScrollUp: _canScrollUp,
      onCanScrollUpChanged: (value) => setState(() => _canScrollUp = value),
      onLoadMore: _canLoadMore ? _loadMore : null,
      autoFillViewport: true,
      child: CustomScrollView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: slivers,
      ),
    );

    return Scaffold(
      body: Stack(
        children: [
          RefreshIndicator(
            onRefresh: () => _load(forceRefresh: true),
            child: scrollView,
          ),
          if (_canScrollUp || _lastRead != null)
            Positioned(
              right: AppSpacing.lg,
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
                      heroTag: 'home_last_read_comic',
                      onPressed: _openLastRead,
                      tooltip: _lastReadTooltip(l10n),
                      icon: const Icon(
                        Icons.history_rounded,
                        size: AppIconSize.lg,
                      ),
                      label: HoverMarqueeText(
                        text: _lastRead!.comicName.isEmpty
                            ? _lastRead!.pathWord
                            : _lastRead!.comicName,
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
      ),
    );
  }

  /// COPY 首页各板块
  List<Widget> _buildCopySlivers(CopyMangaHome home, double hp) {
    final l10n = AppLocalizations.of(context)!;
    final bannerSlivers = <Widget>[];
    final sections = <Widget>[];
    final primarySections = <Widget>[];
    final secondarySections = <Widget>[];
    Widget? bannerCarousel;

    final bannerItems = home.banners
        .map(_MangaBannerItem.fromBanner)
        .where((item) => item.cover.isNotEmpty)
        .toList();
    if (bannerItems.isNotEmpty && _user.bannerVisible) {
      bannerCarousel = _MangaBannerCarousel(
        items: bannerItems,
        hp: hp,
        onTap: (comic) => _openComic(
          comic,
          ComicHeroTags.base(
            scope: 'copy-banner',
            pathWord: comic.pathWord,
            index: 0,
          ),
        ),
      );
      bannerSlivers.add(SliverToBoxAdapter(child: bannerCarousel));
    }

    void addSection(
      String title,
      IconData icon,
      List<Comic> list, {
      required String scope,
      bool twoRowGrid = false,
      VoidCallback? onMore,
      double topPadding = 0,
    }) {
      if (list.isEmpty) return;
      final section = _CopyCollapsibleSection(
        storageKey: scope,
        title: title,
        icon: icon,
        hp: hp,
        onMore: onMore,
        topPadding: topPadding,
        child: twoRowGrid
            ? _CopyTwoRowComicGrid(items: list, onTap: _openComic, scope: scope)
            : _CopyHorizontalComicList(
                items: list,
                onTap: _openComic,
                scope: scope,
              ),
      );
      // 宽屏双栏时推荐/排行榜进左窄栏，其余板块进右宽栏。
      (scope == 'copy-rec' || scope == 'copy-ranking'
              ? primarySections
              : secondarySections)
          .add(section);
      sections.add(section);
    }

    addSection(
      l10n.copyRecommend,
      Icons.auto_awesome,
      home.recComics,
      scope: 'copy-rec',
      topPadding: 8,
      onMore: () => context.pushNamed(
        AppRoutes.copyMangaList,
        pathParameters: {'kind': 'recommendations'},
      ),
    );
    if (home.rankDayComics.isNotEmpty ||
        home.rankWeekComics.isNotEmpty ||
        home.rankMonthComics.isNotEmpty) {
      final rankingSection = _CopyCollapsibleSection(
        storageKey: 'copy-ranking',
        title: l10n.copyRanking,
        icon: Icons.leaderboard,
        hp: hp,
        onMore: () => context.pushNamed(
          AppRoutes.copyMangaList,
          pathParameters: {'kind': 'ranking'},
        ),
        child: _CopyRankingTabs(
          dayItems: home.rankDayComics,
          weekItems: home.rankWeekComics,
          monthItems: home.rankMonthComics,
          onTap: _openComic,
        ),
      );
      primarySections.add(rankingSection);
      sections.add(rankingSection);
    }
    addSection(
      l10n.copyHotUpdate,
      Icons.local_fire_department,
      home.hotComics,
      scope: 'copy-hot',
    );
    addSection(
      l10n.copyNewArrival,
      Icons.fiber_new,
      home.newComics,
      scope: 'copy-new',
      onMore: () => context.pushNamed(
        AppRoutes.copyMangaList,
        pathParameters: {'kind': 'newest'},
      ),
    );
    addSection(
      l10n.copyFinished,
      Icons.done_all,
      home.finishComics,
      scope: 'copy-finish',
      onMore: () => context.pushNamed(
        AppRoutes.copyMangaList,
        pathParameters: {'kind': 'finished'},
      ),
    );

    final topicSection = _CopyTopicEntry(
      title: l10n.copyTopics,
      hp: hp,
      onTap: () => context.pushNamed(AppRoutes.copyTopics),
    );
    // 专题是独立入口，不参与普通板块的展开/收起。
    secondarySections.add(topicSection);
    sections.add(topicSection);

    final slivers = <Widget>[];
    if (MediaQuery.sizeOf(context).width >= 720) {
      // 宽屏：左窄栏放 banner + 推荐 + 排行榜，右宽栏放其余板块（2:3）。
      final left = <Widget>[
        if (bannerCarousel != null)
          Padding(
            padding: EdgeInsets.fromLTRB(hp, 8, hp, 12),
            child: bannerCarousel,
          ),
        ...primarySections,
      ];
      final right = secondarySections;
      slivers.add(
        SliverToBoxAdapter(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(flex: 2, child: Column(children: left)),
              const SizedBox(width: _mangaHomeCardSpacing),
              Flexible(flex: 3, child: Column(children: right)),
            ],
          ),
        ),
      );
    } else {
      // 竖屏：banner 在顶部全宽，板块逐块纵向叠放。
      slivers.addAll(bannerSlivers);
      slivers.addAll([
        for (final section in sections) SliverToBoxAdapter(child: section),
      ]);
    }

    return slivers;
  }
}

/// 视觉渲染为 SVG，同时保留 IconData 以兼容既有 find.byIcon 断言。
class _CompatSvgIcon extends Icon {
  const _CompatSvgIcon(this.assetPath, IconData data) : super(data);

  final String assetPath;

  @override
  Widget build(BuildContext context) => AppSvgIcon(assetPath);
}
