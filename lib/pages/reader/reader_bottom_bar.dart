part of '../reader_page.dart';

/// Sliding bottom bar with page slider, chapter navigation, and action buttons.
class _ReaderBottomBar extends StatelessWidget {
  final bool showToolbar;
  final int currentPage;
  final int totalPage;
  final bool hasPrev;
  final bool hasNext;
  final int commentCount;
  final bool isPageMode;
  final bool autoScrollEnabled;
  final bool autoScrollActive;
  final bool showAutoScrollButton;
  final double slideOffset;
  final ColorScheme colorScheme;
  final ValueChanged<int> onPageChanged;
  final VoidCallback onDragStart;
  final VoidCallback onDragEnd;
  final VoidCallback? onPrevChapter;
  final VoidCallback onCatalog;
  final VoidCallback? onToggleAutoScroll;
  final VoidCallback onComments;
  final VoidCallback onSettings;
  final VoidCallback? onNextChapter;

  const _ReaderBottomBar({
    required this.showToolbar,
    required this.currentPage,
    required this.totalPage,
    required this.hasPrev,
    required this.hasNext,
    required this.commentCount,
    required this.isPageMode,
    required this.autoScrollEnabled,
    required this.autoScrollActive,
    required this.showAutoScrollButton,
    required this.slideOffset,
    required this.colorScheme,
    required this.onPageChanged,
    required this.onDragStart,
    required this.onDragEnd,
    this.onPrevChapter,
    required this.onCatalog,
    this.onToggleAutoScroll,
    required this.onComments,
    required this.onSettings,
    this.onNextChapter,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final chrome = ReaderChrome.of(context);
    final isDesktop = AppPlatform.supportsDesktopReaderInput;
    const contentPadding = EdgeInsets.fromLTRB(8, 16, 8, 8);
    final content = Padding(
      padding: contentPadding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Page progress slider with tick marks
          Row(
            children: [
              Text(
                '$currentPage',
                style: TextStyle(
                  color: chrome.onSurfaceMuted,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: LiquidGlassSlider(
                    value: currentPage.toDouble(),
                    min: 1,
                    max: totalPage > 1 ? totalPage.toDouble() : 1,
                    activeColor: colorScheme.primary,
                    inactiveColor: chrome.trackInactive,
                    onChangeStart: (_) => onDragStart(),
                    onChangeEnd: (_) => onDragEnd(),
                    onChanged: totalPage > 1
                        ? (v) => onPageChanged(v.round())
                        : null,
                  ),
                ),
              ),
              Text(
                '$totalPage',
                style: TextStyle(
                  color: chrome.onSurfaceMuted,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          // Action button row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              IconButton(
                icon: Icon(
                  Icons.skip_previous,
                  color: hasPrev ? chrome.onSurface : chrome.onSurfaceFaint,
                ),
                onPressed: onPrevChapter,
                tooltip: l10n.readerPreviousChapter,
              ),
              IconButton(
                icon: _ReaderSvgIcon(
                  AppIcons.catalog,
                  Icons.list,
                  color: chrome.onSurface,
                ),
                onPressed: onCatalog,
                tooltip: l10n.chapterCommentsCatalog,
              ),
              if (showAutoScrollButton)
                IconButton(
                  tooltip: autoScrollEnabled
                      ? (autoScrollActive
                            ? l10n.readerPauseAutoScroll
                            : l10n.readerAutoScrollWillResume)
                      : l10n.readerEnableAutoScroll,
                  icon: _ReaderSvgIcon(
                    AppIcons.autoScroll,
                    autoScrollEnabled
                        ? Icons.pause_circle_filled
                        : Icons.play_circle_outline,
                    color: autoScrollEnabled
                        ? (autoScrollActive
                              ? colorScheme.primary
                              : colorScheme.primary.withValues(alpha: 0.4))
                        : chrome.onSurface,
                  ),
                  onPressed: onToggleAutoScroll,
                ),
              IconButton(
                icon: Badge(
                  isLabelVisible: commentCount > 0,
                  backgroundColor: chrome.onSurface,
                  textColor: chrome.surface,
                  label: Text(
                    '$commentCount',
                    style: const TextStyle(
                      fontSize: 12,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  child: _ReaderSvgIcon(
                    AppIcons.comment,
                    Icons.forum_outlined,
                    color: chrome.onSurface,
                  ),
                ),
                onPressed: onComments,
                tooltip: l10n.chapterCommentsTitle,
              ),
              IconButton(
                icon: _ReaderSvgIcon(
                  AppIcons.settings,
                  Icons.settings,
                  color: chrome.onSurface,
                ),
                onPressed: onSettings,
                tooltip: l10n.readerSettingsTitle,
              ),
              IconButton(
                icon: Icon(
                  Icons.skip_next,
                  color: hasNext ? chrome.onSurface : chrome.onSurfaceFaint,
                ),
                onPressed: onNextChapter,
                tooltip: l10n.chapterCommentsNext,
              ),
            ],
          ),
        ],
      ),
    );

    final Widget shell;
    if (isDesktop) {
      shell = Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              16,
            ),
            child: LiquidGlassContainer(
              borderRadius: AppRadius.xlR,
              sigma: 16,
              enableFeatheredScrim: true,
              tintOpacity: 0.28,
              edgeDarkening: 0.16,
              tint: chrome.bottomBarSurface,
              shadows: AppShadows.md(colorScheme),
              child: SafeArea(top: false, child: content),
            ),
          ),
        ),
      );
    } else {
      shell = SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: LiquidGlassContainer(
            borderRadius: AppRadius.xlR,
            sigma: 16,
            enableFeatheredScrim: true,
            tintOpacity: 0.28,
            edgeDarkening: 0.16,
            tint: chrome.bottomBarSurface,
            shadows: AppShadows.md(colorScheme),
            child: content,
          ),
        ),
      );
    }

    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: IgnorePointer(
        ignoring: !showToolbar,
        child: AnimatedSlide(
          duration: adaptiveDuration(
            context,
            const Duration(milliseconds: 200),
          ),
          curve: adaptiveCurve(context, Curves.easeOutCubic),
          offset: Offset(0, showToolbar ? 0 : slideOffset),
          child: shell,
        ),
      ),
    );
  }
}
