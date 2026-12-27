import 'dart:async';
import 'dart:math' as math;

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
import '../sources/builtin/jm_manga_source.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../theme/liquid_glass_tokens.dart';
import '../utils/app_logger.dart';
import '../utils/cover_brightness_filter.dart';
import '../utils/download_manager.dart';
import '../utils/network_error.dart';
import '../utils/reading_history.dart';
import '../utils/settings_rebuild_guard.dart';
import '../utils/time_format.dart';
import '../widgets/app_hero.dart';
import '../widgets/liquid_glass_kit.dart';
import '../widgets/back_to_top_button.dart';
import '../widgets/branch_bottom_slack.dart';
import '../widgets/comic_card_surface.dart';
import '../widgets/comic_hero_tags.dart';
import '../widgets/cover_image.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/filter_chip_row.dart';
import '../widgets/home_panel_kit.dart';
import '../widgets/hover_marquee_text.dart';
import '../widgets/load_more_footer.dart';
import '../widgets/nav_bar_inset.dart';
import '../widgets/result_scroll_listener.dart';
import '../widgets/section_header.dart';
import '../widgets/shimmer_skeleton.dart';
import '../widgets/studio_motion.dart';
import 'home/home_jm_view.dart';

part 'home/home_cards.dart';
part 'home/home_data.dart';
part 'home/home_hot_panel.dart';
part 'home/home_sections.dart';

enum _MangaHomeOrdering {
  updated,
  popular,
  finished;

  String get apiValue => switch (this) {
    _MangaHomeOrdering.popular => ApiOrdering.popular,
    _MangaHomeOrdering.updated ||
    _MangaHomeOrdering.finished => ApiOrdering.datetimeUpdated,
  };

  String label(AppLocalizations l10n) => switch (this) {
    _MangaHomeOrdering.updated => l10n.updateOrder,
    _MangaHomeOrdering.popular => l10n.popularOrder,
    _MangaHomeOrdering.finished => l10n.copyFinished,
  };
}

class _MangaCountryOption {
  const _MangaCountryOption({required this.value, required this.label});

  final String value;
  final String label;
}

const List<_MangaCountryOption> _defaultCountryOptions = <_MangaCountryOption>[
  _MangaCountryOption(value: 'japan', label: '日漫'),
  _MangaCountryOption(value: 'korea', label: '韩漫'),
  _MangaCountryOption(value: 'west', label: '美漫'),
];

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage>
    with SettingsRebuildGuard<HomePage>, BranchDeferredInit {
  MangaHomeRepository get _repo => ref.read(mangaHomeRepositoryProvider);
  late final UserManager _user = ref.read(userManagerProvider);
  final _api = ApiClient();
  final _scrollController = ScrollController();

  MangaHome? _home;
  String? _activeSource; // 当前已加载的数据源

  List<Comic> _popularRanking = [];
  int _popularTotal = 0;
  List<Comic> _recentUpdates = [];
  int _recentTotal = 0;

  // 题材、国家/地区筛选与排序状态（热辣与拷贝共用统一面板）
  _MangaHomeOrdering _ordering = _MangaHomeOrdering.updated;
  List<m.Theme> _tags = [];
  String _selectedTag = '';
  String _selectedCountry = '';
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
    if (_isJmSource) {
      _loading = false;
      return;
    }
    _loadFromCache();
    _load();
    unawaited(_loadTags());
  }

  @override
  void dispose() {
    _user.removeListener(handleSettingsChanged);
    ReadingHistory.changes.removeListener(_onReadingHistoryChanged);
    _scrollController.dispose();
    super.dispose();
  }

  /// 首页只用到这两项；其余设置（阅读器亮度等）变化时不再重建整棵树。
  @override
  Object watchedSettings() => (_user.bannerVisible, _user.mangaHomeSource);

  @override
  void onWatchedSettingsChanged() {
    if (_activeSource != _user.mangaHomeSource) {
      _activeSource = _user.mangaHomeSource;
      if (branchInitialLoadStarted) {
        _error = null;
        _home = null;
        _selectedTag = '';
        _selectedCountry = '';
        _ordering = _MangaHomeOrdering.updated;
        _tagListExpanded = false;
        _filteredComics = [];
        _filteredTotal = 0;
        _filteredError = null;
        _loadMoreError = null;
        if (_isJmSource) {
          _loading = false;
        } else {
          _loading = true;
          _loadFromCache();
          _load();
          unawaited(_loadTags());
        }
      }
    }
    setState(() {});
  }

  /// 供分片扩展方法安全更新状态。
  void _updateState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  @override
  Widget build(BuildContext context) {
    if (_isJmSource) {
      return const HomeJmView();
    }
    final home = _home;
    final isCopy = _isCopySource;

    if (_loading && !isCopy) {
      return const Scaffold(
        body: StudioAmbientBackdrop(
          child: Center(child: ExpressiveLoadingIndicator()),
        ),
      );
    }

    final hasData = isCopy ? true : (home != null || _usesFilteredQuery);
    if (!hasData && _error != null) {
      return Scaffold(
        body: StudioAmbientBackdrop(
          child: ErrorRetryView(message: _error!, onRetry: _load),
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
      _buildUnifiedHotPanel(l10n),
      const SliverToBoxAdapter(child: BranchBottomSlack(extra: 88)),
    ];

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
      body: StudioAmbientBackdrop(
        child: Stack(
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
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.primary,
                                      ),
                                      const SizedBox(width: 8),
                                      HoverMarqueeText(
                                        text: _lastRead!.comicName.isEmpty
                                            ? _lastRead!.pathWord
                                            : _lastRead!.comicName,
                                        style: AppTypography.fabLabel(
                                          Theme.of(context).textTheme,
                                        )?.copyWith(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurface,
                                        ),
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
        ),
      ),
    );
  }
}
