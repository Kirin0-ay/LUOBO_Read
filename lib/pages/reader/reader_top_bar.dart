part of '../reader_page.dart';

class _ReaderSvgIcon extends StatelessWidget {
  const _ReaderSvgIcon(this.assetPath, this.iconData, {required this.color});

  final String assetPath;
  final IconData iconData;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        AppSvgIcon(assetPath, size: 24, color: color),
        IgnorePointer(
          child: ExcludeSemantics(
            child: Opacity(
              opacity: 0,
              child: Icon(iconData, size: 24, color: color),
            ),
          ),
        ),
      ],
    );
  }
}

/// Sliding top bar with back button and chapter title.
class _ReaderTopBar extends StatelessWidget {
  final bool showToolbar;
  final String chapterName;
  final double slideOffset;
  final VoidCallback onBack;
  final bool isBookmarked;
  final VoidCallback? onToggleBookmark;
  final bool isRefreshing;
  final VoidCallback? onRefresh;
  final VoidCallback? onEditTapRegions;

  const _ReaderTopBar({
    required this.showToolbar,
    required this.chapterName,
    required this.slideOffset,
    required this.onBack,
    this.isBookmarked = false,
    this.onToggleBookmark,
    this.isRefreshing = false,
    this.onRefresh,
    this.onEditTapRegions,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Positioned(
      top: 0,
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
          offset: Offset(0, showToolbar ? 0 : -slideOffset),
          child: ClipRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: ColoredBox(
                color: ReaderChrome.surface.withValues(alpha: 0.88),
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: ReaderChrome.onSurface.withValues(alpha: 0.08),
                        width: 0.5,
                      ),
                    ),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            icon: const _ReaderSvgIcon(
                              AppIcons.back,
                              Icons.arrow_back,
                              color: ReaderChrome.onSurface,
                            ),
                            tooltip: MaterialLocalizations.of(
                              context,
                            ).backButtonTooltip,
                            onPressed: onBack,
                          ),
                          Expanded(
                            child: Text(
                              chapterName,
                              style: const TextStyle(
                                color: ReaderChrome.onSurface,
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (onEditTapRegions != null)
                            IconButton(
                              icon: const _ReaderSvgIcon(
                                AppIcons.tapZone,
                                Icons.touch_app_outlined,
                                color: ReaderChrome.onSurface,
                              ),
                              tooltip: AppLocalizations.of(
                                context,
                              )!.readerTapRegionsTitle,
                              onPressed: onEditTapRegions,
                            ),
                          if (onRefresh != null)
                            IconButton(
                              icon: isRefreshing
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: ReaderChrome.onSurface,
                                      ),
                                    )
                                  : const _ReaderSvgIcon(
                                      AppIcons.refresh,
                                      Icons.refresh,
                                      color: ReaderChrome.onSurface,
                                    ),
                              tooltip: AppLocalizations.of(
                                context,
                              )!.readerRefresh,
                              onPressed: isRefreshing ? null : onRefresh,
                            ),
                          if (onToggleBookmark != null)
                            IconButton(
                              icon: _ReaderSvgIcon(
                                isBookmarked
                                    ? AppIcons.bookmarkFilled
                                    : AppIcons.bookmarkOutline,
                                isBookmarked
                                    ? Icons.bookmark
                                    : Icons.bookmark_border,
                                color: isBookmarked
                                    ? cs.primary
                                    : ReaderChrome.onSurface,
                              ),
                              tooltip: isBookmarked
                                  ? AppLocalizations.of(context)!.bookmarkRemove
                                  : AppLocalizations.of(context)!.bookmarkAdd,
                              onPressed: onToggleBookmark,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
