import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';

import '../l10n/app_localizations.dart';
import '../models/comic.dart' hide Theme;
import '../models/novel.dart';
import '../routing/app_router.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../utils/bookshelf_read_state.dart';
import '../utils/comic_archive_source.dart';
import '../utils/comic_favorite_store.dart';
import '../utils/cover_brightness_filter.dart';
import '../utils/device_sync_service.dart';
import '../utils/download_manager.dart';
import '../utils/local_comic_favorite_store.dart';
import '../utils/novel_favorite_store.dart';
import '../utils/screen_layout.dart';
import '../widgets/branch_bottom_slack.dart';
import '../widgets/comic_hero_tags.dart';
import '../widgets/home_panel_kit.dart';
import '../widgets/liquid_ui_controls.dart';
import '../widgets/novel_hero_tags.dart';
import '../widgets/novel_widgets.dart';
import 'home_page.dart' show ComicCard;

enum _FavoriteFilter { all, comic, novel, local }

class _FavoriteItem {
  _FavoriteItem.comic(this.comicEntry)
    : novelEntry = null,
      localEntry = null;
  _FavoriteItem.novel(this.novelEntry)
    : comicEntry = null,
      localEntry = null;
  _FavoriteItem.local(this.localEntry)
    : comicEntry = null,
      novelEntry = null;

  final ComicFavoriteEntry? comicEntry;
  final NovelFavoriteEntry? novelEntry;
  final LocalComicFavoriteEntry? localEntry;

  Comic? get comic => comicEntry?.comic;
  NovelBook? get book => novelEntry?.book;
  DateTime get favoritedAt =>
      comicEntry?.favoritedAt ??
      novelEntry?.favoritedAt ??
      localEntry!.favoritedAt;
  DateTime get sortTime =>
      comicEntry?.sortTime ??
      novelEntry?.favoritedAt ??
      localEntry!.favoritedAt;
  bool get hasUpdate => comicEntry?.hasUpdate ?? false;

  bool get isComic => comicEntry != null;
  bool get isNovel => novelEntry != null;
  bool get isLocal => localEntry != null;
  String get pathWord =>
      comic?.pathWord ?? book?.pathWord ?? localEntry!.pathWord;
}

/// 书架「收藏」标签页：展示本地收藏的漫画、轻小说与本地漫画，不依赖账号登录。
class FavoritesPage extends StatefulWidget {
  const FavoritesPage({super.key, this.active = false, this.onCountChanged});

  final bool active;
  final ValueChanged<BookshelfTabCount>? onCountChanged;

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  final _comicStore = ComicFavoriteStore();
  final _novelStore = NovelFavoriteStore();
  final _localStore = LocalComicFavoriteStore();
  final _downloads = DownloadManager();
  _FavoriteFilter _filter = _FavoriteFilter.all;

  @override
  void initState() {
    super.initState();
    _comicStore.addListener(_handleChanged);
    _novelStore.addListener(_handleChanged);
    _localStore.addListener(_handleChanged);
    _downloads.addListener(_handleChanged);
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    await Future.wait([
      _comicStore.init(),
      _novelStore.init(),
      _localStore.init(),
      _downloads.init(),
    ]);
    if (mounted) _handleChanged();
  }

  @override
  void dispose() {
    _comicStore.removeListener(_handleChanged);
    _novelStore.removeListener(_handleChanged);
    _localStore.removeListener(_handleChanged);
    _downloads.removeListener(_handleChanged);
    super.dispose();
  }

  void _handleChanged() {
    if (!mounted) return;
    setState(() {});
    _notifyCount();
  }

