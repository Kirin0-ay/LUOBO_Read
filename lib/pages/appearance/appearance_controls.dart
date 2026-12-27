part of '../appearance_page.dart';

class _AppearanceIconBox extends StatelessWidget {
  final Widget child;
  final Color? tint;

  const _AppearanceIconBox({required this.child, this.tint});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final color = tint ?? cs.primary;
    return Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.18 : 0.13),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.24 : 0.16),
          width: 0.8,
        ),
      ),
      child: IconTheme.merge(
        data: IconThemeData(color: color, size: 18),
        child: child,
      ),
    );
  }
}

class _ThemeModeSegmented extends StatelessWidget {
  final ThemeMode value;
  final String systemLabel;
  final String lightLabel;
  final String darkLabel;
  final ValueChanged<ThemeMode> onChanged;
  final bool expand;

  const _ThemeModeSegmented({
    required this.value,
    required this.systemLabel,
    required this.lightLabel,
    required this.darkLabel,
    required this.onChanged,
    this.expand = false,
  });

  @override
  Widget build(BuildContext context) {
    return LiquidGlassSegmented<ThemeMode>(
      value: value,
      onChanged: onChanged,
      height: 36,
      padding: 3.0,
      expand: expand,
      items: [
        LiquidGlassSegmentedItem<ThemeMode>(
          value: ThemeMode.system,
          icon: Icons.brightness_auto_rounded,
          label: systemLabel,
        ),
        LiquidGlassSegmentedItem<ThemeMode>(
          value: ThemeMode.light,
          icon: Icons.light_mode_rounded,
          label: lightLabel,
        ),
        LiquidGlassSegmentedItem<ThemeMode>(
          value: ThemeMode.dark,
          icon: Icons.dark_mode_rounded,
          label: darkLabel,
        ),
      ],
    );
  }
}

class _AppearanceSliderControl extends StatelessWidget {
  final IconData icon;
  final String title;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;
  final String Function(double)? semanticFormatterCallback;

  const _AppearanceSliderControl({
    required this.icon,
    required this.title,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    required this.onChangeEnd,
    this.semanticFormatterCallback,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final tt = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _AppearanceIconBox(child: Icon(icon)),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  title,
                  style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(
                    alpha: isDark ? 0.65 : 0.75,
                  ),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  valueText,
                  style: tt.labelSmall?.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              tickMarkShape: SliderTickMarkShape.noTickMark,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              activeTrackColor: cs.primary,
              inactiveTrackColor: cs.onSurface.withValues(
                alpha: isDark ? 0.12 : 0.10,
              ),
              thumbColor: cs.primary,
              overlayColor: cs.primary.withValues(alpha: 0.16),
            ),
            child: Slider(
              value: value,
              min: min,
              max: max,
              divisions: divisions,
              label: valueText,
              semanticFormatterCallback: semanticFormatterCallback,
              onChanged: onChanged,
              onChangeEnd: onChangeEnd,
            ),
          ),
        ],
      ),
    );
  }
}

class _NavOrderDestination extends StatelessWidget {
  final String iconPath;
  final String selectedIconPath;
  final String label;
  final bool selected;
  final BottomNavLabelMode labelMode;

  const _NavOrderDestination({
    required this.iconPath,
    required this.selectedIconPath,
    required this.label,
    required this.selected,
    required this.labelMode,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final foreground = selected ? cs.primary : cs.onSurfaceVariant;
    final showUnderLabel = labelMode == BottomNavLabelMode.always;
    final showCapsuleLabel =
        labelMode == BottomNavLabelMode.selectedOnly && selected;

    return MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Align(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 32),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: selected
                        ? cs.primary.withValues(alpha: 0.14)
                        : Colors.transparent,
                    borderRadius: AppRadius.lgR,
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: showCapsuleLabel ? 8 : 10,
                      vertical: 6,
                    ),
                    child: showCapsuleLabel
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              AppSvgIcon(
                                selected ? selectedIconPath : iconPath,
                                color: foreground,
                                size: showCapsuleLabel ? 18 : 20,
                              ),
                              const SizedBox(width: AppSpacing.xs),
                              Flexible(
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.ellipsis,
                                  style: tt.labelSmall?.copyWith(
                                    color: foreground,
                                    fontWeight: FontWeight.w600,
                                    height: 1,
                                  ),
                                ),
                              ),
                            ],
                          )
                        : AppSvgIcon(
                            selected ? selectedIconPath : iconPath,
                            color: foreground,
                            size: showCapsuleLabel ? 18 : 20,
                          ),
                  ),
                ),
              ),
            ),
            if (showUnderLabel) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tt.labelMedium?.copyWith(
                  color: foreground,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ThemeColorTile extends StatelessWidget {
  final Color color;
  final bool selected;
  final bool isCustom;
  final VoidCallback onTap;

  const _ThemeColorTile({
    required this.color,
    required this.selected,
    this.isCustom = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final hex = _colorToHex(color);
    final checkColor =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : Colors.black87;

    return Semantics(
      button: true,
      selected: selected,
      label: hex,
      child: StudioClickSpark(
        sparkColor: color,
        sparkRadius: 22,
        child: StudioPressScale(
          pressedScale: 0.90,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: onTap,
              child: AnimatedScale(
                scale: selected ? 1.08 : 1.0,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutBack,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 34,
                  height: 34,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected ? color : Colors.transparent,
                      width: 2,
                    ),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.14),
                        width: 0.8,
                      ),
                    ),
                    child: Center(
                      child: selected
                          ? Icon(
                              Icons.check_rounded,
                              size: 15,
                              color: checkColor,
                            )
                          : isCustom
                          ? Icon(
                              Icons.colorize_rounded,
                              size: 14,
                              color: checkColor,
                            )
                          : null,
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

String _colorToHex(Color color) {
  final rgb = color.toARGB32() & 0xFFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

String _formatRefreshRate(int refreshRate, AppLocalizations l10n) {
  return refreshRate == UserManager.defaultDisplayModeRefreshRate
      ? l10n.appearanceAutoSystem
      : '${refreshRate}Hz';
}
