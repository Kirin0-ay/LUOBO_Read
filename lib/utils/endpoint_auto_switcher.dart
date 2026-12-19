import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import 'network_proxy.dart';

enum EndpointMode { unknown, lan, remote }

/// 通用双地址（局域网 + 远程/Tailscale）自动优选器。
///
/// 策略：
/// - 只配置一个地址时直接使用该地址；
/// - 两者都配置且开启自动切换时，优先探测局域网（800ms），
///   失败后再探测远程/Tailscale（2500ms）；
/// - 两者都失败时保留上一次可用地址，无记录则回退局域网地址；
/// - 结果缓存 30 秒，`force` 重探带 3 秒最小冷却，并发探测复用同一 Future；
/// - 探测请求强制直连，不走应用代理。
class EndpointAutoSwitcher extends ChangeNotifier {
  EndpointAutoSwitcher({
    String lanUrl = '',
    String remoteUrl = '',
    bool autoSwitch = true,
    this.healthPath = '/health',
    this.lanProbeTimeout = const Duration(milliseconds: 800),
    this.remoteProbeTimeout = const Duration(milliseconds: 2500),
    this.cacheTtl = const Duration(seconds: 30),
    this.minForceInterval = const Duration(seconds: 3),
  }) : _lanUrl = normalizeBaseUrl(lanUrl),
       _remoteUrl = normalizeBaseUrl(remoteUrl),
       _autoSwitch = autoSwitch;

  final String healthPath;
  final Duration lanProbeTimeout;
  final Duration remoteProbeTimeout;
  final Duration cacheTtl;
  final Duration minForceInterval;

  String _lanUrl;
  String _remoteUrl;
  bool _autoSwitch;
  String _activeUrl = '';
  EndpointMode _mode = EndpointMode.unknown;
  DateTime? _lastProbeAt;
  Future<String>? _inflight;
  int _generation = 0;

  String get lanUrl => _lanUrl;
  String get remoteUrl => _remoteUrl;
  bool get autoSwitch => _autoSwitch;
  String get activeUrl => _activeUrl;
  EndpointMode get mode => _mode;
  DateTime? get lastProbeAt => _lastProbeAt;
  bool get hasAddress => _lanUrl.isNotEmpty || _remoteUrl.isNotEmpty;
  bool get hasDualAddress => _lanUrl.isNotEmpty && _remoteUrl.isNotEmpty;
  String get preferredUrl => _lanUrl.isNotEmpty ? _lanUrl : _remoteUrl;

