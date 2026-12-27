part of '../local_comics_page.dart';

class _LocalChapterCard extends StatelessWidget {
  final DownloadedChapterSummary summary;
  final bool selected;
  final bool isLastRead;
  final bool isLocateHighlighted;
  final bool isRead;
  final bool selectionMode;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback? onRetry;

  const _LocalChapterCard({
    required this.summary,
    required this.selected,
    required this.isLastRead,
    this.isLocateHighlighted = false,
    required this.isRead,
    required this.selectionMode,
    required this.onTap,
    required this.onLongPress,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final bool glassSelected = selected || isLastRead;
    final Color? glassTint;
    final Color? highlightBorder;
    final Color foreground;
    final Color subtitleColor;

    if (selected) {
      glassTint = cs.primary;
      highlightBorder = cs.primary;
      foreground = cs.primary;
      subtitleColor = cs.primary.withValues(alpha: 0.84);
    } else if (isLastRead) {
      glassTint = cs.primary;
      highlightBorder = isLocateHighlighted
          ? cs.primary
          : cs.primary.withValues(alpha: 0.62);
      foreground = cs.primary;
      subtitleColor = cs.primary.withValues(alpha: 0.80);
    } else if (isRead) {
      glassTint = null;
      highlightBorder = isLocateHighlighted ? cs.primary : null;
      foreground = cs.onSurface.withValues(alpha: isDark ? 0.56 : 0.52);
      subtitleColor = cs.onSurfaceVariant.withValues(alpha: 0.50);
    } else {
      glassTint = null;
      highlightBorder = isLocateHighlighted ? cs.primary : null;
      foreground = cs.onSurface;
      subtitleColor = cs.onSurfaceVariant;
    }

    final isPartial = summary.isPartial;
    final statusText = '${summary.pageCount}P';
    final partialText = isPartial
        ? l10n.downloadChapterPartialFailed(summary.failedIndices.length)
        : null;
    final subtitle = partialText != null
        ? '$statusText · $partialText'
        : statusText;

    return Stack(
      children: [
        Positioned.fill(
          child: LiquidGlassButton(
            onPressed: onTap,
            onLongPress: onLongPress,
            selected: glassSelected,
            prominent: selected,
            tint: glassTint,
            foregroundColor: foreground,
            highlightBorderColor: highlightBorder,
            padding: EdgeInsets.zero,
            radius: 16,
            pressedScale: 1.06,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      summary.chapterName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: tt.bodySmall?.copyWith(
                        color: foreground,
                        fontWeight: isLastRead || selected
                            ? FontWeight.bold
                            : FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.labelSmall?.copyWith(
                        color: isPartial ? cs.error : subtitleColor,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (selectionMode)
          Positioned(
            top: 6,
            right: 6,
            child: IgnorePointer(
              child: Icon(
                selected ? Icons.check_circle : Icons.radio_button_unchecked,
                size: 18,
                color: selected ? cs.primary : cs.onSurfaceVariant,
              ),
            ),
          ),
        if (isPartial && !selectionMode && onRetry != null)
          Positioned(
            top: 4,
            left: 4,
            child: InkWell(
              onTap: onRetry,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: cs.errorContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.refresh,
                  size: 14,
                  color: cs.onErrorContainer,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
