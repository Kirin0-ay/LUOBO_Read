part of '../home_page.dart';

extension _HomeHotPanelPart on _HomePageState {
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

  List<FilterChipOption> _countryOptions(AppLocalizations l10n) => [
    FilterChipOption(
      label: l10n.searchFilterAll,
      value: '',
      icon: Icons.public_rounded,
      selected: _selectedCountry.isEmpty,
    ),
    for (final option in _defaultCountryOptions)
      FilterChipOption(
        label: option.label,
        value: option.value,
        selected: _selectedCountry == option.value,
      ),
  ];

  Widget _buildSearchCapsule(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt, {
    required bool wide,
  }) {
    final isDark = cs.brightness == Brightness.dark;
    final pill = StudioPressScale(
      child: LiquidGlassPill(
        borderRadius: AppRadius.fullR,
        tint: isDark
            ? LiquidGlassTokens.darkInputField
            : LiquidGlassTokens.lightInputField,
        sigma: 14,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => context.pushNamed(AppRoutes.search),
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
        ),
      ),
    );
    return wide ? SizedBox(width: 240, child: pill) : pill;
  }

  Widget _buildRefreshButton(ColorScheme cs) {
    final isDark = cs.brightness == Brightness.dark;
    return StudioPressScale(
      child: SizedBox.square(
        dimension: LiquidGlassTokens.controlHeightMd,
        child: LiquidGlassPill(
          borderRadius: AppRadius.fullR,
          tint: isDark
              ? Colors.white.withValues(alpha: LiquidGlassTokens.iconGlassRest)
              : LiquidGlassTokens.lightInputField,
          sigma: 14,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: _refreshing ? null : () => _load(forceRefresh: true),
              child: Center(
                child: Icon(
                  Icons.refresh_rounded,
                  size: 19,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHotPanelHeader(
    AppLocalizations l10n, {
    required HomePanelStyle style,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accentColor = style.accentColor;
    final hasCustomFilter =
        _selectedTag.isNotEmpty ||
        _selectedCountry.isNotEmpty ||
        _ordering != _MangaHomeOrdering.updated;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            wide ? 16 : 16,
            wide ? 16 : 12,
            16,
            12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        StudioBlurTextReveal(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: (wide ? tt.headlineSmall : tt.titleLarge)
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.4,
                                ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tt.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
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
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: const StadiumBorder(),
                      ),
                      icon: const Icon(Icons.restart_alt_rounded, size: 15),
                      label: Text(l10n.resetButton),
                    ),
                    const SizedBox(width: 8),
                  ],
                  HomeOrderingPillBar(
                    accentColor: accentColor,
                    trackColor: style.pillTrackColor,
                    options: [
                      for (final ordering in _MangaHomeOrdering.values)
                        HomeOrderingPillOption(
                          label: ordering.label(l10n),
                          selected: _ordering == ordering,
                          onTap: () => unawaited(_selectOrdering(ordering)),
                        ),
                    ],
                  ),
                  if (wide) ...[
                    const SizedBox(width: 10),
                    _buildSearchCapsule(l10n, cs, tt, wide: true),
                    const SizedBox(width: 8),
                    _buildRefreshButton(cs),
                  ],
                ],
              ),
              if (!wide)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildSearchCapsule(l10n, cs, tt, wide: false),
                      ),
                      const SizedBox(width: 8),
                      _buildRefreshButton(cs),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTagFilters(AppLocalizations l10n) {
    if (_tags.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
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

  Widget _buildCountryFilters(AppLocalizations l10n) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: FilterChipRow(
        options: _countryOptions(l10n),
        onTap: (option) => unawaited(_selectCountry(option.value)),
      ),
    );
  }

  Widget _buildUnifiedHotPanel(AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    final isPopular = _ordering == _MangaHomeOrdering.popular;
    final isFinished = _ordering == _MangaHomeOrdering.finished;
    final tone = isPopular
        ? HomePanelTone.popular
        : isFinished
        ? HomePanelTone.finished
        : HomePanelTone.updated;
    final panelStyle = HomePanelStyle.resolve(cs, tone);
    final panelIcon = isPopular
        ? Icons.local_fire_department_rounded
        : isFinished
        ? Icons.task_alt_rounded
        : Icons.update_rounded;
    final filterParts = <String>[?_activeTagName, ?_activeCountryName];
    final defaultTitle = isPopular
        ? l10n.popularRankingTitle
        : isFinished
        ? l10n.copyFinished
        : l10n.recentUpdatesTitle;
    final panelTitle = filterParts.isNotEmpty
        ? filterParts.join(' · ')
        : defaultTitle;
    final panelSubtitle = isFinished
        ? '按最近完结时间排序'
        : filterParts.isNotEmpty
        ? '${l10n.comicTabLabel} · ${_ordering.label(l10n)}'
        : (isPopular
              ? l10n.popularRankingSubtitle
              : l10n.recentUpdatesSubtitle);

    final items = _activeComics;
    final showRank =
        isPopular && _selectedTag.isEmpty && _selectedCountry.isEmpty;
    final sourceKey = _isCopySource ? 'copy' : 'hot';
    final scope =
        'home-$sourceKey-$_selectedTag-$_selectedCountry-${_ordering.name}';

    final panelSlivers = <Widget>[
      SliverToBoxAdapter(
        child: _buildHotPanelHeader(
          l10n,
          style: panelStyle,
          icon: panelIcon,
          title: panelTitle,
          subtitle: panelSubtitle,
        ),
      ),
      if (_tags.isNotEmpty) SliverToBoxAdapter(child: _buildTagFilters(l10n)),
      SliverToBoxAdapter(child: _buildCountryFilters(l10n)),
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
      else if (_usesFilteredQuery && _filteredError != null && items.isEmpty)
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
      padding: EdgeInsets.symmetric(
        horizontal: MediaQuery.sizeOf(context).width >= 720 ? 12 : 0,
      ),
      sliver: SliverMainAxisGroup(slivers: panelSlivers),
    );
  }
}
