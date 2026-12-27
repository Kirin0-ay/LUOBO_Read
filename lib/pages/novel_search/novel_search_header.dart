part of '../novel_search_tab.dart';

extension _NovelSearchHeaderPart on _NovelSearchTabState {
  /// 顶栏毛玻璃胶囊搜索框，与漫画主页顶部右侧搜索胶囊视觉保持一致。
  Widget _buildSearchCapsule(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt, {
    required bool wide,
  }) {
    final isDark = cs.brightness == Brightness.dark;
    final hasRouter = GoRouter.maybeOf(context) != null;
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
            onTap: hasRouter
                ? () => context.pushNamed(AppRoutes.novelSearch)
                : null,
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
                      child: hasRouter
                          ? Text(
                              l10n.novelSearchHint,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tt.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            )
                          : TextField(
                              controller: _searchController,
                              focusNode: _searchFocus,
                              textInputAction: TextInputAction.search,
                              onSubmitted: _doSearch,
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
                                hintText: l10n.novelSearchHint,
                                hintStyle: tt.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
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
              onTap: _isRefreshing ? null : _refresh,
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

  /// 分区面板头部：与漫画主页完全对齐——左侧大标题/副标题，右侧排序胶囊 + 搜索胶囊 + 圆形刷新按钮。
  Widget _buildPanelHeader(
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
        _theme.isNotEmpty || _ordering != _NovelOrdering.updated;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720;
        return Padding(
          padding: EdgeInsets.fromLTRB(16, wide ? 16 : 12, 16, 12),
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
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: (wide ? tt.headlineSmall : tt.titleLarge)
                              ?.copyWith(
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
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
                  if (_idle) ...[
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
                        for (final ordering in _NovelOrdering.values)
                          HomeOrderingPillOption(
                            label: ordering.label(l10n),
                            selected: _ordering == ordering,
                            onTap: () => unawaited(_selectOrdering(ordering)),
                          ),
                      ],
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
}
