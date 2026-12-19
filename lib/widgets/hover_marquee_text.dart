import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 单行文字：放得下时正常显示，超出宽度时鼠标悬停自动左右往返滚动。
class HoverMarqueeText extends StatefulWidget {
  const HoverMarqueeText({
    super.key,
    required this.text,
    this.style,
    this.maxWidth = double.infinity,
  });

  final String text;
  final TextStyle? style;
  final double maxWidth;

  @override
  State<HoverMarqueeText> createState() => _HoverMarqueeTextState();
}

class _HoverMarqueeTextState extends State<HoverMarqueeText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  );
  bool _hovering = false;
  double _overflow = 0;

  @override
  void didUpdateWidget(covariant HoverMarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text || oldWidget.style != widget.style) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _syncAnimation() {
    if (!mounted) return;
    if (_hovering && _overflow > 0.5) {
      final ms = (_overflow * 30).clamp(900.0, 6000.0).round();
      _controller.duration = Duration(milliseconds: ms);
      if (!_controller.isAnimating) _controller.repeat(reverse: true);
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = widget.maxWidth.isFinite
            ? math.min(widget.maxWidth, constraints.maxWidth)
            : constraints.maxWidth;
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          textDirection: Directionality.of(context),
          maxLines: 1,
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final textWidth = painter.width;
        final textHeight = painter.height;
        painter.dispose();
        final visibleWidth = math.min(textWidth, maxWidth);
        final overflow = math.max(0.0, textWidth - maxWidth);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_overflow != overflow) {
            _overflow = overflow;
            _syncAnimation();
          }
        });
        return MouseRegion(
          onEnter: (_) {
            setState(() => _hovering = true);
            _syncAnimation();
          },
          onExit: (_) {
            setState(() => _hovering = false);
            _syncAnimation();
          },
          child: SizedBox(
            width: visibleWidth,
            height: textHeight,
            child: ClipRect(
              child: Stack(
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    child: AnimatedBuilder(
                      animation: _controller,
                      builder: (_, child) => Transform.translate(
                        offset: Offset(-overflow * _controller.value, 0),
                        child: child,
                      ),
                      child: Text(
                        widget.text,
                        maxLines: 1,
                        softWrap: false,
                        style: style,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
