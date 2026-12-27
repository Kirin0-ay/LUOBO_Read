import 'package:flutter/material.dart';

import '../theme/app_radius.dart';
import 'studio_motion.dart';

/// 右下角悬浮「回到顶部」按钮。
///
/// 方形 FilledButton：primaryContainer 底 + 零内边距固定 48px，
/// 保证正方形且图标居中。书架、搜索、推荐/榜单等列表页共用。
class BackToTopButton extends StatelessWidget {
  final VoidCallback onPressed;

  final String? tooltip;

  const BackToTopButton({super.key, required this.onPressed, this.tooltip});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final button = StudioMagnet(
      maxOffset: 5,
      child: StudioClickSpark(
        sparkRadius: 24,
        child: StudioPressScale(
          pressedScale: 0.94,
          child: StudioGlassSurface(
            borderRadius: AppRadius.mdR,
            child: SizedBox.square(
              dimension: 46,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: AppRadius.mdR,
                  onTap: onPressed,
                  child: Icon(
                    Icons.arrow_upward_rounded,
                    color: cs.onSurface,
                    size: 22,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}
