part of '../home_page.dart';

// ── Unified Grid Delegate ──

/// 与轻小说和 JMComic 首页同构的响应式漫画网格配置。
SliverGridDelegate _mangaHomeGridDelegate(double width) =>
    ResponsiveCoverGrid.mangaDelegate(width);
