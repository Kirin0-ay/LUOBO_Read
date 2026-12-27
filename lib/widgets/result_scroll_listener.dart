import 'package:flutter/material.dart';

/// 结果列表的回顶显隐和近底加载；不处理内嵌列表或横向筛选条。
class ResultScrollListener extends StatefulWidget {
  const ResultScrollListener({
    super.key,
    required this.child,
    required this.canScrollUp,
    required this.onCanScrollUpChanged,
    this.onLoadMore,
    this.autoFillViewport = false,
  });

  final Widget child;
  final bool canScrollUp;
  final ValueChanged<bool> onCanScrollUpChanged;
  final VoidCallback? onLoadMore;

  /// 内容不足一屏时自动请求下一页，直到铺满视口或没有更多数据。
  final bool autoFillViewport;

  @override
  State<ResultScrollListener> createState() => _ResultScrollListenerState();
}

class _ResultScrollListenerState extends State<ResultScrollListener> {
  late bool _canScrollUp = widget.canScrollUp;
  ScrollMetrics? _lastMetrics;
  bool _autoFillScheduled = false;

  @override
  void didUpdateWidget(covariant ResultScrollListener oldWidget) {
    super.didUpdateWidget(oldWidget);
    _canScrollUp = widget.canScrollUp;
    if (widget.autoFillViewport &&
        widget.onLoadMore != null &&
        (oldWidget.onLoadMore == null || !oldWidget.autoFillViewport)) {
      _scheduleAutoFill();
    }
  }

  void _scheduleAutoFill() {
    if (_autoFillScheduled) return;
    _autoFillScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoFillScheduled = false;
      if (!mounted || !widget.autoFillViewport) return;
      final metrics = _lastMetrics;
      if (metrics == null) return;
      if (metrics.extentAfter < 360) {
        widget.onLoadMore?.call();
      }
    });
  }

  void _updateScrollability(ScrollMetrics metrics) {
    final next =
        metrics.pixels > metrics.minScrollExtent &&
        metrics.maxScrollExtent > metrics.minScrollExtent;
    if (next == _canScrollUp) return;
    // 同一帧可能往返滚动，按最近一次通知去重，不能用上次 build 的快照。
    _canScrollUp = next;
    widget.onCanScrollUpChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        if (notification.depth == 0 &&
            notification.metrics.axis == Axis.vertical) {
          final metrics = notification.metrics;
          _updateScrollability(metrics);
          if (widget.autoFillViewport) {
            _lastMetrics = metrics;
            if (metrics.extentAfter < 360) {
              _scheduleAutoFill();
            }
          }
        }
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.depth != 0 ||
              notification.metrics.axis != Axis.vertical) {
            return false;
          }
          final metrics = notification.metrics;
          _updateScrollability(metrics);
          if ((notification is ScrollUpdateNotification ||
                  notification is ScrollEndNotification) &&
              metrics.pixels > metrics.minScrollExtent &&
              metrics.extentAfter < 300) {
            widget.onLoadMore?.call();
          }
          return false;
        },
        child: widget.child,
      ),
    );
  }
}
