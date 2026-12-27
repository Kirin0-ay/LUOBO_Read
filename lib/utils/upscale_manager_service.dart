import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:path/path.dart' as p;

/// Python 解释器信息；`py.exe` 启动器需要附带 `-3` 参数。
class ManagerPython {
  const ManagerPython(this.path, {this.prefixArgs = const <String>[]});

  final String path;
  final List<String> prefixArgs;
}

enum ManagerGpuKind { none, nvidia, amd, other }

class ManagerGpuInfo {
  const ManagerGpuInfo({required this.names, required this.kind});

  final List<String> names;
  final ManagerGpuKind kind;

  String get joined => names.join(' / ');
}

/// LUOBO 超分管理器后端：定位运行目录、检测 Python/显卡、启停 Python 超分服务
/// （端口 18765）以及执行模型/运行库安装脚本。
class UpscaleManagerService {
  UpscaleManagerService({String? rootDir})
    : rootDir = rootDir ?? File(Platform.resolvedExecutable).parent.path;

  static const int serverPort = 18765;

  final String rootDir;

  String get toolsDir => p.join(rootDir, 'tools');
  String get serverDir => p.join(rootDir, 'server');
  String get logsDir => p.join(rootDir, 'logs');
  String get serverLogPath => p.join(logsDir, 'server.log');
  String get serverScriptPath => p.join(serverDir, 'server.py');

  String scriptPath(String name) => p.join(toolsDir, name);

  /// 找到包含 `aji.dll` 的推理运行库目录。
  String? resolveInferenceDir() {
    final candidates = <String?>[
      Platform.environment['AJI_DIR'],
      p.join(rootDir, 'inference'),
      p.join(rootDir, 'Kira', 'inference'),
      r'E:\MangaJaNaiConverterGui\inference',
      r'C:\Program Files\MangaJaNaiConverterGui\inference',
    ];
    for (final candidate in candidates) {
      if (candidate != null &&
          candidate.isNotEmpty &&
          File(p.join(candidate, 'aji.dll')).existsSync()) {
        return candidate;
      }
    }
    return null;
  }

  /// 模型目录：优先环境变量，其次 exe 同级 models，最后共享 packs 目录。
  String resolveModelsDir() {
    final env = Platform.environment['AJI_RUNTIME_STORE']?.trim() ?? '';
    if (env.isNotEmpty) return env;
    final bundled = Directory(p.join(rootDir, 'models'));
    if (bundled.existsSync()) return bundled.path;
    final local = Platform.environment['LOCALAPPDATA']?.trim() ?? '';
    if (local.isNotEmpty) {
      return p.join(local, 'the-database', 'aji', 'packs');
    }
    return p.join(rootDir, 'models');
  }

  Map<String, String> _scriptEnv(String inferenceDir, String modelsDir) {
    return <String, String>{
      ...Platform.environment,
      'AJI_DIR': inferenceDir,
      'AJI_RUNTIME_STORE': modelsDir,
      'PYTHONUTF8': '1',
      'PYTHONIOENCODING': 'utf-8',
      'PYTHONUNBUFFERED': '1',
    };
  }

  String _decodeOutput(List<int> bytes) {
    if (bytes.isEmpty) return '';
    try {
      return utf8.decode(bytes);
    } catch (_) {}
    try {
      return systemEncoding.decode(bytes);
    } catch (_) {}
    return latin1.decode(bytes);
  }

  Future<String> _runCapture(
    String executable,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    try {
      final process = await Process.start(executable, arguments);
      final outFuture = process.stdout.fold<BytesBuilder>(
        BytesBuilder(copy: false),
        (builder, chunk) => builder..add(chunk),
      );
      final errFuture = process.stderr.fold<BytesBuilder>(
        BytesBuilder(copy: false),
        (builder, chunk) => builder..add(chunk),
      );
      await process.exitCode.timeout(
        timeout,
        onTimeout: () {
          process.kill();
          return -1;
        },
      );
      final out = _decodeOutput((await outFuture).takeBytes());
      final err = _decodeOutput((await errFuture).takeBytes());
      return '$out\n$err';
    } catch (_) {
      return '';
    }
  }

  Future<ManagerPython?> findPython() async {
    final candidates = <String>[];
    final wherePython = await _runCapture('where.exe', ['python']);
    for (final raw in const LineSplitter().convert(wherePython)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.toLowerCase().contains('windowsapps')) continue;
      if (!candidates.contains(line)) candidates.add(line);
    }

    final env = Platform.environment;
    final baseDirs = <String?>[
      env['LOCALAPPDATA'] == null
          ? null
          : p.join(env['LOCALAPPDATA']!, 'Programs', 'Python'),
      env['ProgramFiles'] == null
          ? null
          : p.join(env['ProgramFiles']!, 'Python'),
      env['USERPROFILE'],
    ];
    for (final baseDir in baseDirs) {
      if (baseDir == null || baseDir.isEmpty) continue;
      final dir = Directory(baseDir);
      if (!dir.existsSync()) continue;
      final dirs = <String>[];
      try {
        for (final entity in dir.listSync(followLinks: false)) {
          if (entity is Directory &&
              p.basename(entity.path).toLowerCase().startsWith('python3')) {
            dirs.add(entity.path);
          }
        }
      } catch (_) {}
      dirs.sort((a, b) => b.compareTo(a));
      for (final d in dirs) {
        final exe = p.join(d, 'python.exe');
        if (!candidates.contains(exe)) candidates.add(exe);
      }
    }

