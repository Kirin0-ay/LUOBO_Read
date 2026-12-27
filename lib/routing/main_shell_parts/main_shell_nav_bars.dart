part of '../main_shell.dart';

extension _MainShellNavBarsPart on _MainShellState {
  Widget _buildBranchArea(List<String> orderedKeys) {
    return _user.theme.navSwipeEnabled
        ? GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: (details) =>
                _branchContainerKey.currentState?.dragBegin(details),
            onHorizontalDragUpdate: (details) =>
                _branchContainerKey.currentState?.dragUpdate(details),
            onHorizontalDragEnd: (details) {
              _onHorizontalDragEnd(details, orderedKeys);
            },
            onHorizontalDragCancel: () =>
                _branchContainerKey.currentState?.dragCancel(),
            child: widget.navigationShell,
          )
        : widget.navigationShell;
  }

  /// 桌面宽屏左侧编辑部侧栏（navbar.gallery 风格）：
  /// 宽屏（>=1000px）自动展开为 212px 精致侧栏（品牌字标 + 分组眉标 + 高对比实心胶囊选中态 + 悬停微滑）；
  /// 中屏（600-999px）折叠为 82px 紧凑导轨，右侧以 1px 石膏发丝线与内容区清晰区隔。
  Widget _buildSideNavRail({
    required List<String> orderedKeys,
    required int selectedIndex,
    required AppLocalizations l10n,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final expanded = MediaQuery.sizeOf(context).width >= 1000;
    final currentKey = _navKeyToBranchIndex.entries
        .where((e) => e.value == widget.navigationShell.currentIndex)
        .map((e) => e.key)
        .firstOrNull;
    final mainKeys = [
      for (final key in orderedKeys)
        if (key != 'profile') key,
    ];
    final showProfile = orderedKeys.contains('profile');
    return ColoredBox(
      key: const ValueKey('main-side-nav'),
      color: Colors.transparent,
      child: SafeArea(
        child: AnimatedContainer(
          duration: adaptiveDuration(context, const Duration(milliseconds: 220)),
          curve: Curves.easeOutCubic,
          width: expanded ? 212 : 82,
          child: Column(
            crossAxisAlignment: expanded
                ? CrossAxisAlignment.stretch
                : CrossAxisAlignment.center,
            children: [
              if (expanded)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 16, 10),
                  child: Row(
                    children: [
                      SvgPicture.asset(
                        'assets/icons/app_logo.svg',
                        width: 22,
                        height: 22,
                      ),
                      const SizedBox(width: 9),
                      Flexible(
                        child: Text(
                          'LUOBO READ',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tt.labelSmall?.copyWith(
                            fontSize: 13,
                            letterSpacing: 1.4,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface.withValues(alpha: 0.92),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 8),
                  child: SvgPicture.asset(
                    'assets/icons/app_logo.svg',
                    width: 24,
                    height: 24,
                  ),
                ),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.symmetric(
                    horizontal: expanded ? 12 : 0,
                    vertical: expanded ? 4 : AppSpacing.sm,
                  ),
                  child: Column(
                    children: [
                      for (final key in mainKeys)
                        _buildSideNavDestination(
                          key: key,
                          label: _MainShellState._navLabel(l10n, key),
                          selected: key == currentKey,
                          expanded: expanded,
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: expanded ? 18 : 16),
                child: Divider(
                  height: 1,
                  thickness: 1,
                  color: cs.outlineVariant,
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  expanded ? 12 : 0,
                  10,
                  expanded ? 12 : 0,
                  14,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _SideNavItem(
                      key: const ValueKey('side-nav-browse'),
                      iconPath: AppIcons.navBrowseOutline,
                      selectedIconPath: AppIcons.navBrowseFilled,
                      label: l10n.sideNavBrowseLabel,
                      tooltip: l10n.browseHistoryTitle,
                      selected: currentKey == 'browse',
                      expanded: expanded,
                      onTap: () {
                        const branchIndex = 4;
                        FocusManager.instance.primaryFocus?.unfocus();
                        widget.navigationShell.goBranch(
                          branchIndex,
                          initialLocation:
                              branchIndex ==
                              widget.navigationShell.currentIndex,
                        );
                      },
                    ),
                    if (showProfile)
                      _buildSideNavDestination(
                        key: 'profile',
                        label: _MainShellState._navLabel(l10n, 'profile'),
                        selected: currentKey == 'profile',
                        expanded: expanded,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSideNavDestination({
    required String key,
    required String label,
    required bool selected,
    required bool expanded,
  }) {
    final item = _MainShellState._navItemData[key]!;
    return Builder(
      builder: (anchorContext) => _SideNavItem(
        key: ValueKey('side-nav-$key'),
        iconPath: item.iconPath,
        selectedIconPath: item.selectedIconPath,
        label: label,
        selected: selected,
        expanded: expanded,
        showBadge: key == 'profile',
        onTap: () {
          if (key == 'comic' && selected) {
            unawaited(_showComicSourceMenu(anchorContext));
            return;
          }
          final branchIndex = _navKeyToBranchIndex[key];
          if (branchIndex != null) {
            FocusManager.instance.primaryFocus?.unfocus();
            widget.navigationShell.goBranch(
              branchIndex,
              initialLocation:
                  branchIndex == widget.navigationShell.currentIndex,
            );
          }
          unawaited(_user.setLastNavKey(key));
        },
      ),
    );
  }

  Widget _buildClassicNavBar({
    required List<String> orderedKeys,
    required int selectedIndex,
    required AppLocalizations l10n,
    required bool floating,
  }) {
    final cs = Theme.of(context).colorScheme;
    final bar = Material(
      color: floating ? Colors.transparent : cs.surfaceContainer,
      elevation: floating ? 0 : 3,
      shadowColor: AppShadows.floatingTint(),
      child: SafeArea(
        top: false,
        child: NavigationBar(
          selectedIndex: selectedIndex,
          onDestinationSelected: (index) =>
              _goToDestination(orderedKeys, index, resetIfSelected: true),
          backgroundColor: Colors.transparent,
          elevation: 0,
          indicatorColor: cs.primary.withValues(alpha: 0.14),
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? cs.primary : cs.onSurfaceVariant,
            );
          }),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: [
            for (final key in orderedKeys)
              _buildClassicDestination(
                key: key,
                label: _MainShellState._navLabel(l10n, key),
              ),
          ],
        ),
      ),
    );
    if (!floating) return bar;
    return _FloatingBarShell(cs: cs, child: bar);
  }

  NavigationDestination _buildClassicDestination({
    required String key,
    required String label,
  }) {
    final cs = Theme.of(context).colorScheme;
    final item = _MainShellState._navItemData[key]!;
    final Widget icon = AppSvgIcon(item.iconPath, color: cs.onSurfaceVariant);
    final Widget selectedIcon = AppSvgIcon(
      item.selectedIconPath,
      color: cs.primary,
    );
    if (key != 'profile') {
      return NavigationDestination(
        icon: icon,
        selectedIcon: selectedIcon,
        label: label,
      );
    }

    return NavigationDestination(
      icon: _NoticeBadgeIcon(child: icon),
      selectedIcon: _NoticeBadgeIcon(child: selectedIcon),
      label: label,
    );
  }

  Widget _buildCapsuleNavBar({
    required List<String> orderedKeys,
    required int selectedIndex,
    required AppLocalizations l10n,
    required bool showSelectedLabel,
    required bool floating,
  }) {
    return LiquidGlassNavBar(
      selectedIndex: selectedIndex,
      showLabels: showSelectedLabel,
      floating: floating,
      onSelect: (index) =>
          _goToDestination(orderedKeys, index, resetIfSelected: true),
      items: [
        for (final key in orderedKeys)
          LiquidGlassNavItem(
            iconPath: _MainShellState._navItemData[key]!.iconPath,
            selectedIconPath:
                _MainShellState._navItemData[key]!.selectedIconPath,
            label: _MainShellState._navLabel(l10n, key),
            badgeOverlay: key == 'profile'
                ? (child) => _NoticeBadgeIcon(child: child)
                : null,
          ),
      ],
    );
  }
}

class _SideNavItem extends StatefulWidget {
  const _SideNavItem({
    super.key,
    required this.iconPath,
    required this.selectedIconPath,
    required this.label,
    required this.selected,
    required this.onTap,
    this.expanded = false,
    this.tooltip,
    this.showBadge = false,
  });

  final String iconPath;
  final String selectedIconPath;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool expanded;
  final String? tooltip;
  final bool showBadge;

  @override
  State<_SideNavItem> createState() => _SideNavItemState();
}

class _SideNavItemState extends State<_SideNavItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final tt = Theme.of(context).textTheme;
    final iconColor = widget.selected
        ? (widget.expanded ? cs.primary : cs.onPrimary)
        : _hovered
        ? cs.onSurface
        : cs.onSurfaceVariant;
    final Widget iconWidget = AppSvgIcon(
      widget.selected ? widget.selectedIconPath : widget.iconPath,
      size: widget.expanded ? 20 : 22,
      color: iconColor,
    );
    final Widget badgedIcon = widget.showBadge
        ? _NoticeBadgeIcon(child: iconWidget)
        : iconWidget;

    if (widget.expanded) {
      return Tooltip(
        message: widget.tooltip ?? widget.label,
        waitDuration: const Duration(milliseconds: 600),
        child: Semantics(
          selected: widget.selected,
          button: true,
          label: widget.label,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: AppRadius.fullR,
                onTap: widget.onTap,
                splashFactory: NoSplash.splashFactory,
                hoverColor: Colors.transparent,
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  onEnter: (_) => setState(() => _hovered = true),
                  onExit: (_) => setState(() => _hovered = false),
                  child: AnimatedContainer(
                    duration: adaptiveDuration(
                      context,
                      const Duration(milliseconds: 180),
                    ),
                    curve: Curves.easeOutCubic,
                    height: 42,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: widget.selected
                          ? (isDark
                              ? const Color(0xFF1B1E27)
                              : cs.surfaceBright)
                          : _hovered
                          ? (isDark
                              ? Colors.white.withValues(alpha: 0.05)
                              : Colors.black.withValues(alpha: 0.04))
                          : Colors.transparent,
                      borderRadius: AppRadius.smR,
                      boxShadow: widget.selected && !isDark
                          ? AppShadows.sm(cs)
                          : const [],
                    ),
                    child: Row(
                      children: [
                        AnimatedContainer(
                          duration: adaptiveDuration(
                            context,
                            const Duration(milliseconds: 160),
                          ),
                          width: 3,
                          height: widget.selected ? 16 : 0,
                          margin: const EdgeInsets.only(right: 10),
                          decoration: BoxDecoration(
                            color: cs.primary,
                            borderRadius: AppRadius.fullR,
                          ),
                        ),
                        AnimatedScale(
                          scale: (_hovered || widget.selected) &&
                                  !prefersReducedMotion(context)
                              ? 1.08
                              : 1.0,
                          duration: adaptiveDuration(
                            context,
                            const Duration(milliseconds: 180),
                          ),
                          curve: Curves.easeOutBack,
                          child: badgedIcon,
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: AnimatedSlide(
                            offset: _hovered && !prefersReducedMotion(context)
                                ? const Offset(0.02, 0)
                                : Offset.zero,
                            duration: adaptiveDuration(
                              context,
                              const Duration(milliseconds: 180),
                            ),
                            curve: Curves.easeOutCubic,
                            child: Text(
                              widget.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tt.labelLarge?.copyWith(
                                fontSize: 13.5,
                                fontWeight: widget.selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: widget.selected
                                    ? cs.onSurface
                                    : _hovered
                                    ? cs.onSurface
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Tooltip(
      message: widget.tooltip ?? widget.label,
      waitDuration: const Duration(milliseconds: 500),
      child: Semantics(
        selected: widget.selected,
        button: true,
        label: widget.label,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: AppRadius.mdR,
            onTap: widget.onTap,
            splashFactory: NoSplash.splashFactory,
            hoverColor: Colors.transparent,
            focusColor: cs.primary.withValues(alpha: 0.12),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.xs,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedContainer(
                      duration: adaptiveDuration(
                        context,
                        const Duration(milliseconds: 180),
                      ),
                      curve: Curves.easeOutCubic,
                      width: 54,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: widget.selected
                            ? cs.primary
                            : _hovered
                            ? cs.onSurface.withValues(alpha: 0.06)
                            : Colors.transparent,
                        borderRadius: AppRadius.fullR,
                        boxShadow: widget.selected
                            ? AppShadows.sm(cs)
                            : const [],
                      ),
                      child: badgedIcon,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: tt.labelMedium?.copyWith(
                        fontSize: 12,
                        height: 1.2,
                        fontWeight: widget.selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: widget.selected
                            ? cs.onSurface
                            : _hovered
                            ? cs.onSurface
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 悬浮底栏外壳（Liquid Glass Layer 4 清透浮岛胶囊）：
/// 低雾度清透玻璃 + 顶部受光高光描边（0.24 -> 0.08 -> 0.04）+ 自上而下暗色羽化渐变，
/// 在安全区内四周留边悬浮于页面内容之上。
class _FloatingBarShell extends StatelessWidget {
  const _FloatingBarShell({required this.cs, required this.child});

  final ColorScheme cs;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = cs.brightness == Brightness.dark;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.sm,
        ),
        child: LiquidGlassContainer(
          borderRadius: AppRadius.fullR,
          sigma: 16,
          enableFeatheredScrim: true,
          tintOpacity: 0.24,
          edgeDarkening: 0.14,
          tint: isDark
              ? Colors.white.withValues(alpha: LiquidGlassTokens.secondaryGlassRest)
              : Colors.white.withValues(alpha: 0.68),
          shadows: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.10),
              blurRadius: 22,
              offset: const Offset(0, 8),
            ),
          ],
          child: child,
        ),
      ),
    );
  }
}
