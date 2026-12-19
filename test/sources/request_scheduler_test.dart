import 'dart:async';
import 'dart:math' as math;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/sources/request_scheduler.dart';

void main() {
  test('限制最大并发并按顺序启动等待中的请求', () async {
    final scheduler = RequestScheduler(
      minInterval: Duration.zero,
      now: () => DateTime(2026),
    );
    final started = <int>[];
    final gates = List<Completer<void>>.generate(3, (_) => Completer<void>());
    final futures = <Future<int>>[];
    for (var i = 0; i < 3; i++) {
      futures.add(
        scheduler.schedule(() async {
          started.add(i);
          await gates[i].future;
          return i;
        }),
      );
    }
    await Future<void>.delayed(Duration.zero);

    expect(started, <int>[0, 1]);
    expect(scheduler.activeCount, 2);
    expect(scheduler.pendingCount, 1);

    gates[0].complete();
    await Future<void>.delayed(Duration.zero);
    expect(started, <int>[0, 1, 2]);
    expect(scheduler.activeCount, 2);

    gates[1].complete();
    gates[2].complete();
    await Future.wait(futures);
    expect(scheduler.activeCount, 0);
    expect(scheduler.pendingCount, 0);
  });

  test('minInterval 保证请求启动间隔', () {
    fakeAsync((async) {
      final scheduler = RequestScheduler(
        minInterval: const Duration(milliseconds: 100),
        now: () =>
            DateTime.fromMillisecondsSinceEpoch(async.elapsed.inMilliseconds),
      );
      final starts = <int>[];
      var completed = 0;
      for (var i = 0; i < 3; i++) {
        scheduler
            .schedule(() async {
              starts.add(async.elapsed.inMilliseconds);
              return i;
            })
            .whenComplete(() => completed++);
      }
      async.flushMicrotasks();
      expect(starts, <int>[0]);

      async.elapse(const Duration(milliseconds: 99));
      expect(starts, <int>[0]);
      async.elapse(const Duration(milliseconds: 1));
      expect(starts, <int>[0, 100]);
      async.elapse(const Duration(milliseconds: 100));
      expect(starts, <int>[0, 100, 200]);
      async.flushMicrotasks();
      expect(completed, 3);
    });
  });

  test('RetryPolicy 按指数退避并优先 Retry-After', () {
    const policy = RetryPolicy(
      maxAttempts: 5,
      baseDelay: Duration(milliseconds: 100),
      maxDelay: Duration(milliseconds: 1000),
      jitterFraction: 0,
    );
    final random = math.Random(1);
    expect(
      policy.delayFor(1, random: random),
      const Duration(milliseconds: 100),
    );
    expect(
      policy.delayFor(2, random: random),
      const Duration(milliseconds: 200),
    );
    expect(
      policy.delayFor(4, random: random),
      const Duration(milliseconds: 800),
    );
    expect(
      policy.delayFor(5, random: random),
      const Duration(milliseconds: 1000),
    );
    expect(
      policy.delayFor(
        1,
        retryAfter: const Duration(seconds: 2),
        random: random,
      ),
      const Duration(milliseconds: 1000),
    );
    expect(
      policy.delayFor(
        1,
        retryAfter: const Duration(milliseconds: 300),
        random: random,
      ),
      const Duration(milliseconds: 300),
    );
    expect(RetryPolicy.isTransientStatus(429), isTrue);
    expect(RetryPolicy.isTransientStatus(503), isTrue);
    expect(RetryPolicy.isTransientStatus(404), isFalse);
  });

  test('run 在可重试失败时退避后重试直到成功', () {
    fakeAsync((async) {
      final scheduler = RequestScheduler(
        maxConcurrent: 1,
        minInterval: Duration.zero,
        now: () =>
            DateTime.fromMillisecondsSinceEpoch(async.elapsed.inMilliseconds),
      );
      var calls = 0;
      String? result;
      scheduler
          .run<String>(
            () async {
              calls++;
              if (calls < 3) throw StateError('temporary');
              return 'ok';
            },
            policy: const RetryPolicy(
              baseDelay: Duration(milliseconds: 100),
              jitterFraction: 0,
            ),
          )
          .then((value) => result = value);

      async.flushMicrotasks();
      expect(calls, 1);
      async.elapse(const Duration(milliseconds: 99));
      expect(calls, 1);
      async.elapse(const Duration(milliseconds: 1));
      async.flushMicrotasks();
      expect(calls, 2);
      async.elapse(const Duration(milliseconds: 199));
      expect(calls, 2);
      async.elapse(const Duration(milliseconds: 1));
      async.flushMicrotasks();
      expect(calls, 3);
      expect(result, 'ok');
    });
  });

  test('run 对不可重试错误立即抛出', () {
    fakeAsync((async) {
      final scheduler = RequestScheduler(
        minInterval: Duration.zero,
        now: () => DateTime(2026),
      );
      var calls = 0;
      Object? error;
      scheduler
          .run<String>(
            () async {
              calls++;
              throw StateError('fatal');
            },
            policy: const RetryPolicy(
              baseDelay: Duration(milliseconds: 100),
              jitterFraction: 0,
            ),
            retryIf: (_) => false,
          )
          .catchError((Object e) {
            error = e;
            return '';
          });
      async.flushMicrotasks();
      expect(calls, 1);
      expect(error, isA<StateError>());
    });
  });

  test('RequestCache 合并并发请求并按 TTL 失效', () async {
    var now = DateTime(2026);
    final cache = RequestCache(now: () => now);
    var loads = 0;
    final gate = Completer<String>();
    Future<String> loader() {
      loads++;
      return gate.future;
    }

    final first = cache.getOrLoad<String>(
      'chapter-1',
      ttl: const Duration(minutes: 1),
      loader: loader,
    );
    final second = cache.getOrLoad<String>(
      'chapter-1',
      ttl: const Duration(minutes: 1),
      loader: loader,
    );
    gate.complete('pages');
    expect(await first, 'pages');
    expect(await second, 'pages');
    expect(loads, 1);

    expect(
      await cache.getOrLoad<String>(
        'chapter-1',
        ttl: const Duration(minutes: 1),
        loader: () async {
          loads++;
          return 'fresh';
        },
      ),
      'pages',
    );
    expect(loads, 1);

    now = now.add(const Duration(minutes: 2));
    expect(
      await cache.getOrLoad<String>(
        'chapter-1',
        ttl: const Duration(minutes: 1),
        loader: () async {
          loads++;
          return 'reloaded';
        },
      ),
      'reloaded',
    );
    expect(loads, 2);

    expect(
      await cache.getOrLoad<String>(
        'chapter-1',
        ttl: const Duration(minutes: 1),
        loader: () async {
          loads++;
          return 'forced';
        },
        forceRefresh: true,
      ),
      'forced',
    );
    expect(loads, 3);
    cache.invalidate('chapter-1');
    expect(cache.length, 0);
  });
}
