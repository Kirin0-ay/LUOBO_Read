import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../l10n/app_localizations.dart';
import '../routing/app_router.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_shadows.dart';
import '../theme/app_spacing.dart';
import '../utils/adaptive_motion.dart';
import '../utils/app_logger.dart';
import '../utils/comic_archive_source.dart';
import '../utils/device_sync_service.dart';
import '../utils/endpoint_auto_switcher.dart';
import '../utils/local_library_server.dart';
import '../utils/remote_library_client.dart';
import '../utils/remote_library_endpoints.dart';
import '../utils/screen_layout.dart';
import '../utils/toast.dart';
import '../widgets/comic_card_surface.dart';
import '../widgets/cover_placeholder.dart';
import '../widgets/settings_section.dart';

import '../widgets/liquid_ui_controls.dart';
part 'remote_library/remote_library_views.dart';
part 'remote_library/remote_library_widgets.dart';

/// 电脑端“手机访问电脑书库”弹窗：展示连接地址、复制、启停服务。
Future<void> showLocalLibraryAccessDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _LocalLibraryAccessDialog(),
  );
}

const _onlineColor = Color(0xFF34D399);

/// 手机端“电脑书库”：连接电脑内置书库服务，列出电脑本地漫画并打开阅读。
class RemoteLibraryPage extends StatefulWidget {
  const RemoteLibraryPage({super.key});

  @override
  State<RemoteLibraryPage> createState() => _RemoteLibraryPageState();
}

