import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/novel.dart';
import '../models/novel_reading_progress.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/cover_brightness_filter.dart';
import '../utils/time_format.dart';
import 'app_hero.dart';
import 'comic_card_surface.dart';
import 'cover_image.dart';
import 'cover_placeholder.dart';
import 'cover_selection_badge.dart';
import 'novel_hero_tags.dart';

/// The same cover treatment as manga cards, without rewriting CDN URLs.
class NovelCover extends StatelessWidget {
  const NovelCover({
    super.key,
    required this.url,
    this.localPath,
    this.localCacheWidth,
    this.withSurface = true,
    this.withBottomFade = true,
  });

  final String url;

  /// 非 null 表示明确的本地来源；空路径或坏文件只显示占位，不回退联网。
  final String? localPath;
  final int? localCacheWidth;
  final bool withSurface;
  final bool withBottomFade;

  @override
  Widget build(BuildContext context) {
    final local = localPath;
    final Widget image;
    if (local != null) {
      image = local.isEmpty
          ? const CoverPlaceholder()
          : Image.file(
              File(local),
              width: double.infinity,
              height: double.infinity,
              fit: BoxFit.cover,
              cacheWidth: localCacheWidth,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => const CoverPlaceholder.error(),
            );
    } else {
      image = url.isEmpty
          ? const CoverPlaceholder()
          : CoverImage(
              url: url,
              width: double.infinity,
              height: double.infinity,
            );
    }
    final filtered = CoverBrightnessFilter(child: image);
    final Widget cover = withBottomFade
        ? Stack(
            fit: StackFit.expand,
            children: [
              filtered,
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.72, 1.0],
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.16),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          )
        : filtered;
    return withSurface
        ? ComicCardSurface(child: cover)
        : ClipRRect(borderRadius: AppRadius.smR, child: cover);
  }
}

/// The cover grid used by online and imported novel shelves.
SliverGridDelegate novelBookshelfGridDelegate(double extent) =>
    SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: extent,
      childAspectRatio: 0.55,
      mainAxisSpacing: AppSpacing.md,
      crossAxisSpacing: AppSpacing.md,
    );

class NovelBookCard extends StatelessWidget {
  const NovelBookCard({
    super.key,
    required this.book,
    required this.onTap,
    this.subtitle,
    this.onLongPress,
    this.heroTagBase,
    this.cover,
    this.selected,
    this.rank,
    this.footerText,
    this.footerLabel,
    this.reserveSubtitleLine = false,
    this.reserveFooterLine = false,
  });

  final NovelBook book;
  final VoidCallback? onTap;
  final Widget? cover;
  final String? subtitle;
  final VoidCallback? onLongPress;

  /// Null outside selection mode; otherwise show the state on the cover.
  final bool? selected;

  /// Optional top-left ranking badge (matches manga home ranking style).
  final int? rank;
  final String? footerText;
  final String? footerLabel;

  /// Align optional metadata across a grid without adding placeholder labels.
  final bool reserveSubtitleLine;
  final bool reserveFooterLine;

  /// 非 null 时封面参与进详情页的 Hero 动画。
  final String? heroTagBase;

  Widget _buildHero(Widget child) {
    final base = heroTagBase;
    if (base == null) return child;
    return AppHero(
      tag: NovelHeroTags.cover(base),
      createRectTween: NovelHeroTags.createRectTween,
      placeholderBuilder: (_, heroSize, _) =>
          SizedBox(width: heroSize.width, height: heroSize.height),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final metaStyle = AppTypography.meta(
      theme.textTheme,
    )?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final titleStyle = theme.textTheme.bodySmall?.copyWith(
      fontWeight: FontWeight.w600,
    );
    final alignLines = reserveSubtitleLine || reserveFooterLine;
    final metaStrut = alignLines && metaStyle != null
        ? StrutStyle.fromTextStyle(metaStyle, forceStrutHeight: true)
        : null;
    final titleStrut = alignLines && titleStyle != null
        ? StrutStyle.fromTextStyle(titleStyle, forceStrutHeight: true)
        : null;
    final blankMetaLine = ExcludeSemantics(
      child: Text(' ', maxLines: 1, style: metaStyle, strutStyle: metaStrut),
    );
    final meta =
        subtitle ?? book.authors.map((author) => author.name).join(' / ');
    final coverWidget = _buildHero(cover ?? NovelCover(url: book.cover));
    final selection = selected;
    final badgeRank = rank;
    final Widget coverBox = (selection == null && badgeRank == null)
        ? coverWidget
        : Stack(
            fit: StackFit.expand,
            children: [
              coverWidget,
              if (badgeRank != null)
                Positioned(
                  left: 6,
                  top: 6,
                  child: _NovelRankBadge(rank: badgeRank),
                ),
              if (selection != null)
                PositionedDirectional(
                  top: AppSpacing.sm,
                  end: AppSpacing.sm,
                  child: CoverSelectionBadge(selected: selection),
                ),
            ],
          );

    final card = InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: AppRadius.lgR,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: coverBox),
          const SizedBox(height: 6),
          Text(
            book.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
            strutStyle: titleStrut,
          ),
          const SizedBox(height: 2),
          if (meta.isNotEmpty || book.datetimeUpdated.isNotEmpty)
            Row(
              children: [
                if (meta.isNotEmpty)
                  Expanded(
                    child: Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: metaStyle,
                      strutStyle: metaStrut,
                    ),
                  ),
                if (meta.isNotEmpty && book.datetimeUpdated.isNotEmpty)
                  const SizedBox(width: AppSpacing.xs),
                if (book.datetimeUpdated.isNotEmpty)
                  Text(
                    TimeFormat.relativeOf(book.datetimeUpdated, l10n),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: metaStyle,
                    strutStyle: metaStrut,
                  ),
              ],
            )
          else if (reserveSubtitleLine)
            blankMetaLine,
          if (footerText case final text?)
            Tooltip(
              message: footerLabel ?? text,
              triggerMode: TooltipTriggerMode.manual,
              excludeFromSemantics: true,
              child: Text(
                text,
                semanticsLabel: footerLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: metaStyle,
                strutStyle: metaStrut,
              ),
            )
          else if (reserveFooterLine)
            blankMetaLine,
        ],
      ),
    );
    return selection == null
        ? card
        : Semantics(selected: selection, child: card);
  }
}

