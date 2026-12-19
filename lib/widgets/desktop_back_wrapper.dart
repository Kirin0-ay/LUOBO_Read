import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../utils/app_platform.dart';

/// 桌面端全局返回快捷键与鼠标侧键包装器：
/// - 键盘 Esc：若输入框聚焦则先失焦，否则返回上一页或关闭当前弹窗；
/// - 键盘 Alt + Left / 浏览器后退键：返回上一页或关闭当前弹窗；
/// - 鼠标侧键（后退键 kBackMouseButton）：返回上一页或关闭当前弹窗。
///
/// 挂载在 MaterialApp.router 的 builder 中，位于 Navigator 与各页面之上：
/// 页面自身的 Focus（如 SearchPage）和模态弹窗（Dialog / BottomSheet）会优先处理按键，
/// 未消费的返回按键才会冒泡至此安全执行 pop，避免在根页面误退出应用。
class DesktopBackWrapper extends StatelessWidget {
  const DesktopBackWrapper({
    super.key,
    required this.router,
    required this.child,
  });

  final GoRouter router;
  final Widget child;

  bool _tryPop() {
    final rootNav = router.routerDelegate.navigatorKey.currentState;
    if (rootNav != null && rootNav.canPop()) {
      unawaited(rootNav.maybePop());
      return true;
    }
    if (router.canPop()) {
      unawaited(router.routerDelegate.popRoute());
      return true;
    }
    return false;
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse) return;
    if ((event.buttons & kBackMouseButton) == 0) return;
    _tryPop();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.synthesized) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;

    final isPlainEscape =
        key == LogicalKeyboardKey.escape &&
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isMetaPressed &&
        !keyboard.isShiftPressed;

    final isAltLeft =
        key == LogicalKeyboardKey.arrowLeft &&
        keyboard.isAltPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isMetaPressed &&
        !keyboard.isShiftPressed;

    final isBrowserBack =
        (key == LogicalKeyboardKey.goBack ||
            key == LogicalKeyboardKey.browserBack) &&
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isMetaPressed &&
        !keyboard.isShiftPressed;

    if (!isPlainEscape && !isAltLeft && !isBrowserBack) {
      return KeyEventResult.ignored;
    }

    if (isPlainEscape) {
      final primaryFocus = FocusManager.instance.primaryFocus;
      final focusContext = primaryFocus?.context;
      if (focusContext != null &&
          (focusContext.widget is EditableText ||
              focusContext.findAncestorWidgetOfExactType<EditableText>() !=
                  null)) {
        primaryFocus!.unfocus();
        return KeyEventResult.handled;
      }
    }

    return _tryPop() ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    if (!AppPlatform.supportsDesktopReaderInput) {
      return child;
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handlePointerDown,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _handleKeyEvent,
        child: child,
      ),
    );
  }
}
