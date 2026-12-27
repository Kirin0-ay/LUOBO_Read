import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/api_client.dart';
import '../api/novel/novel_api.dart' show NovelApiException, novelErrorMessage;
import '../l10n/app_localizations.dart';
import '../models/comic.dart' hide Theme;
import '../models/novel.dart';
import '../models/novel_reading_progress.dart';
import '../models/theme_settings.dart';
import '../models/user_manager.dart';
import '../providers/app_providers.dart';
import '../providers/epub_providers.dart';
import '../providers/novel_providers.dart';
import '../providers/settings_providers.dart';
import '../repositories/comic_detail_repository.dart';
import '../repositories/epub_library.dart';
import '../routing/app_router.dart';
import '../sources/builtin/jm_manga_source.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/app_logger.dart';
import '../utils/comic_archive_source.dart';
import '../utils/cover_brightness_filter.dart';
import '../utils/download_manager.dart';
import '../utils/network_error.dart';
import '../utils/novel_chapter_display.dart';
import '../utils/novel_reading_store.dart';
import '../utils/reading_history.dart';
import '../utils/screen_layout.dart';
import '../utils/time_format.dart';
import '../utils/toast.dart';
import '../widgets/app_hero.dart';
import '../widgets/comic_hero_tags.dart';
import '../widgets/cover_image.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/home_panel_kit.dart';
import '../widgets/load_more_footer.dart';
import '../widgets/login_expired_dialog.dart';
import '../widgets/nav_bar_inset.dart';
import '../widgets/novel_widgets.dart';
import '../widgets/shimmer_skeleton.dart';
import '../widgets/studio_motion.dart';

part 'browse_history_page_parts/comic_history_tab.dart';
part 'browse_history_page_parts/history_cards.dart';
part 'browse_history_page_parts/novel_history_body.dart';
part 'browse_history_page_parts/online_novel_history_tab.dart';
part 'browse_history_page_parts/local_history_tab.dart';

class BrowseHistoryPage extends ConsumerStatefulWidget {
  final WidgetBuilder loginPageBuilder;
  final bool embeddedInShell;

  const BrowseHistoryPage({
    super.key,
    required this.loginPageBuilder,
    this.embeddedInShell = false,
  });

  @override
  ConsumerState<BrowseHistoryPage> createState() =>
      _BrowseHistoryPageStateHost();
}

class _BrowseHistoryPageStateHost extends ConsumerState<BrowseHistoryPage> {
  late final ThemeSettings _settings = ref.read(themeSettingsProvider);
  final _searchController = TextEditingController();
  final _comicTabKey = GlobalKey<_LocalReadingHistoryTabState>();
  final _novelTabKey = GlobalKey<_LocalReadingHistoryTabState>();
  int _tabIndex = 0;
  int _comicCount = 0;
  int _novelCount = 0;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged() => setState(() {});

  void _selectTab(int index) {
    if (_tabIndex == index) return;
    FocusScope.of(context).unfocus();
    setState(() => _tabIndex = index);
  }

  _LocalReadingHistoryTabState? get _activeTabState =>
      _tabIndex == 1 ? _novelTabKey.currentState : _comicTabKey.currentState;