  /// 规范化服务器基础地址：补全协议并去掉末尾斜杠。
  static String normalizeBaseUrl(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return '';
    if (!value.contains('://')) value = 'http://$value';
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  static bool isTailscaleHost(String raw) {
    final normalized = normalizeBaseUrl(raw);
    if (normalized.isEmpty) return false;
    final host = Uri.tryParse(normalized)?.host.toLowerCase() ?? '';
    if (host.endsWith('.ts.net')) return true;
    if (host.startsWith('fd7a:115c:a1e0:')) return true;
    if (host.startsWith('100.')) {
      final parts = host.split('.');
      if (parts.length == 4) {
        final second = int.tryParse(parts[1]);
        if (second != null && second >= 64 && second <= 127) return true;
      }
    }
    return false;
  }

  static bool isTransportFailure(Object error) =>
      error is SocketException ||
      error is TimeoutException ||
      error is HttpException ||
      error is HandshakeException;

  void updateConfig({String? lanUrl, String? remoteUrl, bool? autoSwitch}) {
    final nextLan = lanUrl == null ? _lanUrl : normalizeBaseUrl(lanUrl);
    final nextRemote = remoteUrl == null
        ? _remoteUrl
        : normalizeBaseUrl(remoteUrl);
    final nextAuto = autoSwitch ?? _autoSwitch;
    if (nextLan == _lanUrl &&
        nextRemote == _remoteUrl &&
        nextAuto == _autoSwitch) {
      return;
    }
    final urlsChanged = nextLan != _lanUrl || nextRemote != _remoteUrl;
    _lanUrl = nextLan;
    _remoteUrl = nextRemote;
    _autoSwitch = nextAuto;
    if (urlsChanged) {
      _generation++;
      _activeUrl = '';
      _mode = EndpointMode.unknown;
      _lastProbeAt = null;
      _inflight = null;
    } else if (_activeUrl != _lanUrl && _activeUrl != _remoteUrl) {
      _activeUrl = '';
      _mode = EndpointMode.unknown;
      _lastProbeAt = null;
    }
    notifyListeners();
  }

  /// 解析当前应使用的地址。
  Future<String> resolve({bool force = false}) async {
    if (!hasAddress) {
      final changed = _activeUrl.isNotEmpty || _mode != EndpointMode.unknown;
      _activeUrl = '';
      _mode = EndpointMode.unknown;
      _lastProbeAt = null;
      if (changed) notifyListeners();
      return '';
    }
    if (_lanUrl.isEmpty || _remoteUrl.isEmpty) {
      final only = _lanUrl.isNotEmpty ? _lanUrl : _remoteUrl;
      _applyActive(
        only,
        _lanUrl.isNotEmpty ? EndpointMode.lan : EndpointMode.remote,
      );
      return only;
    }
    if (!_autoSwitch) {
      final selected = (_activeUrl == _lanUrl || _activeUrl == _remoteUrl)
          ? _activeUrl
          : _lanUrl;
      _applyActive(
        selected,
        selected == _lanUrl ? EndpointMode.lan : EndpointMode.remote,
      );
      return selected;
    }
    final inflight = _inflight;
    if (inflight != null) return inflight;
    final now = DateTime.now();
    if (_activeUrl.isNotEmpty && _lastProbeAt != null) {
      final age = now.difference(_lastProbeAt!);
      if (!force && age < cacheTtl) return _activeUrl;
      if (force && age < minForceInterval) return _activeUrl;
    }
    final future = _probe();
    _inflight = future;
    try {
      return await future;
    } finally {
      if (identical(_inflight, future)) _inflight = null;
    }
  }

  Future<String> _probe() async {
    final generation = _generation;
    final lan = _lanUrl;
    final remote = _remoteUrl;
    if (lan.isNotEmpty && await _probeUrl(lan, lanProbeTimeout)) {
      if (generation != _generation) return preferredUrl;
      _lastProbeAt = DateTime.now();
      _applyActive(lan, EndpointMode.lan);
      return lan;
    }
    if (generation != _generation) return preferredUrl;
    if (remote.isNotEmpty && await _probeUrl(remote, remoteProbeTimeout)) {
      if (generation != _generation) return preferredUrl;
      _lastProbeAt = DateTime.now();
      _applyActive(remote, EndpointMode.remote);
      return remote;
    }
    if (generation != _generation) return preferredUrl;
    var fallback = _activeUrl;
    var mode = _mode;
    if (fallback != lan && fallback != remote) {
      fallback = lan.isNotEmpty ? lan : remote;
      mode = fallback == lan ? EndpointMode.lan : EndpointMode.remote;
    }
    _lastProbeAt = DateTime.now();
    _applyActive(fallback, mode);
    return fallback;
  }

  Future<bool> _probeUrl(String baseUrl, Duration timeout) async {
    final Uri uri;
    try {
      var path = healthPath.trim();
      if (path.isEmpty) return false;
      if (!path.startsWith('/')) path = '/$path';
      uri = Uri.parse('${normalizeBaseUrl(baseUrl)}$path');
    } catch (_) {
      return false;
    }
    final client = NetworkProxy.createHttpClient(
      connectionTimeout: timeout,
      useProxy: false,
    );
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      final response = await request.close().timeout(timeout);
      await response.drain<void>().timeout(timeout);
      return response.statusCode == HttpStatus.ok;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// 业务请求失败时调用：立即使缓存失效并重新探测，返回探测后的地址。
  Future<String> onRequestFailed(String failedUrl) async {
    if (!hasAddress) return '';
    _lastProbeAt = null;
    if (_lanUrl.isEmpty || _remoteUrl.isEmpty || !_autoSwitch) {
      return resolve();
    }
    final inflight = _inflight;
    if (inflight != null) return inflight;
    final future = _probe();
    _inflight = future;
    try {
      return await future;
    } finally {
      if (identical(_inflight, future)) _inflight = null;
    }
  }

  /// 应用回到前台时强制重探（受最小冷却限制）。
  Future<String> handleAppResumed() => resolve(force: true);

  void _applyActive(String url, EndpointMode mode) {
    if (_activeUrl == url && _mode == mode) return;
    _activeUrl = url;
    _mode = mode;
    notifyListeners();
  }
}

/// 把 connectivity_plus 的网络变化事件转发给已注册的刷新回调。
class EndpointAutoSwitchMonitor {
  EndpointAutoSwitchMonitor._();

  static final Set<Future<void> Function()> _refreshers =
      <Future<void> Function()>{};
  static StreamSubscription<List<ConnectivityResult>>? _subscription;
  static bool _started = false;

  static void register(Future<void> Function() refresher) {
    _refreshers.add(refresher);
    if (_started) return;
    _started = true;
    try {
      _subscription = Connectivity().onConnectivityChanged.listen((_) {
        for (final callback in List<Future<void> Function()>.of(_refreshers)) {
          unawaited(callback());
        }
      }, onError: (Object _) {});
    } catch (_) {}
  }

  @visibleForTesting
  static void resetForTest() {
    unawaited(_subscription?.cancel());
    _subscription = null;
    _started = false;
    _refreshers.clear();
  }
}
