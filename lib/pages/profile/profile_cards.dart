part of '../profile_page.dart';

extension _ProfileCards on _ProfilePageState {
  // ═══════════════════════════════════════════════════════════════════════════
  //  PC 桌面端：Master-Detail 左右分栏工作台（点击左侧直接切换右侧，零跳转）
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildDesktopWorkbench(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final topInset = MediaQuery.of(context).padding.top;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, topInset + 12, 16, 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 248,
            child: Container(
              decoration: BoxDecoration(
                color: cs.surfaceBright,
                borderRadius: AppRadius.xlR,
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.85),
                ),
                boxShadow: AppShadows.sm(cs),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(10, 14, 10, 12),
                      children: [
                        _buildDesktopGroupLabel(l10n.bookshelfTabLabel),
                        _buildDesktopNavItem(
                          key: const ValueKey('profile-pc-library-entry'),
                          pane: _DesktopProfilePane.remoteLibrary,
                          assetPath: AppIcons.pcLibrary,
                          label: l10n.remoteLibraryTitle,
                        ),
                        _buildDesktopNavItem(
                          pane: _DesktopProfilePane.downloadCenter,
                          assetPath: AppIcons.download,
                          label: l10n.downloadCenterTitle,
                        ),
                        _buildDesktopNavItem(
                          pane: _DesktopProfilePane.bookmarks,
                          assetPath: AppIcons.bookmarkOutline,
                          label: l10n.bookmarksTitle,
                        ),
                        const SizedBox(height: 12),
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
                        _buildDesktopNavItem(
                          pane: _DesktopProfilePane.backup,
                          icon: Icons.backup_outlined,
                          label: l10n.backupTitle,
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
                      color: cs.outlineVariant.withValues(alpha: 0.65),
                    ),
                    _buildDesktopContinueFooter(l10n),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: cs.surfaceBright,
                borderRadius: AppRadius.xlR,
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.85),
                ),
                boxShadow: AppShadows.sm(cs),
              ),
              clipBehavior: Clip.antiAlias,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 160),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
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
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Text(
        title,
        style: tt.labelSmall?.copyWith(
          color: cs.onSurfaceVariant,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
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
    final tt = Theme.of(context).textTheme;
    final selected = _selectedPane == pane;
    final iconColor = selected ? cs.primary : cs.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Material(
        color: selected
            ? cs.primary.withValues(alpha: 0.13)
            : Colors.transparent,
        borderRadius: AppRadius.mdR,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: key,
          onTap: () => _selectDesktopPane(pane),
          hoverColor: cs.primary.withValues(alpha: 0.06),
          child: SizedBox(
            height: 40,
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 3,
                  height: selected ? 18 : 0,
                  margin: const EdgeInsets.only(left: 4),
                  decoration: BoxDecoration(
                    color: cs.primary,
                    borderRadius: AppRadius.fullR,
                  ),
                ),
                const SizedBox(width: 10),
                assetPath != null
                    ? AppSvgIcon(assetPath, size: 19, color: iconColor)
                    : Icon(icon, size: 19, color: iconColor),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodyMedium?.copyWith(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? cs.primary : cs.onSurface,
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
    return Material(
      color: cs.primary.withValues(alpha: 0.08),
      borderRadius: AppRadius.mdR,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(icon, size: 16, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                progress,
                style: tt.labelSmall?.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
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
      _DesktopProfilePane.downloadCenter => const DownloadCenterPage(),
      _DesktopProfilePane.bookmarks => const BookmarksPage(),
    };
  }

  // ═══════════════════════════════════════════════════════════════════════════
  //  Android 手机端：单手高效 Hub（账号头卡 + 继续阅读卡 + 3×2 快捷宫格 + 精简设置）
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildMobileProfile(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final topInset = MediaQuery.of(context).padding.top;
    final continueComic = _buildMobileContinueComicCard();
    final continueNovel = _buildMobileContinueNovelCard();

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(child: SizedBox(height: topInset + 12)),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.list(
            children: [
              if (continueComic != null || continueNovel != null) ...[
                ?continueComic,
                if (continueComic != null && continueNovel != null)
                  const SizedBox(height: AppSpacing.sm),
                ?continueNovel,
                const SizedBox(height: AppSpacing.md),
              ],
              _buildMobileQuickGrid(l10n),
              const SizedBox(height: AppSpacing.md),
              _buildMobileSettingsCard(l10n),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: BranchBottomSlack(extra: 24)),
      ],
    );
  }

  Widget _buildMobileQuickGrid(AppLocalizations l10n) {
    final items = <Widget>[
      _buildMobileQuickItem(
        assetPath: AppIcons.download,
        label: l10n.downloadCenterTitle,
        tint: const Color(0xFF38BDF8),
        onTap: () => context.pushNamed(AppRoutes.downloadCenter),
      ),
      _buildMobileQuickItem(
        icon: Icons.history_rounded,
        label: l10n.browseHistoryTitle,
        tint: const Color(0xFFFF7A45),
        onTap: () => context.pushNamed(AppRoutes.browseHistory),
      ),
      _buildMobileQuickItem(
        assetPath: AppIcons.bookmarkOutline,
        label: l10n.bookmarksTitle,
        tint: const Color(0xFFFF6B8B),
        onTap: () => context.pushNamed(AppRoutes.bookmarks),
      ),
      _buildMobileQuickItem(
        key: const ValueKey('profile-pc-library-entry'),
        assetPath: AppIcons.pcLibrary,
        label: l10n.remoteLibraryTitle,
        tint: const Color(0xFF818CF8),
        onTap: () => context.pushNamed(AppRoutes.remoteLibrary),
      ),
    ];

    return GridView.count(
      crossAxisCount: 4,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 8,
      childAspectRatio: 0.95,
      children: items,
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
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Material(
      key: key,
      color: cs.surfaceBright,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.lgR,
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.85)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _SettingIcon(
                icon: icon,
                assetPath: assetPath,
                tint: tint,
                boxSize: 38,
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: tt.labelMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMobileSettingsCard(AppLocalizations l10n) {
    return SettingTileGroup(
      children: [
        ListTile(
          leading: const _SettingIcon(assetPath: AppIcons.settings),
          title: Text(l10n.generalTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.pushNamed(AppRoutes.general),
        ),
        ListTile(
          leading: const _SettingIcon(assetPath: AppIcons.theme),
          title: Text(l10n.appearanceTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.pushNamed(AppRoutes.appearance),
        ),
        ListTile(
          leading: const _SettingIcon(icon: Icons.dns_rounded),
          title: Text(l10n.networkTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.pushNamed(AppRoutes.network),
        ),
        ListTile(
          leading: const _SettingIcon(assetPath: AppIcons.source),
          title: Text(l10n.sourceManagerTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.pushNamed(AppRoutes.sources),
        ),
        ListTile(
          leading: const _SettingIcon(icon: Icons.backup_outlined),
          title: Text(l10n.backupTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.pushNamed(AppRoutes.backup),
        ),
        if (Platform.isWindows)
          ListTile(
            key: const ValueKey('profile-upscale-manager-entry'),
            leading: const _SettingIcon(assetPath: AppIcons.upscaleAi),
            title: Text(l10n.upscaleManagerTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.pushNamed(AppRoutes.upscaleManager),
          ),
        ListTile(
          leading: const _SettingIcon(icon: Icons.info_rounded),
          title: Text(l10n.aboutTitle),
          trailing: const Icon(Icons.chevron_right),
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
    final tt = Theme.of(context).textTheme;
    final record = entry.record;
    final parts = <String>[
      if (entry.comicName.isNotEmpty) entry.comicName,
      record.chapterName.trim().isNotEmpty
          ? record.chapterName.trim()
          : l10n.continueReadingChapterFallback,
    ].where((s) => s.trim().isNotEmpty).toList();

    return _buildMobileContinueBanner(
      icon: Icons.menu_book_rounded,
      title: l10n.continueReadingComic,
      subtitle: _continueSubtitle(
        name: parts.join(' · '),
        progress: record.totalPage > 1
            ? '${record.page}/${record.totalPage}'
            : l10n.continueReadingPageLabel(record.page),
        tt: tt,
        cs: cs,
      ),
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
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final location = novelHistoryLocation(
      bookName: book,
      volumeName: volume,
      chapterName: chapter,
    );
    return _buildMobileContinueBanner(
      icon: Icons.auto_stories_rounded,
      title: l10n.continueReadingNovel,
      subtitle: _continueSubtitle(
        name: location.isEmpty ? book.trim() : '${book.trim()} · $location',
        progress: '${_novelPercent(progress.progress)}%',
        tt: tt,
        cs: cs,
      ),
      onTap: () => _continueNovelReading(progress),
    );
  }

  Widget _buildMobileContinueBanner({
    required IconData icon,
    required String title,
    required Widget subtitle,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Material(
      color: cs.primary.withValues(alpha: 0.09),
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.lgR,
        side: BorderSide(color: cs.primary.withValues(alpha: 0.22)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              _SettingIcon(icon: icon, tint: cs.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    subtitle,
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.play_arrow_rounded, color: cs.primary, size: 22),
            ],
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  //  双端共享辅助组件（首页数据源一键切换胶囊 & 继续阅读跳转逻辑）
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _continueSubtitle({
    required String name,
    required String progress,
    required TextTheme tt,
    required ColorScheme cs,
  }) {
    final style = AppTypography.meta(tt)?.copyWith(color: cs.onSurfaceVariant);
    final trimmedName = name.trim();
    return Row(
      children: [
        if (trimmedName.isNotEmpty) ...[
          Flexible(
            child: Text(
              trimmedName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
        ],
        Text(progress, maxLines: 1, style: style),
      ],
    );
  }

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
