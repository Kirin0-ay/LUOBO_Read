import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 电脑书库（本地书库远程模式）的一次 HTTP 响应。
class RemoteLibraryHttpResponse {
  const RemoteLibraryHttpResponse({
    required this.statusCode,
    required this.bytes,
    this.contentType,
  });

  final int statusCode;
  final Uint8List bytes;
  final String? contentType;
}

/// 与电脑书库服务通信共享的 keep-alive `HttpClient`。
///
/// 本地书库页面如果每页都新建连接并强制关闭，在 Tailscale/DERP 中转或
/// 高延迟网络下会反复付出 TCP 握手与慢启动成本。这里复用连接池，遇到
/// 空闲连接失效（网络切换、服务重启）时重建客户端并重试。
class RemoteLibraryHttp {
  RemoteLibraryHttp._();

  static HttpClient _client = _createClient();

  static HttpClient _createClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 60)
    ..maxConnectionsPerHost = 6;

  static void _reset(HttpClient failed) {
    if (identical(_client, failed)) {
      _client = _createClient();
    }
    try {
      failed.close(force: true);
    } catch (_) {}
  }

  static bool _retryableStatus(int status) =>
      status == HttpStatus.requestTimeout ||
      status == HttpStatus.tooManyRequests ||
      status >= 500;

  static Future<RemoteLibraryHttpResponse> get(
    String url, {
    Duration headerTimeout = const Duration(seconds: 20),
    Duration streamTimeout = const Duration(seconds: 30),
    int maxAttempts = 2,
  }) async {
    final uri = Uri.parse(url);
    Object? lastError;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final client = _client;
      try {
        final request = await client
            .getUrl(uri)
            .timeout(const Duration(seconds: 15));
        final response = await request.close().timeout(headerTimeout);
        final status = response.statusCode;
        final contentType = response.headers.contentType?.mimeType;
        if (status != HttpStatus.ok) {
          await response.drain<void>().timeout(const Duration(seconds: 5));
          if (_retryableStatus(status) && attempt < maxAttempts - 1) {
            _reset(client);
            await Future<void>.delayed(
              Duration(milliseconds: 200 * (attempt + 1)),
            );
            continue;
          }
          return RemoteLibraryHttpResponse(
            statusCode: status,
            bytes: Uint8List(0),
            contentType: contentType,
          );
        }
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response.timeout(streamTimeout)) {
          builder.add(chunk);
        }
        return RemoteLibraryHttpResponse(
          statusCode: status,
          bytes: builder.takeBytes(),
          contentType: contentType,
        );
      } catch (error) {
        lastError = error;
        _reset(client);
        if (attempt < maxAttempts - 1) {
          await Future<void>.delayed(
            Duration(milliseconds: 200 * (attempt + 1)),
          );
          continue;
        }
      }
    }
    throw lastError ?? HttpException('电脑书库请求失败', uri: uri);
  }

  static Future<RemoteLibraryHttpResponse> postJson(
    String url,
    Object payload, {
    Duration headerTimeout = const Duration(seconds: 12),
    Duration streamTimeout = const Duration(seconds: 12),
    int maxAttempts = 1,
  }) {
    final body = utf8.encode(jsonEncode(payload));
    return _post(
      url,
      body,
      'application/json; charset=utf-8',
      headerTimeout: headerTimeout,
      streamTimeout: streamTimeout,
      maxAttempts: maxAttempts,
    );
  }

  static Future<RemoteLibraryHttpResponse> _post(
    String url,
    List<int> body,
    String contentType, {
    required Duration headerTimeout,
    required Duration streamTimeout,
    required int maxAttempts,
  }) async {
    final uri = Uri.parse(url);
    Object? lastError;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final client = _client;
      try {
        final request = await client
            .postUrl(uri)
            .timeout(const Duration(seconds: 12));
        request.headers.set(HttpHeaders.contentTypeHeader, contentType);
        request.headers.set(HttpHeaders.contentLengthHeader, body.length);
        request.add(body);
        final response = await request.close().timeout(headerTimeout);
        final status = response.statusCode;
        final responseType = response.headers.contentType?.mimeType;
        if (status != HttpStatus.ok) {
          await response.drain<void>().timeout(const Duration(seconds: 5));
          if (_retryableStatus(status) && attempt < maxAttempts - 1) {
            _reset(client);
            await Future<void>.delayed(
              Duration(milliseconds: 200 * (attempt + 1)),
            );
            continue;
          }
          return RemoteLibraryHttpResponse(
            statusCode: status,
            bytes: Uint8List(0),
            contentType: responseType,
          );
        }
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response.timeout(streamTimeout)) {
          builder.add(chunk);
        }
        return RemoteLibraryHttpResponse(
          statusCode: status,
          bytes: builder.takeBytes(),
          contentType: responseType,
        );
      } catch (error) {
        lastError = error;
        _reset(client);
        if (attempt < maxAttempts - 1) {
          await Future<void>.delayed(
            Duration(milliseconds: 200 * (attempt + 1)),
          );
          continue;
        }
      }
    }
    throw lastError ?? HttpException('电脑书库请求失败', uri: uri);
  }
}