  void _notifyCount() {
    final count = _comicStore.count + _novelStore.count + _localStore.count;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onCountChanged?.call((total: count, filtered: null));
    });
  }

  List<_FavoriteItem> _allItems() {
    final items =
        <_FavoriteItem>[
          for (final entry in _comicStore.items) _FavoriteItem.comic(entry),
          for (final entry in _novelStore.items) _FavoriteItem.novel(entry),
          for (final entry in _localStore.items) _FavoriteItem.local(entry),
        ]..sort((a, b) {
          final byUpdate = (b.hasUpdate ? 1 : 0).compareTo(a.hasUpdate ? 1 : 0);
          if (byUpdate != 0) return byUpdate;
          final byTime = b.sortTime.compareTo(a.sortTime);
          if (byTime != 0) return byTime;
          return b.favoritedAt.compareTo(a.favoritedAt);
        });
    return items;
  }

  List<_FavoriteItem> _visibleItems(List<_FavoriteItem> items) {
    return switch (_filter) {
      _FavoriteFilter.all => items,
      _FavoriteFilter.comic => items.where((item) => item.isComic).toList(),
      _FavoriteFilter.novel => items.where((item) => item.isNovel).toList(),
      _FavoriteFilter.local => items.where((item) => item.isLocal).toList(),
    };
  }

  Future<void> _openComic(_FavoriteItem item, int index) async {
    final comic = item.comic!;
    final heroTagBase = ComicHeroTags.base(
      scope: 'bookshelf-favorites',
      pathWord: comic.pathWord,
      index: index,
    );
    await context.pushNamed(
      AppRoutes.comicDetail,
      pathParameters: {'pathWord': comic.pathWord},
      extra: ComicDetailExtra(initialComic: comic, heroTagBase: heroTagBase),
    );
    await _comicStore.clearUpdate(comic.pathWord);
  }

  Future<void> _openNovel(_FavoriteItem item, int index) async {
    final book = item.book!;
    final heroTagBase = NovelHeroTags.base(
      scope: 'bookshelf-favorites',
      pathWord: book.pathWord,
      index: index,
    );
    await context.pushNamed(
      AppRoutes.novelDetail,
      pathParameters: {'pathWord': book.pathWord},
      extra: NovelDetailExtra(initialBook: book, heroTagBase: heroTagBase),
    );
  }

  Future<void> _openLocalComic(_FavoriteItem item) async {
    final entry = item.localEntry!;
    await context.pushNamed(
      AppRoutes.localComicDetail,
      pathParameters: {'pathWord': entry.pathWord},
    );
  }

  Future<void> _triggerSync() async {
    final result = await DeviceSyncService().syncWithDetails(
      userInitiated: true,
    );
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(result.message),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: result.ok ? 2 : 4),
      ),
    );
  }

  Widget _buildSyncButton(ColorScheme cs) {
    return ValueListenableBuilder<bool>(
      valueListenable: DeviceSyncService().syncingListenable,
      builder: (context, syncing, _) {
        return Tooltip(
          message: '同步手机和电脑端的收藏与浏览记录',
          child: LiquidGlassButton(
            onPressed: syncing ? null : () => unawaited(_triggerSync()),
            foregroundColor: syncing ? cs.primary : cs.onSurface,
            tint: syncing ? cs.primary : null,
            selected: syncing,
            minHeight: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            pressedScale: 1.06,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (syncing)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  Icon(Icons.sync_rounded, size: 16, color: cs.primary),
                const SizedBox(width: 5),
                Text(
                  syncing ? '同步中' : '同步',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: syncing ? cs.primary : cs.onSurface,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildLocalFavoriteCard(
    LocalComicFavoriteEntry entry,
    AppLocalizations l10n,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final liveInfo = _downloads.getLocalComicInfo(entry.pathWord);
    final coverPath = liveInfo?.coverPath ?? entry.coverPath;
    final title = liveInfo?.comic.name.trim().isNotEmpty == true
        ? liveInfo!.comic.name
        : entry.name;
    final chapterCount = liveInfo != null
        ? _downloads.downloadedChapters(entry.pathWord).length
        : entry.chapterCount;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: AppRadius.lgR,
        onTap: () => unawaited(_openLocalComic(_FavoriteItem.local(entry))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: AppRadius.lgR,
                child: SizedBox.expand(
                  child:
                      coverPath != null && LocalImageSource.exists(coverPath)
                      ? CoverBrightnessFilter(
                          child: Image(
                            image: LocalImageSource.provider(coverPath),
                            fit: BoxFit.cover,
                          ),
                        )
                      : ColoredBox(
                          color: cs.surfaceContainerHighest,
                          child: Icon(
                            Icons.menu_book_outlined,
                            color: cs.onSurfaceVariant,
                            size: 32,
                          ),
                        ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.bodyMedium?.copyWith(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                height: 1.25,
                letterSpacing: -0.1,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              chapterCount > 0
                  ? l10n.downloadedCountUnit(chapterCount, l10n.chapterUnit)
                  : l10n.historyModeLocal,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.labelSmall?.copyWith(
                color: cs.onSurfaceVariant,
                fontSize: 12,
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
    if (!_comicStore.loaded || !_novelStore.loaded || !_localStore.loaded) {
      return const Center(child: ExpressiveLoadingIndicator());
    }
    final all = _allItems();
    final visible = _visibleItems(all);
    final width = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(width);
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hp, AppSpacing.sm, hp, 0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: LiquidGlassSegmented<_FavoriteFilter>(
                    height: 36,
                    value: _filter,
                    onChanged: (value) => setState(() => _filter = value),
                    items: [
                      LiquidGlassSegmentedItem(
                        value: _FavoriteFilter.all,
                        label: l10n.searchFilterAll,
                      ),
                      LiquidGlassSegmentedItem(
                        value: _FavoriteFilter.comic,
                        label: l10n.comicTabLabel,
                      ),
                      LiquidGlassSegmentedItem(
                        value: _FavoriteFilter.novel,
                        label: l10n.novelTitle,
                      ),
                      LiquidGlassSegmentedItem(
                        value: _FavoriteFilter.local,
                        label: l10n.historyModeLocal,
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: AppSpacing.sm),
                child: _buildSyncButton(cs),
              ),
            ],
          ),
        ),
        Expanded(
          child: all.isEmpty
              ? _buildEmpty(
                  cs,
                  tt,
                  Icons.favorite_border,
                  l10n.bookshelfFavoriteEmptyTitle,
                  l10n.bookshelfFavoriteEmptySubtitle,
                )
              : visible.isEmpty
              ? _buildEmpty(
                  cs,
                  tt,
                  Icons.favorite_border,
                  _filter == _FavoriteFilter.novel
                      ? l10n.bookshelfFavoriteNovelEmptyTitle
                      : l10n.bookshelfFavoriteEmptyTitle,
                  l10n.bookshelfFavoriteEmptySubtitle,
                )
              : CustomScrollView(
                  slivers: [
                    SliverLayoutBuilder(
                      builder: (context, constraints) {
                        final gridWidth =
                            (constraints.crossAxisExtent - hp * 2).clamp(
                              1.0,
                              double.infinity,
                            );
                        return SliverPadding(
                          padding: EdgeInsets.fromLTRB(hp, AppSpacing.md, hp, 0),
                          sliver: SliverGrid(
                            gridDelegate: ResponsiveCoverGrid.mangaDelegate(
                              gridWidth,
                            ),
                            delegate: SliverChildBuilderDelegate((
                              context,
                              index,
                            ) {
                              final item = visible[index];
                              final Widget card;
                              if (item.isLocal) {
                                card = _buildLocalFavoriteCard(
                                  item.localEntry!,
                                  l10n,
                                );
                              } else if (item.isNovel) {
                                card = NovelBookCard(
                                  book: item.book!,
                                  heroTagBase: NovelHeroTags.base(
                                    scope: 'bookshelf-favorites',
                                    pathWord: item.pathWord,
                                    index: index,
                                  ),
                                  onTap: () =>
                                      unawaited(_openNovel(item, index)),
                                );
                              } else {
                                card = ComicCard(
                                  comic: item.comic!,
                                  heroTagBase: ComicHeroTags.base(
                                    scope: 'bookshelf-favorites',
                                    pathWord: item.pathWord,
                                    index: index,
                                  ),
                                  titleSuffix: _progressLabel(
                                    item.comicEntry!,
                                    l10n,
                                  ),
                                  topRightBadge: item.hasUpdate
                                      ? l10n.comicFavoriteUpdateBadge
                                      : null,
                                  bottomRightBadge: _statusLabel(
                                    item.comic!,
                                    l10n,
                                  ),
                                  onTap: () =>
                                      unawaited(_openComic(item, index)),
                                );
                              }
                              return _withTypeBadge(card, item: item);
                            }, childCount: visible.length),
                          ),
                        );
                      },
                    ),
                    const SliverToBoxAdapter(
                      child: BranchBottomSlack(extra: 88),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  String? _progressLabel(ComicFavoriteEntry entry, AppLocalizations l10n) {
    final read = entry.readChapterNumber;
    if (read == null || read <= 0) return null;
    final total = entry.totalChapters;
    if (total != null && total > 0) {
      return l10n.comicFavoriteProgress(read, total);
    }
    return l10n.comicFavoriteProgressRead(read);
  }

  String? _statusLabel(Comic comic, AppLocalizations l10n) {
    final status = comic.status;
    if (status == null) return null;
    final display = (status['display'] ?? '').toString().trim();
    if (display.isNotEmpty) return display;
    final value = status['value'];
    if (value == 1) return l10n.novelCompleted;
    if (value == 0) return l10n.novelSerializing;
    return null;
  }

  Widget _withTypeBadge(Widget card, {required _FavoriteItem item}) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final String label;
    final Color bg;
    final Color fg;
    if (item.isLocal) {
      label = l10n.historyModeLocal;
      bg = cs.secondaryContainer;
      fg = cs.onSecondaryContainer;
    } else if (item.isNovel) {
      label = l10n.novelTitle;
      bg = cs.tertiaryContainer;
      fg = cs.onTertiaryContainer;
    } else {
      label = l10n.comicTabLabel;
      bg = cs.primaryContainer;
      fg = cs.onPrimaryContainer;
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        card,
        Positioned(
          left: AppSpacing.sm,
          top: AppSpacing.sm,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: bg,
                borderRadius: const BorderRadius.all(Radius.circular(6)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: 2,
                ),
                child: Text(
                  label,
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: fg),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmpty(
    ColorScheme cs,
    TextTheme tt,
    IconData icon,
    String title,
    String subtitle,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: cs.onSurfaceVariant),
            const SizedBox(height: AppSpacing.lg),
            Text(
              title,
              style: tt.titleMedium?.copyWith(color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              subtitle,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
