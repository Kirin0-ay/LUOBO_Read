import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../models/user_manager.dart';
import 'app_logger.dart';
import 'upscale_engine.dart';

/// MangaJaNai 超分。
///
/// - 配置了「超分服务器地址」时：把原图字节 POST 到远端 `/upscale`（手机端用，
///   由电脑执行超分并返回图片字节）。
/// - 未配置地址且运行在 Windows 时：进程内 `dart:ffi` 直接调用 `aji.dll`。
/// - 其他情况或失败时返回 null，调用方回退原图。
class UpscaleService {
  UpscaleService._();

  static final _client = _UpscaleWorkerClient();
  // 网络切换（Wi-Fi ↔ 移动数据 / Tailscale 重连）后，旧连接池里的 keep-alive
  // 连接已经失效；继续复用会让当前页请求在未到达服务端前就失败。失败时强制
  // 重建客户端，新连接会走上当前网络。
  static HttpClient _remoteClient = _newRemoteClient();

  static HttpClient _newRemoteClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 8);

  // 连续翻页会快速触发多次 /prefetch：只保留最新一批并串行合并发送，
  // 避免旧批次晚到覆盖新批次（服务端按收到的 URL 窗口更新预取队列）。
  static List<String> _pendingPrefetchUrls = const <String>[];
  static bool _prefetchSenderRunning = false;

  static void _resetRemoteClient(HttpClient failed) {
    if (identical(_remoteClient, failed)) {
      _remoteClient = _newRemoteClient();
    }
    try {
      failed.close();
    } catch (_) {}
  }

  static Future<Uint8List?> upscale(
    Uint8List bytes, {
    String contentType = 'application/octet-stream',
    Duration timeout = const Duration(seconds: 240),
  }) async {
    final base = _normalizeServerBase(UserManager().readerUpscaleServerUrl);
    if (base.isNotEmpty) {
      return _upscaleRemote(
        bytes,
        base,
        contentType: contentType,
        timeout: timeout,
      );
    }
    if (!Platform.isWindows) return null;
    return _upscaleLocal(bytes, timeout: timeout);
  }

  /// 把当前预取窗口快照发给电脑后台预取（电脑端顺序下载+低优先级超分）。
  static Future<void> prefetchUrls(List<String> urls) async {
    final base = _normalizeServerBase(UserManager().readerUpscaleServerUrl);
    if (base.isEmpty || urls.isEmpty) return;
    _pendingPrefetchUrls = List<String>.unmodifiable(urls);
    if (_prefetchSenderRunning) return;
    _prefetchSenderRunning = true;
    try {
      while (_pendingPrefetchUrls.isNotEmpty) {
        final batch = _pendingPrefetchUrls;
        _pendingPrefetchUrls = const <String>[];
        await _sendPrefetchBatch(base, batch);
      }
    } finally {
      _prefetchSenderRunning = false;
    }
  }

  static Future<void> _sendPrefetchBatch(String base, List<String> urls) async {
    final client = _remoteClient;
    try {
      final body = utf8.encode(jsonEncode({'urls': urls}));
      final request = await client
          .postUrl(Uri.parse('$base/prefetch'))
          .timeout(const Duration(seconds: 6));
      request.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      request.headers.set(HttpHeaders.contentLengthHeader, body.length);
      request.add(body);
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      await response.drain<void>();
    } catch (_) {
      _resetRemoteClient(client);
    }
  }

  /// 远端模式：只把图片 URL 发给服务器，由电脑下载原图并超分，直接返回结果。
  /// [lowPriority] 为 true 时后台预取任务在电脑 GPU 队列中优先级较低。
  static Future<Uint8List?> upscaleFromUrl(
    String url, {
    bool lowPriority = false,
    Duration timeout = const Duration(seconds: 240),
  }) async {
    final base = _normalizeServerBase(UserManager().readerUpscaleServerUrl);
    if (base.isEmpty || url.isEmpty) return null;
    final query = <String, String>{'url': url};
    if (lowPriority) query['priority'] = '1';
    final uri = Uri.parse('$base/upscale').replace(queryParameters: query);
    Object? lastError;
    final maxAttempts = lowPriority ? 2 : 4;
    // 低优先级预取请求使用更短超时，避免弱网下长时间占用连接。
    final effectiveTimeout = lowPriority
        ? const Duration(seconds: 60)
        : timeout;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final client = _remoteClient;
      try {
        final request = await client
            .getUrl(uri)
            .timeout(const Duration(seconds: 12));
        final response = await request.close().timeout(effectiveTimeout);
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response.timeout(effectiveTimeout)) {
          builder.add(chunk);
        }
        final data = builder.takeBytes();
        if (response.statusCode == HttpStatus.ok && data.isNotEmpty) {
          return data;
        }
        lastError = 'HTTP ${response.statusCode}';
      } catch (error) {
        lastError = error;
        _resetRemoteClient(client);
      }
      if (attempt < maxAttempts - 1) {
        await Future<void>.delayed(Duration(milliseconds: 250 * (attempt + 1)));
      }
    }
    unawaited(
      AppLogger.instance.recordWarning(
        'upscale remote failed: $lastError ($uri)',
        source: 'upscale.remote_url',
      ),
    );
    return null;
  }

  /// 根据返回图片的魔数判断类型（服务端返回 WebP，本机 FFI 返回 PNG）。
  static String mimeTypeOf(Uint8List bytes) {
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    return 'image/png';
  }

  static String _normalizeServerBase(String raw) {
    var base = raw.trim();
    if (base.isEmpty) return '';
    if (!base.startsWith('http://') && !base.startsWith('https://')) {
      base = 'http://$base';
    }
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return base;
  }

  static Future<Uint8List?> _upscaleRemote(
    Uint8List bytes,
    String base, {
    required String contentType,
    required Duration timeout,
  }) async {
    final uri = Uri.parse('$base/upscale');
    final client = _remoteClient;
    try {
      final request = await client
          .postUrl(uri)
          .timeout(const Duration(seconds: 12));
      request.headers.set(HttpHeaders.contentTypeHeader, contentType);
      request.headers.set(HttpHeaders.contentLengthHeader, bytes.length);
      request.add(bytes);
      final response = await request.close().timeout(timeout);
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        builder.add(chunk);
      }
      final data = builder.takeBytes();
      if (response.statusCode == HttpStatus.ok && data.isNotEmpty) {
        return data;
      }
      unawaited(
        AppLogger.instance.recordWarning(
          'Upscale server returned HTTP ${response.statusCode} ($uri)',
          source: 'upscale',
        ),
      );
      return null;
    } catch (error, stackTrace) {
      _resetRemoteClient(client);
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stackTrace,
          source: 'upscale.remote',
        ),
      );
      return null;
    }
  }

  static Future<Uint8List?> _upscaleLocal(
    Uint8List bytes, {
    required Duration timeout,
  }) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final width = image.width;
      final height = image.height;
      final byteData = await image.toByteData();
      image.dispose();
      codec.dispose();
      if (byteData == null || width <= 0 || height <= 0) return null;
      final rgba = Uint8List.fromList(
        byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        ),
      );

      final result = await _client.upscale(
        rgba,
        width,
        height,
        timeout: timeout,
      );
      if (result == null) return null;

      final outRgba = _toRgba(result);
      final outImage = await _decodeRgba(outRgba, result.width, result.height);
      final png = await outImage.toByteData(format: ui.ImageByteFormat.png);
      outImage.dispose();
      if (png == null) return null;
      return Uint8List.fromList(
        png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      );
    } catch (error, stackTrace) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stackTrace,
          source: 'upscale',
        ),
      );
      return null;
    }
  }

  static Uint8List _toRgba(UpscalePixels result) {
    final src = result.bytes;
    final pixels = result.width * result.height;
    final out = Uint8List(pixels * 4);
    if (result.gray) {
      for (var i = 0; i < pixels; i++) {
        final v = src[i];
        final o = i * 4;
        out[o] = v;
        out[o + 1] = v;
        out[o + 2] = v;
        out[o + 3] = 255;
      }
    } else {
      var s = 0;
      for (var i = 0; i < pixels; i++) {
        final o = i * 4;
        out[o] = src[s++];
        out[o + 1] = src[s++];
        out[o + 2] = src[s++];
        out[o + 3] = 255;
      }
    }
    return out;
  }

  static Future<ui.Image> _decodeRgba(Uint8List pixels, int width, int height) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      width,
      height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }
}

