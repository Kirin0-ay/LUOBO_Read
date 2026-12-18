/// 阅读器远端预取任务。
class PrefetchTask {
  PrefetchTask({
    required this.url,
    required this.priority,
    required this.seq,
    required this.epoch,
  });

  final String url;
  int priority;
  final int seq;
  final int epoch;
  int attempts = 0;
}

/// 远端预取队列：按优先级执行、按窗口合并去重、丢弃过期任务并限制并发。
///
/// 优先级数字越小越先执行（当前页后续页为 0..3，下一话开头排在剩余页之后）。
/// [addWindow] 每次传入当前阅读窗口的 URL，窗口外且优先级不高于本次末项的
/// 旧任务视为过期并丢弃；优先级更高的下一话任务保留。
class PrefetchQueue {
  PrefetchQueue({this.maxConcurrent = 2, this.maxRetries = 1});

  final int maxConcurrent;
  final int maxRetries;

  final List<PrefetchTask> _pending = <PrefetchTask>[];
  final Set<String> _pendingUrls = <String>{};
  final Set<String> _activeUrls = <String>{};
  final Set<String> _doneUrls = <String>{};
  final List<String> _doneOrder = <String>[];
  int _activeCount = 0;
  int _seq = 0;
  int _epoch = 0;

  int get activeCount => _activeCount;
  int get pendingCount => _pending.length;
  bool get isEmpty => _pending.isEmpty && _activeCount == 0;

  void _sort() {
    _pending.sort((a, b) {
      final byPriority = a.priority.compareTo(b.priority);
      return byPriority != 0 ? byPriority : a.seq.compareTo(b.seq);
    });
  }

  void _markDone(String url) {
    if (_doneUrls.add(url)) _doneOrder.add(url);
    while (_doneOrder.length > 48) {
      _doneUrls.remove(_doneOrder.removeAt(0));
    }
  }

  void addWindow(
    List<String> urls, {
    int priorityBase = 0,
    int maxItems = 4,
    bool replaceWindow = true,
  }) {
    final unique = <String>[];
    final seen = <String>{};
    for (final url in urls) {
      if (seen.add(url)) unique.add(url);
    }
    final window = unique.take(maxItems).toList();
    if (window.isEmpty) return;
    final windowSet = window.toSet();
    final maxPriority = priorityBase + window.length - 1;
    for (var i = 0; i < window.length; i++) {
      final url = window[i];
      if (_activeUrls.contains(url) || _doneUrls.contains(url)) continue;
      final priority = priorityBase + i;
      final index = _pending.indexWhere((task) => task.url == url);
      if (index >= 0) {
        if (priority < _pending[index].priority) {
          _pending[index].priority = priority;
        }
        continue;
      }
      _pending.add(
        PrefetchTask(url: url, priority: priority, seq: _seq++, epoch: _epoch),
      );
      _pendingUrls.add(url);
    }
    if (replaceWindow) {
      _pending.removeWhere((task) {
        if (windowSet.contains(task.url)) return false;
        if (task.priority > maxPriority) return false;
        _pendingUrls.remove(task.url);
        return true;
      });
    }
    _sort();
  }

  PrefetchTask? takeNext() {
    if (_activeCount >= maxConcurrent || _pending.isEmpty) return null;
    final task = _pending.removeAt(0);
    _pendingUrls.remove(task.url);
    _activeUrls.add(task.url);
    _activeCount++;
    return task;
  }

  /// 结束任务：成功时记录已完成；失败且还有重试次数时返回 true，
  /// 调用方延迟后调用 [requeue] 重新入队。
  bool complete(PrefetchTask task, {required bool failed}) {
    _activeUrls.remove(task.url);
    if (_activeCount > 0) _activeCount--;
    final stale = task.epoch != _epoch;
    if (!failed && !stale) _markDone(task.url);
    if (failed && !stale && task.attempts < maxRetries) {
      task.attempts++;
      return true;
    }
    return false;
  }

  void requeue(PrefetchTask task) {
    if (task.epoch != _epoch) return;
    if (_activeUrls.contains(task.url) ||
        _pendingUrls.contains(task.url) ||
        _doneUrls.contains(task.url)) {
      return;
    }
    _pending.add(task);
    _pendingUrls.add(task.url);
    _sort();
  }

  /// 按优先级返回当前需要交给服务端的 URL 快照（未开始的任务在前）。
  List<String> desiredUrls({int limit = 8}) {
    final urls = <String>[];
    final seen = <String>{};
    for (final task in _pending) {
      if (seen.add(task.url)) urls.add(task.url);
      if (urls.length >= limit) return urls;
    }
    for (final url in _activeUrls) {
      if (seen.add(url)) urls.add(url);
      if (urls.length >= limit) break;
    }
    return urls;
  }

  /// 换章/刷新时清空尚未开始的旧任务；已在途的请求自然结束，不再触发重试。
  void reset() {
    _pending.clear();
    _pendingUrls.clear();
    _doneUrls.clear();
    _doneOrder.clear();
    _epoch++;
  }
}