class _NovelRankBadge extends StatelessWidget {
  const _NovelRankBadge({required this.rank});

  final int rank;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final gradientColors = switch (rank) {
      1 => const [Color(0xFFFFE27A), Color(0xFFF5B942)],
      2 => const [Color(0xFFF1F5F9), Color(0xFFC4CFDD)],
      3 => const [Color(0xFFF7C6A3), Color(0xFFD98A5C)],
      _ => null,
    };
    final foreground = switch (rank) {
      1 => const Color(0xFF5A3B00),
      2 => const Color(0xFF334155),
      3 => const Color(0xFF5A2E0D),
      _ => cs.onSurfaceVariant,
    };
    return Container(
      width: 26,
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: gradientColors == null ? cs.surfaceContainerHigh : null,
        gradient: gradientColors == null
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: gradientColors,
              ),
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.85),
          width: 1.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: Text(
        '$rank',
        style: TextStyle(
          color: foreground,
          fontSize: rank >= 100 ? 10 : 12,
          fontWeight: FontWeight.w800,
          height: 1,
        ),
      ),
    );
  }
}

/// A compact, responsive card which always resumes from local progress.
class NovelProgressCard extends StatelessWidget {
  const NovelProgressCard({
    super.key,
    required this.progress,
    required this.onRead,
    this.onDetails,
    this.onRemove,
  });

  final NovelReadingProgress progress;
  final VoidCallback onRead;
  final VoidCallback? onDetails;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final location = [
      progress.volumeName,
      progress.chapterName,
    ].where((part) => part.isNotEmpty).join(' · ');
    return ComicCardSurface(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 66,
              height: 90,
              child: NovelCover(url: progress.cover),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    progress.name.isEmpty ? progress.pathWord : progress.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  if (location.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      location,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.meta(
                        theme.textTheme,
                      )?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: onRead,
                        icon: const Icon(
                          Icons.menu_book_rounded,
                          size: AppIconSize.md,
                        ),
                        label: Text(l10n.novelContinueReading),
                      ),
                      if (onDetails != null)
                        IconButton(
                          tooltip: l10n.novelBookDetails,
                          onPressed: onDetails,
                          icon: const Icon(Icons.info_outline),
                        ),
                      if (onRemove != null)
                        IconButton(
                          tooltip: l10n.novelRemoveHistory,
                          onPressed: onRemove,
                          icon: const Icon(Icons.delete_outline),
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
}

class NovelEmptyView extends StatelessWidget {
  const NovelEmptyView({
    super.key,
    required this.message,
    this.icon = Icons.menu_book_outlined,
    this.action,
  });

  final String message;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.xxl),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: AppIconSize.empty,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: AppSpacing.lg),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Responsive cover grid matching the manga home pane density across mobile
/// and wide desktop screens.
SliverGridDelegate novelGridDelegate(BuildContext context, double width) {
  const spacing = AppSpacing.md;
  final int columns;
  if (width < 640) {
    columns = math.max(2, (width / (112.0 + spacing)).ceil());
  } else {
    final targetWidth = width >= 1400 ? 150.0 : 120.0;
    columns = math.max(3, (width / (targetWidth + spacing)).floor());
  }
  final coverWidth = math.max(
    1.0,
    (width - spacing * (columns - 1)) / columns,
  );
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    crossAxisSpacing: spacing,
    mainAxisSpacing: AppSpacing.md,
    mainAxisExtent:
        coverWidth * 1.42 + MediaQuery.textScalerOf(context).scale(46),
  );
}
