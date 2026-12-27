part of '../novel_detail_page.dart';

extension _NovelDetailBodyPart on _NovelDetailPageState {
  Widget _buildGlassPane(
    BuildContext context, {
    required Widget child,
    double borderRadius = 24,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = prefersReducedMotion(context);
    final radius = BorderRadius.circular(borderRadius);

    final surface = DecoratedBox(
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.055)
            : Colors.white.withValues(alpha: 0.72),
        borderRadius: radius,
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.10)
              : Colors.white.withValues(alpha: 0.88),
        ),
      ),
      child: child,
    );

    return ClipRRect(
      borderRadius: radius,
      child: reduceMotion
          ? surface
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: surface,
            ),
    );
  }

  Widget _buildDesktopHeroCard(ColorScheme cs, TextTheme tt, NovelBook book) {
    final l10n = AppLocalizations.of(context)!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final authors = book.authors
        .where((author) => author.name.trim().isNotEmpty)
        .toList();
    final statusLabel = _statusLabel(book);
    final downloadedCount = _volumes
        .where((v) => _downloads.isVolumeDownloaded(widget.pathWord, v.id))
        .length;
    final continuing = _hasLocalResume || _remoteVolumeId != null;
    final volumeName = continuing
        ? (_resumeVolumeName ?? '')
        : _volumes.firstOrNull?.name ?? '';
    final percent = continuing ? _resumePercent : null;
    final primaryReadLabel = [
      continuing ? l10n.novelContinueReading : l10n.novelStartReading,
      if (volumeName.isNotEmpty) volumeName,
      if (percent != null) '$percent%',
    ].join(' · ');

    ButtonStyle glassPillStyle({bool active = false}) {
      return FilledButton.styleFrom(
        backgroundColor: active
            ? cs.primary.withValues(alpha: isDark ? 0.24 : 0.15)
            : Colors.white.withValues(alpha: isDark ? 0.08 : 0.78),
        foregroundColor: active ? cs.primary : cs.onSurface,
        disabledBackgroundColor: Colors.white.withValues(
          alpha: isDark ? 0.04 : 0.40,
        ),
        disabledForegroundColor: cs.onSurface.withValues(alpha: 0.38),
        elevation: 0,
        shadowColor: Colors.transparent,
        side: BorderSide(
          color: active
              ? cs.primary.withValues(alpha: isDark ? 0.48 : 0.36)
              : Colors.white.withValues(alpha: isDark ? 0.13 : 0.90),
          width: 0.85,
        ),
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: const StadiumBorder(),
      );
    }

    Widget statPill(IconData icon, String label, {Color? iconColor}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: isDark ? 0.055 : 0.62),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: Colors.white.withValues(alpha: isDark ? 0.08 : 0.82),
            width: 0.85,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: iconColor ?? cs.onSurfaceVariant),
            const SizedBox(width: 5),
            Text(
              label,
              style: tt.labelSmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.82),
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      );
    }

    final coverPoster = Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Colors.white.withValues(alpha: isDark ? 0.18 : 0.92),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.16),
            blurRadius: 28,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: SizedBox(
          width: 214,
          height: 294,
          child: CoverBrightnessFilter(
            child: book.cover.isEmpty
                ? const CoverPlaceholder()
                : CoverImage(url: book.cover, width: 214, height: 294),
          ),
        ),
      ),
    );

    final heroCover = widget.heroTagBase == null
        ? coverPoster
        : AppHero(
            tag: NovelHeroTags.cover(widget.heroTagBase!),
            createRectTween: NovelHeroTags.createRectTween,
            placeholderBuilder: (_, heroSize, _) =>
                SizedBox(width: heroSize.width, height: heroSize.height),
            child: coverPoster,
          );

    return _buildGlassPane(
      context,
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            heroCover,
            const SizedBox(width: 30),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: tt.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (authors.isNotEmpty ||
                      statusLabel.isNotEmpty ||
                      book.regionDisplay.isNotEmpty ||
                      book.themes.isNotEmpty)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final author in authors)
                          InfoChip(
                            icon: Icons.person_outline,
                            label: author.name,
                            color: cs.primary.withValues(alpha: 0.16),
                            textColor: cs.primary,
                            onTap: author.pathWord.trim().isEmpty
                                ? null
                                : () => _openTag(author, NovelFilterKind.author),
                          ),
                        if (statusLabel.isNotEmpty)
                          InfoChip(
                            icon: Icons.timelapse,
                            label: statusLabel,
                            color: cs.primary.withValues(alpha: 0.16),
                            textColor: cs.primary,
                          ),
                        if (book.regionDisplay.isNotEmpty)
                          InfoChip(
                            icon: Icons.public,
                            label: book.regionDisplay,
                            color: cs.secondary.withValues(alpha: 0.16),
                            textColor: cs.secondary,
                          ),
                        for (final theme in book.themes)
                          InfoChip(
                            icon: Icons.label_outline,
                            label: theme.name,
                            color: cs.tertiary.withValues(alpha: 0.16),
                            textColor: cs.tertiary,
                            onTap: theme.pathWord.trim().isEmpty
                                ? null
                                : () => _openTag(theme, NovelFilterKind.theme),
                          ),
                      ],
                    ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      if (book.popular > 0)
                        statPill(
                          Icons.local_fire_department_rounded,
                          formatPopularCount(context, book.popular),
                          iconColor: cs.primary,
                        ),
                      if (book.datetimeUpdated.isNotEmpty)
                        statPill(
                          Icons.schedule_rounded,
                          TimeFormat.relativeOf(book.datetimeUpdated, l10n),
                        ),
                      if (_volumes.isNotEmpty)
                        statPill(
                          Icons.menu_book_rounded,
                          '共 ${_volumes.length} 卷',
                        ),
                      if (downloadedCount > 0)
                        statPill(
                          Icons.download_done_rounded,
                          '已缓存 $downloadedCount 卷',
                        ),
                    ],
                  ),
                  if (book.brief.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Divider(
                        height: 1,
                        color: cs.outlineVariant.withValues(alpha: 0.22),
                      ),
                    ),
                    Text(
                      book.brief,
                      style: tt.bodyMedium?.copyWith(
                        height: 1.6,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      StudioPressScale(
                        child: FilledButton.icon(
                          onPressed: _canRead ? () => _read() : null,
                          icon: const Icon(Icons.play_arrow_rounded, size: 22),
                          label: Text(
                            primaryReadLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14.5,
                            ),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: cs.primary,
                            foregroundColor: cs.onPrimary,
                            elevation: 0,
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            shape: const StadiumBorder(),
                          ),
                        ),
                      ),
                      StudioClickSpark(
                        sparkRadius: 24,
                        child: StudioPressScale(
                          child: FilledButton.tonalIcon(
                            onPressed: _collecting ? null : _toggleCollect,
                            icon: Icon(
                              _collected == true
                                  ? Icons.favorite
                                  : Icons.favorite_border,
                              size: 18,
                            ),
                            label: Text(_collectLabel()),
                            style: glassPillStyle(active: _collected == true),
                          ),
                        ),
                      ),
                      StudioPressScale(
                        child: FilledButton.tonalIcon(
                          onPressed:
                              _enqueuingDownloads ||
                                  (!_downloadSelectionMode &&
                                      !_volumes.any(_isVolumeSelectable))
                              ? null
                              : _toggleDownloadSelectionMode,
                          icon: Icon(
                            _downloadSelectionMode
                                ? Icons.close
                                : Icons.download_for_offline_outlined,
                            size: 18,
                          ),
                          label: Text(
                            _downloadSelectionMode
                                ? l10n.cancelButton
                                : l10n.downloadActionButton,
                          ),
                          style: glassPillStyle(active: _downloadSelectionMode),
                        ),
                      ),
                      StudioPressScale(
                        child: FilledButton.tonalIcon(
                          onPressed: book.uuid.isEmpty ? null : _showComments,
                          icon: const Icon(Icons.forum_outlined, size: 18),
                          label: Text(l10n.chapterCommentsComment),
                          style: glassPillStyle(),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 电脑端/横屏（宽 > 高且 ≥640）与漫画详情页完全同构：居中 1220px 画报级布局，
  /// 顶部大封面毛玻璃 Hero 横幅 + 下方自适应高度毛玻璃分卷目录；竖屏维持单列滚动。
  Widget _buildBody(NovelBook book) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final size = MediaQuery.sizeOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (!comicDetailUsesTwoPane(size)) {
      final infoSlivers = _buildInfoSlivers(cs, tt, book);
      final volumeSlivers = _buildVolumeSlivers();
      return RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [...infoSlivers, ...volumeSlivers],
        ),
      );
    }

    final horizontalInset = ((size.width - 1220) / 2).clamp(24.0, 320.0);
    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              horizontalInset,
              6,
              horizontalInset,
              20,
            ),
            sliver: SliverToBoxAdapter(
              child: _buildDesktopHeroCard(cs, tt, book),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              horizontalInset,
              0,
              horizontalInset,
              36,
            ),
            sliver: DecoratedSliver(
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.055)
                    : Colors.white.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.10)
                      : Colors.white.withValues(alpha: 0.88),
                ),
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  ..._buildVolumeSlivers(desktopStyle: true),
                  const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
