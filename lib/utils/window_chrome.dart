import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Windows 窗口标题栏外观同步：颜色跟随应用页面背景，并隐藏标题栏左侧的
/// 软件图标与标题文字（保留右侧最小化/最大化/关闭按钮）。
abstract final class WindowChrome {
  static const MethodChannel _channel = MethodChannel('luobo/window');
  static int? _lastColor;
  static bool? _lastDark;

  /// 桌面端统一外框底色（顶部窗口标题栏、左侧导航栏与外框留白共用，保证零色差衔接）。
  static Color frameColor(ThemeData theme) {
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    if (isDark) {
      if (cs.surface == Colors.black) return const Color(0xFF07080C);
      return Color.alphaBlend(
        cs.primary.withValues(alpha: 0.05),
        const Color(0xFF0E1017),
      );
    }
    return Color.alphaBlend(
      cs.primary.withValues(alpha: 0.045),
      const Color(0xFFF2F3F7),
    );
  }

  static void syncTitleBar(ThemeData theme) {
    if (!Platform.isWindows) return;
    final argb = frameColor(theme).toARGB32();
    final dark = theme.brightness == Brightness.dark;
    if (argb == _lastColor && dark == _lastDark) return;
    _lastColor = argb;
    _lastDark = dark;
    unawaited(
      _channel
          .invokeMethod<void>('setTitleBarColor', {'color': argb, 'dark': dark})
          .catchError((Object _) {}),
    );
  }
}
