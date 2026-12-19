import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// 失败重试策略：指数退避 + 抖动，并优先遵守服务端 `Retry-After`。
@immutable
class RetryPolicy {
  const RetryPolicy({
    this.maxAttempts = 3,
    this.baseDelay = const Duration(milliseconds: 500),
    this.maxDelay = const Duration(seconds: 30),
    this.jitterFraction = 0.2,
  });

  final int maxAttempts;
  final Duration baseDelay;
  final Duration maxDelay;
  final double jitterFraction;

  /// [retryNumber] 从 1 开始（第 1 次失败后为 1）。
  Duration delayFor(
    int retryNumber, {
    Duration? retryAfter,
    math.Random? random,
  }) {
    if (retryAfter != null && retryAfter > Duration.zero) {
      return retryAfter > maxDelay ? maxDelay : retryAfter;
    }
    final exp = retryNumber <= 1 ? 0 : retryNumber - 1;
    final maxMs = maxDelay.inMilliseconds.toDouble();
    double ms = baseDelay.inMilliseconds * math.pow(2, exp).toDouble();
    if (ms > maxMs) ms = maxMs;
    if (jitterFraction > 0 && ms > 0) {
      final rng = random ?? math.Random();
      final factor = 1 + (rng.nextDouble() * 2 - 1) * jitterFraction;
      ms = (ms * factor).clamp(0, maxMs).toDouble();
    }
    return Duration(milliseconds: ms.round());
  }

  static bool isTransientStatus(int? statusCode) {
    if (statusCode == null) return true;
    return statusCode == 408 || statusCode == 429 || statusCode >= 500;
  }
}

/// 请求调度器：按源的频率限制排队执行，限制并发并保证请求最小间隔。
class RequestScheduler {
  RequestScheduler({
    this.maxConcurrent = 2,
    this.minInterval = const Duration(milliseconds: 200),
    DateTime Function()? now,
    Future<void> Function(Duration)? sleep,
  }) : assert(maxConcurrent > 0),
       _now = now ?? DateTime.now,
       _sleep = sleep ?? Future<void>.delayed;

  final int maxConcurrent;
  final Duration minInterval;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _sleep;

  final List<Completer<void>> _waiters = <Completer<void>>[];
  int _active = 0;
  DateTime? _lastStart;
  bool _waitingForInterval = false;

  int get activeCount => _active;
  int get pendingCount => _waiters.length;

  /// 等待并占用一个请求槽位；调用方必须在完成后调用 [RequestLease.release]。
  Future<RequestLease> acquire() async {
    final ready = Completer<void>();
    _waiters.add(ready);
    _pump();
    await ready.future;
    return RequestLease._(this);
  }

  void _releaseLease() {
    if (_active > 0) _active--;
    _pump();
  }

  Future<T> schedule<T>(Future<T> Function() action) async {
    final lease = await acquire();
    try {
      return await action();
    } finally {
      lease.release();
    }
  }

  /// 执行请求并在可重试异常时按 [policy] 退避重试。
  Future<T> run<T>(
    Future<T> Function() action, {
    RetryPolicy policy = const RetryPolicy(),
    bool Function(Object error)? retryIf,
    Duration? Function(Object error)? retryAfterOf,
    math.Random? random,
  }) async {
    final attempts = policy.maxAttempts < 1 ? 1 : policy.maxAttempts;
    Object? lastError;
    StackTrace? lastStack;
    for (var attempt = 1; attempt <= attempts; attempt++) {
      try {
        return await schedule(action);
      } catch (error, stack) {
        lastError = error;
        lastStack = stack;
        final canRetry =
            attempt < attempts && (retryIf == null || retryIf(error));
        if (!canRetry) break;
        final delay = policy.delayFor(
          attempt,
          retryAfter: retryAfterOf?.call(error),
          random: random,
        );
        if (delay > Duration.zero) await _sleep(delay);
      }
    }
    Error.throwWithStackTrace(lastError!, lastStack!);
  }

  void _pump() {
    while (_active < maxConcurrent && _waiters.isNotEmpty) {
      final now = _now();
      final last = _lastStart;
      if (minInterval > Duration.zero && last != null) {
        final nextAllowed = last.add(minInterval);
        if (now.isBefore(nextAllowed)) {
          if (!_waitingForInterval) {
            _waitingForInterval = true;
            final wait = nextAllowed.difference(now);
            _sleep(wait).whenComplete(() {
              _waitingForInterval = false;
              _pump();
            });
          }
          return;
        }
      }
      final waiter = _waiters.removeAt(0);
      _active++;
      _lastStart = now;
      waiter.complete();
    }
  }
}

/// 带 TTL 的请求结果缓存，并对同一 key 的并发加载做 single-flight 合并。
class RequestCache {
  RequestCache({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final Map<String, _CacheEntry> _entries = <String, _CacheEntry>{};
  final Map<String, Future<dynamic>> _inflight = <String, Future<dynamic>>{};

  int get length => _entries.length;

  Future<T> getOrLoad<T>(
    String key, {
    required Duration ttl,
    required Future<T> Function() loader,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final entry = _entries[key];
      if (entry != null && entry.expiresAt.isAfter(_now())) {
        return entry.value as T;
      }
      final existing = _inflight[key];
      if (existing != null) return await existing as T;
    }
    final future = loader();
    _inflight[key] = future;
    try {
      final value = await future;
      if (ttl > Duration.zero) {
        _entries[key] = _CacheEntry(value, _now().add(ttl));
      }
      return value;
    } finally {
      if (identical(_inflight[key], future)) {
        unawaited(_inflight.remove(key));
      }
    }
  }

  void invalidate(String key) {
    _entries.remove(key);
  }

  void clear() {
    _entries.clear();
  }
}

class _CacheEntry {
  const _CacheEntry(this.value, this.expiresAt);

  final Object? value;
  final DateTime expiresAt;
}

/// [RequestScheduler.acquire] 返回的槽位租约，重复释放安全。
class RequestLease {
  RequestLease._(this._scheduler);

  final RequestScheduler _scheduler;
  bool _released = false;

  void release() {
    if (_released) return;
    _released = true;
    _scheduler._releaseLease();
  }
}
