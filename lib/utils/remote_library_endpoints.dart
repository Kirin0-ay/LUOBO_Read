import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'endpoint_auto_switcher.dart';

const String remoteLibraryLegacyUrlKey = 'remote_library_url_v1';
const String remoteLibraryLanUrlKey = 'remote_library_lan_url_v1';
const String remoteLibraryRemoteUrlKey = 'remote_library_remote_url_v1';
const String remoteLibraryAutoSwitchKey = 'remote_library_auto_switch_v1';

const Set<String> _remoteLibraryRoutes = <String>{
  'page',
  'upscaled',
  'cover',
  'comic',
  'comics',
  'prefetch',
  'cancel',
  'sync',
};

class RemoteLibraryAddressConfig {
  const RemoteLibraryAddressConfig({
    required this.lanUrl,
    required this.remoteUrl,
    required this.autoSwitch,
  });

  final String lanUrl;
  final String remoteUrl;
  final bool autoSwitch;

  bool get hasAny => lanUrl.isNotEmpty || remoteUrl.isNotEmpty;
  String get primaryUrl => lanUrl.isNotEmpty ? lanUrl : remoteUrl;

  RemoteLibraryAddressConfig copyWith({
    String? lanUrl,
    String? remoteUrl,
    bool? autoSwitch,
  }) => RemoteLibraryAddressConfig(
    lanUrl: lanUrl ?? this.lanUrl,
    remoteUrl: remoteUrl ?? this.remoteUrl,
    autoSwitch: autoSwitch ?? this.autoSwitch,
  );
}

