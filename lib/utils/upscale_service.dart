import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../models/user_manager.dart';
import 'app_logger.dart';
import 'endpoint_auto_switcher.dart';
import 'upscale_engine.dart';

/// MangaJaNai 超分。
///
/// - 配置了「超分服务器地址」时：把原图字节 POST 到远端 `/upscale`（手机端用，
///   由电脑执行超分并返回图片字节）。
/// - 未配置地址且运行在 Windows 时：优先复用本机超分服务（127.0.0.1:8765），
///   并释放进程内引擎，保证只运行一个 DirectML 引擎；服务未运行时才在进程内
///   通过 `dart:ffi` 直接调用 `aji.dll`。
/// - 其他情况或失败时返回 null，调用方回退原图。
class UpscaleService {
  UpscaleService._();

  static const String _localServerBase = 'http://127.0.0.1:8765';
  static const Duration _probeTimeout = Duration(milliseconds: 600);
  static const Duration _probeTtlRunning = Duration(seconds: 3);
  static const Duration _probeTtlStopped = Duration(seconds: 10);

  static final _client = _UpscaleWorkerClient();
  // 网络切换（Wi-Fi ↔ 移动数据 / Tailscale 重连）后，旧连接池里的 keep-alive
  // 连接已经失效；继续复用会让当前页请求在未到达服务端前就失败。失败时强制
  // 重建客户端，新连接会走上当前网络。
  static HttpClient _remoteClient = _newRemoteClient();

  static bool _localServerAvailable = false;
  static bool _localServerExpected = false;
  static DateTime _localServerProbedAt = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<bool>? _localServerProbe;

  static final EndpointAutoSwitcher _remoteSwitcher = EndpointAutoSwitcher();

