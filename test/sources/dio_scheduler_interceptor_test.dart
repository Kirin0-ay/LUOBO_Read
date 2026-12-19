import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/sources/dio_scheduler_interceptor.dart';
import 'package:luobo_read/sources/request_scheduler.dart';

void main() {
  test('acquire/release 控制并发并在释放后启动等待请求', () async {
    final scheduler = RequestScheduler(
      maxConcurrent: 1,
      minInterval: Duration.zero,
      now: () => DateTime(2026),
    );

    final first = await scheduler.acquire();
    expect(scheduler.activeCount, 1);

    final secondFuture = scheduler.acquire();
    await Future<void>.delayed(Duration.zero);
    expect(scheduler.activeCount, 1);
    expect(scheduler.pendingCount, 1);

    first.release();
    first.release();
    final second = await secondFuture;
    expect(scheduler.activeCount, 1);
    expect(scheduler.pendingCount, 0);
    second.release();
    expect(scheduler.activeCount, 0);
  });

  test('Dio 拦截器在成功和失败后都会释放槽位', () async {
    final scheduler = RequestScheduler(
      maxConcurrent: 1,
      minInterval: Duration.zero,
      now: () => DateTime(2026),
    );
    final dio = Dio();
    dio.httpClientAdapter = _StubAdapter();
    dio.interceptors.add(RequestSchedulerInterceptor(scheduler: scheduler));

    final ok = await dio.get<String>('https://example.com/ok');
    expect(ok.data, 'ok');
    expect(scheduler.activeCount, 0);

    await expectLater(
      dio.get<String>('https://example.com/fail'),
      throwsA(isA<DioException>()),
    );
    expect(scheduler.activeCount, 0);
    expect(scheduler.pendingCount, 0);
  });
}

class _StubAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path.endsWith('/fail')) {
      return ResponseBody.fromString(
        'error',
        500,
        headers: <String, List<String>>{
          Headers.contentTypeHeader: <String>[Headers.textPlainContentType],
        },
      );
    }
    return ResponseBody.fromString(
      'ok',
      200,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>[Headers.textPlainContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
