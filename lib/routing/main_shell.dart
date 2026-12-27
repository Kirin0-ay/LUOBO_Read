import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../l10n/app_localizations.dart';
import '../models/user_manager.dart';
import '../sources/manga_source.dart';
import '../sources/source_registry.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_shadows.dart';
import '../theme/app_spacing.dart';
import '../theme/app_status_colors.dart';
import '../theme/liquid_glass_tokens.dart';
import '../utils/adaptive_motion.dart';
import '../utils/app_update.dart';
import '../utils/dialog_width.dart';
import '../utils/remote_notice_service.dart';
import '../utils/settings_rebuild_guard.dart';
import '../utils/toast.dart';
import '../utils/window_chrome.dart';
import '../widgets/liquid_glass_kit.dart';
import '../widgets/liquid_glass_nav_bar.dart';
import '../widgets/nav_bar_inset.dart';
import 'branch_activation.dart';

part 'main_shell_parts/main_shell_badges.dart';
part 'main_shell_parts/main_shell_bottom_inset.dart';
part 'main_shell_parts/main_shell_branch_container.dart';
part 'main_shell_parts/main_shell_nav_bars.dart';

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
  bool _didCheckAppUpdate = false;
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
    _maybeCheckAppUpdate();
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

  void _maybeCheckAppUpdate() {
    if (!mounted || _didCheckAppUpdate) return;
    _didCheckAppUpdate = true;
    unawaited(AppUpdateService.checkOnStartup(context));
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
    if (navKey == 'comic' &&
        resetIfSelected &&
        branchIndex != null &&
        branchIndex == widget.navigationShell.currentIndex) {
      unawaited(_showComicSourceSheet());
      return;
    }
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

  List<MangaSource> get _availableComicSources => SourceRegistry.instance.all;

  Future<void> _selectComicSource(String sourceId) async {
    await _user.setMangaHomeSource(sourceId);
    if (!mounted) return;
    final branchIndex = _navKeyToBranchIndex['comic'];
    if (branchIndex != null) {
      FocusManager.instance.primaryFocus?.unfocus();
      widget.navigationShell.goBranch(branchIndex, initialLocation: true);
    }
    unawaited(_user.setLastNavKey('comic'));
  }

  Future<void> _showComicSourceMenu(BuildContext anchorContext) async {
    final sources = _availableComicSources;
    if (sources.isEmpty || !mounted) return;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    final box = anchorContext.findRenderObject() as RenderBox?;
    if (overlay == null || box == null) {
      await _showComicSourceSheet();
      return;
    }
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final bottomRight = box.localToGlobal(
      box.size.bottomRight(Offset.zero),
      ancestor: overlay,
    );
    final currentId = _user.mangaHomeSource;
    final cs = Theme.of(context).colorScheme;
    final chosen = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        bottomRight.dx + 8,
        topLeft.dy,
        math.max(0, overlay.size.width - bottomRight.dx - 240),
        math.max(0, overlay.size.height - bottomRight.dy),
      ),
      shape: RoundedRectangleBorder(borderRadius: AppRadius.lgR),
      items: [
        for (final source in sources)
          PopupMenuItem<String>(
            value: source.id,
            child: Row(
              children: [
                Icon(
                  source.id == currentId
                      ? Icons.check_circle_rounded
                      : Icons.public_rounded,
                  size: 18,
                  color: source.id == currentId
                      ? cs.primary
                      : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    source.displayName,
                    style: TextStyle(
                      fontWeight: source.id == currentId
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: source.id == currentId ? cs.primary : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  source.id,
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
      ],
    );
    if (chosen != null) {
      await _selectComicSource(chosen);
    }
  }

  bool _comicSourceSheetOpen = false;

  Future<void> _showComicSourceSheet() async {
    if (_comicSourceSheetOpen) return;
    final sources = _availableComicSources;
    if (sources.isEmpty || !mounted) return;
    _comicSourceSheetOpen = true;
    final currentId = _user.mangaHomeSource;
    try {
      final chosen = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) {
          final cs = Theme.of(sheetContext).colorScheme;
          final tt = Theme.of(sheetContext).textTheme;
          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Text(
                      '选择漫画源',
                      style: tt.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  for (final source in sources)
                    ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: AppRadius.mdR,
                      ),
                      selected: source.id == currentId,
                      selectedTileColor: cs.primary.withValues(alpha: 0.1),
                      leading: Icon(
                        source.id == currentId
                            ? Icons.check_circle_rounded
                            : Icons.public_rounded,
                        color: source.id == currentId
                            ? cs.primary
                            : cs.onSurfaceVariant,
                      ),
                      title: Text(
                        source.displayName,
                        style: TextStyle(
                          fontWeight: source.id == currentId
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      subtitle: Text(source.id),
                      onTap: () => Navigator.of(sheetContext).pop(source.id),
                    ),
                ],
              ),
            ),
          );
        },
      );
      if (chosen != null) {
        await _selectComicSource(chosen);
      }
    } finally {
      _comicSourceSheetOpen = false;
    }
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

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final frameBg = WindowChrome.frameColor(theme);
    final canvasRadius = BorderRadius.circular(14);

    // canPop=false 只作用于 shell 路由本身：分支内已 push 的页面、根导航栈上
    // 的顶层页面各自先处理返回，走不到这里。
    return PopScope(
      canPop: !_user.theme.backExitConfirm,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBackAttempt();
      },
      child: Scaffold(
        backgroundColor: useSideNav ? frameBg : theme.scaffoldBackgroundColor,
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
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(0, 2, 10, 10),
                            child: Container(
                              decoration: BoxDecoration(
                                color: theme.scaffoldBackgroundColor,
                                borderRadius: canvasRadius,
                              ),
                              foregroundDecoration: BoxDecoration(
                                borderRadius: canvasRadius,
                                border: Border.all(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.10)
                                      : Colors.black.withValues(alpha: 0.085),
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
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
}
