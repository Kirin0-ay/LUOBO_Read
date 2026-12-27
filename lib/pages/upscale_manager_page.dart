import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_localizations.dart';
import '../models/user_manager.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_shadows.dart';
import '../theme/app_spacing.dart';
import '../utils/upscale_manager_service.dart';
import '../utils/upscale_service.dart';
import '../widgets/settings_section.dart';

import '../widgets/liquid_ui_controls.dart';
part 'upscale/upscale_manager_cards.dart';

/// Windows 端内置的 LUOBO 超分管理器：控制实时超分、本地超分服务、
/// 模型下载校验与显卡运行依赖安装。
class UpscaleManagerPage extends StatefulWidget {
  const UpscaleManagerPage({super.key});

  @override
  State<UpscaleManagerPage> createState() => _UpscaleManagerPageState();
}

class _UpscaleManagerPageState extends State<UpscaleManagerPage> {
  final _user = UserManager();
  late final _service = UpscaleManagerService();
  final _logScroll = ScrollController();
  final _logLines = <String>[];

  Timer? _statusTimer;
  bool _busy = false;
  bool _startingServer = false;
  bool _serverRunning = false;
  bool _polling = false;
  ManagerPython? _python;
  bool _pythonChecked = false;
  ManagerGpuInfo? _gpu;
  bool _gpuChecked = false;

