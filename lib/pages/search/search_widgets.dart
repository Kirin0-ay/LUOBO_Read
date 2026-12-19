part of '../search_page.dart';

/// 漫画结果网格，搜索页搜索结果与随机推荐共用。
class _ComicGrid extends StatelessWidget {
  final List<Comic> comics;
  final double hp;
  final double cardExtent;
  final bool loadingMore;
  final String scope;
  final void Function(Comic comic, String heroTagBase) onOpen;

  const _ComicGrid({
    required this.comics,
    required this.hp,
    required this.cardExtent,
    required this.loadingMore,
    required this.scope,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(hp, 8, hp, 0),
      sliver: SliverGrid(
        delegate: SliverChildBuilderDelegate((_, i) {
          if (i >= comics.length) {
            return const ComicCardSkeleton();
          }
          final comic = comics[i];
          final heroTagBase = ComicHeroTags.base(
            scope: scope,
            pathWord: comic.pathWord,
            index: i,
          );
          return _KeyboardComicCard(
            comic: comic,
            heroTagBase: heroTagBase,
            onTap: () => onOpen(comic, heroTagBase),
          );
        }, childCount: comics.length + (loadingMore ? 6 : 0)),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: cardExtent,
          childAspectRatio: 0.55,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
        ),
      ),
    );
  }
}

/// 可用键盘聚焦的漫画卡片：方向键切换、Enter/空格打开，聚焦时描边提示。
class _KeyboardComicCard extends StatefulWidget {
  const _KeyboardComicCard({
    required this.comic,
    required this.heroTagBase,
    required this.onTap,
  });

  final Comic comic;
  final String heroTagBase;
  final VoidCallback onTap;

  @override
  State<_KeyboardComicCard> createState() => _KeyboardComicCardState();
}

class _KeyboardComicCardState extends State<_KeyboardComicCard> {
  bool _focused = false;

  void _onFocusChange(bool focused) {
    if (!focused) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return FocusableActionDetector(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap();
            return null;
          },
        ),
      },
      onFocusChange: _onFocusChange,
      onShowFocusHighlight: (value) {
        if (_focused == value) return;
        setState(() => _focused = value);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          borderRadius: AppRadius.lgR,
          border: Border.all(
            color: _focused ? cs.primary : Colors.transparent,
            width: 2,
          ),
          boxShadow: _focused
              ? [
                  BoxShadow(
                    color: cs.primary.withValues(alpha: 0.14),
                    blurRadius: 10,
                  ),
                ]
              : null,
        ),
        child: ComicCard(
          comic: widget.comic,
          heroTagBase: widget.heroTagBase,
          onTap: widget.onTap,
        ),
      ),
    );
  }
}