/// 规范化电脑书库基础地址，保留 `/t/<token>` 路径。
String normalizeRemoteLibraryBase(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return '';
  if (!value.contains('://')) value = 'http://$value';
  while (value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  return value;
}

/// 判断是否像电脑书库 URL：`/t/<token>/(page|upscaled|cover|...)/...`。
bool looksLikeRemoteLibraryUrl(String rawUrl) {
  final uri = Uri.tryParse(rawUrl);
  if (uri == null) return false;
  final segments = uri.pathSegments;
  if (segments.length < 3 || segments[0] != 't' || segments[1].isEmpty) {
    return false;
  }
  return _remoteLibraryRoutes.contains(segments[2]);
}

/// 把电脑书库 URL 的主机/token 前缀替换为当前活跃地址，保留路径和查询参数。
///
/// 普通在线漫画 URL（不匹配 `/t/<token>/<route>/...`）原样返回。
String rewriteRemoteLibraryUrl(String rawUrl, String activeBaseUrl) {
  final activeRaw = normalizeRemoteLibraryBase(activeBaseUrl);
  if (activeRaw.isEmpty) return rawUrl;
  final raw = Uri.tryParse(rawUrl);
  final active = Uri.tryParse(activeRaw);
  if (raw == null || active == null) return rawUrl;
  final segments = raw.pathSegments;
  if (segments.length < 3 ||
      segments[0] != 't' ||
      segments[1].isEmpty ||
      !_remoteLibraryRoutes.contains(segments[2])) {
    return rawUrl;
  }
  final activeSegments = active.pathSegments;
  final suffix = segments.sublist(2);
  final List<String> nextSegments;
  if (activeSegments.length >= 2 &&
      activeSegments[0] == 't' &&
      activeSegments[1].isNotEmpty) {
    nextSegments = <String>[...activeSegments, ...suffix];
  } else {
    // activeBaseUrl 只填了协议/主机时保留原 URL 中的 /t/<token>。
    nextSegments = <String>['t', segments[1], ...suffix];
  }
  return active
      .replace(
        pathSegments: nextSegments,
        query: raw.hasQuery ? raw.query : null,
        fragment: raw.hasFragment ? raw.fragment : null,
      )
      .toString();
}

/// 从电脑书库基础地址中取出 `/t/<token>` 里的 token。
String remoteLibraryTokenFromBase(String baseUrl) {
  final uri = Uri.tryParse(normalizeRemoteLibraryBase(baseUrl));
  if (uri == null) return '';
  final segments = uri.pathSegments;
  if (segments.length >= 2 && segments[0] == 't' && segments[1].isNotEmpty) {
    return segments[1];
  }
  return '';
}

/// 电脑书库双地址配置的读写与自动切换入口。
class RemoteLibraryEndpoints {
  RemoteLibraryEndpoints._();

  static final EndpointAutoSwitcher switcher = EndpointAutoSwitcher(
    healthPath: '/ping',
  );

  static RemoteLibraryAddressConfig _config = const RemoteLibraryAddressConfig(
    lanUrl: '',
    remoteUrl: '',
    autoSwitch: true,
  );
  static bool _loaded = false;
  static Future<void>? _loading;

  static RemoteLibraryAddressConfig get config => _config;

  /// 手机端向电脑书库请求远程/Tailscale 缩放图时的目标最大宽度（通常为 1.5x 屏宽像素）。
  static int? targetMaxWidth;

  /// 是否让电脑端在超分前直接去除原图右下角水印。
  static bool removeWatermarkEnabled = false;

  /// 判断目标地址或当前活跃连接是否处于外网/Tailscale 模式。
  static bool isRemoteConnection(String url) {
    if (EndpointAutoSwitcher.isTailscaleHost(url)) return true;
    return switcher.mode == EndpointMode.remote;
  }

  /// 为电脑书库 `/page` 或 `/upscaled` 地址附加网络自适应参数：
  /// - 局域网 `/page` 附带 `raw=1`（原图直出，避免服务端阻塞在纯 Dart WebP 转码）；
  /// - 远程/Tailscale 附带 `maxW`（服务端先按屏宽缩放再压 WebP，大幅减小传输体积）；
  /// - `/upscaled` 开启去水印时附带 `rmwm=1`（电脑在超分前直接清理原图水印）。
  static String decorateDeliveryUrl(String url) {
    if (!looksLikeRemoteLibraryUrl(url)) return url;
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    final segments = uri.pathSegments;
    if (segments.length < 3) return url;
    final route = segments[2];
    if (route != 'page' && route != 'upscaled') return url;
    final isRemote = isRemoteConnection(url);
    final params = Map<String, String>.from(uri.queryParameters);
    if (isRemote) {
      params.remove('raw');
      final maxW = targetMaxWidth;
      if (maxW != null && maxW > 0) {
        params['maxW'] = '$maxW';
      }
    } else if (route == 'page') {
      params.remove('maxW');
      params['raw'] = '1';
    } else {
      params.remove('maxW');
    }
    if (route == 'upscaled' && removeWatermarkEnabled) {
      params['rmwm'] = '1';
    } else {
      params.remove('rmwm');
    }
    if (params.isEmpty) {
      return uri.hasQuery
          ? Uri(
              scheme: uri.scheme,
              userInfo: uri.userInfo,
              host: uri.host,
              port: uri.hasPort ? uri.port : null,
              pathSegments: uri.pathSegments,
              fragment: uri.hasFragment ? uri.fragment : null,
            ).toString()
          : uri.toString();
    }
    return uri.replace(queryParameters: params).toString();
  }

  static Future<void> _ensureLoaded() async {
    if (_loaded) return;
    final pending = _loading;
    if (pending != null) return pending;
    final future = _load();
    _loading = future;
    try {
      await future;
    } finally {
      _loading = null;
    }
  }

  static Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final legacy = normalizeRemoteLibraryBase(
      prefs.getString(remoteLibraryLegacyUrlKey) ?? '',
    );
    var lan = normalizeRemoteLibraryBase(
      prefs.getString(remoteLibraryLanUrlKey) ?? '',
    );
    var remote = normalizeRemoteLibraryBase(
      prefs.getString(remoteLibraryRemoteUrlKey) ?? '',
    );
    final auto = prefs.getBool(remoteLibraryAutoSwitchKey) ?? true;
    var migrated = false;
    if (lan.isEmpty && remote.isEmpty && legacy.isNotEmpty) {
      migrated = true;
      if (EndpointAutoSwitcher.isTailscaleHost(legacy)) {
        remote = legacy;
      } else {
        lan = legacy;
      }
    }
    _config = RemoteLibraryAddressConfig(
      lanUrl: lan,
      remoteUrl: remote,
      autoSwitch: auto,
    );
    switcher.updateConfig(lanUrl: lan, remoteUrl: remote, autoSwitch: auto);
    _loaded = true;
    if (migrated) {
      if (lan.isNotEmpty) {
        await prefs.setString(remoteLibraryLanUrlKey, lan);
      }
      if (remote.isNotEmpty) {
        await prefs.setString(remoteLibraryRemoteUrlKey, remote);
      }
      await prefs.setBool(remoteLibraryAutoSwitchKey, auto);
    }
  }

  static Future<RemoteLibraryAddressConfig> loadConfig() async {
    await _ensureLoaded();
    return _config;
  }

  static Future<RemoteLibraryAddressConfig> saveConfig({
    String? lanUrl,
    String? remoteUrl,
    bool? autoSwitch,
  }) async {
    await _ensureLoaded();
    final lan = lanUrl == null
        ? _config.lanUrl
        : normalizeRemoteLibraryBase(lanUrl);
    final remote = remoteUrl == null
        ? _config.remoteUrl
        : normalizeRemoteLibraryBase(remoteUrl);
    final auto = autoSwitch ?? _config.autoSwitch;
    final prefs = await SharedPreferences.getInstance();
    if (lan.isEmpty) {
      await prefs.remove(remoteLibraryLanUrlKey);
    } else {
      await prefs.setString(remoteLibraryLanUrlKey, lan);
    }
    if (remote.isEmpty) {
      await prefs.remove(remoteLibraryRemoteUrlKey);
    } else {
      await prefs.setString(remoteLibraryRemoteUrlKey, remote);
    }
    await prefs.setBool(remoteLibraryAutoSwitchKey, auto);
    final primary = lan.isNotEmpty ? lan : remote;
    if (primary.isEmpty) {
      await prefs.remove(remoteLibraryLegacyUrlKey);
    } else {
      await prefs.setString(remoteLibraryLegacyUrlKey, primary);
    }
    _config = RemoteLibraryAddressConfig(
      lanUrl: lan,
      remoteUrl: remote,
      autoSwitch: auto,
    );
    switcher.updateConfig(lanUrl: lan, remoteUrl: remote, autoSwitch: auto);
    _loaded = true;
    return _config;
  }

  static Future<void> clear() async {
    await _ensureLoaded();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(remoteLibraryLanUrlKey);
    await prefs.remove(remoteLibraryRemoteUrlKey);
    await prefs.remove(remoteLibraryAutoSwitchKey);
    await prefs.remove(remoteLibraryLegacyUrlKey);
    _config = const RemoteLibraryAddressConfig(
      lanUrl: '',
      remoteUrl: '',
      autoSwitch: true,
    );
    switcher.updateConfig(lanUrl: '', remoteUrl: '', autoSwitch: true);
  }

  /// 解析当前活跃的电脑书库基础地址（含 `/t/<token>`）。
  static Future<String> resolve({bool force = false}) async {
    await _ensureLoaded();
    if (!switcher.hasAddress) return '';
    return switcher.resolve(force: force);
  }

  static Future<String> refresh({bool force = true}) async {
    await _ensureLoaded();
    if (!switcher.hasAddress) return '';
    return switcher.resolve(force: force);
  }

  /// 请求失败后触发故障转移，返回新的活跃地址（无法切换时返回当前地址）。
  static Future<String> onRequestFailed(String failedUrl) async {
    await _ensureLoaded();
    if (!switcher.hasAddress) return '';
    return switcher.onRequestFailed(failedUrl);
  }

  /// 把电脑书库地址动态重写为当前活跃地址；普通在线 URL 原样返回。
  static Future<String> rewriteUrlForRequest(String rawUrl) async {
    if (!looksLikeRemoteLibraryUrl(rawUrl)) return rawUrl;
    await _ensureLoaded();
    if (!switcher.hasAddress) return rawUrl;
    final active = await switcher.resolve();
    if (active.isEmpty) return rawUrl;
    return rewriteRemoteLibraryUrl(rawUrl, active);
  }

  static Future<EndpointAutoSwitcher> ensureSwitcher() async {
    await _ensureLoaded();
    return switcher;
  }

  @visibleForTesting
  static void resetForTest() {
    _loaded = false;
    _loading = null;
    _config = const RemoteLibraryAddressConfig(
      lanUrl: '',
      remoteUrl: '',
      autoSwitch: true,
    );
    switcher.updateConfig(lanUrl: '', remoteUrl: '', autoSwitch: true);
  }
}