  Widget _buildSearchCapsule(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt, {
    required bool wide,
  }) {
    final isDark = cs.brightness == Brightness.dark;
    final hasQuery = _searchController.text.trim().isNotEmpty;
    final pill = Material(
      color: isDark
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.white.withValues(alpha: 0.74),
      shape: StadiumBorder(
        side: BorderSide(
          color: isDark
              ? Colors.white.withValues(alpha: 0.12)
              : cs.outlineVariant.withValues(alpha: 0.65),
          width: 0.85,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: wide ? 38 : 40,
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
                child: TextField(
                  key: ValueKey(
                    'local_history_search_${_tabIndex == 1 ? 'novel' : 'comic'}',
                  ),
                  controller: _searchController,
                  style: tt.bodySmall?.copyWith(color: cs.onSurface),
                  decoration: InputDecoration(
                    isDense: true,
                    isCollapsed: true,
                    filled: false,
                    fillColor: Colors.transparent,
                    hoverColor: Colors.transparent,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    hintText: l10n.localHistorySearchHint,
                    hintStyle: tt.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              if (hasQuery)
                InkWell(
                  onTap: _searchController.clear,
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
        ),
      ),
    );
    return wide ? SizedBox(width: 240, child: pill) : pill;
  }

  Widget _buildClearButton(
    AppLocalizations l10n,
    ColorScheme cs, {
    required bool enabled,
  }) {
    final isDark = cs.brightness == Brightness.dark;
    return Tooltip(
      message: l10n.novelClearHistory,
      child: StudioPressScale(
        child: SizedBox.square(
          dimension: 38,
          child: Material(
            color: isDark
                ? Colors.white.withValues(alpha: enabled ? 0.08 : 0.04)
                : Colors.white.withValues(alpha: enabled ? 0.74 : 0.4),
            shape: CircleBorder(
              side: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: enabled ? 0.12 : 0.06)
                    : cs.outlineVariant.withValues(alpha: 0.65),
                width: 0.85,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: enabled ? () => _activeTabState?.clearAll() : null,
              child: Center(
                child: Icon(
                  Icons.delete_outline_rounded,
                  size: 19,
                  color: enabled
                      ? cs.onSurfaceVariant
                      : cs.onSurfaceVariant.withValues(alpha: 0.35),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _settings,
    builder: (context, _) {
      final l10n = AppLocalizations.of(context)!;
      final cs = Theme.of(context).colorScheme;
      final tt = Theme.of(context).textTheme;
      final isDark = cs.brightness == Brightness.dark;
      final showNovel = _settings.showNovel;
      final effectiveIndex = showNovel ? _tabIndex : 0;
      final activeCount = effectiveIndex == 1 ? _novelCount : _comicCount;
      final query = _searchController.text.trim();

      return StudioAmbientBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 720;
                    final hp = ScreenLayout.horizontalPadding(
                      constraints.maxWidth,
                    );
                    final trackColor = isDark
                        ? Colors.white.withValues(alpha: 0.06)
                        : cs.surfaceContainerHighest.withValues(alpha: 0.72);
                    return Padding(
                      padding: EdgeInsets.fromLTRB(
                        hp,
                        wide ? 20 : 12,
                        hp,
                        wide ? 14 : 10,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              if (!widget.embeddedInShell) ...[
                                IconButton(
                                  onPressed: () => Navigator.maybePop(context),
                                  icon: const Icon(Icons.arrow_back_rounded),
                                ),
                                const SizedBox(width: 4),
                              ],
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      l10n.browseHistoryTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          (wide
                                                  ? tt.headlineSmall
                                                  : tt.titleLarge)
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                                letterSpacing: -0.4,
                                              ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      l10n.localHistoryTotal(activeCount),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: tt.labelSmall?.copyWith(
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (showNovel)
                                HomeOrderingPillBar(
                                  accentColor: cs.primary,
                                  trackColor: trackColor,
                                  options: [
                                    HomeOrderingPillOption(
                                      label: l10n.historyTabComic,
                                      selected: effectiveIndex == 0,
                                      onTap: () => _selectTab(0),
                                    ),
                                    HomeOrderingPillOption(
                                      label: l10n.historyTabNovel,
                                      selected: effectiveIndex == 1,
                                      onTap: () => _selectTab(1),
                                    ),
                                  ],
                                ),
                              if (wide) ...[
                                const SizedBox(width: 10),
                                _buildSearchCapsule(
                                  l10n,
                                  cs,
                                  tt,
                                  wide: true,
                                ),
                                const SizedBox(width: 8),
                                _buildClearButton(
                                  l10n,
                                  cs,
                                  enabled: activeCount > 0,
                                ),
                              ],
                            ],
                          ),
                          if (!wide)
                            Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: _buildSearchCapsule(
                                      l10n,
                                      cs,
                                      tt,
                                      wide: false,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  _buildClearButton(
                                    l10n,
                                    cs,
                                    enabled: activeCount > 0,
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
                Expanded(
                  child: IndexedStack(
                    index: effectiveIndex,
                    children: [
                      _LocalReadingHistoryTab(
                        key: _comicTabKey,
                        novel: false,
                        searchQuery: query,
                        onCountChanged: (count) {
                          if (_comicCount != count && mounted) {
                            setState(() => _comicCount = count);
                          }
                        },
                      ),
                      if (showNovel)
                        _LocalReadingHistoryTab(
                          key: _novelTabKey,
                          novel: true,
                          searchQuery: query,
                          onCountChanged: (count) {
                            if (_novelCount != count && mounted) {
                              setState(() => _novelCount = count);
                            }
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
