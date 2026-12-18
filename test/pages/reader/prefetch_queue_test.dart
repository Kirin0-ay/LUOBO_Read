import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/pages/reader/prefetch_queue.dart';

void main() {
  test('按优先级执行并限制并发', () {
    final queue = PrefetchQueue();
    queue.addWindow(['a', 'b', 'c', 'd']);
    final first = queue.takeNext()!;
    final second = queue.takeNext()!;
    expect([first.url, second.url], ['a', 'b']);
    expect(queue.takeNext(), isNull);
    expect(queue.activeCount, 2);

    queue.complete(first, failed: false);
    final third = queue.takeNext()!;
    expect(third.url, 'c');
    expect(queue.activeCount, 2);
  });

  test('窗口更新丢弃过期任务但保留更高优先级的下一话任务', () {
    final queue = PrefetchQueue();
    queue.addWindow(['a', 'b', 'c', 'd']);
    queue.addWindow(['next1', 'next2'], priorityBase: 4, replaceWindow: false);
    // 当前页前进：b 之后的有效窗口含 c、d、next1、next2。
    queue.addWindow(['c', 'd', 'next1', 'next2']);
    final urls = <String>[];
    for (var i = 0; i < 4; i++) {
      final task = queue.takeNext();
      if (task == null) break;
      urls.add(task.url);
      queue.complete(task, failed: false);
    }
    expect(urls, ['c', 'd', 'next1', 'next2']);

    // 跳到更远窗口时，低优先级旧任务被丢弃。
    queue.addWindow(['x', 'y']);
    queue.addWindow(['y', 'z']);
    final remaining = <String>[];
    while (true) {
      final task = queue.takeNext();
      if (task == null) break;
      remaining.add(task.url);
      queue.complete(task, failed: false);
    }
    expect(remaining, ['y', 'z']);
  });

  test('重复 URL 去重且已完成的不再重复请求', () {
    final queue = PrefetchQueue();
    queue.addWindow(['a', 'a', 'b']);
    expect(queue.desiredUrls(), ['a', 'b']);
    final first = queue.takeNext()!;
    expect(first.url, 'a');
    queue.complete(first, failed: false);
    queue.addWindow(['a', 'b', 'c']);
    final remaining = <String>[];
    while (true) {
      final task = queue.takeNext();
      if (task == null) break;
      remaining.add(task.url);
      queue.complete(task, failed: false);
    }
    expect(remaining, ['b', 'c']);
  });

  test('失败有限重试并在重置后不重试', () {
    final queue = PrefetchQueue();
    queue.addWindow(['a']);
    final task = queue.takeNext()!;
    expect(queue.complete(task, failed: true), isTrue);
    queue.requeue(task);
    final retried = queue.takeNext()!;
    expect(retried.url, 'a');
    expect(queue.complete(retried, failed: true), isFalse);
    expect(queue.takeNext(), isNull);

    queue.addWindow(['b']);
    final active = queue.takeNext()!;
    queue.reset();
    expect(queue.complete(active, failed: true), isFalse);
    expect(queue.takeNext(), isNull);
    expect(queue.desiredUrls(), isEmpty);
  });
}