  @override
  void initState() {
    super.initState();
    _user.addListener(_onUserChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context)!;
      _appendLog(l10n.upscaleManagerReady(_service.rootDir));
    });
    unawaited(_refreshPython());
    unawaited(_refreshGpu());
    unawaited(_pollStatus());
    _statusTimer = Timer.periodic(
      const Duration(milliseconds: 2500),
      (_) => unawaited(_pollStatus()),
    );
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _logScroll.dispose();
    _user.removeListener(_onUserChanged);
    super.dispose();
  }

  void _onUserChanged() {
    if (mounted) setState(() {});
  }

  void _appendLog(String line) {
    if (!mounted) return;
    final now = DateTime.now();
    final stamp =
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    setState(() {
      for (final part in line.split('\n')) {
        _logLines.add('[$stamp] $part');
      }
      if (_logLines.length > 800) {
        _logLines.removeRange(0, _logLines.length - 800);
      }
    });
    _scrollLogToEnd();
  }

  void _appendRawLog(String text) {
    if (!mounted) return;
    final lines = text.split('\n');
    setState(() {
      for (final line in lines) {
        if (line.trim().isEmpty) continue;
        _logLines.add(line);
      }
      if (_logLines.length > 800) {
        _logLines.removeRange(0, _logLines.length - 800);
      }
    });
    _scrollLogToEnd();
  }

  void _scrollLogToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_logScroll.hasClients) {
        _logScroll.jumpTo(_logScroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _refreshPython() async {
    if (mounted) setState(() => _pythonChecked = false);
    final found = await _service.findPython();
    if (!mounted) return;
    setState(() {
      _python = found;
      _pythonChecked = true;
    });
  }

  Future<void> _refreshGpu() async {
    if (mounted) setState(() => _gpuChecked = false);
    final info = await _service.detectGpu();
    if (!mounted) return;
    setState(() {
      _gpu = info;
      _gpuChecked = true;
    });
  }

  Future<void> _pollStatus() async {
    if (_polling) return;
    _polling = true;
    try {
      final health = await _service.checkHealth();
      if (!mounted) return;
      final running = health != null;
      if (running != _serverRunning) {
        setState(() => _serverRunning = running);
        if (running) {
          UpscaleService.markLocalServerReady();
        } else {
          UpscaleService.markLocalServerStopped();
        }
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> _showNoPythonDialog(AppLocalizations l10n) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.upscaleManagerNoPythonTitle),
        content: Text(l10n.upscaleManagerNoPythonContent),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.closeButton),
          ),
        ],
      ),
    );
  }

  Future<void> _onToggleUpscale(bool value) async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context)!;
    await _user.setReaderUpscaleEnabled(value);
    if (!mounted) return;
    setState(() {});
    _appendLog(
      value
          ? l10n.upscaleManagerUpscaleOnLog
          : l10n.upscaleManagerUpscaleOffLog,
    );
    if (!value && _serverRunning) {
      _appendLog(l10n.upscaleManagerStoppingServer);
      await _stopServer();
    }
  }

  Future<ManagerPython?> _ensurePython(AppLocalizations l10n) async {
    if (_python != null) return _python;
    final found = await _service.findPython();
    if (!mounted) return found;
    setState(() {
      _python = found;
      _pythonChecked = true;
    });
    if (found == null) {
      _appendLog(l10n.upscaleManagerPythonMissing);
      await _showNoPythonDialog(l10n);
    }
    return found;
  }

  Future<void> _startServer() async {
    if (_startingServer) return;
    final l10n = AppLocalizations.of(context)!;
    if (_serverRunning) {
      _appendLog(l10n.upscaleManagerServerAlreadyRunning);
      return;
    }
    if (!File(_service.serverScriptPath).existsSync()) {
      _appendLog(l10n.upscaleManagerNoServerScript);
      return;
    }
    final inferenceDir = _service.resolveInferenceDir();
    if (inferenceDir == null) {
      _appendLog(l10n.upscaleManagerNoInference);
      return;
    }
    final python = await _ensurePython(l10n);
    if (python == null || !mounted) return;

    setState(() => _startingServer = true);
    _appendLog(l10n.upscaleManagerServerStarting);
    UpscaleService.markLocalServerStarting();
    try {
      final released = await UpscaleService.releaseLocalEngine();
      if (released && mounted) {
        _appendLog(l10n.upscaleManagerEngineReleased);
      }
      await _service.startServer(
        python: python,
        inferenceDir: inferenceDir,
        modelsDir: _service.resolveModelsDir(),
      );
      var ok = false;
      for (var i = 0; i < 70; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!mounted) return;
        final health = await _service.checkHealth(
          timeout: const Duration(milliseconds: 1000),
        );
        if (health != null) {
          ok = true;
          break;
        }
      }
      if (!mounted) return;
      if (ok) {
        UpscaleService.markLocalServerReady();
        setState(() => _serverRunning = true);
        _appendLog(l10n.upscaleManagerServerStarted);
        _appendLog(l10n.upscaleManagerSingleEngineNote);
      } else {
        UpscaleService.markLocalServerStopped();
        _appendLog(l10n.upscaleManagerServerStartTimeout);
      }
    } catch (error) {
      UpscaleService.markLocalServerStopped();
      _appendLog(l10n.upscaleManagerStartFailed(error.toString()));
    } finally {
      if (mounted) setState(() => _startingServer = false);
      unawaited(_pollStatus());
    }
  }

  Future<void> _stopServer() async {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    try {
      final pid = await _service.stopServer();
      if (!mounted) return;
      if (pid <= 0) {
        _appendLog(l10n.upscaleManagerServerNotRunning);
      } else {
        _appendLog(l10n.upscaleManagerServerStoppedLog(pid));
      }
    } catch (error) {
      _appendLog(l10n.upscaleManagerServerStopFailed(error.toString()));
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    final health = await _service.checkHealth();
    if (!mounted) return;
    setState(() => _serverRunning = health != null);
    if (health != null) {
      UpscaleService.markLocalServerReady();
    } else {
      UpscaleService.markLocalServerStopped();
    }
  }

  Future<void> _openTestPage() async {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    try {
      final opened = await launchUrl(
        Uri.parse('http://127.0.0.1:${UpscaleManagerService.serverPort}/test'),
        mode: LaunchMode.externalApplication,
      );
      if (!opened) {
        _appendLog(l10n.upscaleManagerTestPageFailed('launchUrl 返回 false'));
      }
    } catch (error) {
      _appendLog(l10n.upscaleManagerTestPageFailed(error.toString()));
    }
  }

  Future<void> _openModelsDir() async {
    try {
      await _service.openFolder(_service.resolveModelsDir());
    } catch (error) {
      _appendLog(error.toString());
    }
  }

  Future<void> _runScript({
    required String scriptName,
    required String Function(AppLocalizations l10n) labelOf,
    bool autoCleanup = false,
  }) async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context)!;
    final label = labelOf(l10n);
    final python = await _ensurePython(l10n);
    if (python == null || !mounted) return;
    final inferenceDir = _service.resolveInferenceDir();
    if (inferenceDir == null) {
      _appendLog(l10n.upscaleManagerNoInference);
      return;
    }
    setState(() => _busy = true);
    _appendLog('>>> $label');
    var code = -1;
    try {
      code = await _service.runPythonScript(
        python: python,
        scriptName: scriptName,
        inferenceDir: inferenceDir,
        modelsDir: _service.resolveModelsDir(),
        onLine: _appendLog,
      );
    } catch (error) {
      _appendLog(l10n.upscaleManagerTaskStartFailed(label, error.toString()));
    }
    if (!mounted) return;
    _appendLog(
      code == 0
          ? l10n.upscaleManagerTaskDone(label)
          : l10n.upscaleManagerTaskExit(label, code),
    );
    setState(() => _busy = false);
    await _refreshPython();
    await _refreshGpu();
    if (autoCleanup &&
        code == 0 &&
        mounted &&
        scriptName != 'cleanup_unused.py') {
      _appendLog(l10n.upscaleManagerAutoCleanup);
      await _runScript(
        scriptName: 'cleanup_unused.py',
        labelOf: (l10n) => l10n.upscaleManagerCleanup,
      );
    }
  }

  Future<void> _installPython() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context)!;
    final existing = await _service.findPython();
    if (!mounted) return;
    if (existing != null) {
      setState(() {
        _python = existing;
        _pythonChecked = true;
      });
      _appendLog(l10n.upscaleManagerPythonExists(existing.path));
      return;
    }
    setState(() => _busy = true);
    _appendLog(l10n.upscaleManagerInstallingPython);
    int? code;
    try {
      code = await _service.installPython(onLine: _appendLog);
    } catch (error) {
      _appendLog(l10n.upscaleManagerTaskStartFailed('Python', '$error'));
    }
    if (!mounted) return;
    if (code == null) {
      _appendLog(l10n.upscaleManagerWingetMissing);
    } else if (code != 0) {
      _appendLog(l10n.upscaleManagerPythonInstallFailed(code));
    }
    setState(() => _busy = false);
    await _refreshPython();
    if (!mounted) return;
    if (code == 0 && _python != null) {
      _appendLog(l10n.upscaleManagerPythonExists(_python!.path));
    }
  }

  Future<void> _loadServerLog() async {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final text = await _service.readServerLog();
    if (!mounted) return;
    if (text.trim().isEmpty) {
      _appendLog(l10n.upscaleManagerNoServerLog);
      return;
    }
    _appendRawLog('=== server.log ===\n$text');
    _appendLog(l10n.upscaleManagerServerLogLoaded);
  }

  String _pythonStatusText(AppLocalizations l10n) {
    if (!_pythonChecked) return l10n.upscaleManagerPythonChecking;
    final python = _python;
    if (python == null) return l10n.upscaleManagerPythonMissing;
    return l10n.upscaleManagerPythonFound(python.path);
  }

  String _gpuStatusText(AppLocalizations l10n) {
    if (!_gpuChecked) return l10n.upscaleManagerGpuChecking;
    final gpu = _gpu;
    if (gpu == null || gpu.kind == ManagerGpuKind.none) {
      return l10n.upscaleManagerGpuNotFound;
    }
    return switch (gpu.kind) {
      ManagerGpuKind.nvidia => l10n.upscaleManagerGpuNvidia(gpu.joined),
      ManagerGpuKind.amd => l10n.upscaleManagerGpuAmd(gpu.joined),
      ManagerGpuKind.other => l10n.upscaleManagerGpuOther(gpu.joined),
      ManagerGpuKind.none => l10n.upscaleManagerGpuNotFound,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;

    if (!Platform.isWindows) {
      return SettingsPageScaffold(
        titleText: l10n.upscaleManagerTitle,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xxl),
            child: Text(
              l10n.upscaleManagerWindowsOnly,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ),
        ),
      );
    }

    return SettingsPageScaffold(
      titleText: l10n.upscaleManagerTitle,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 920;
          if (wide) {
            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1160),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildHero(l10n, cs, wide: true),
                      const SizedBox(height: AppSpacing.lg),
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              flex: 11,
                              child: ListView(
                                padding: EdgeInsets.zero,
                                children: [
                                  _buildServiceCard(l10n, cs),
                                  const SizedBox(height: AppSpacing.lg),
                                  _buildEnvCard(l10n, cs),
                                ],
                              ),
                            ),
                            const SizedBox(width: AppSpacing.lg),
                            Expanded(
                              flex: 9,
                              child: _buildLogCard(
                                l10n,
                                cs,
                                expandHeight: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              _buildHero(l10n, cs, wide: false),
              const SizedBox(height: AppSpacing.md),
              _buildServiceCard(l10n, cs),
              const SizedBox(height: AppSpacing.md),
              _buildEnvCard(l10n, cs),
              const SizedBox(height: AppSpacing.md),
              _buildLogCard(l10n, cs, expandHeight: false),
            ],
          );
        },
      ),
    );
  }

  /// 供分片扩展方法安全更新状态。
  void _updateState(VoidCallback fn) {
    if (mounted) setState(fn);
  }
}
