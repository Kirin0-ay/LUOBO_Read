import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/app_spacing.dart';
import '../theme/liquid_glass_tokens.dart';
import '../utils/adaptive_motion.dart';
import 'studio_motion.dart';

/// 设置子页统一骨架：
/// - 独立路由（手机端 / 弹窗跳转）：自动叠加 [StudioAmbientBackdrop] 环境光背景与
///   iPhone 风格毛玻璃顶栏，让页面内的所有毛玻璃卡片在浅色与深色模式下都有柔和通透层次。
/// - 嵌入 PC 宽屏工作台右侧面板（外层已提供环境光并设 `scaffoldBackgroundColor: Colors.transparent`）：
///   保持透明直通，不重复绘制环境光。
class SettingsPageScaffold extends StatelessWidget {
  final Widget? title;
  final String? titleText;
  final List<Widget>? actions;
  final PreferredSizeWidget? appBarBottom;
  final Widget body;
  final Widget? bottomNavigationBar;
  final Widget? floatingActionButton;

  const SettingsPageScaffold({
    super.key,
    this.title,
    this.titleText,
    this.actions,
    this.appBarBottom,
    required this.body,
    this.bottomNavigationBar,
    this.floatingActionButton,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final reduced = prefersReducedMotion(context);
    final embedded = theme.scaffoldBackgroundColor == Colors.transparent;

    final resolvedTitle =
        title ??
        (titleText != null
            ? StudioBlurTextReveal(
                child: Text(
                  titleText!,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
              )
            : null);

    Widget? glassFlexibleSpace;
    if (!embedded) {
      final barFill = DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isDark
                ? [
                    const Color(0x940A0C12),
                    const Color(0x660A0C12),
                  ]
                : [
                    Colors.white.withValues(alpha: reduced ? 0.92 : 0.72),
                    Colors.white.withValues(alpha: reduced ? 0.84 : 0.50),
                  ],
          ),
          border: Border(
            bottom: BorderSide(
              color: isDark
                  ? LiquidGlassTokens.hairlineDivider
                  : LiquidGlassTokens.lightHairlineDivider,
              width: 0.5,
            ),
          ),
        ),
      );
      glassFlexibleSpace = ClipRect(
        child: reduced
            ? barFill
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: barFill,
              ),
      );
    }

    final scaffold = Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: resolvedTitle,
        actions: actions,
        bottom: appBarBottom,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        flexibleSpace: glassFlexibleSpace,
      ),
      body: body,
      bottomNavigationBar: bottomNavigationBar,
      floatingActionButton: floatingActionButton,
    );

    if (embedded) return scaffold;
    return StudioAmbientBackdrop(child: scaffold);
  }
}

/// 与「我的」页统一风格的彩色圆角图标徽章，适配浅色/深色毛玻璃卡片。
class SettingIconBadge extends StatelessWidget {
  final IconData? icon;
  final Widget? child;
  final Color? color;
  final double size;
  final double iconSize;

  const SettingIconBadge({
    super.key,
    this.icon,
    this.child,
    this.color,
    this.size = 34,
    this.iconSize = 18,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final tint = color ?? cs.primary;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: isDark ? 0.18 : 0.13),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: tint.withValues(alpha: isDark ? 0.24 : 0.16),
          width: 0.8,
        ),
      ),
      child:
          child ??
          Icon(
            icon,
            size: iconSize,
            color: tint,
          ),
    );
  }
}

/// Shared card section used by settings-style pages (iPhone frosted glass style).
class SettingsSection extends StatelessWidget {
  final IconData? icon;
  final Color? iconColor;
  final String? title;
  final String? description;
  final Widget? trailing;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;

  const SettingsSection({
    super.key,
    this.icon,
    this.iconColor,
    this.title,
    this.description,
    this.trailing,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final reduced = prefersReducedMotion(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final tt = Theme.of(context).textTheme;
    final hasHeader = title != null || icon != null || description != null;
    final radius = BorderRadius.circular(LiquidGlassTokens.radiusLg);

    // 严格遵守 Liquid Glass Layer 3 单层暗色内嵌卡规范：
    // 暗色模式采用 rgba(0,0,0,0.22) + 0.5px 细边框，杜绝玻璃叠玻璃与双层描边。
    final cardDecoration = BoxDecoration(
      borderRadius: radius,
      color: color != null
          ? color!.withValues(alpha: reduced ? 0.88 : (isDark ? 0.32 : 0.72))
          : (isDark
                ? (reduced
                      ? LiquidGlassTokens.darkInsetCardReduced
                      : LiquidGlassTokens.darkInsetCard)
                : LiquidGlassTokens.lightInsetCard),
      border: Border.all(
        color: isDark
            ? (highContrast
                  ? LiquidGlassTokens.highContrastStroke
                  : LiquidGlassTokens.cardSubtleBorder)
            : LiquidGlassTokens.lightCardSubtleBorder,
        width: highContrast ? 1.0 : 0.5,
      ),
    );

    final innerCard = DecoratedBox(
      decoration: cardDecoration,
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hasHeader) ...[
              if (title != null || icon != null)
                Row(
                  children: [
                    if (icon != null) ...[
                      SettingIconBadge(
                        icon: icon,
                        color: iconColor ?? cs.primary,
                        size: 32,
                        iconSize: 17,
                      ),
                      const SizedBox(width: AppSpacing.md),
                    ],
                    if (title != null)
                      Expanded(
                        child: Text(
                          title!,
                          style: (tt.titleSmall ?? tt.titleMedium)?.copyWith(
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.1,
                          ),
                        ),
                      ),
                    ?trailing,
                  ],
                ),
              if (description != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Padding(
                  padding: EdgeInsets.only(left: icon != null ? 44.0 : 0),
                  child: Text(
                    description!,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
            ],
            child,
          ],
        ),
      ),
    );

    return StudioSpotlightSurface(
      borderRadius: radius,
      child: ClipRRect(
        borderRadius: radius,
        child: innerCard,
      ),
    );
  }
}

/// A single settings row: icon + title/subtitle + trailing control.
class SettingsTile extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry contentPadding;

  const SettingsTile({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.contentPadding = const EdgeInsets.symmetric(horizontal: 16),
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      leading: icon == null ? null : Icon(icon, color: cs.onSurfaceVariant),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing:
          trailing ??
          (onTap == null
              ? null
              : Icon(Icons.chevron_right, color: cs.onSurfaceVariant)),
      contentPadding: contentPadding,
      onTap: onTap,
    );
  }
}
