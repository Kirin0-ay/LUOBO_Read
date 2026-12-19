import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_nav_bar/google_nav_bar.dart';

import '../l10n/app_localizations.dart';
import '../models/user_manager.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_shadows.dart';
import '../theme/app_spacing.dart';
import '../theme/app_status_colors.dart';
import '../utils/adaptive_motion.dart';
import '../utils/app_update.dart';
import '../utils/dialog_width.dart';
import '../utils/remote_notice_service.dart';
import '../utils/settings_rebuild_guard.dart';
import '../utils/toast.dart';
import '../widgets/nav_bar_inset.dart';
import 'branch_activation.dart';

part 'main_shell_parts/main_shell_badges.dart';
part 'main_shell_parts/main_shell_bottom_inset.dart';
part 'main_shell_parts/main_shell_branch_container.dart';

// Navigation key → branch index mapping.
// The branch order in StatefulShellRoute must match this.
const _navKeyToBranchIndex = {
  'comic': 0,
  'bookshelf': 1,
  'profile': 2,
  'novel': 3,
  'browse': 4,
};

List<String> _visibleNavKeys(UserManager user) {
  final showNovel = user.showNovel;
  final keys = user.navOrder
      .where(
        (key) =>
            _navKeyToBranchIndex.containsKey(key) &&
            (key != 'novel' || showNovel),
      )
      .toList();
  return keys.isEmpty ? const [UserManager.defaultNavKey] : keys;
}

/// 底部导航分支容器的 GlobalKey：MainShell 通过它把拖动手势转发给容器做跟手滑动。
final _branchContainerKey = GlobalKey<_AnimatedBranchContainerState>();

/// Keeps every StatefulShellRoute branch alive while animating branch changes.
Widget buildMainShellNavigatorContainer(
  BuildContext context,
  StatefulNavigationShell navigationShell,
  List<Widget> children,
) {
  return _AnimatedBranchContainer(
    key: _branchContainerKey,
    currentIndex: navigationShell.currentIndex,
    children: children,
  );
}

/// Shell widget that wraps the bottom navigation bar around the
/// [StatefulNavigationShell] provided by GoRouter's [StatefulShellRoute].
class MainShell extends StatefulWidget {
  final StatefulNavigationShell navigationShell;

  const MainShell({super.key, required this.navigationShell});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell>
    with SettingsRebuildGuard<MainShell> {
  /// 首次返回后允许「再按一次退出」的窗口期。
  static const _backExitWindow = Duration(seconds: 2);

  final _user = UserManager();

  /// 底栏实际占用高度（含安全区与悬浮留白），用于把页面 FAB 顶到底栏上方。
  final _navBarHeight = ValueNotifier<double>(0);

  bool _didCheckDisclaimer = false;
  bool _didCheckRemoteNotice = false;
  DateTime? _lastBackAttemptAt;

  @override
  void initState() {
    super.initState();
    _user.addListener(handleSettingsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _runStartupFlow();
    });
  }

  @override
  void dispose() {
    _user.removeListener(handleSettingsChanged);
    _navBarHeight.dispose();
    super.dispose();
  }

  /// 含 build 间接依赖：_visibleNavKeys 会读 navOrder / isLoggedIn。
  /// navOrder 是 List，Record 对它是引用相等，
  /// 必须展平后再参与比较。
  @override
  Object watchedSettings() => (
    _user.updateCheckFrequency,
    _user.bottomNavLabelMode,
    _user.disclaimerAccepted,
    _user.lastNavKey,
    _user.remoteNoticeEnabled,
    _user.isLoggedIn,
    _user.navOrder.join('\u0000'),
    _user.showNovel,
    _user.theme.navSwipeEnabled,
    _user.theme.floatingNavEnabled,
    _user.theme.backExitConfirm,
  );

  Future<void> _runStartupFlow() async {
    await _ensureDisclaimerAccepted();
    if (!mounted) return;
    _restoreLastBranch();
    _maybeCheckRemoteNotice();
  }

