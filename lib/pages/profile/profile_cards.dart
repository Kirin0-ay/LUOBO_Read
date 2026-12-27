part of '../profile_page.dart';

extension _ProfileCards on _ProfilePageState {
  // ═══════════════════════════════════════════════════════════════════════════
  //  PC 桌面端：Master-Detail 左右分栏工作台（点击左侧直接切换右侧，零跳转）
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildDesktopWorkbench(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final reduced = prefersReducedMotion(context);
    final topInset = MediaQuery.of(context).padding.top;
    final baseTheme = Theme.of(context);
    final glassPaneTheme = baseTheme.copyWith(
      scaffoldBackgroundColor: Colors.transparent,
      appBarTheme: baseTheme.appBarTheme.copyWith(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
    );

    final isMobile = Platform.isAndroid || Platform.isIOS;
    final middleRailContent = DecoratedBox(
      decoration: BoxDecoration(
        color: isDark
            ? (reduced ? const Color(0xEB0E1018) : const Color(0x8C10131D))
            : Colors.white.withValues(alpha: reduced ? 0.88 : 0.54),
        border: Border(
          right: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.09)
                : Colors.white.withValues(alpha: 0.78),
          ),
        ),
      ),
      child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
                      children: [
                        if (isMobile) ...[
                          _buildDesktopGroupLabel(l10n.bookshelfTabLabel),
                          _buildDesktopNavItem(
                            key: const ValueKey('profile-pc-library-entry'),
                            pane: _DesktopProfilePane.remoteLibrary,
                            assetPath: AppIcons.pcLibrary,
                            label: l10n.remoteLibraryTitle,
                          ),
                          const SizedBox(height: 14),
                        ],
                        _buildDesktopGroupLabel(l10n.generalTitle),
                        _buildDesktopNavItem(
                          pane: _DesktopProfilePane.general,
                          assetPath: AppIcons.settings,
                          label: l10n.generalTitle,
                        ),
                        _buildDesktopNavItem(
                          pane: _DesktopProfilePane.appearance,
                          assetPath: AppIcons.theme,
                          label: l10n.appearanceTitle,
                        ),
                        _buildDesktopNavItem(
                          pane: _DesktopProfilePane.network,
                          icon: Icons.dns_rounded,
                          label: l10n.networkTitle,
                        ),
                        _buildDesktopNavItem(
                          pane: _DesktopProfilePane.sources,
                          assetPath: AppIcons.source,
                          label: l10n.sourceManagerTitle,
                        ),
                        if (Platform.isWindows)
                          _buildDesktopNavItem(
                            key: const ValueKey(
                              'profile-upscale-manager-entry',
                            ),
                            pane: _DesktopProfilePane.upscaleManager,
                            assetPath: AppIcons.upscaleAi,
                            label: l10n.upscaleManagerTitle,
                          ),
                        _buildDesktopNavItem(
                          pane: _DesktopProfilePane.about,
                          icon: Icons.info_rounded,
                          label: l10n.aboutTitle,
                        ),
                      ],
                    ),
                  ),
                  if (_continueRecord != null ||
                      (_user.showNovel && _continueNovel != null)) ...[
                    Divider(
                      height: 1,
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.white.withValues(alpha: 0.65),
                    ),
                    _buildDesktopContinueFooter(l10n),
                  ],
                ],
              ),
            );

    return Padding(
      padding: EdgeInsets.only(top: topInset),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 224,
            child: ClipRect(
              child: reduced
                  ? middleRailContent
                  : BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
                      child: middleRailContent,
                    ),
            ),
          ),
          Expanded(
            child: Theme(
              data: glassPaneTheme,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) {
                  final slide = Tween<Offset>(
                    begin: const Offset(0, 0.018),
                    end: Offset.zero,
                  ).animate(animation);
                  final scale = Tween<double>(
                    begin: 0.988,
                    end: 1.0,
                  ).animate(animation);
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: slide,
                      child: ScaleTransition(scale: scale, child: child),
                    ),
                  );
                },
                child: KeyedSubtree(
                  key: ValueKey(_selectedPane),
                  child: _buildDesktopDetailPane(_selectedPane),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopGroupLabel(String title) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Text(
        title.toUpperCase(),
        style: tt.labelSmall?.copyWith(
          fontSize: 11,
          color: cs.onSurfaceVariant.withValues(alpha: 0.68),
          fontWeight: FontWeight.w600,
          letterSpacing: 0.8,
        ),
      ),
    );
  }

  Widget _buildDesktopNavItem({
    Key? key,
    required _DesktopProfilePane pane,
    IconData? icon,
    String? assetPath,
    required String label,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final tt = Theme.of(context).textTheme;
    final selected = _selectedPane == pane;
    final iconColor = selected ? cs.primary : cs.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected
            ? (isDark
                  ? Colors.white.withValues(alpha: 0.11)
                  : Colors.white.withValues(alpha: 0.78))
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: selected
              ? BorderSide(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.12)
                      : Colors.white.withValues(alpha: 0.90),
                  width: 0.85,
                )
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: key,
          onTap: () => _selectDesktopPane(pane),
          hoverColor: isDark
              ? Colors.white.withValues(alpha: 0.04)
              : cs.onSurface.withValues(alpha: 0.04),
          child: SizedBox(
            height: 38,
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 2.5,
                  height: selected ? 16 : 0,
                  margin: const EdgeInsets.only(left: 4),
                  decoration: BoxDecoration(
                    color: cs.primary,
                    borderRadius: AppRadius.fullR,
                  ),
                ),
                const SizedBox(width: 10),
                assetPath != null
                    ? AppSvgIcon(assetPath, size: 17, color: iconColor)
                    : Icon(icon, size: 17, color: iconColor),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodyMedium?.copyWith(
                      fontSize: 13.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? cs.onSurface : cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopContinueFooter(AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final comic = _continueRecord;
    final novel = _user.showNovel ? _continueNovel : null;

    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (comic != null)
            _buildCompactContinueChip(
              icon: Icons.menu_book_rounded,
              title: comic.comicName.isNotEmpty
                  ? comic.comicName
                  : l10n.continueReadingComic,
              progress: comic.record.totalPage > 1
                  ? '${comic.record.page}/${comic.record.totalPage}'
                  : l10n.continueReadingPageLabel(comic.record.page),
              cs: cs,
              tt: tt,
              onTap: () => _continueReading(comic),
            ),
          if (comic != null && novel != null) const SizedBox(height: 6),
          if (novel != null)
            _buildCompactContinueChip(
              icon: Icons.auto_stories_rounded,
              title: novel.name.trim().isNotEmpty
                  ? novel.name.trim()
                  : l10n.continueReadingNovel,
              progress: '${_novelPercent(novel.progress)}%',
              cs: cs,
              tt: tt,
              onTap: () => _continueNovelReading(novel),
            ),
        ],
      ),
    );
  }

  Widget _buildCompactContinueChip({
    required IconData icon,
    required String title,
    required String progress,
    required ColorScheme cs,
    required TextTheme tt,
    required VoidCallback onTap,
  }) {
    final isDark = cs.brightness == Brightness.dark;
    return StudioPressScale(
      pressedScale: 0.97,
      child: StudioSpotlightSurface(
        borderRadius: BorderRadius.circular(10),
        radius: 140,
        child: Material(
          color: isDark
              ? Colors.white.withValues(alpha: 0.07)
              : Colors.white.withValues(alpha: 0.66),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
            side: BorderSide(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.white.withValues(alpha: 0.85),
              width: 0.85,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Icon(icon, size: 15, color: cs.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.labelMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    progress,
                    style: tt.labelSmall?.copyWith(
                      color: cs.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopDetailPane(_DesktopProfilePane pane) {
    return switch (pane) {
      _DesktopProfilePane.general => const GeneralPage(),
      _DesktopProfilePane.appearance => const AppearancePage(),
      _DesktopProfilePane.network => const NetworkPage(),
      _DesktopProfilePane.sources => const SourceManagerPage(),
      _DesktopProfilePane.backup => const BackupPage(),
      _DesktopProfilePane.about => const AboutPage(),
      _DesktopProfilePane.upscaleManager => const UpscaleManagerPage(),
      _DesktopProfilePane.remoteLibrary => const RemoteLibraryPage(),
    };
  }

  // ═══════════════════════════════════════════════════════════════════════════
  //  Android 手机端：清爽现代单手 Hub（顶栏 + 继续阅读合并卡 + 快捷工具坞 + 分组设置）
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildMobileProfile(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final topInset = MediaQuery.of(context).padding.top;
    final continueComic = _buildMobileContinueComicCard();
    final continueNovel = _buildMobileContinueNovelCard();
    final continueItems = <Widget>[?continueComic, ?continueNovel];

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(child: SizedBox(height: topInset + 8)),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.list(
            children: [
              _buildMobileProfileHeader(l10n),
              const SizedBox(height: 14),
              if (continueItems.isNotEmpty) ...[
                _buildMobileSectionLabel(
                  l10n.continueReadingComic.replaceAll('漫画', ''),
                ),
                const SizedBox(height: 8),
                StudioStaggeredReveal(
                  delay: const Duration(milliseconds: 20),
                  child: _buildMobileContinueGroup(continueItems),
                ),
                const SizedBox(height: 16),
              ],
              StudioStaggeredReveal(
                delay: const Duration(milliseconds: 55),
                child: _buildMobileQuickDock(l10n),
              ),
              const SizedBox(height: 18),
              _buildMobileSectionLabel(
                l10n.generalTitle == '通用' ? '设置' : l10n.generalTitle,
              ),
              const SizedBox(height: 8),
              StudioStaggeredReveal(
                delay: const Duration(milliseconds: 95),
                child: _buildMobileSettingsCard(l10n),
              ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: BranchBottomSlack(extra: 24)),
      ],
    );
  }

  Widget _buildMobileProfileHeader(AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
      child: Row(
        children: [
          AppSvgIcon(AppIcons.navProfileFilled, color: cs.primary, size: 22),
          const SizedBox(width: 8),
          StudioBlurTextReveal(
            child: Text(
              l10n.profileTabLabel,
              style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileSectionLabel(String title) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        title,
        style: tt.labelMedium?.copyWith(
          color: cs.onSurfaceVariant,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
        ),
      ),
    );
  }

  Widget _buildMobileGlassCard({
    required BuildContext context,
    required Widget child,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduced = prefersReducedMotion(context);
    final inner = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: AppRadius.xlR,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xB41A1E2A), Color(0x90121520)]
              : [
                  Colors.white.withValues(alpha: reduced ? 0.92 : 0.74),
                  Colors.white.withValues(alpha: reduced ? 0.86 : 0.56),
                ],
        ),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.86),
        ),
      ),
      child: Material(color: Colors.transparent, child: child),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: AppRadius.xlR,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.26 : 0.055),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: AppRadius.xlR,
        child: reduced
            ? inner
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: inner,
              ),
      ),
    );
  }

  Widget _buildMobileContinueGroup(List<Widget> items) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    return _buildMobileGlassCard(
      context: context,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < items.length; i++) ...[
            items[i],
            if (i != items.length - 1)
              Divider(
                height: 1,
                thickness: 0.5,
                indent: 66,
                endIndent: 16,
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : cs.outlineVariant.withValues(alpha: 0.42),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildMobileQuickDock(AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final showRemote = Platform.isAndroid || Platform.isIOS;
    return _buildMobileGlassCard(
      context: context,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: IntrinsicHeight(
          child: Row(
            children: [
              Expanded(
                child: _buildMobileQuickItem(
                  icon: Icons.history_rounded,
                  label: l10n.browseHistoryTitle,
                  tint: const Color(0xFFF97316),
                  onTap: () => context.pushNamed(AppRoutes.browseHistory),
                ),
              ),
              if (showRemote) ...[
                VerticalDivider(
                  width: 1,
                  thickness: 0.5,
                  indent: 10,
                  endIndent: 10,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.10)
                      : cs.outlineVariant.withValues(alpha: 0.45),
                ),
                Expanded(
                  child: _buildMobileQuickItem(
                    key: const ValueKey('profile-pc-library-entry'),
                    assetPath: AppIcons.pcLibrary,
                    label: l10n.remoteLibraryTitle,
                    tint: const Color(0xFF6366F1),
                    onTap: () => context.pushNamed(AppRoutes.remoteLibrary),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMobileQuickItem({
    Key? key,
    IconData? icon,
    String? assetPath,
    required String label,
    required Color tint,
    required VoidCallback onTap,
  }) {
    final tt = Theme.of(context).textTheme;
    return StudioClickSpark(
      sparkRadius: 22,
      child: StudioPressScale(
        pressedScale: 0.96,
        child: InkWell(
          key: key,
          onTap: onTap,
          borderRadius: AppRadius.lgR,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _SettingIcon(
                  icon: icon,
                  assetPath: assetPath,
                  tint: tint,
                  boxSize: 38,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMobileSettingsCard(AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final chevronColor = cs.onSurfaceVariant.withValues(alpha: 0.5);
    Widget chevron() =>
        Icon(Icons.chevron_right_rounded, color: chevronColor, size: 20);

    return SettingTileGroup(
      unified: true,
      outerRadius: AppRadius.xl,
      children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 2,
          ),
          leading: _SettingIcon(assetPath: AppIcons.settings, tint: cs.primary),
          title: Text(l10n.generalTitle),
          trailing: chevron(),
          onTap: () => context.pushNamed(AppRoutes.general),
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 2,
          ),
          leading: const _SettingIcon(
            assetPath: AppIcons.theme,
            tint: Color(0xFFEC4899),
          ),
          title: Text(l10n.appearanceTitle),
          trailing: chevron(),
          onTap: () => context.pushNamed(AppRoutes.appearance),
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 2,
          ),
          leading: const _SettingIcon(
            icon: Icons.dns_rounded,
            tint: Color(0xFF0EA5E9),
          ),
          title: Text(l10n.networkTitle),
          trailing: chevron(),
          onTap: () => context.pushNamed(AppRoutes.network),
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 2,
          ),
          leading: const _SettingIcon(
            assetPath: AppIcons.source,
            tint: Color(0xFFF59E0B),
          ),
          title: Text(l10n.sourceManagerTitle),
          trailing: chevron(),
          onTap: () => context.pushNamed(AppRoutes.sources),
        ),
        if (Platform.isWindows)
          ListTile(
            key: const ValueKey('profile-upscale-manager-entry'),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 2,
            ),
            leading: const _SettingIcon(
              assetPath: AppIcons.upscaleAi,
              tint: Color(0xFF8B5CF6),
            ),
            title: Text(l10n.upscaleManagerTitle),
            trailing: chevron(),
            onTap: () => context.pushNamed(AppRoutes.upscaleManager),
          ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 2,
          ),
          leading: const _SettingIcon(
            icon: Icons.info_rounded,
            tint: Color(0xFF64748B),
          ),
          title: Text(l10n.aboutTitle),
          trailing: chevron(),
          onTap: () => context.pushNamed(AppRoutes.about),
        ),
      ],
    );
  }

  Widget? _buildMobileContinueComicCard() {
    final entry = _continueRecord;
    if (entry == null) return null;
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final record = entry.record;
    final chapter = record.chapterName.trim().isNotEmpty
        ? record.chapterName.trim()
        : l10n.continueReadingChapterFallback;
    final progress = record.totalPage > 1
        ? '${record.page}/${record.totalPage}'
        : l10n.continueReadingPageLabel(record.page);

    return _buildMobileContinueBanner(
      icon: Icons.menu_book_rounded,
      accent: cs.primary,
      badge: l10n.comicTabLabel,
      title: entry.comicName.trim().isNotEmpty
          ? entry.comicName.trim()
          : l10n.continueReadingComic,
      detail: chapter,
      progress: progress,
      onTap: () => _continueReading(entry),
    );
  }

  Widget? _buildMobileContinueNovelCard() {
    if (!_user.showNovel) return null;
    final progress = _continueNovel;
    if (progress == null) return null;
    if (EpubLibrary.isBookId(progress.pathWord)) {
      return Consumer(
        builder: (context, ref, _) {
          final labels = watchEpubHistoryLabels(
            ref,
            progress,
            AppLocalizations.of(context)!,
          );
          return _novelResumeBanner(
            progress,
            book: labels.book,
            volume: labels.volume,
            chapter: labels.chapter,
          );
        },
      );
    }
    return _novelResumeBanner(
      progress,
      book: progress.name.trim().isEmpty ? progress.pathWord : progress.name,
      volume: progress.volumeName,
      chapter: progress.chapterName,
    );
  }

  Widget _novelResumeBanner(
    NovelReadingProgress progress, {
    required String book,
    required String volume,
    required String chapter,
  }) {
    final l10n = AppLocalizations.of(context)!;
    final location = novelHistoryLocation(
      bookName: book,
      volumeName: volume,
      chapterName: chapter,
    );
    return _buildMobileContinueBanner(
      icon: Icons.auto_stories_rounded,
      accent: const Color(0xFF6366F1),
      badge: l10n.novelTitle,
      title: book.trim().isNotEmpty ? book.trim() : l10n.continueReadingNovel,
      detail: location.isEmpty ? l10n.continueReadingNovel : location,
      progress: '${_novelPercent(progress.progress)}%',
      onTap: () => _continueNovelReading(progress),
    );
  }

  Widget _buildMobileContinueBanner({
    required IconData icon,
    required Color accent,
    required String badge,
    required String title,
    required String detail,
    required String progress,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return StudioPressScale(
      pressedScale: 0.98,
      child: InkWell(
        onTap: onTap,
        child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            _SettingIcon(icon: icon, tint: accent, boxSize: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tt.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.12),
                          borderRadius: AppRadius.fullR,
                        ),
                        child: Text(
                          badge,
                          style: tt.labelSmall?.copyWith(
                            color: accent,
                            fontWeight: FontWeight.w700,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.meta(
                            tt,
                          )?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        progress,
                        maxLines: 1,
                        style: tt.labelSmall?.copyWith(
                          color: accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.play_arrow_rounded, color: accent, size: 20),
            ),
          ],
        ),
      ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  //  双端共享辅助组件（继续阅读进度计算与跳转逻辑）
  // ═══════════════════════════════════════════════════════════════════════════

  int _novelPercent(double progress) {
    if (progress >= 1) return 100;
    final percent = progress * 100;
    if (percent <= 0) return 0;
    final floored = percent.floor();
    return floored > 99 ? 99 : floored;
  }

  Future<void> _continueNovelReading(NovelReadingProgress progress) async {
    await context.pushNamed(
      AppRoutes.novelReader,
      pathParameters: {
        'pathWord': progress.pathWord,
        'volumeId': progress.volumeId,
      },
      extra: NovelReaderExtra(
        name: progress.name,
        cover: progress.cover,
        entryIndex: progress.entryIndex,
        resume: true,
        noDetailBelow: true,
      ),
    );
    if (!mounted) return;
    await _loadContinueNovel();
  }

  Future<void> _continueReading(
    ({String pathWord, ReadingRecord record, String comicName}) entry,
  ) async {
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
    if (!mounted) return;
    await _loadContinueRecord();
  }
}
