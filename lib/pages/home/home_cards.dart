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

Widget _popularBadge() {
  return Container(
    width: 16,
    height: 16,
    decoration: BoxDecoration(
      color: AppStatusColors.hotAccent.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(AppRadius.xs),
    ),
    child: const Icon(
      Icons.local_fire_department,
      size: 11,
      color: AppStatusColors.hotAccent,
    ),
  );
}

class _MangaCard extends StatelessWidget {
  final Comic comic;
  final double width;
  final String? heroTagBase;
  final VoidCallback onTap;

  const _MangaCard({
    required this.comic,
    required this.width,
    this.heroTagBase,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: width,
        margin: const EdgeInsets.only(right: _mangaHomeCardSpacing),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _hero(
                ComicHeroTags.cover,
                ComicCardSurface(
                  child: _coverWithFade(
                    url: comic.cover,
                    width: width,
                    height: double.infinity,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              comic.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.bodySmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                _popularBadge(),
                const SizedBox(width: 3),
                Text(
                  ComicCard.formatPopular(comic.popular, l10n),
                  style: tt.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
                if (comic.authors.isNotEmpty) ...[
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      comic.authors.map((a) => a.name).join(' / '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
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
}

// ── 通用组件 ──

class _ImagePlaceholder extends StatelessWidget {
  final IconData icon;

  const _ImagePlaceholder({required this.icon});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      color: cs.surfaceContainerHighest,
      child: Center(child: Icon(icon, color: cs.onSurfaceVariant, size: 32)),
    );
  }
}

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
            style: tt.bodySmall?.copyWith(fontWeight: FontWeight.w600),
          )
        : Row(
            children: [
              Expanded(
                child: Text(
                  comic.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodySmall?.copyWith(fontWeight: FontWeight.w600),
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
          const SizedBox(height: 6),
          title,
          const SizedBox(height: 2),
          Row(
            children: [
              _popularBadge(),
              const SizedBox(width: 3),
              Flexible(
                child: Text(
                  formatPopular(comic.popular, l10n),
                  overflow: TextOverflow.ellipsis,
                  style: tt.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ),
              if (comic.datetimeUpdated != null) ...[
                const SizedBox(width: AppSpacing.xs),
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
