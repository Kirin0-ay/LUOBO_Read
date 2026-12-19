import 'package:dio/dio.dart';

import 'request_scheduler.dart';

/// 将 Dio 请求接入统一的 [RequestScheduler]（并发限制 + 请求间隔）。
class RequestSchedulerInterceptor extends Interceptor {
  RequestSchedulerInterceptor({required this.scheduler});

  final RequestScheduler scheduler;
  static const String _leaseKey = '_source_scheduler_lease';

  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    try {
      final lease = await scheduler.acquire();
      options.extra[_leaseKey] = lease;
      handler.next(options);
    } catch (error, stackTrace) {
      handler.reject(
        DioException(
          requestOptions: options,
          error: error,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    _release(response.requestOptions);
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    _release(err.requestOptions);
    handler.next(err);
  }

  void _release(RequestOptions options) {
    final lease = options.extra.remove(_leaseKey);
    if (lease is RequestLease) lease.release();
  }
}
