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

  static void syncTitleBar(ThemeData theme) {
    if (!Platform.isWindows) return;
    final argb = theme.colorScheme.surfaceContainer.toARGB32();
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
