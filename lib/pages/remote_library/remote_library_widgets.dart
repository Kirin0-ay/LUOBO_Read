part of '../remote_library_page.dart';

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