    for (final candidate in candidates) {
      try {
        final file = File(candidate);
        if (file.existsSync() && file.lengthSync() > 0) {
          return ManagerPython(candidate);
        }
      } catch (_) {}
    }

    final wherePy = await _runCapture('where.exe', ['py']);
    for (final raw in const LineSplitter().convert(wherePy)) {
      final line = raw.trim();
      if (line.isNotEmpty) {
        try {
          if (File(line).existsSync()) {
            return ManagerPython(line, prefixArgs: const ['-3']);
          }
        } catch (_) {}
      }
    }
    return null;
  }

  Future<ManagerGpuInfo> detectGpu() async {
    var output = await _runCapture('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      'Get-CimInstance Win32_VideoController | ForEach-Object { \$_.Name }',
    ], timeout: const Duration(seconds: 12));
    var lines = output.split(RegExp(r'[\r\n]+'));
    if (lines.every((line) => line.trim().isEmpty)) {
      output = await _runCapture('wmic.exe', [
        'path',
        'win32_VideoController',
        'get',
        'name',
      ], timeout: const Duration(seconds: 8));
      lines = output.split(RegExp(r'[\r\n]+'));
    }

    final names = <String>[];
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty || line.toLowerCase() == 'name') continue;
      final low = line.toLowerCase();
      if (low.contains('basic display') ||
          low.contains('remote display') ||
          low.contains('virtual') ||
          low.contains('parsec') ||
          low.contains('meta')) {
        continue;
      }
      if (!names.contains(line)) names.add(line);
    }

    if (names.isEmpty) {
      return const ManagerGpuInfo(names: [], kind: ManagerGpuKind.none);
    }
    final upper = names.join(' ').toUpperCase();
    final kind =
        upper.contains('NVIDIA') ||
            upper.contains('RTX') ||
            upper.contains('GTX')
        ? ManagerGpuKind.nvidia
        : upper.contains('AMD') || upper.contains('RADEON')
        ? ManagerGpuKind.amd
        : ManagerGpuKind.other;
    return ManagerGpuInfo(names: names, kind: kind);
  }

  Future<Map<String, dynamic>?> checkHealth({
    Duration timeout = const Duration(milliseconds: 800),
  }) async {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..findProxy = (_) => 'DIRECT';
    try {
      final request = await client
          .getUrl(Uri.parse('http://127.0.0.1:$serverPort/health'))
          .timeout(timeout);
      final response = await request.close().timeout(timeout);
      final body = await response
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(timeout);
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> startServer({
    required ManagerPython python,
    required String inferenceDir,
    required String modelsDir,
  }) async {
    if (!File(serverScriptPath).existsSync()) {
      throw StateError('missing_server');
    }
    if (!File(p.join(inferenceDir, 'aji.dll')).existsSync()) {
      throw StateError('missing_inference');
    }
    await Directory(logsDir).create(recursive: true);

    // 启动前检查端口监听进程：仅清理属于本程序超分服务的残留 server.py，绝不误杀其他程序。
    final occupiedPids = await findListeningPids(serverPort);
    if (occupiedPids.isNotEmpty) {
      final ownPids = <int>[];
      final foreignPids = <int>[];
      for (final pid in occupiedPids) {
        if (await _isUpscaleServerPid(pid)) {
          ownPids.add(pid);
        } else {
          foreignPids.add(pid);
        }
      }
      if (foreignPids.isNotEmpty) {
        throw StateError(
          '端口 $serverPort 已被其他程序占用（PID: ${foreignPids.join(', ')}），'
          '已取消启动以避免误杀其他服务。',
        );
      }
      if (ownPids.isNotEmpty) {
        await _killPids(ownPids);
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
    }

    var executable = python.path;
    final prefixArgs = python.prefixArgs;
    final dir = p.dirname(executable);
    final base = p.basename(executable).toLowerCase();
    String? windowless;
    if (base == 'python.exe') {
      windowless = p.join(dir, 'pythonw.exe');
    } else if (base == 'py.exe') {
      windowless = p.join(dir, 'pyw.exe');
    }
    if (windowless != null && File(windowless).existsSync()) {
      executable = windowless;
    }

    final env = _scriptEnv(inferenceDir, modelsDir)
      ..['LUOBO_SERVER_LOG'] = serverLogPath;
    await Process.start(
      executable,
      [
        ...prefixArgs,
        serverScriptPath,
        '--host',
        '0.0.0.0',
        '--port',
        '$serverPort',
        '--parent-pid',
        '$pid',
      ],
      workingDirectory: serverDir,
      environment: env,
      mode: ProcessStartMode.detached,
    );
    return true;
  }

  Future<List<int>> findListeningPids(int port) async {
    final pids = <int>{};
    final output = await _runCapture('netstat.exe', [
      '-ano',
      '-p',
      'tcp',
    ], timeout: const Duration(seconds: 6));
    for (final raw in const LineSplitter().convert(output)) {
      final line = raw.trim();
      if (!line.toUpperCase().contains('LISTENING')) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 5) continue;
      if (!parts[1].endsWith(':$port')) continue;
      final pid = int.tryParse(parts.last);
      if (pid != null && pid > 0) pids.add(pid);
    }
    if (pids.isNotEmpty) return pids.toList();
    // netstat 在部分系统上可能受本地化输出影响，回退到 PowerShell 查询。
    final ps = await _runCapture('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      '(Get-NetTCPConnection -LocalPort $port -State Listen '
          '-ErrorAction SilentlyContinue | '
          'Select-Object -ExpandProperty OwningProcess -Unique)',
    ], timeout: const Duration(seconds: 6));
    for (final raw in const LineSplitter().convert(ps)) {
      final pid = int.tryParse(raw.trim());
      if (pid != null && pid > 0) pids.add(pid);
    }
    return pids.toList();
  }

  Future<int> findListeningPid(int port) async {
    final pids = await findListeningPids(port);
    return pids.isEmpty ? 0 : pids.first;
  }

  Future<bool> _isUpscaleServerPid(int pid) async {
    if (pid <= 0) return false;
    final cmd = (await _runCapture('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      '(Get-CimInstance Win32_Process -Filter "ProcessId=$pid" '
          '-ErrorAction SilentlyContinue).CommandLine',
    ], timeout: const Duration(seconds: 5)))
        .trim()
        .toLowerCase();
    if (cmd.isEmpty) return false;
    final scriptLower = serverScriptPath.toLowerCase();
    return cmd.contains(scriptLower) ||
        cmd.contains(r'server\server.py') ||
        cmd.contains('server/server.py') ||
        (cmd.contains('server.py') && cmd.contains('--host'));
  }

  Future<void> _killPids(List<int> pids) async {
    for (final pid in pids) {
      if (pid <= 0) continue;
      await _runCapture('taskkill.exe', [
        '/F',
        '/PID',
        '$pid',
      ], timeout: const Duration(seconds: 5));
    }
  }

  Future<int> stopServer() async {
    final pids = await findListeningPids(serverPort);
    if (pids.isEmpty) return 0;
    final ownPids = <int>[];
    for (final pid in pids) {
      if (await _isUpscaleServerPid(pid)) {
        ownPids.add(pid);
      }
    }
    if (ownPids.isEmpty) return 0;
    await _killPids(ownPids);
    return ownPids.first;
  }

  Future<int> _runStreamed(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    required void Function(String line) onLine,
  }) async {
    final process = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
    final outSub = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(onLine);
    final errSub = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(onLine);
    try {
      return await process.exitCode;
    } finally {
      await outSub.cancel();
      await errSub.cancel();
    }
  }

  Future<int> runPythonScript({
    required ManagerPython python,
    required String scriptName,
    required String inferenceDir,
    required String modelsDir,
    required void Function(String line) onLine,
  }) async {
    final script = scriptPath(scriptName);
    if (!File(script).existsSync()) {
      onLine('未找到脚本：$script');
      return -1;
    }
    try {
      return await _runStreamed(
        python.path,
        [...python.prefixArgs, script],
        workingDirectory: rootDir,
        environment: _scriptEnv(inferenceDir, modelsDir),
        onLine: onLine,
      );
    } catch (error) {
      onLine('$error');
      return -1;
    }
  }

  /// 通过 winget 安装 Python 3.12；返回退出码，找不到 winget 时返回 null。
  Future<int?> installPython({
    required void Function(String line) onLine,
  }) async {
    try {
      return await _runStreamed(
        'winget.exe',
        [
          'install',
          '-e',
          '--id',
          'Python.Python.3.12',
          '--silent',
          '--accept-package-agreements',
          '--accept-source-agreements',
        ],
        workingDirectory: rootDir,
        onLine: onLine,
      );
    } on ProcessException {
      return null;
    } catch (error) {
      onLine('$error');
      return null;
    }
  }

  Future<String> readServerLog({int maxBytes = 60000}) async {
    final file = File(serverLogPath);
    if (!file.existsSync()) return '';
    try {
      final raf = await file.open();
      try {
        final length = await raf.length();
        final start = length > maxBytes ? length - maxBytes : 0;
        await raf.setPosition(start);
        final bytes = await raf.read(length - start);
        return utf8.decode(bytes, allowMalformed: true);
      } finally {
        await raf.close();
      }
    } catch (_) {
      return '';
    }
  }

  Future<void> openFolder(String path) async {
    await Directory(path).create(recursive: true);
    await Process.start('explorer.exe', [
      path,
    ], mode: ProcessStartMode.detached);
  }
}