  static HttpClient _newRemoteClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 8);

  static void _syncRemoteSwitcher() {
    final user = UserManager();
    _remoteSwitcher.updateConfig(
      lanUrl: _normalizeServerBase(user.readerUpscaleServerLanUrl),
      remoteUrl: _normalizeServerBase(user.readerUpscaleServerRemoteUrl),
      autoSwitch: user.readerUpscaleServerAutoSwitch,
    );
  }

  static void syncEndpointConfig() => _syncRemoteSwitcher();

  static EndpointAutoSwitcher get endpointSwitcher => _remoteSwitcher;

  static Future<String> _resolveConfiguredBase({bool force = false}) async {
    _syncRemoteSwitcher();
    if (!_remoteSwitcher.hasAddress) {
      final legacy = _normalizeServerBase(UserManager().readerUpscaleServerUrl);
      if (legacy.isNotEmpty) {
        _remoteSwitcher.updateConfig(
          lanUrl: EndpointAutoSwitcher.isTailscaleHost(legacy) ? '' : legacy,
          remoteUrl: EndpointAutoSwitcher.isTailscaleHost(legacy) ? legacy : '',
          autoSwitch: true,
        );
        return _remoteSwitcher.resolve(force: force);
      }
      return '';
    }
    return _remoteSwitcher.resolve(force: force);
  }

  /// 解析当前应使用的超分地址；Windows 未配置远程覆盖时保持本机 127 优先。
  static Future<String> _resolveUpscaleBase({bool force = false}) async {
    _syncRemoteSwitcher();
    final hasAddress =
        _remoteSwitcher.hasAddress ||
        _normalizeServerBase(UserManager().readerUpscaleServerUrl).isNotEmpty;
    if (Platform.isWindows && _remoteSwitcher.remoteUrl.isEmpty) {
      if (await _isLocalServerAvailable()) {
        await releaseLocalEngine();
        return _localServerBase;
      }
      if (!hasAddress) return '';
      return _resolveConfiguredBase(force: force);
    }
    if (!hasAddress) return '';
    return _resolveConfiguredBase(force: force);
  }

  /// 供设置页/阅读器调用：立即解析（必要时强制重探）当前超分地址。
  static Future<String> resolveEndpoint({bool force = false}) =>
      _resolveUpscaleBase(force: force);

  static Future<void> refreshEndpoint({bool force = true}) async {
    _syncRemoteSwitcher();
    if (_remoteSwitcher.hasAddress) {
      await _remoteSwitcher.resolve(force: force);
    } else if (Platform.isWindows) {
      resetLocalServerProbe();
      await _isLocalServerAvailable();
    }
  }

  static Future<void> handleAppResumed() async {
    resetLocalServerProbe();
    _syncRemoteSwitcher();
    if (_remoteSwitcher.hasAddress) {
      await _remoteSwitcher.handleAppResumed();
    } else if (Platform.isWindows) {
      await _isLocalServerAvailable();
    }
  }

  static Future<String> _handleRemoteFailure(String failedBase) async {
    if (failedBase == _localServerBase) return failedBase;
    _syncRemoteSwitcher();
    if (!_remoteSwitcher.hasAddress) return failedBase;
    return _remoteSwitcher.onRequestFailed(failedBase);
  }

  /// 管理器开始启动本地超分服务：启动完成前阅读器不启用进程内引擎。
  static void markLocalServerStarting() {
    _localServerExpected = true;
    _localServerProbedAt = DateTime.fromMillisecondsSinceEpoch(0);
    _localServerProbe = null;
  }

  static void markLocalServerReady() {
    _localServerExpected = false;
    _localServerAvailable = true;
    _localServerProbedAt = DateTime.now();
    _localServerProbe = null;
  }

  static void markLocalServerStopped() {
    _localServerExpected = false;
    _localServerAvailable = false;
    _localServerProbedAt = DateTime.now();
    _localServerProbe = null;
  }

  static void resetLocalServerProbe() {
    _localServerProbedAt = DateTime.fromMillisecondsSinceEpoch(0);
    _localServerProbe = null;
  }

  /// 释放进程内 aji.dll DirectML 引擎；返回此前是否已启动引擎。
  static Future<bool> releaseLocalEngine() => _client.dispose();

  static Future<bool> _isLocalServerAvailable() async {
    if (_localServerExpected) {
      if (await _waitForLocalServer(const Duration(seconds: 10))) return true;
      _localServerExpected = false;
    }
    final now = DateTime.now();
    final ttl = _localServerAvailable ? _probeTtlRunning : _probeTtlStopped;
    if (now.difference(_localServerProbedAt) < ttl) {
      return _localServerAvailable;
    }
    final pending = _localServerProbe;
    if (pending != null) return pending;
    final future = _probeLocalServer();
    _localServerProbe = future;
    try {
      return await future;
    } finally {
      if (identical(_localServerProbe, future)) _localServerProbe = null;
    }
  }

  static Future<bool> _waitForLocalServer(Duration maxWait) async {
    final deadline = DateTime.now().add(maxWait);
    while (true) {
      if (await _probeLocalServer()) {
        _localServerExpected = false;
        return true;
      }
      if (DateTime.now().isAfter(deadline)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }

  static Future<bool> _probeLocalServer() async {
    final client = HttpClient()..connectionTimeout = _probeTimeout;
    try {
      final request = await client
          .getUrl(Uri.parse('$_localServerBase/health'))
          .timeout(_probeTimeout);
      final response = await request.close().timeout(_probeTimeout);
      await response.drain<void>().timeout(_probeTimeout);
      _localServerAvailable = response.statusCode == HttpStatus.ok;
    } catch (_) {
      _localServerAvailable = false;
    } finally {
      client.close(force: true);
      _localServerProbedAt = DateTime.now();
    }
    return _localServerAvailable;
  }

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
    int? cancelToken,
    bool lowPriority = false,
  }) async {
    final base = await _resolveUpscaleBase();
    if (base.isNotEmpty) {
      final first = await _upscaleRemoteAttempt(
        bytes,
        base,
        contentType: contentType,
        timeout: timeout,
        lowPriority: lowPriority,
      );
      if (first.data != null) return first.data;
      if (first.transportFailed && base != _localServerBase) {
        final next = await _handleRemoteFailure(base);
        if (next.isNotEmpty && next != base && next != _localServerBase) {
          final retry = await _upscaleRemoteAttempt(
            bytes,
            next,
            contentType: contentType,
            timeout: timeout,
            lowPriority: lowPriority,
          );
          return retry.data;
        }
      }
      return null;
    }
    if (!Platform.isWindows) return null;
    return _upscaleLocal(bytes, timeout: timeout, cancelToken: cancelToken);
  }

  /// 把当前预取窗口快照发给电脑后台预取（电脑端顺序下载+低优先级超分）。
  static Future<void> prefetchUrls(List<String> urls) async {
    if (urls.isEmpty) return;
    final base = await _resolveConfiguredBase();
    if (base.isEmpty) return;
    _pendingPrefetchUrls = List<String>.unmodifiable(urls);
    if (_prefetchSenderRunning) return;
    _prefetchSenderRunning = true;
    try {
      var activeBase = base;
      while (_pendingPrefetchUrls.isNotEmpty) {
        final batch = _pendingPrefetchUrls;
        _pendingPrefetchUrls = const <String>[];
        var ok = await _sendPrefetchBatch(activeBase, batch);
        if (!ok && activeBase != _localServerBase) {
          final next = await _handleRemoteFailure(activeBase);
          if (next.isNotEmpty && next != activeBase) {
            activeBase = next;
            ok = await _sendPrefetchBatch(activeBase, batch);
          }
        }
      }
    } finally {
      _prefetchSenderRunning = false;
    }
  }

  static Future<bool> _sendPrefetchBatch(String base, List<String> urls) async {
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
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      _resetRemoteClient(client);
      return false;
    }
  }

  /// 远端模式：只把图片 URL 发给服务器，由电脑下载原图并超分，直接返回结果。
  /// [lowPriority] 为 true 时后台预取任务在电脑 GPU 队列中优先级较低。
  static Future<Uint8List?> upscaleFromUrl(
    String url, {
    bool lowPriority = false,
    Duration timeout = const Duration(seconds: 240),
  }) async {
    if (url.isEmpty) return null;
    final base = await _resolveConfiguredBase();
    if (base.isEmpty) return null;
    final first = await _upscaleFromUrlWithBase(
      url,
      base,
      lowPriority: lowPriority,
      timeout: timeout,
    );
    if (first != null) return first;
    if (base != _localServerBase) {
      final next = await _handleRemoteFailure(base);
      if (next.isNotEmpty && next != base && next != _localServerBase) {
        return _upscaleFromUrlWithBase(
          url,
          next,
          lowPriority: lowPriority,
          timeout: timeout,
        );
      }
    }
    return null;
  }

  static Future<Uint8List?> _upscaleFromUrlWithBase(
    String url,
    String base, {
    required bool lowPriority,
    required Duration timeout,
  }) async {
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

  static Future<({Uint8List? data, bool transportFailed})>
  _upscaleRemoteAttempt(
    Uint8List bytes,
    String base, {
    required String contentType,
    required Duration timeout,
    bool lowPriority = false,
  }) async {
    final uri = Uri.parse(
      '$base/upscale',
    ).replace(queryParameters: lowPriority ? const {'priority': '1'} : null);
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
        return (data: data, transportFailed: false);
      }
      unawaited(
        AppLogger.instance.recordWarning(
          'Upscale server returned HTTP ${response.statusCode} ($uri)',
          source: 'upscale',
        ),
      );
      return (data: null, transportFailed: false);
    } catch (error, stackTrace) {
      _resetRemoteClient(client);
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stackTrace,
          source: 'upscale.remote',
        ),
      );
      return (data: null, transportFailed: true);
    }
  }

  static Future<Uint8List?> _upscaleLocal(
    Uint8List bytes, {
    required Duration timeout,
    int? cancelToken,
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
        cancelToken: cancelToken,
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
  Isolate? _isolate;
  Future<SendPort>? _starting;
  Completer<void>? _disposed;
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
      if (message == 'disposed') {
        final disposed = _disposed;
        if (disposed != null && !disposed.isCompleted) disposed.complete();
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
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(
        upscaleWorkerMain,
        receive.sendPort,
        debugName: 'mj-upscale-engine',
      );
      final port = await ready.future.timeout(const Duration(seconds: 10));
      _isolate = isolate;
      _receive = receive;
      _sendPort = port;
      return port;
    } catch (_) {
      isolate?.kill(priority: Isolate.immediate);
      receive.close();
      rethrow;
    }
  }

  Future<UpscalePixels?> upscale(
    Uint8List rgba,
    int width,
    int height, {
    required Duration timeout,
    int? cancelToken,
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
        cancelToken,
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

  /// 优雅释放进程内 DirectML 引擎并结束 isolate；返回此前是否已启动引擎。
  Future<bool> dispose() async {
    final starting = _starting;
    if (starting != null) {
      try {
        await starting.timeout(const Duration(seconds: 10));
      } catch (_) {}
    }
    final port = _sendPort;
    if (port == null) {
      _reset();
      return false;
    }
    final done = Completer<void>();
    _disposed = done;
    try {
      port.send('dispose');
      await done.future.timeout(const Duration(seconds: 20));
    } catch (_) {
      // 超时或端口已关闭时由 _reset 强制回收。
    } finally {
      _disposed = null;
      _reset();
    }
    return true;
  }

  void _reset() {
    for (final completer in _pending.values) {
      if (!completer.isCompleted) completer.complete(null);
    }
    _pending.clear();
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _sendPort = null;
    _receive?.close();
    _receive = null;
  }
}
