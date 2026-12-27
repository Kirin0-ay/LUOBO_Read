import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flex_color_picker/flex_color_picker.dart';
import 'package:flutter/material.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';
import 'package:system_fonts/system_fonts.dart';

import '../l10n/app_localizations.dart';
import '../main.dart' show isDesktop;
import '../models/app_theme_option.dart';
import '../models/theme_settings.dart';
import '../models/user_manager.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../utils/app_logger.dart';
import '../utils/app_platform.dart';
import '../utils/display_mode_preference.dart';
import '../utils/font_manager.dart';
import '../utils/screen_layout.dart';
import '../utils/toast.dart';
import '../widgets/select_tile.dart';
import '../widgets/setting_tile_group.dart';
import '../widgets/settings_section.dart';
import '../widgets/studio_motion.dart';
import '../widgets/text_controller_scope.dart';

import '../widgets/liquid_ui_controls.dart';
part 'appearance/appearance_app_font_card.dart';
part 'appearance/appearance_controls.dart';
part 'appearance/appearance_desktop_font_card.dart';
part 'appearance/appearance_font_picker_dialog.dart';

class AppearancePage extends StatefulWidget {
  const AppearancePage({super.key});

  @override
  State<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<AppearancePage>
    with WidgetsBindingObserver {
  final _user = UserManager();
  final ValueNotifier<Color?> _draggingThemeColor = ValueNotifier<Color?>(null);
  double? _previewCoverBrightness;
  List<int> _refreshRates = DisplayModePreference.refreshRates(const []);
  int? _activeRefreshRate;
  Timer? _refreshRateTimer;
  int _refreshRateGeneration = 0;
  bool _refreshRateVisible = false;
  bool _applyingRate = false;

  static const _navMeta = {
    'comic': (AppIcons.navComicOutline, AppIcons.navComicFilled),
    'novel': (AppIcons.navNovelOutline, AppIcons.navNovelFilled),
    'search': (AppIcons.search, AppIcons.search),
    'bookshelf': (AppIcons.navBookshelfOutline, AppIcons.navBookshelfFilled),
    'profile': (AppIcons.navProfileOutline, AppIcons.navProfileFilled),
  };

  String _navLabel(String key, AppLocalizations l10n) => switch (key) {
    'comic' => l10n.comicTabLabel,
    'novel' => l10n.novelTitle,
    'search' => l10n.searchTabLabel,
    'bookshelf' => l10n.bookshelfTabLabel,
    'profile' => l10n.profileTabLabel,
    _ => key,
  };

  @override
  void initState() {
    super.initState();
    _user.addListener(_onChanged);
    WidgetsBinding.instance.addObserver(this);
    if (DisplayModePreference.isSupportedPlatform) {
      unawaited(_loadRefreshRates());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refreshRateVisible = TickerMode.valuesOf(context).enabled;
    _syncRefreshRatePolling();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncRefreshRatePolling();
  }

  void _syncRefreshRatePolling() {
    _refreshRateTimer?.cancel();
    final generation = ++_refreshRateGeneration;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!mounted ||
        !DisplayModePreference.isSupportedPlatform ||
        !_refreshRateVisible ||
        _applyingRate ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
      return;
    }
    unawaited(_readActiveRefreshRate(generation));
  }

  Future<void> _readActiveRefreshRate(int generation) async {
    var interval = const Duration(seconds: 1);
    int? rate;
    try {
      rate = await DisplayModePreference.activeRefreshRate();
    } catch (e, stack) {
      interval = const Duration(seconds: 5);
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'appearance.active_refresh_rate',
        ),
      );
    }
    // Ignore responses from before a preference/lifecycle change or disposal.
    if (!mounted || generation != _refreshRateGeneration) return;
    if (rate != _activeRefreshRate) {
      setState(() => _activeRefreshRate = rate);
    }
    // A single cancellable timer also observes delayed native mode switches.
    _refreshRateTimer = Timer(
      interval,
      () => unawaited(_readActiveRefreshRate(generation)),
    );
  }

  Future<void> _loadRefreshRates() async {
    try {
      final rates = await DisplayModePreference.loadRefreshRates();
      if (!mounted) return;
      setState(() => _refreshRates = rates);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'appearance.refresh_rates',
        ),
      );
    }
  }

  Future<void> _selectRefreshRate(int rate) async {
    if (_applyingRate || rate == _user.displayModeRefreshRate) return;
    setState(() => _applyingRate = true);
    _syncRefreshRatePolling();
    await _user.setDisplayModeRefreshRate(rate);
    final applied = await DisplayModePreference.applyRefreshRate(rate);
    if (!mounted) return;
    setState(() => _applyingRate = false);
    _syncRefreshRatePolling();
    final l10n = AppLocalizations.of(context)!;
    showToast(
      context,
      applied
          ? l10n.appearanceRefreshRateRequested(_formatRefreshRate(rate, l10n))
          : l10n.appearanceRefreshRateSaved,
    );
  }

  @override
  void dispose() {
    _draggingThemeColor.dispose();
    _refreshRateTimer?.cancel();
    ++_refreshRateGeneration;
    WidgetsBinding.instance.removeObserver(this);
    _user.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  String _bottomNavLabelModeLabel(
    BottomNavLabelMode mode,
    AppLocalizations l10n,
  ) => switch (mode) {
    BottomNavLabelMode.selectedOnly =>
      l10n.appearanceBottomNavLabelModeSelectedOnly,
    BottomNavLabelMode.hidden => l10n.appearanceBottomNavLabelModeHidden,
    BottomNavLabelMode.always => l10n.appearanceBottomNavLabelModeAlways,
  };

  Future<void> _selectBottomNavLabelMode(BottomNavLabelMode mode) async {
    await _user.setBottomNavLabelMode(mode);
    if (!mounted ||
        mode != BottomNavLabelMode.always ||
        !_user.theme.floatingNavEnabled ||
        _user.bottomNavLabelMode != BottomNavLabelMode.selectedOnly) {
      return;
    }
    showToast(
      context,
      AppLocalizations.of(context)!.appearanceFloatingNavLabelModeHint,
      duration: const Duration(seconds: 3),
    );
  }

  /// Give the selected capsule a bit more room so icon+label doesn't overflow
  /// the equally-split preview slots. On narrow screens, fall back to a
  /// scrollable min-width so labels can ellipsize instead of overflowing.
  List<double> _navPreviewItemWidths({
    required double availableWidth,
    required int itemCount,
    required int selectedIndex,
    required BottomNavLabelMode labelMode,
  }) {
    if (itemCount <= 0) return const [];
    final minWidth = switch (labelMode) {
      BottomNavLabelMode.always => 56.0,
      BottomNavLabelMode.selectedOnly => 48.0,
      BottomNavLabelMode.hidden => 44.0,
    };
    final equal = availableWidth / itemCount;
    if (equal < minWidth) {
      return List<double>.filled(itemCount, minWidth);
    }
    if (labelMode != BottomNavLabelMode.selectedOnly ||
        selectedIndex < 0 ||
        selectedIndex >= itemCount ||
        equal >= 72) {
      return List<double>.filled(itemCount, equal);
    }

    final selectedWidth = (equal + 28).clamp(equal, availableWidth * 0.34);
    final remaining = availableWidth - selectedWidth;
    final otherWidth = (remaining / (itemCount - 1)).clamp(minWidth, equal);
    return [
      for (var i = 0; i < itemCount; i++)
        i == selectedIndex ? selectedWidth.toDouble() : otherWidth.toDouble(),
    ];
  }

  Future<void> _pickCustomThemeColor() async {
    var selectedColor = _user.customThemeColor;
    final l10n = AppLocalizations.of(context)!;
    final didSelectColor =
        await ColorPicker(
          color: selectedColor,
          onColorChanged: (color) => selectedColor = color,
          pickersEnabled: const <ColorPickerType, bool>{
            ColorPickerType.both: false,
            ColorPickerType.primary: false,
            ColorPickerType.accent: false,
            ColorPickerType.bw: false,
            ColorPickerType.custom: false,
            ColorPickerType.wheel: true,
          },
          enableShadesSelection: false,
          showColorCode: true,
          colorCodeHasColor: true,
          showEditIconButton: true,
          wheelDiameter: 220,
          wheelWidth: 20,
          wheelSquareBorderRadius: 12,
          wheelHasBorder: true,
          heading: Text(l10n.appearanceColorPickerHeading),
          wheelSubheading: Text(l10n.appearanceColorPickerSubheading),
          borderRadius: 12,
        ).showPickerDialog(
          context,
          constraints: const BoxConstraints(maxWidth: 460),
        );

    if (!didSelectColor) return;

    await _user.setCustomThemeColor(selectedColor);
    if (mounted) {
      showToast(
        context,
        l10n.appearanceThemeColorUpdated(_colorToHex(selectedColor)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final coverBrightness =
        _previewCoverBrightness ?? _user.darkModeCoverBrightness;
    final coverBrightnessPercent = (coverBrightness * 100).round();

    final screenWidth = MediaQuery.of(context).size.width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final isWide =
        ScreenLayout.contentWidth(screenWidth) >= ScreenLayout.wideBreakpoint &&
        MediaQuery.textScalerOf(context).scale(14) <= 21;

    final navCard = SettingTileGroup(
      children: [
        ListTile(
          leading: const _AppearanceIconBox(
            child: Icon(Icons.text_fields_rounded),
          ),
          title: Text(l10n.appearanceBottomNavLabelMode),
          trailing: SelectTile<BottomNavLabelMode>(
            value: _user.bottomNavLabelMode,
            items: [
              for (final mode in BottomNavLabelMode.values)
                SelectItem(mode, _bottomNavLabelModeLabel(mode, l10n)),
            ],
            onChanged: _selectBottomNavLabelMode,
          ),
        ),
        LiquidGlassSwitchListTile(
          secondary: const _AppearanceIconBox(
            child: Icon(Icons.swipe_outlined),
          ),
          title: Text(l10n.appearanceNavSwipeTitle),
          value: _user.theme.navSwipeEnabled,
          onChanged: (value) =>
              unawaited(_user.theme.setNavSwipeEnabled(value)),
        ),
        LiquidGlassSwitchListTile(
          secondary: const _AppearanceIconBox(
            child: Icon(Icons.layers_outlined),
          ),
          title: Text(l10n.appearanceFloatingNavTitle),
          value: _user.theme.floatingNavEnabled,
          onChanged: (value) =>
              unawaited(_user.theme.setFloatingNavEnabled(value)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: _AppearanceIconBox(child: Icon(Icons.swap_vert)),
                  ),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l10n.appearanceNavOrder, style: tt.titleSmall),
                        const SizedBox(height: 2),
                        Text(
                          l10n.appearanceNavOrderDragHint,
                          style: tt.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(
                    alpha: cs.brightness == Brightness.dark ? 0.45 : 0.6,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SizedBox(
                  height: _user.bottomNavLabelMode == BottomNavLabelMode.always
                      ? 72
                      : 48,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // 与底部导航一致：轻小说关闭时不参与排序预览。
                      final navOrder = _user.navOrder
                          .where((key) => key != 'novel' || _user.showNovel)
                          .toList();
                      final itemCount = navOrder.length;
                      final widths = _navPreviewItemWidths(
                        availableWidth: constraints.maxWidth,
                        itemCount: itemCount,
                        selectedIndex: navOrder.indexOf(_user.lastNavKey),
                        labelMode: _user.bottomNavLabelMode,
                      );

                      return ReorderableListView.builder(
                        scrollDirection: Axis.horizontal,
                        buildDefaultDragHandles: false,
                        padding: EdgeInsets.zero,
                        itemCount: itemCount,
                        onReorderItem: (oldIndex, newIndex) {
                          final order = List<String>.of(navOrder);
                          final item = order.removeAt(oldIndex);
                          order.insert(newIndex, item);
                          _user.setNavOrder(order);
                        },
                        itemBuilder: (context, index) {
                          final key = navOrder[index];
                          final meta = _navMeta[key]!;
                          return SizedBox(
                            key: ValueKey(key),
                            width: widths[index],
                            child: ReorderableDragStartListener(
                              index: index,
                              child: _NavOrderDestination(
                                iconPath: meta.$1,
                                selectedIconPath: meta.$2,
                                label: _navLabel(key, l10n),
                                selected: key == _user.lastNavKey,
                                labelMode: _user.bottomNavLabelMode,
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
          ),
        ),
      ],
    );

    final desktopFontCard = isDesktop ? _DesktopFontCard(user: _user) : null;

    final appFontCard = _AppFontCard(user: _user);

    final refreshRateCard = DisplayModePreference.isSupportedPlatform
        ? SettingTileGroup(
            children: [
              ListTile(
                leading: const _AppearanceIconBox(
                  child: Icon(Icons.monitor_heart_outlined),
                ),
                title: Text(l10n.appearanceRefreshRateTitle),
                trailing: SelectTile<int>(
                  value: _user.displayModeRefreshRate,
                  items: [
                    SelectItem(
                      0,
                      l10n.appearanceAutoSystem,
                      compactLabel: _activeRefreshRate == null
                          ? l10n.appearanceAutoShort
                          : l10n.appearanceAutoRefreshRate(_activeRefreshRate!),
                    ),
                    for (final rate in _refreshRates)
                      SelectItem(
                        rate,
                        rate == _activeRefreshRate
                            ? l10n.appearanceRefreshRateCurrent(rate)
                            : '$rate Hz',
                      ),
                  ],
                  onChanged: _applyingRate ? (_) {} : _selectRefreshRate,
                ),
              ),
            ],
          )
        : null;

    final themeModeSection = SettingTileGroup(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final stackVertically = constraints.maxWidth < 370;
              if (stackVertically) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const _AppearanceIconBox(
                          child: Icon(Icons.settings_brightness),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Text(
                            l10n.appearanceThemeMode,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tt.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _ThemeModeSegmented(
                      value: _user.themeMode,
                      systemLabel: l10n.appearanceSystemMode,
                      lightLabel: l10n.appearanceLightMode,
                      darkLabel: l10n.appearanceDarkMode,
                      expand: true,
                      onChanged: (v) => _user.setThemeMode(v),
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  const _AppearanceIconBox(
                    child: Icon(Icons.settings_brightness),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Text(
                      l10n.appearanceThemeMode,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(
                    flex: 0,
                    child: _ThemeModeSegmented(
                      value: _user.themeMode,
                      systemLabel: l10n.appearanceSystemMode,
                      lightLabel: l10n.appearanceLightMode,
                      darkLabel: l10n.appearanceDarkMode,
                      onChanged: (v) => _user.setThemeMode(v),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        _AppearanceSliderControl(
          icon: Icons.brightness_low_outlined,
          title: l10n.appearanceDarkCoverBrightness,
          valueText: '$coverBrightnessPercent%',
          value: coverBrightness,
          min: UserManager.minDarkModeCoverBrightness,
          max: UserManager.maxDarkModeCoverBrightness,
          divisions:
              ((UserManager.maxDarkModeCoverBrightness -
                          UserManager.minDarkModeCoverBrightness) /
                      0.05)
                  .round(),
          onChanged: (value) {
            setState(() => _previewCoverBrightness = value);
          },
          onChangeEnd: (value) {
            setState(() => _previewCoverBrightness = null);
            unawaited(_user.setDarkModeCoverBrightness(value));
          },
        ),
      ],
    );

    final useDynamicColor =
        !isDesktop &&
        AppPlatform.supportsDynamicColor &&
        _user.theme.useDynamicColor;
    final isDark = cs.brightness == Brightness.dark;
    final themeStyleSection = SettingsSection(
      icon: Icons.palette_outlined,
      title: l10n.appearanceThemeStyle,
      padding: const EdgeInsets.all(16),
      child: useDynamicColor
          ? const SizedBox.shrink()
          : Builder(
              builder: (context) {
                final activeSeedColor = _user.themeColor == customThemeOptionId
                    ? _user.customThemeColor
                    : resolveAppThemeOption(_user.themeColor).seedColor;
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LiquidGlassColorPicker(
                        semanticLabel: l10n.appearanceThemeStyle,
                        value: activeSeedColor,
                        onValueChange: (c) => _draggingThemeColor.value = c,
                        onValueCommit: (c) {
                          _draggingThemeColor.value = null;
                          unawaited(_user.theme.setCustomThemeColor(c));
                        },
                      ),
                      const SizedBox(height: 14),
                      ValueListenableBuilder<Color?>(
                        valueListenable: _draggingThemeColor,
                        builder: (context, preview, _) {
                          final shown = preview ?? activeSeedColor;
                          final hex =
                              '#${(shown.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
                          return Material(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.black.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(999),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: _pickCustomThemeColor,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 14,
                                      height: 14,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: shown,
                                        border: Border.all(
                                          color: Colors.white.withValues(
                                            alpha: 0.75,
                                          ),
                                          width: 1.2,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      hex,
                                      style: tt.labelMedium?.copyWith(
                                        fontFamily: 'monospace',
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: 0.4,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                );
              },
            ),
    );

    final colorOptionsSection = (!isDesktop && AppPlatform.supportsDynamicColor)
        ? SettingTileGroup(
            children: [
              LiquidGlassSwitchListTile(
                secondary: const _AppearanceIconBox(
                  child: Icon(Icons.colorize_rounded),
                ),
                title: Text(l10n.appearanceDynamicColor),
                value: _user.theme.useDynamicColor,
                onChanged: (value) =>
                    unawaited(_user.theme.setUseDynamicColor(value)),
              ),
            ],
          )
        : null;

    // 动效开关：与系统无障碍设置取并集，影响页面切换、封面交叉淡化与骨架。
    final motionSection = SettingTileGroup(
      children: [
        LiquidGlassSwitchListTile(
          secondary: const _AppearanceIconBox(
            child: Icon(Icons.motion_photos_off_outlined),
          ),
          title: Text(l10n.appearanceReduceMotionTitle),
          value: _user.theme.reduceMotion,
          onChanged: (value) => unawaited(_user.theme.setReduceMotion(value)),
        ),
      ],
    );

    List<Widget> spaced(Iterable<Widget> cards) => [
      for (final (i, card) in cards.indexed) ...[
        if (i > 0) const SizedBox(height: 14),
        card,
      ],
    ];

    Widget eyebrow(String text) => Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: tt.labelSmall?.copyWith(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.6,
          color: cs.onSurfaceVariant.withValues(alpha: 0.72),
        ),
      ),
    );

    final Widget body;
    if (isWide) {
      // 桌面端隐藏移动端专属导航栏与图标切换，左右均衡分布主题配色与排版界面；平板宽屏保留原有分栏。
      body = Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: ListView(
            padding: EdgeInsets.fromLTRB(hp, 12, hp, 28),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        eyebrow(l10n.appearanceThemeMode),
                        ...spaced([
                          themeModeSection,
                          ?colorOptionsSection,
                          if (!useDynamicColor) themeStyleSection,
                          if (!isDesktop) ...[
                            appFontCard,
                            ?desktopFontCard,
                            motionSection,
                          ],
                        ]),
                      ],
                    ),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        eyebrow(
                          isDesktop
                              ? l10n.appearanceDesktopFont
                              : l10n.appearanceNavOrder,
                        ),
                        ...spaced([
                          if (isDesktop) ...[
                            appFontCard,
                            ?desktopFontCard,
                            motionSection,
                            ?refreshRateCard,
                          ] else ...[
                            navCard,
                            motionSection,
                            ?refreshRateCard,
                          ],
                        ]),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    } else {
      body = ListView(
        padding: EdgeInsets.fromLTRB(hp, 8, hp, 28),
        children: spaced([
          themeModeSection,
          ?colorOptionsSection,
          if (!useDynamicColor) themeStyleSection,
          appFontCard,
          ?desktopFontCard,
          motionSection,
          if (!isDesktop) navCard,
          ?refreshRateCard,
        ]),
      );
    }

    return SettingsPageScaffold(
      title: StudioBlurTextReveal(
        child: Text(
          l10n.appearanceTitle,
          style: tt.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
          ),
        ),
      ),
      body: body,
    );
  }
}