class _UpscaleWorkerClient {
  SendPort? _sendPort;
  ReceivePort? _receive;
  Future<SendPort>? _starting;
  int _nextId = 1;
  final Map<int, Completer<UpscalePixels?>> _pending = {};

  Future<SendPort> _ensureStarted() {
    final port = _sendPort;
    if (port != null) return Future.value(port);
    return _starting ??= _start().whenComplete(() {
      _starting = null;
    });
  }

  Future<SendPort> _start() async {
    final receive = ReceivePort();
    final ready = Completer<SendPort>();
    receive.listen((message) {
      if (message is SendPort) {
        if (!ready.isCompleted) ready.complete(message);
        return;
      }
      if (message is List) {
        final id = message[0] as int;
        final completer = _pending.remove(id);
        if (completer == null) return;
        final error = message[5];
        final data = message[1];
        if (error != null || data is! TransferableTypedData) {
          completer.complete(null);
          return;
        }
        final bytes = data.materialize().asUint8List();
        completer.complete(
          UpscalePixels(
            bytes: bytes,
            width: message[2] as int,
            height: message[3] as int,
            gray: message[4] as bool,
          ),
        );
      }
    });
    try {
      await Isolate.spawn(
        upscaleWorkerMain,
        receive.sendPort,
        debugName: 'mj-upscale-engine',
      );
      final port = await ready.future.timeout(const Duration(seconds: 10));
      _receive = receive;
      _sendPort = port;
      return port;
    } catch (_) {
      receive.close();
      rethrow;
    }
  }

  Future<UpscalePixels?> upscale(
    Uint8List rgba,
    int width,
    int height, {
    required Duration timeout,
  }) async {
    try {
      final port = await _ensureStarted();
      final id = _nextId++;
      final completer = Completer<UpscalePixels?>();
      _pending[id] = completer;
      port.send([
        id,
        TransferableTypedData.fromList([rgba]),
        width,
        height,
      ]);
      try {
        return await completer.future.timeout(
          timeout,
          onTimeout: () {
            _pending.remove(id);
            return null;
          },
        );
      } finally {
        _pending.remove(id);
      }
    } catch (_) {
      _reset();
      return null;
    }
  }

  void _reset() {
    _pending.clear();
    _sendPort = null;
    _receive?.close();
    _receive = null;
  }
}
