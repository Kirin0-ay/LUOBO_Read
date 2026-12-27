import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_spacing.dart';
import '../theme/liquid_glass_tokens.dart';
import 'liquid_ui_controls.dart';

/// 漫画、JMComic 与轻小说首页共用的响应式封面网格配置。
abstract final class ResponsiveCoverGrid {
  static const double narrowCardWidth = 112.0;
  static const double wideCardWidth = 150.0;
  static const double mediumCardWidth = 120.0;
  static const double defaultSpacing = AppSpacing.md;
  static const double defaultMangaAspectRatio = 0.55;

  /// 根据可用宽度计算响应式列数：手机端紧凑排布，宽屏按目标卡宽自然铺满。
  static int columnCount(double width, {double spacing = defaultSpacing}) {
    if (width < 640) {
      return math.max(2, (width / (narrowCardWidth + spacing)).ceil());
    }
    final targetWidth = width >= 1400 ? wideCardWidth : mediumCardWidth;
    return math.max(3, (width / (targetWidth + spacing)).floor());
  }

  /// 漫画与 JMComic 首页使用的统一封面网格代理。
  static SliverGridDelegateWithFixedCrossAxisCount mangaDelegate(
    double width, {
    double aspectRatio = defaultMangaAspectRatio,
    double spacing = defaultSpacing,
  }) {
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columnCount(width, spacing: spacing),
      childAspectRatio: aspectRatio,
      mainAxisSpacing: spacing,
      crossAxisSpacing: spacing,
    );
  }

  /// 轻小说首页与筛选页使用的统一封面网格代理（随系统字号缩放预留文字区高度）。
  static SliverGridDelegateWithFixedCrossAxisCount novelDelegate(
    BuildContext context,
    double width, {
    double spacing = defaultSpacing,
  }) {
    final columns = columnCount(width, spacing: spacing);
    final coverWidth = math.max(
      1.0,
      (width - spacing * (columns - 1)) / columns,
    );
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      crossAxisSpacing: spacing,
      mainAxisSpacing: spacing,
      mainAxisExtent:
          coverWidth * 1.42 + MediaQuery.textScalerOf(context).scale(50),
    );
  }
}

/// 首页分区面板的语义色调：遵循 AuthKit 午夜磨砂玻璃与冷冰薄雾面板体系。
enum HomePanelTone { updated, popular, finished, search }

/// 首页分区面板在浅色与深色模式下的统一配色解析结果。
class HomePanelStyle {
  const HomePanelStyle({
    required this.accentColor,
    required this.panelColor,
    required this.borderColor,
    required this.pillTrackColor,
  });

  final Color accentColor;
  final Color panelColor;
  final Color borderColor;
  final Color pillTrackColor;

  static HomePanelStyle resolve(ColorScheme cs, HomePanelTone tone) {
    final isDark = cs.brightness == Brightness.dark;
    return HomePanelStyle(
      accentColor: cs.onSurface,
      panelColor: Colors.transparent,
      borderColor: Colors.transparent,
      pillTrackColor: isDark
          ? LiquidGlassTokens.darkSegmentTrack
          : LiquidGlassTokens.lightSegmentTrack,
    );
  }
}

/// 首页分区头部右侧的排序切换胶囊选项。
class HomeOrderingPillOption {
  const HomeOrderingPillOption({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
}

/// 漫画与轻小说首页共用的排序切换胶囊组。
class HomeOrderingPillBar extends StatelessWidget {
  const HomeOrderingPillBar({
    super.key,
    required this.options,
    required this.accentColor,
    required this.trackColor,
  });

  final List<HomeOrderingPillOption> options;
  final Color accentColor;
  final Color trackColor;

  @override
  Widget build(BuildContext context) {
    final selectedIdx = options.indexWhere((o) => o.selected);
    final currentIdx = selectedIdx < 0 ? 0 : selectedIdx;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    return LiquidGlassSegmented<int>(
      height: wide ? 38 : 40,
      padding: 3.0,
      value: currentIdx,
      items: [
        for (int i = 0; i < options.length; i++)
          LiquidGlassSegmentedItem<int>(value: i, label: options[i].label),
      ],
      onChanged: (idx) {
        if (idx >= 0 && idx < options.length) {
          options[idx].onTap();
        }
      },
    );
  }
}
