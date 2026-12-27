part of '../home_page.dart';

Widget _coverWithFade({
  required String url,
  double? width,
  required double height,
}) {
  return Stack(
    fit: StackFit.expand,
    children: [
      CoverBrightnessFilter(
        child: CoverImage(url: url, width: width, height: height),
      ),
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
  );
}

// ── 通用组件 ──

/// 漫画网格卡片，多页面复用
class ComicCard extends StatelessWidget {
  final Comic comic;
  final String? heroTagBase;
  final int? rank;
  final VoidCallback onTap;
  final String? titleSuffix;
  final String? topRightBadge;
  final String? bottomRightBadge;
  const ComicCard({
    super.key,
    required this.comic,
    this.heroTagBase,
    this.rank,
    required this.onTap,
    this.titleSuffix,
    this.topRightBadge,
    this.bottomRightBadge,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final suffix = titleSuffix;
    final title = suffix == null || suffix.isEmpty
        ? Text(
            comic.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tt.bodyMedium?.copyWith(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              height: 1.25,
              letterSpacing: -0.1,
            ),
          )
        : Row(
            children: [
              Expanded(
                child: Text(
                  comic.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodyMedium?.copyWith(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    height: 1.25,
                    letterSpacing: -0.1,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Text(
                suffix,
                maxLines: 1,
                style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          );

    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                _hero(
                  ComicHeroTags.cover,
                  ComicCardSurface(
                    child: _coverWithFade(
                      url: comic.cover,
                      height: double.infinity,
                    ),
                  ),
                ),
                if (rank != null)
                  Positioned(left: 6, top: 6, child: _RankBadge(rank: rank!)),
                if (topRightBadge != null && topRightBadge!.isNotEmpty)
                  Positioned(
                    right: 6,
                    top: 6,
                    child: _ComicCardBadge(
                      text: topRightBadge!,
                      background: cs.errorContainer,
                      foreground: cs.onErrorContainer,
                    ),
                  ),
                if (bottomRightBadge != null && bottomRightBadge!.isNotEmpty)
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: _ComicCardBadge(
                      text: bottomRightBadge!,
                      background: cs.secondaryContainer,
                      foreground: cs.onSecondaryContainer,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          title,
          const SizedBox(height: 3),
          Row(
            children: [
              if (comic.popular > 0) ...[
                Flexible(
                  child: Text(
                    formatPopular(comic.popular, l10n),
                    overflow: TextOverflow.ellipsis,
                    style: tt.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontSize: 12,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ] else if (comic.themes.isNotEmpty || comic.authors.isNotEmpty) ...[
                Flexible(
                  child: Text(
                    comic.themes.isNotEmpty
                        ? comic.themes.first.name
                        : comic.authors.first.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
              if (comic.datetimeUpdated != null) ...[
                if (comic.popular > 0 ||
                    comic.themes.isNotEmpty ||
                    comic.authors.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: Text(
                      '·',
                      style: tt.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                        fontSize: 12,
                      ),
                    ),
                  ),
                Text(
                  TimeFormat.relativeOf(comic.datetimeUpdated!, l10n),
                  style: tt.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _hero(String Function(String base) tagOf, Widget child) {
    final base = heroTagBase;
    if (base == null) return child;
    return AppHero(
      tag: tagOf(base),
      createRectTween: ComicHeroTags.createRectTween,
      placeholderBuilder: _buildHeroPlaceholder,
      child: child,
    );
  }

  Widget _buildHeroPlaceholder(
    BuildContext context,
    Size heroSize,
    Widget child,
  ) {
    return SizedBox(width: heroSize.width, height: heroSize.height);
  }

  static String formatPopular(int n, AppLocalizations l10n) {
    if (n >= 100000000) {
      return l10n.hundredMillionUnit((n / 100000000).toStringAsFixed(1));
    }
    if (n >= 10000) {
      return l10n.tenThousandUnit((n / 10000).toStringAsFixed(1));
    }
    return n.toString();
  }
}

class _RankBadge extends StatelessWidget {
  const _RankBadge({required this.rank});

  final int rank;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isTop3 = rank <= 3;
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isTop3
            ? cs.primary
            : const Color(0xCC0D0E12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '#$rank',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _ComicCardBadge extends StatelessWidget {
  const _ComicCardBadge({
    required this.text,
    required this.background,
    required this.foreground,
  });

  final String text;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: AppRadius.fullR,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          text,
          maxLines: 1,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: foreground,
            fontWeight: FontWeight.w600,
            fontSize: 10,
          ),
        ),
      ),
    );
  }
}
