import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';

import '../l10n/app_localizations.dart';
import '../models/comic.dart' hide Theme;
import '../models/novel.dart';
import '../routing/app_router.dart';
import '../theme/app_spacing.dart';
import '../utils/bookshelf_read_state.dart';
import '../utils/comic_favorite_store.dart';
import '../utils/novel_favorite_store.dart';
import '../utils/screen_layout.dart';
import '../widgets/branch_bottom_slack.dart';
import '../widgets/comic_hero_tags.dart';
import '../widgets/novel_hero_tags.dart';
import '../widgets/novel_widgets.dart';
import 'home_page.dart' show ComicCard;

enum _FavoriteFilter { all, comic, novel }

class _FavoriteItem {
  _FavoriteItem.comic(this.comicEntry) : novelEntry = null;
  _FavoriteItem.novel(this.novelEntry) : comicEntry = null;

  final ComicFavoriteEntry? comicEntry;
  final NovelFavoriteEntry? novelEntry;

  Comic? get comic => comicEntry?.comic;
  NovelBook? get book => novelEntry?.book;
  DateTime get favoritedAt =>
      comicEntry?.favoritedAt ?? novelEntry!.favoritedAt;
  DateTime get sortTime => comicEntry?.sortTime ?? novelEntry!.favoritedAt;
  bool get hasUpdate => comicEntry?.hasUpdate ?? false;

  bool get isNovel => novelEntry != null;
  String get pathWord => comic?.pathWord ?? book!.pathWord;
}

/// 书架「收藏」标签页：展示本地收藏的漫画与轻小说，不依赖账号登录。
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
  _FavoriteFilter _filter = _FavoriteFilter.all;

  @override
  void initState() {
    super.initState();
    _comicStore.addListener(_handleChanged);
    _novelStore.addListener(_handleChanged);
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    await Future.wait([_comicStore.init(), _novelStore.init()]);
    if (mounted) _handleChanged();
  }

  @override
  void dispose() {
    _comicStore.removeListener(_handleChanged);
    _novelStore.removeListener(_handleChanged);
    super.dispose();
  }

  void _handleChanged() {
    if (!mounted) return;
    setState(() {});
    _notifyCount();
  }

  void _notifyCount() {
    final count = _comicStore.count + _novelStore.count;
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
      _FavoriteFilter.comic => items.where((item) => !item.isNovel).toList(),
      _FavoriteFilter.novel => items.where((item) => item.isNovel).toList(),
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    if (!_comicStore.loaded || !_novelStore.loaded) {
      return const Center(child: ExpressiveLoadingIndicator());
    }
    final all = _allItems();
    final visible = _visibleItems(all);
    if (all.isEmpty) {
      return _buildEmpty(
        cs,
        tt,
        Icons.favorite_border,
        l10n.bookshelfFavoriteEmptyTitle,
        l10n.bookshelfFavoriteEmptySubtitle,
      );
    }
    final width = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(width);
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hp, AppSpacing.sm, hp, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _filterChip(
                    _FavoriteFilter.all,
                    l10n.searchFilterAll,
                    all.length,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  _filterChip(
                    _FavoriteFilter.comic,
                    l10n.comicTabLabel,
                    all.where((item) => !item.isNovel).length,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  _filterChip(
                    _FavoriteFilter.novel,
                    l10n.novelTitle,
                    all.where((item) => item.isNovel).length,
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: visible.isEmpty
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
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(hp, AppSpacing.md, hp, 0),
                      sliver: SliverGrid(
                        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: ScreenLayout.cardExtent(width),
                          childAspectRatio: 0.55,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                        ),
                        delegate: SliverChildBuilderDelegate((context, index) {
                          final item = visible[index];
                          final Widget card = item.isNovel
                              ? NovelBookCard(
                                  book: item.book!,
                                  heroTagBase: NovelHeroTags.base(
                                    scope: 'bookshelf-favorites',
                                    pathWord: item.pathWord,
                                    index: index,
                                  ),
                                  onTap: () =>
                                      unawaited(_openNovel(item, index)),
                                )
                              : ComicCard(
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
                          return _withTypeBadge(card, isNovel: item.isNovel);
                        }, childCount: visible.length),
                      ),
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

  Widget _filterChip(_FavoriteFilter filter, String label, int count) {
    return FilterChip(
      selected: _filter == filter,
      onSelected: (_) => setState(() => _filter = filter),
      label: Text('$label ($count)'),
    );
  }

  Widget _withTypeBadge(Widget card, {required bool isNovel}) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    return Stack(
      fit: StackFit.expand,
      children: [
        card,
        Positioned(
          left: AppSpacing.sm,
          top: AppSpacing.sm,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: isNovel ? cs.tertiaryContainer : cs.primaryContainer,
              borderRadius: const BorderRadius.all(Radius.circular(6)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.xs,
                vertical: 2,
              ),
              child: Text(
                isNovel ? l10n.novelTitle : l10n.comicTabLabel,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: isNovel
                      ? cs.onTertiaryContainer
                      : cs.onPrimaryContainer,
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
