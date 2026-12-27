part of '../comic_detail_page.dart';

/// 章节卡片内容高度 = 内边距 12 + 标题行高 16s + 间距 2 + 副标题行高 ~17.5s，
/// 实测约 15.5 + 33.5s（s 为文字缩放），再加安全余量取 18 + 33.5s。
/// 网格 mainAxisExtent 固定 52 时 s≈1.14 起即纵向溢出，
/// 故按缩放推导卡片高度，最低保持 52。
double chapterTileExtent(double textScale) {
  final extent = 18 + 33.5 * textScale;
  return extent > 52 ? extent : 52;
}

/// 详情页是否启用横屏左右分栏：宽 > 高（横屏/宽窗口）且宽度 ≥640。
/// 竖屏（包括平板竖持）维持单列滚动布局。
bool comicDetailUsesTwoPane(Size size) =>
    size.width > size.height && size.width >= 640;

/// 分栏布局左侧信息栏宽度：约为窗口 36%，夹在 300~420 之间，
/// 保证按钮和 chips 不会过窄也不会被拉满整行。
double comicDetailInfoPaneWidth(Size size) =>
    (size.width * 0.36).clamp(300.0, 420.0);

/// 详情页章节卡片：标题 + 可选状态副标题的紧凑卡片。
/// 在网格中使用时必须以 [chapterTileExtent] 的返回值作为 mainAxisExtent，
/// 否则大字号/高显示缩放下内容会纵向溢出。
class ChapterCard extends StatefulWidget {
  final String name;
  final String? subtitle;
  final bool isSelected;
  final bool isLastRead;
  final bool isLocateHighlighted;
  final bool isRead;
  final bool isDownloaded;
  final bool desktopStyle;
  final double? progressRatio;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const ChapterCard({
    super.key,
    required this.name,
    this.subtitle,
    required this.isSelected,
    required this.isLastRead,
    this.isLocateHighlighted = false,
    required this.isRead,
    required this.isDownloaded,
    this.desktopStyle = false,
    required this.onTap,
    this.onLongPress,
    this.progressRatio,
  });

  @override
  State<ChapterCard> createState() => _ChapterCardState();
}

class _ChapterCardState extends State<ChapterCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final isDark = theme.brightness == Brightness.dark;
    final hovered = _hovered && !widget.isSelected;

    final Color foregroundColor;
    final Color subtitleColor;
    final bool glassSelected = widget.isSelected || widget.isLastRead;
    final Color? glassTint;
    final Color? highlightBorder;

    if (widget.isSelected) {
      glassTint = cs.primary;
      highlightBorder = cs.primary;
      foregroundColor = cs.primary;
      subtitleColor = cs.primary.withValues(alpha: 0.84);
    } else if (widget.isLastRead) {
      glassTint = cs.primary;
      highlightBorder = widget.isLocateHighlighted
          ? cs.primary
          : cs.primary.withValues(alpha: 0.62);
      foregroundColor = cs.primary;
      subtitleColor = cs.primary.withValues(alpha: 0.80);
    } else if (widget.isRead) {
      glassTint = null;
      highlightBorder = widget.isLocateHighlighted ? cs.primary : null;
      foregroundColor = cs.onSurface.withValues(alpha: isDark ? 0.56 : 0.52);
      subtitleColor = cs.onSurfaceVariant.withValues(alpha: 0.50);
    } else {
      glassTint = null;
      highlightBorder = widget.isLocateHighlighted ? cs.primary : null;
      foregroundColor = cs.onSurface;
      subtitleColor = cs.onSurfaceVariant;
    }

    final innerContent = SizedBox.expand(
      child: Stack(
        children: [
          widget.desktopStyle
              ? Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tt.bodyMedium?.copyWith(
                                fontSize: 14.5,
                                color: foregroundColor,
                                fontWeight:
                                    widget.isLastRead || widget.isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                              ),
                            ),
                            if (widget.subtitle case final subtitle?) ...[
                              const SizedBox(height: 5),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.layers_outlined,
                                    size: 13,
                                    color: subtitleColor.withValues(alpha: 0.8),
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: tt.labelSmall?.copyWith(
                                        color: subtitleColor,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      AnimatedOpacity(
                        duration: adaptiveDuration(
                          context,
                          const Duration(milliseconds: 160),
                        ),
                        opacity: hovered || widget.isLastRead ? 0.9 : 0.28,
                        child: Icon(
                          widget.isLastRead
                              ? Icons.play_circle_fill_rounded
                              : Icons.chevron_right_rounded,
                          size: widget.isLastRead ? 20 : 18,
                          color: hovered || widget.isLastRead
                              ? cs.primary
                              : subtitleColor,
                        ),
                      ),
                    ],
                  ),
                )
              : Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: tt.bodySmall?.copyWith(
                            color: foregroundColor,
                            fontWeight: widget.isLastRead || widget.isSelected
                                ? FontWeight.bold
                                : FontWeight.w500,
                          ),
                        ),
                        if (widget.subtitle case final subtitle?) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: tt.labelSmall?.copyWith(
                              color: subtitleColor,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
          if (widget.isDownloaded)
            const Positioned(top: 4, right: 4, child: _DownloadedBadge()),
          if (widget.progressRatio != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(14),
                ),
                child: LinearProgressIndicator(
                  minHeight: 3,
                  value: widget.progressRatio,
                ),
              ),
            ),
        ],
      ),
    );

    final button = LiquidGlassButton(
      onPressed: widget.onTap,
      onLongPress: widget.onLongPress,
      selected: glassSelected,
      prominent: widget.isSelected,
      tint: glassTint,
      foregroundColor: foregroundColor,
      highlightBorderColor: highlightBorder,
      padding: EdgeInsets.zero,
      radius: 16,
      pressedScale: widget.desktopStyle ? 1.03 : 1.06,
      child: innerContent,
    );

    if (!widget.desktopStyle) {
      return button;
    }
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: button,
    );
  }
}

class _DownloadedBadge extends StatelessWidget {
  const _DownloadedBadge();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(color: Colors.green, shape: BoxShape.circle),
      child: Padding(
        padding: EdgeInsets.all(2),
        child: Icon(Icons.check, size: 12, color: Colors.white),
      ),
    );
  }
}