  void _restoreLastBranch() {
    // A direct link to another tab takes precedence over the saved destination.
    if (widget.navigationShell.currentIndex != 0) return;
    final lastKey = _user.lastNavKey;
    // 已隐藏的分支不再恢复（如关闭轻小说开关后 lastNavKey 仍是 'novel'）。
    if (!_visibleNavKeys(_user).contains(lastKey)) return;
    final branchIndex = _navKeyToBranchIndex[lastKey];
    if (branchIndex != null &&
        branchIndex != widget.navigationShell.currentIndex) {
      widget.navigationShell.goBranch(branchIndex);
    }
  }

  Future<void> _ensureDisclaimerAccepted() async {
    if (_didCheckDisclaimer || _user.disclaimerAccepted || !mounted) return;
    _didCheckDisclaimer = true;

    final l10n = AppLocalizations.of(context)!;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _DisclaimerDialog(
        items: _disclaimerItems(l10n),
        confirmLabel: l10n.disclaimerConfirmAgeAndTerms,
      ),
    );
    if (!mounted) return;

    if (accepted == true) {
      await _user.setDisclaimerAccepted(true);
    }
  }

  List<String> _disclaimerItems(AppLocalizations l10n) => [
    l10n.appDisclaimerItem1,
    l10n.appDisclaimerItem2,
    l10n.appDisclaimerItem3,
    l10n.appDisclaimerItem4,
    l10n.appDisclaimerItem5,
    l10n.appDisclaimerItem6,
  ];

  void _maybeCheckRemoteNotice() {
    if (!mounted || _didCheckRemoteNotice || !_user.remoteNoticeEnabled) return;
    _didCheckRemoteNotice = true;
    unawaited(RemoteNoticeService.syncSilently());
  }

  static const _navItemData = {
    'comic': _NavItem(
      iconPath: AppIcons.navComicOutline,
      selectedIconPath: AppIcons.navComicFilled,
      icon: Icons.menu_book_outlined,
      selectedIcon: Icons.menu_book_rounded,
      labelKey: 'comic',
    ),
    'novel': _NavItem(
      iconPath: AppIcons.navNovelOutline,
      selectedIconPath: AppIcons.navNovelFilled,
      icon: Icons.auto_stories_outlined,
      selectedIcon: Icons.auto_stories_rounded,
      labelKey: 'novel',
    ),
    // 书架用爱心：bookmark 图标留给「书签」功能。
    'bookshelf': _NavItem(
      iconPath: AppIcons.navBookshelfOutline,
      selectedIconPath: AppIcons.navBookshelfFilled,
      icon: Icons.favorite_border_rounded,
      selectedIcon: Icons.favorite_rounded,
      labelKey: 'bookshelf',
    ),
    'profile': _NavItem(
      iconPath: AppIcons.navProfileOutline,
      selectedIconPath: AppIcons.navProfileFilled,
      icon: Icons.person_outline_rounded,
      selectedIcon: Icons.person_rounded,
      labelKey: 'profile',
    ),
  };

  static String _navLabel(AppLocalizations l10n, String key) {
    switch (key) {
      case 'comic':
        return l10n.comicTabLabel;
      case 'novel':
        return l10n.novelTitle;
      case 'bookshelf':
        return l10n.bookshelfTabLabel;
      case 'profile':
        return l10n.profileTabLabel;
      default:
        return key;
    }
  }

  int _selectedIndex(List<String> orderedKeys) {
    final currentBranch = widget.navigationShell.currentIndex;
    // Map current branch index back to nav key
    final currentKey = _navKeyToBranchIndex.entries
        .where((e) => e.value == currentBranch)
        .map((e) => e.key)
        .firstOrNull;
    if (currentKey != null && orderedKeys.contains(currentKey)) {
      return orderedKeys.indexOf(currentKey);
    }
    // Fallback: find the ordered key whose branch index matches
    for (var i = 0; i < orderedKeys.length; i++) {
      final branchIndex = _navKeyToBranchIndex[orderedKeys[i]];
      if (branchIndex == currentBranch) return i;
    }
    return 0;
  }

  void _goToDestination(
    List<String> orderedKeys,
    int index, {
    bool resetIfSelected = false,
  }) {
    final navKey = orderedKeys[index];
    final branchIndex = _navKeyToBranchIndex[navKey];
    if (branchIndex != null) {
      FocusManager.instance.primaryFocus?.unfocus();
      widget.navigationShell.goBranch(
        branchIndex,
        initialLocation:
            resetIfSelected &&
            branchIndex == widget.navigationShell.currentIndex,
      );
    }
    unawaited(_user.setLastNavKey(navKey));
  }

  void _onHorizontalDragEnd(DragEndDetails details, List<String> orderedKeys) {
    // 容器负责收尾动画并返回落点；这里把结果提交给路由（同步 lastNavKey）。
    final state = _branchContainerKey.currentState;
    final destIndex = state?.settleFromPointer(details);
    if (destIndex == null) return;
    _goToDestination(orderedKeys, destIndex);
  }

  /// 双击返回退出：第一次返回只提示，窗口期内再返回才真正退出。
  void _handleBackAttempt() {
    final now = DateTime.now();
    final lastAttempt = _lastBackAttemptAt;
    if (lastAttempt != null && now.difference(lastAttempt) <= _backExitWindow) {
      _lastBackAttemptAt = null;
      SystemNavigator.pop();
      return;
    }

    _lastBackAttemptAt = now;
    showToast(
      context,
      AppLocalizations.of(context)!.backAgainToExitToast,
      duration: _backExitWindow,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final orderedKeys = _visibleNavKeys(_user);
    final selectedIndex = _selectedIndex(orderedKeys);
    final labelMode = _user.bottomNavLabelMode;
    final size = MediaQuery.sizeOf(context);
    // 宽 > 高且 ≥600 的横屏/宽窗口用左侧 NavigationRail，释放纵向空间；
    // 竖屏维持底部导航（含 capsule 样式与标签模式设置）。
    final useSideNav = size.width > size.height && size.width >= 600;
    final floatingNav = !useSideNav && _user.theme.floatingNavEnabled;

    final bar = useSideNav
        ? null
        : labelMode == BottomNavLabelMode.always
        ? _buildClassicNavBar(
            orderedKeys: orderedKeys,
            selectedIndex: selectedIndex,
            l10n: l10n,
            floating: floatingNav,
          )
        : _buildCapsuleNavBar(
            orderedKeys: orderedKeys,
            selectedIndex: selectedIndex,
            l10n: l10n,
            showSelectedLabel: labelMode == BottomNavLabelMode.selectedOnly,
            floating: floatingNav,
          );

    // canPop=false 只作用于 shell 路由本身：分支内已 push 的页面、根导航栈上
    // 的顶层页面各自先处理返回，走不到这里。
    return PopScope(
      canPop: !_user.theme.backExitConfirm,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBackAttempt();
      },
      child: Scaffold(
        backgroundColor: useSideNav
            ? Theme.of(context).colorScheme.surfaceContainer
            : null,
        // 悬浮模式必须让页面内容延伸到导航栏下方，否则底栏四周露出的是
        // Scaffold 背景色，看起来就成了「矩形里套一个胶囊」而非悬浮。
        extendBody: floatingNav,
        // 背景铺到窗口边缘，内容统一避让横屏两侧的刘海/系统栏。
        // 只消费水平 inset，顶部和底部仍由各页面及导航组件处理。
        body: SafeArea(
          top: false,
          bottom: false,
          child: ValueListenableBuilder<double>(
            valueListenable: _navBarHeight,
            builder: (_, barHeight, _) => _BottomInsetForNestedFab(
              // 只在悬浮模式下让位：固定模式底栏不覆盖内容，页面 Scaffold 的
              // contentBottom 已减掉底栏高度，再补一次会让 FAB 抬高两次。
              barHeight: floatingNav ? barHeight : 0,
              child: useSideNav
                  ? Row(
                      children: [
                        _buildSideNavRail(
                          orderedKeys: orderedKeys,
                          selectedIndex: selectedIndex,
                          l10n: l10n,
                        ),
                        Expanded(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Theme.of(context).scaffoldBackgroundColor,
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(16),
                              ),
                              border: Border(
                                top: BorderSide(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .outlineVariant
                                      .withValues(alpha: 0.45),
                                ),
                                left: BorderSide(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .outlineVariant
                                      .withValues(alpha: 0.45),
                                ),
                              ),
                            ),
                            child: ClipRRect(
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(16),
                              ),
                              child: _buildBranchArea(orderedKeys),
                            ),
                          ),
                        ),
                      ],
                    )
                  : _buildBranchArea(orderedKeys),
            ),
          ),
        ),
        bottomNavigationBar: bar == null
            ? null
            : _MeasureHeight(
                onHeight: (height) => _navBarHeight.value = height,
                child: bar,
              ),
      ),
    );
  }

  /// 分支内容区：navSwipeEnabled 时外挂横向拖动手势做分支跟手切换。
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

  /// 桌面宽屏左侧导航：顶部主入口（漫画 / 轻小说 / 书架），底部固定
  /// 「浏览」快捷入口与「我的」。选中项用圆角底色 + 加粗文字突出显示。
  Widget _buildSideNavRail({
    required List<String> orderedKeys,
    required int selectedIndex,
    required AppLocalizations l10n,
  }) {
    final cs = Theme.of(context).colorScheme;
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
      color: cs.surfaceContainer,
      child: SafeArea(
        child: SizedBox(
          width: 82,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(
                  top: AppSpacing.xs,
                  bottom: AppSpacing.md,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: AppRadius.mdR,
                    border: Border.all(
                      color: cs.outlineVariant.withValues(alpha: 0.5),
                    ),
                    boxShadow: AppShadows.sm(cs),
                  ),
                  child: ClipRRect(
                    borderRadius: AppRadius.mdR,
                    child: Image.asset(
                      'assets/ic_launcher.png',
                      width: 36,
                      height: 36,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(
                    top: AppSpacing.sm,
                    bottom: AppSpacing.sm,
                  ),
                  child: Column(
                    children: [
                      for (final key in mainKeys)
                        _buildSideNavDestination(
                          key: key,
                          label: _navLabel(l10n, key),
                          selected: key == currentKey,
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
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
                        label: _navLabel(l10n, 'profile'),
                        selected: currentKey == 'profile',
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
  }) {
    final item = _navItemData[key]!;
    return _SideNavItem(
      key: ValueKey('side-nav-$key'),
      iconPath: item.iconPath,
      selectedIconPath: item.selectedIconPath,
      label: label,
      selected: selected,
      showBadge: key == 'profile',
      onTap: () {
        final branchIndex = _navKeyToBranchIndex[key];
        if (branchIndex != null) {
          FocusManager.instance.primaryFocus?.unfocus();
          widget.navigationShell.goBranch(
            branchIndex,
            initialLocation: branchIndex == widget.navigationShell.currentIndex,
          );
        }
        unawaited(_user.setLastNavKey(key));
      },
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
              _buildClassicDestination(key: key, label: _navLabel(l10n, key)),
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
    final item = _navItemData[key]!;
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
    final cs = Theme.of(context).colorScheme;
    // icon scales with text size; padding caps at 1.2 so large-text users
    // don't blow up capsule height past SafeArea.
    final textScale = MediaQuery.textScalerOf(
      context,
    ).scale(1).clamp(1.0, 1.35);
    final cappedScale = textScale > 1.2 ? 1.2 : textScale;
    final iconSize = 24.0 * textScale;
    final hPad = (showSelectedLabel ? 10.0 : 14.0) * cappedScale;
    final vPad = 12.0 * cappedScale;
    final gap = showSelectedLabel ? 8.0 * cappedScale : 0.0;
    final reducedMotion = prefersReducedMotion(context);
    final bar = Material(
      color: floating ? Colors.transparent : cs.surfaceContainer,
      elevation: floating ? 0 : 3,
      shadowColor: AppShadows.floatingTint(),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 12 * textScale,
            vertical: 10 * textScale,
          ),
          child: GNav(
            selectedIndex: selectedIndex,
            onTabChange: (index) =>
                _goToDestination(orderedKeys, index, resetIfSelected: true),
            gap: gap,
            iconSize: iconSize,
            // Match Bettbox's capsule indicator timing/feel.
            duration: adaptiveDuration(
              context,
              const Duration(milliseconds: 250),
            ),
            // Linear when reduced motion to avoid residual easing drift.
            curve: reducedMotion ? Curves.linear : Curves.easeInOut,
            color: cs.onSurfaceVariant,
            activeColor: cs.primary,
            tabBackgroundColor: cs.primary.withValues(alpha: 0.14),
            rippleColor: cs.onSurface.withValues(alpha: 0.12),
            hoverColor: cs.onSurface.withValues(alpha: 0.08),
            padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            tabs: [
              for (var i = 0; i < orderedKeys.length; i++)
                _buildGButton(
                  key: orderedKeys[i],
                  label: showSelectedLabel
                      ? _navLabel(l10n, orderedKeys[i])
                      : '',
                  iconSize: iconSize,
                  selected: i == selectedIndex,
                  cs: cs,
                ),
            ],
          ),
        ),
      ),
    );
    if (!floating) return bar;
    return _FloatingBarShell(cs: cs, child: bar);
  }

  GButton _buildGButton({
    required String key,
    required String label,
    required double iconSize,
    required bool selected,
    required ColorScheme cs,
  }) {
    final item = _navItemData[key]!;
    final Widget svg = AppSvgIcon(
      selected ? item.selectedIconPath : item.iconPath,
      size: iconSize,
      color: selected ? cs.primary : cs.onSurfaceVariant,
    );
    return GButton(
      // 保留现有 IconData：focus 测试按 GButton.icon 定位标签页。
      icon: item.selectedIcon,
      text: label,
      leading: key == 'profile' ? _NoticeBadgeIcon(child: svg) : svg,
    );
  }
}

/// 侧边栏导航项：SVG 图标胶囊 + 文字标签；选中态使用主题色柔底 + 左侧主色
/// 竖条 + 主色加粗文字，悬停有平滑反馈，桌面端更清晰醒目。
class _SideNavItem extends StatefulWidget {
  const _SideNavItem({
    super.key,
    required this.iconPath,
    required this.selectedIconPath,
    required this.label,
    required this.selected,
    required this.onTap,
    this.tooltip,
    this.showBadge = false,
  });

  final String iconPath;
  final String selectedIconPath;
  final String label;
  final bool selected;
  final VoidCallback onTap;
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
    final tt = Theme.of(context).textTheme;
    final Widget iconWidget = AppSvgIcon(
      widget.selected ? widget.selectedIconPath : widget.iconPath,
      size: 24,
      color: widget.selected ? cs.primary : cs.onSurfaceVariant,
    );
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
                        const Duration(milliseconds: 160),
                      ),
                      curve: Curves.easeOutCubic,
                      width: 56,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: widget.selected
                            ? cs.primary.withValues(alpha: 0.14)
                            : _hovered
                            ? cs.onSurface.withValues(alpha: 0.06)
                            : Colors.transparent,
                        borderRadius: AppRadius.fullR,
                      ),
                      child: widget.showBadge
                          ? _NoticeBadgeIcon(child: iconWidget)
                          : iconWidget,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: tt.labelMedium?.copyWith(
                        fontSize: 13,
                        height: 1.2,
                        fontWeight: widget.selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: widget.selected
                            ? cs.primary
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

/// 悬浮底栏外壳：在安全区内四周留边，配圆角、投影与近实底色，
/// 让底栏浮在页面内容之上（Scaffold extendBody 时内容从其下方滚过）。
class _FloatingBarShell extends StatelessWidget {
  const _FloatingBarShell({required this.cs, required this.child});

  final ColorScheme cs;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.sm,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: AppRadius.fullR,
            boxShadow: AppShadows.md(cs),
          ),
          child: ClipRRect(
            borderRadius: AppRadius.fullR,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: cs.surfaceContainer.withValues(alpha: 0.82),
                  borderRadius: AppRadius.fullR,
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.9),
                  ),
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
