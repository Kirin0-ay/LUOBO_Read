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

/// 电脑端“手机访问电脑书库”弹窗：展示连接地址、复制、启停服务。
Future<void> showLocalLibraryAccessDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _LocalLibraryAccessDialog(),
  );
}

const _onlineColor = Color(0xFF34D399);

class _BreathingStatusDot extends StatefulWidget {
  const _BreathingStatusDot({required this.active});

  final bool active;

  @override
  State<_BreathingStatusDot> createState() => _BreathingStatusDotState();
}

class _BreathingStatusDotState extends State<_BreathingStatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  bool _reducedMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = prefersReducedMotion(context);
    _sync();
  }

  @override
  void didUpdateWidget(covariant _BreathingStatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _sync();
  }

  void _sync() {
    if (widget.active && !_reducedMotion) {
      if (!_controller.isAnimating) _controller.repeat(reverse: true);
    } else {
      _controller.stop();
      _controller.value = 0.5;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.active
        ? _onlineColor
        : Theme.of(context).colorScheme.outline;
    return SizedBox(
      width: 14,
      height: 14,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = _controller.value;
          return Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color.withValues(
                    alpha: widget.active ? 0.14 + 0.16 * t : 0.16,
                  ),
                ),
              ),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color.withValues(
                    alpha: widget.active ? 0.82 + 0.18 * t : 0.6,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, this.icon, this.monospace = false});

  final String label;
  final IconData? icon;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.08),
        borderRadius: AppRadius.fullR,
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: cs.primary),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.labelSmall?.copyWith(
                color: cs.onSurface,
                fontFamily: monospace ? 'monospace' : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LocalLibraryAccessDialog extends StatefulWidget {
  const _LocalLibraryAccessDialog();

  @override
  State<_LocalLibraryAccessDialog> createState() =>
      _LocalLibraryAccessDialogState();
}

class _LocalLibraryAccessDialogState extends State<_LocalLibraryAccessDialog> {
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_ensureStarted());
  }

  Future<void> _ensureStarted() async {
    final server = LocalLibraryServer();
    try {
      await server.start();
      await server.refreshUrls();
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'local_library_server.start',
        ),
      );
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _toggleServer() async {
    final server = LocalLibraryServer();
    try {
      if (server.running) {
        await server.stop();
      } else {
        await server.start();
      }
      if (mounted) setState(() => _error = null);
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'local_library_server.toggle',
        ),
      );
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _copy(String url, AppLocalizations l10n) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    showToast(context, l10n.remoteLibraryCopied);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final server = LocalLibraryServer();
    return ListenableBuilder(
      listenable: server,
      builder: (context, _) {
        return AlertDialog(
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppSvgIcon(AppIcons.pcLibrary, size: 22, color: cs.primary),
              const SizedBox(width: AppSpacing.sm),
              Flexible(child: Text(l10n.remoteLibraryDesktopEntryTitle)),
            ],
          ),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: cs.surfaceBright,
                    borderRadius: AppRadius.lgR,
                    border: Border.all(
                      color: cs.outlineVariant.withValues(alpha: 0.9),
                    ),
                    boxShadow: AppShadows.sm(cs),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          _BreathingStatusDot(active: server.running),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Text(
                              server.running
                                  ? l10n.remoteLibraryDesktopEntryRunning
                                  : l10n.remoteLibraryDesktopEntryStopped,
                              style: tt.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (server.running && server.primaryUrl.isNotEmpty) ...[
                        const SizedBox(height: AppSpacing.sm),
                        _StatusChip(
                          label: server.primaryUrl,
                          icon: Icons.wifi_rounded,
                          monospace: true,
                        ),
                      ],
                      if (server.running && server.token.isNotEmpty) ...[
                        const SizedBox(height: AppSpacing.xs),
                        _StatusChip(
                          label: server.token,
                          icon: Icons.key_rounded,
                          monospace: true,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(l10n.remoteLibraryAddressHint, style: tt.bodyMedium),
                const SizedBox(height: AppSpacing.md),
                if (!server.running)
                  Text(
                    l10n.remoteLibraryDesktopEntryStopped,
                    style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                  )
                else if (server.urls.isEmpty)
                  Text(
                    l10n.remoteLibraryNoAddress,
                    style: tt.bodyMedium?.copyWith(color: cs.error),
                  )
                else ...[
                  Text(
                    l10n.remoteLibraryAddressTitle,
                    style: tt.labelLarge?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  for (final url in server.urls)
                    Container(
                      margin: const EdgeInsets.only(bottom: AppSpacing.xs),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: AppSpacing.xs,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: SelectableText(
                              url,
                              style: tt.bodySmall?.copyWith(
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: l10n.remoteLibraryCopy,
                            icon: const Icon(
                              Icons.copy_rounded,
                              size: AppIconSize.md,
                            ),
                            onPressed: () => unawaited(_copy(url, l10n)),
                          ),
                        ],
                      ),
                    ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    l10n.remoteLibraryStartFailed(_error!),
                    style: tt.bodySmall?.copyWith(color: cs.error),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => unawaited(_toggleServer()),
              child: Text(
                server.running
                    ? l10n.remoteLibraryStop
                    : l10n.remoteLibraryStart,
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.remoteLibraryClose),
            ),
          ],
        );
      },
    );
  }
}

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
    return Scaffold(
      appBar: AppBar(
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
      ),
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

  Widget _buildSetup(BuildContext context, AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      children: [
        Center(
          child: AppSvgIcon(AppIcons.pcLibrary, size: 64, color: cs.primary),
        ),
        const SizedBox(height: AppSpacing.lg),
        Text(
          l10n.remoteLibraryTitle,
          style: tt.headlineSmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          l10n.remoteLibrarySetupHint,
          style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: AppSpacing.xl),
        TextField(
          controller: _lanController,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: l10n.remoteLibraryLanUrlLabel,
            hintText: l10n.remoteLibraryUrlHint,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _remoteController,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: l10n.remoteLibraryRemoteUrlLabel,
            hintText: l10n.remoteLibraryRemoteUrlHint,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.remoteLibraryAutoSwitch),
          subtitle: Text(l10n.remoteLibraryAutoSwitchDesc),
          value: _autoSwitch,
          onChanged: (value) => setState(() => _autoSwitch = value),
        ),
        const SizedBox(height: AppSpacing.sm),
        _buildEndpointStatus(context, l10n),
        const SizedBox(height: AppSpacing.md),
        FilledButton.icon(
          onPressed: _connecting ? null : () => unawaited(_saveAndConnect()),
          icon: _connecting
              ? const SizedBox.square(
                  dimension: AppIconSize.md,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.link_rounded),
          label: Text(l10n.remoteLibraryConnect),
        ),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            l10n.remoteLibraryConnectFailed(_error!),
            style: tt.bodyMedium?.copyWith(color: cs.error),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }

  Widget _buildEndpointStatus(BuildContext context, AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final switcher = RemoteLibraryEndpoints.switcher;
    if (!switcher.hasAddress) return const SizedBox.shrink();
    final active = switcher.activeUrl;
    final isLan = switcher.mode == EndpointMode.lan;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cs.surfaceBright,
        borderRadius: AppRadius.lgR,
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isLan ? Icons.wifi_rounded : Icons.public_rounded,
                size: AppIconSize.sm,
                color: cs.primary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  _modeLabel(l10n),
                  style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              TextButton.icon(
                onPressed: _checkingEndpoint
                    ? null
                    : () => unawaited(_detectEndpoint()),
                icon: _checkingEndpoint
                    ? const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync_rounded, size: AppIconSize.sm),
                label: Text(l10n.remoteLibraryDetectNow),
              ),
            ],
          ),
          if (active.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            _StatusChip(label: active, monospace: true),
          ],
        ],
      ),
    );
  }

  Widget _buildConnected(
    BuildContext context,
    AppLocalizations l10n,
    RemoteLibraryClient client,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded, size: 64, color: cs.error),
              const SizedBox(height: AppSpacing.lg),
              Text(
                l10n.remoteLibraryConnectFailed(_error!),
                textAlign: TextAlign.center,
                style: tt.bodyMedium,
              ),
              const SizedBox(height: AppSpacing.lg),
              FilledButton.tonal(
                onPressed: () => unawaited(_connect(forceRefresh: true)),
                child: Text(l10n.remoteLibraryRefresh),
              ),
            ],
          ),
        ),
      );
    }
    if (_comics.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildConnectionBanner(context, l10n, client),
              const SizedBox(height: AppSpacing.xl),
              Icon(
                Icons.library_books_outlined,
                size: 64,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(
                l10n.remoteLibraryEmptyTitle,
                style: tt.titleMedium?.copyWith(color: cs.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                l10n.remoteLibraryEmptySubtitle,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }
    final width = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(width);
    final groups = _groupComics(_comics);
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(hp, AppSpacing.sm, hp, AppSpacing.xs),
            child: _buildConnectionBanner(context, l10n, client),
          ),
        ),
        for (final group in groups) ...[
          if (group.title.isNotEmpty)
            SliverToBoxAdapter(child: _buildGroupHeader(context, l10n, group)),
          if (!_collapsedGroups.contains(group.key))
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hp, AppSpacing.sm, hp, 0),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: ScreenLayout.cardExtent(width),
                  childAspectRatio: 0.55,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) => _buildComicCard(
                    context,
                    l10n,
                    client,
                    group.items[index],
                  ),
                  childCount: group.items.length,
                ),
              ),
            ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xxl)),
      ],
    );
  }

  Widget _buildConnectionBanner(
    BuildContext context,
    AppLocalizations l10n,
    RemoteLibraryClient client,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cs.surfaceBright,
        borderRadius: AppRadius.lgR,
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.9)),
        boxShadow: AppShadows.sm(cs),
      ),
      child: Row(
        children: [
          const _BreathingStatusDot(active: true),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.remoteLibraryTitle,
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      _modeLabel(l10n),
                      style: tt.labelSmall?.copyWith(color: cs.primary),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                _StatusChip(
                  label: _activeBase(client),
                  icon: Icons.wifi_rounded,
                  monospace: true,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n.remoteLibraryDetectNow,
            onPressed: _connecting || _checkingEndpoint
                ? null
                : () => unawaited(_detectEndpoint()),
            icon: _checkingEndpoint
                ? const SizedBox.square(
                    dimension: AppIconSize.md,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_problem_rounded, size: AppIconSize.lg),
          ),
          IconButton(
            tooltip: l10n.remoteLibraryRefresh,
            onPressed: _connecting
                ? null
                : () => unawaited(_connect(forceRefresh: true)),
            icon: const AppSvgIcon(AppIcons.sync, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupHeader(
    BuildContext context,
    AppLocalizations l10n,
    _RemoteGroup group,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final collapsed = _collapsedGroups.contains(group.key);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        0,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() {
            if (!_collapsedGroups.add(group.key)) {
              _collapsedGroups.remove(group.key);
            }
          }),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                AnimatedRotation(
                  turns: collapsed ? -0.25 : 0,
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOut,
                  child: Icon(
                    Icons.arrow_drop_down,
                    size: 22,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    group.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildComicCard(
    BuildContext context,
    AppLocalizations l10n,
    RemoteLibraryClient client,
    RemoteComicEntry entry,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final subtitle = entry.authors.isNotEmpty
        ? entry.authors.join(' / ')
        : l10n.remoteLibraryChapterCount(entry.chapterCount);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => unawaited(_openComic(entry)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _RemoteCover(url: client.coverUrl(entry.pathWord))),
          const SizedBox(height: 6),
          Text(
            entry.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tt.bodySmall,
          ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              Expanded(
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
              if (entry.authors.isNotEmpty) ...[
                const SizedBox(width: AppSpacing.xs),
                Text(
                  l10n.remoteLibraryChapterCount(entry.chapterCount),
                  style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  List<_RemoteGroup> _groupComics(List<RemoteComicEntry> comics) {
    final map = <String, _RemoteGroup>{};
    final order = <String>[];
    for (final comic in comics) {
      final key = comic.groupKey;
      var group = map[key];
      if (group == null) {
        group = _RemoteGroup(key: key, title: comic.groupTitle);
        map[key] = group;
        order.add(key);
      }
      group.items.add(comic);
    }
    return [for (final key in order) map[key]!];
  }
}

class _RemoteGroup {
  final String key;
  final String title;
  final List<RemoteComicEntry> items = [];

  _RemoteGroup({required this.key, required this.title});
}

final Map<String, Future<Uint8List>> _remoteCoverCache = {};
const int _remoteCoverCacheLimit = 64;

Future<Uint8List> _remoteCoverFuture(String url) {
  final cached = _remoteCoverCache[url];
  if (cached != null) return cached;
  if (_remoteCoverCache.length >= _remoteCoverCacheLimit) {
    _remoteCoverCache.remove(_remoteCoverCache.keys.first);
  }
  final future = RemoteComicSource.readBytes(url);
  _remoteCoverCache[url] = future;
  future.then<void>(
    (_) {},
    onError: (Object error, StackTrace stack) {
      if (identical(_remoteCoverCache[url], future)) {
        _remoteCoverCache.remove(url);
      }
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'remote_library.cover',
        ),
      );
    },
  );
  return future;
}

class _RemoteCover extends StatelessWidget {
  const _RemoteCover({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return ComicCardSurface(
      child: FutureBuilder<Uint8List>(
        future: _remoteCoverFuture(url),
        builder: (context, snapshot) {
          if (snapshot.hasError) return const CoverPlaceholder.error();
          final bytes = snapshot.data;
          if (bytes == null) return const CoverPlaceholder();
          return Image.memory(
            bytes,
            width: double.infinity,
            height: double.infinity,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => const CoverPlaceholder.error(),
          );
        },
      ),
    );
  }
}
