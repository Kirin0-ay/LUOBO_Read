import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// LUOBO Read 清爽现代二次元风 SVG 图标注册表。
///
/// 配合 pubspec.yaml 中的 `assets/icons/` 使用，支持自动适配浅色、深色、AMOLED 及动态取色主题。
@immutable
class AppIcons {
  const AppIcons._();

  // 主导航（线框 / 实心成对）
  static const String navComicOutline = 'assets/icons/nav_comic_outline.svg';
  static const String navComicFilled = 'assets/icons/nav_comic_filled.svg';
  static const String navNovelOutline = 'assets/icons/nav_novel_outline.svg';
  static const String navNovelFilled = 'assets/icons/nav_novel_filled.svg';
  static const String navBookshelfOutline = 'assets/icons/nav_bookshelf_outline.svg';
  static const String navBookshelfFilled = 'assets/icons/nav_bookshelf_filled.svg';
  static const String navBrowseOutline = 'assets/icons/nav_browse_outline.svg';
  static const String navBrowseFilled = 'assets/icons/nav_browse_filled.svg';
  static const String navProfileOutline = 'assets/icons/nav_profile_outline.svg';
  static const String navProfileFilled = 'assets/icons/nav_profile_filled.svg';

  // 发现与书库
  static const String search = 'assets/icons/ic_search.svg';
  static const String ranking = 'assets/icons/ic_ranking.svg';
  static const String random = 'assets/icons/ic_random.svg';
  static const String localComic = 'assets/icons/ic_local_comic.svg';
  static const String pcLibrary = 'assets/icons/ic_pc_library.svg';
  static const String sync = 'assets/icons/ic_sync.svg';
  static const String download = 'assets/icons/ic_download.svg';
  static const String source = 'assets/icons/ic_source.svg';
  static const String theme = 'assets/icons/ic_theme.svg';
  static const String settings = 'assets/icons/ic_settings.svg';

  // 阅读器工具
  static const String upscaleAi = 'assets/icons/ic_upscale_ai.svg';
  static const String autoCrop = 'assets/icons/ic_auto_crop.svg';
  static const String readVertical = 'assets/icons/ic_read_vertical.svg';
  static const String readHorizontal = 'assets/icons/ic_read_horizontal.svg';
  static const String readDouble = 'assets/icons/ic_read_double.svg';
  static const String catalog = 'assets/icons/ic_catalog.svg';
  static const String bookmarkOutline = 'assets/icons/ic_bookmark_outline.svg';
  static const String bookmarkFilled = 'assets/icons/ic_bookmark_filled.svg';
  static const String comment = 'assets/icons/ic_comment.svg';
  static const String autoScroll = 'assets/icons/ic_auto_scroll.svg';
  static const String brightnessDim = 'assets/icons/ic_brightness_dim.svg';
  static const String tapZone = 'assets/icons/ic_tap_zone.svg';
  static const String refresh = 'assets/icons/ic_refresh.svg';
  static const String back = 'assets/icons/ic_back.svg';
}

/// 统一渲染 [AppIcons] SVG 的轻量组件，自动跟随 [IconTheme] 颜色与尺寸。
class AppSvgIcon extends StatelessWidget {
  final String assetPath;
  final double? size;
  final Color? color;
  final String? semanticsLabel;

  const AppSvgIcon(
    this.assetPath, {
    super.key,
    this.size,
    this.color,
    this.semanticsLabel,
  });

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final resolvedSize = size ?? iconTheme.size ?? 24;
    final resolvedColor = color ?? iconTheme.color;
    return SvgPicture.asset(
      assetPath,
      width: resolvedSize,
      height: resolvedSize,
      semanticsLabel: semanticsLabel,
      colorFilter: resolvedColor == null
          ? null
          : ColorFilter.mode(resolvedColor, BlendMode.srcIn),
    );
  }
}
