part of '../home_page.dart';

// ── Unified Grid & Ordering Pill ──

/// 与轻小说首页同构的响应式漫画网格配置：手机紧凑 3 列，宽屏按目标宽度自然铺满。
SliverGridDelegate _mangaHomeGridDelegate(double width) {
  final int columns;
  if (width < 640) {
    columns = math.max(
      2,
      (width / (_mangaHomeCardWidth + _mangaHomeCardSpacing)).ceil(),
    );
  } else {
    final targetWidth = width >= 1400
        ? _mangaHomePaneCardWidth
        : _mangaHomePaneCompactCardWidth;
    columns = math.max(
      3,
      (width / (targetWidth + _mangaHomeCardSpacing)).floor(),
    );
  }
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    childAspectRatio: _mangaHomeCardAspectRatio,
    mainAxisSpacing: _mangaHomeCardSpacing,
    crossAxisSpacing: _mangaHomeCardSpacing,
  );
}

class _HomeOrderingPillButton extends StatelessWidget {
  const _HomeOrderingPillButton({
    required this.label,
    required this.selected,
    required this.accentColor,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Material(
      color: selected ? cs.surfaceBright : Colors.transparent,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: Text(
            label,
            style: tt.labelMedium?.copyWith(
              color: selected ? accentColor : cs.onSurfaceVariant,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
