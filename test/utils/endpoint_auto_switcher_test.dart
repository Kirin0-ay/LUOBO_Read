import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:luobo_read/utils/endpoint_auto_switcher.dart';
import 'package:luobo_read/utils/remote_library_endpoints.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<HttpServer> _startHealthServer(int port) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  server.listen((request) async {
    request.response.statusCode = HttpStatus.ok;
    request.response.write('ok');
    await request.response.close();
  });
  return server;
}

Future<int> _reserveFreePort() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final port = server.port;
  await server.close(force: true);
  return port;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HttpOverrides? previousOverrides;

  setUp(() {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
  });

  tearDown(() {
    HttpOverrides.global = previousOverrides;
  });

  test('局域网可用时优先选中局域网地址', () async {
    final lanServer = await _startHealthServer(0);
    final remoteServer = await _startHealthServer(0);
    addTearDown(() async {
      await lanServer.close(force: true);
      await remoteServer.close(force: true);
    });
    final lanUrl = 'http://127.0.0.1:${lanServer.port}';
    final remoteUrl = 'http://127.0.0.1:${remoteServer.port}';
    final switcher = EndpointAutoSwitcher(
      lanUrl: lanUrl,
      remoteUrl: remoteUrl,
      lanProbeTimeout: const Duration(milliseconds: 200),
      remoteProbeTimeout: const Duration(milliseconds: 500),
    );
    expect(await switcher.resolve(), lanUrl);
    expect(switcher.mode, EndpointMode.lan);
    expect(switcher.activeUrl, lanUrl);
  });

  test('局域网不可达时自动切换到远程地址', () async {
    final lanPort = await _reserveFreePort();
    final remoteServer = await _startHealthServer(0);
    addTearDown(() async => remoteServer.close(force: true));
    final lanUrl = 'http://127.0.0.1:$lanPort';
    final remoteUrl = 'http://127.0.0.1:${remoteServer.port}';
    final switcher = EndpointAutoSwitcher(
      lanUrl: lanUrl,
      remoteUrl: remoteUrl,
      lanProbeTimeout: const Duration(milliseconds: 120),
      remoteProbeTimeout: const Duration(milliseconds: 400),
    );
    expect(await switcher.resolve(), remoteUrl);
    expect(switcher.mode, EndpointMode.remote);
  });

  test('远程切换到局域网（前台恢复强制重探）能切回局域网', () async {
    final lanPort = await _reserveFreePort();
    final remoteServer = await _startHealthServer(0);
    final lanUrl = 'http://127.0.0.1:$lanPort';
    final remoteUrl = 'http://127.0.0.1:${remoteServer.port}';
    final switcher = EndpointAutoSwitcher(
      lanUrl: lanUrl,
      remoteUrl: remoteUrl,
      lanProbeTimeout: const Duration(milliseconds: 150),
      remoteProbeTimeout: const Duration(milliseconds: 400),
      minForceInterval: Duration.zero,
    );
    addTearDown(() async => remoteServer.close(force: true));
    expect(await switcher.resolve(), remoteUrl);
    expect(switcher.mode, EndpointMode.remote);

    final lanServer = await _startHealthServer(lanPort);
    addTearDown(() async => lanServer.close(force: true));
    expect(await switcher.handleAppResumed(), lanUrl);
    expect(switcher.mode, EndpointMode.lan);
  });

  test('请求失败回调触发故障转移', () async {
    final lanServer = await _startHealthServer(0);
    final remoteServer = await _startHealthServer(0);
    addTearDown(() async => remoteServer.close(force: true));
    final lanUrl = 'http://127.0.0.1:${lanServer.port}';
    final remoteUrl = 'http://127.0.0.1:${remoteServer.port}';
    final switcher = EndpointAutoSwitcher(
      lanUrl: lanUrl,
      remoteUrl: remoteUrl,
      lanProbeTimeout: const Duration(milliseconds: 200),
      remoteProbeTimeout: const Duration(milliseconds: 400),
    );
    expect(await switcher.resolve(), lanUrl);
    expect(switcher.mode, EndpointMode.lan);

    await lanServer.close(force: true);
    expect(await switcher.onRequestFailed(lanUrl), remoteUrl);
    expect(switcher.mode, EndpointMode.remote);
  });

  test('单地址直接返回且关闭自动切换时不探测', () async {
    final lanPort = await _reserveFreePort();
    final remotePort = await _reserveFreePort();
    final only = EndpointAutoSwitcher(
      remoteUrl: 'http://127.0.0.1:$remotePort',
      lanProbeTimeout: const Duration(milliseconds: 50),
    );
    expect(await only.resolve(), 'http://127.0.0.1:$remotePort');
    expect(only.mode, EndpointMode.remote);

    final manual = EndpointAutoSwitcher(
      lanUrl: 'http://127.0.0.1:$lanPort',
      remoteUrl: 'http://127.0.0.1:$remotePort',
      autoSwitch: false,
    );
    expect(await manual.resolve(), 'http://127.0.0.1:$lanPort');
    expect(manual.mode, EndpointMode.lan);
  });

  test('rewriteRemoteLibraryUrl 双向重写电脑书库地址且不影响普通 URL', () {
    const token = 'abc123';
    const lan = 'http://192.168.10.5:8766/t/$token';
    const remote = 'http://100.109.224.71:8766/t/$token';

    const lanPage =
        'http://192.168.10.5:8766/t/$token/page/zip_1/ch001/3?priority=1';
    expect(
      rewriteRemoteLibraryUrl(lanPage, remote),
      'http://100.109.224.71:8766/t/$token/page/zip_1/ch001/3?priority=1',
    );

    const remoteCover = 'http://100.109.224.71:8766/t/$token/cover/zip_1';
    expect(
      rewriteRemoteLibraryUrl(remoteCover, lan),
      'http://192.168.10.5:8766/t/$token/cover/zip_1',
    );

    const remoteUpscaled =
        'http://100.109.224.71:8766/t/$token/upscaled/zip_1/ch001/3';
    expect(
      rewriteRemoteLibraryUrl(remoteUpscaled, lan),
      'http://192.168.10.5:8766/t/$token/upscaled/zip_1/ch001/3',
    );

    const onlineManga = 'https://sm.mangafunb.fun/m/modujingbingdenuli/1.jpg';
    expect(rewriteRemoteLibraryUrl(onlineManga, remote), onlineManga);
    expect(looksLikeRemoteLibraryUrl(onlineManga), isFalse);
    expect(looksLikeRemoteLibraryUrl(lanPage), isTrue);
  });

  test('旧版单地址配置迁移到局域网/远程字段', () async {
    SharedPreferences.setMockInitialValues({
      remoteLibraryLegacyUrlKey: 'http://192.168.1.5:8766/t/old',
    });
    RemoteLibraryEndpoints.resetForTest();
    var config = await RemoteLibraryEndpoints.loadConfig();
    expect(config.lanUrl, 'http://192.168.1.5:8766/t/old');
    expect(config.remoteUrl, isEmpty);

    SharedPreferences.setMockInitialValues({
      remoteLibraryLegacyUrlKey: 'http://100.64.1.2:8766/t/old',
    });
    RemoteLibraryEndpoints.resetForTest();
    config = await RemoteLibraryEndpoints.loadConfig();
    expect(config.lanUrl, isEmpty);
    expect(config.remoteUrl, 'http://100.64.1.2:8766/t/old');
    expect(config.primaryUrl, 'http://100.64.1.2:8766/t/old');
  });
}