class _RemoteLibraryPageState extends State<RemoteLibraryPage>
    with WidgetsBindingObserver {
  final _lanController = TextEditingController();
  final _remoteController = TextEditingController();
  RemoteLibraryClient? _client;
  List<RemoteComicEntry> _comics = const [];
  bool _loading = false;
  bool _connecting = false;
  bool _syncing = false;
  bool _editing = false;
  bool _autoSwitch = true;
  bool _checkingEndpoint = false;
  String? _error;
  final Set<String> _collapsedGroups = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    RemoteLibraryEndpoints.switcher.addListener(_onEndpointChanged);
    unawaited(_loadSaved());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    RemoteLibraryEndpoints.switcher.removeListener(_onEndpointChanged);
    _lanController.dispose();
    _remoteController.dispose();
    super.dispose();
  }

  void _onEndpointChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        RemoteLibraryEndpoints.switcher.hasAddress) {
      unawaited(_detectEndpoint());
    }
  }

  Future<void> _loadSaved() async {
    final config = await RemoteLibraryClient.loadAddressConfig();
    if (!mounted) return;
    _lanController.text = config.lanUrl;
    _remoteController.text = config.remoteUrl;
    setState(() => _autoSwitch = config.autoSwitch);
    if (config.hasAny) {
      await _connect();
    }
  }

  Future<void> _saveAndConnect() async {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final lanUrl = RemoteLibraryClient.normalizeUrl(_lanController.text);
    final remoteUrl = RemoteLibraryClient.normalizeUrl(_remoteController.text);
    if (lanUrl.isEmpty && remoteUrl.isEmpty) {
      setState(() => _error = l10n.remoteLibraryUrlHint);
      return;
    }
    await RemoteLibraryEndpoints.saveConfig(
      lanUrl: lanUrl,
      remoteUrl: remoteUrl,
      autoSwitch: _autoSwitch,
    );
    if (!mounted) return;
    await _connect(forceRefresh: true);
  }

  Future<void> _connect({bool forceRefresh = false}) async {
    if (!mounted) return;
    final config = await RemoteLibraryEndpoints.loadConfig();
    if (!mounted) return;
    if (!config.hasAny) {
      setState(
        () => _error = AppLocalizations.of(context)!.remoteLibraryUrlHint,
      );
      return;
    }
    final client = RemoteLibraryClient.auto();
    setState(() {
      _client = client;
      _editing = false;
      _loading = true;
      _connecting = true;
      _error = null;
      _comics = const [];
    });
    try {
      if (config.autoSwitch) {
        await RemoteLibraryEndpoints.refresh(force: forceRefresh);
      } else {
        await RemoteLibraryEndpoints.resolve();
      }
      final comics = await client.fetchComics();
      if (!mounted || _client != client) return;
      setState(() {
        _comics = comics;
        _loading = false;
        _connecting = false;
      });
      unawaited(DeviceSyncService().onConnected());
    } catch (error, stack) {
      if (error is! RemoteLibraryException) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'remote_library.connect',
          ),
        );
      }
      if (!mounted || _client != client) return;
      setState(() {
        _loading = false;
        _connecting = false;
        _error = error is RemoteLibraryException
            ? error.message
            : error.toString();
      });
    }
  }

  Future<void> _detectEndpoint() async {
    if (_checkingEndpoint) return;
    setState(() => _checkingEndpoint = true);
    try {
      if (_client != null) {
        await _connect(forceRefresh: true);
      } else {
        if (_autoSwitch) {
          await RemoteLibraryEndpoints.refresh();
        } else {
          await RemoteLibraryEndpoints.resolve();
        }
      }
    } finally {
      if (mounted) setState(() => _checkingEndpoint = false);
    }
  }

  Future<void> _disconnect() async {
    DeviceSyncService().stop();
    await RemoteLibraryEndpoints.clear();
    if (!mounted) return;
    _lanController.clear();
    _remoteController.clear();
    setState(() {
      _autoSwitch = true;
      _client = null;
      _comics = const [];
      _error = null;
      _editing = false;
      _collapsedGroups.clear();
      _loading = false;
      _connecting = false;
    });
  }

  String _modeLabel(AppLocalizations l10n) {
    switch (RemoteLibraryEndpoints.switcher.mode) {
      case EndpointMode.lan:
        return l10n.remoteLibraryModeLan;
      case EndpointMode.remote:
        return l10n.remoteLibraryModeRemote;
      case EndpointMode.unknown:
        return l10n.remoteLibraryModeUnknown;
    }
  }

  String _activeBase(RemoteLibraryClient client) {
    final active = RemoteLibraryEndpoints.switcher.activeUrl;
    return active.isNotEmpty ? active : client.currentBaseUrl;
  }

  Future<void> _openComic(RemoteComicEntry entry) async {
    final client = _client;
    if (client == null || _syncing) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _syncing = true);
    try {
      final detail = await client.fetchComic(entry.pathWord);
      if (!detail.chapters.any((chapter) => chapter.pageCount > 0)) {
        throw RemoteLibraryException(l10n.remoteLibraryNoChapters);
      }
      final localPathWord = await client.syncComicMetadata(detail);
      if (!mounted) return;
      await context.pushNamed(
        AppRoutes.localComicDetail,
        pathParameters: {'pathWord': localPathWord},
      );
    } catch (error, stack) {
      if (error is! RemoteLibraryException) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'remote_library.open_comic',
          ),
        );
      }
      if (mounted) {
        showToast(
          context,
          l10n.remoteLibrarySyncFailed(
            error is RemoteLibraryException ? error.message : error.toString(),
          ),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final client = _client;
    final showSetup = client == null || _editing;
    return SettingsPageScaffold(
      title: Row(
        children: [
          AppSvgIcon(AppIcons.pcLibrary, size: 22, color: cs.primary),
          const SizedBox(width: AppSpacing.sm),
          Flexible(child: Text(l10n.remoteLibraryTitle)),
        ],
      ),
      actions: [
        if (!showSetup) ...[
          IconButton(
            tooltip: l10n.remoteLibraryRefresh,
            icon: const AppSvgIcon(AppIcons.sync, size: 22),
            onPressed: _connecting
                ? null
                : () => unawaited(_connect(forceRefresh: true)),
          ),
          IconButton(
            tooltip: l10n.remoteLibraryEditAddress,
            icon: const Icon(Icons.edit_rounded),
            onPressed: () => setState(() {
              _editing = true;
              _error = null;
            }),
          ),
          IconButton(
            tooltip: l10n.remoteLibraryDisconnect,
            icon: const Icon(Icons.link_off_rounded),
            onPressed: () => unawaited(_disconnect()),
          ),
        ],
      ],
      body: Stack(
        children: [
          Positioned.fill(
            child: showSetup
                ? _buildSetup(context, l10n)
                : _buildConnected(context, l10n, client),
          ),
          if (_syncing)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black.withValues(alpha: 0.35),
                child: Center(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.xl),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: AppSpacing.md),
                          Text(l10n.remoteLibraryLoadingComic),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 供分片扩展方法安全更新状态。
  void _updateState(VoidCallback fn) {
    if (mounted) setState(fn);
  }
}
