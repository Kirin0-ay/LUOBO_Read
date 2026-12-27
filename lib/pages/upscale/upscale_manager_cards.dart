part of '../upscale_manager_page.dart';

extension _UpscaleManagerCardsPart on _UpscaleManagerPageState {
  Widget _buildHero(
    AppLocalizations l10n,
    ColorScheme cs, {
    required bool wide,
  }) {
    final tt = Theme.of(context).textTheme;
    final on = _user.readerUpscaleEnabled;
    const green = Color(0xFF16A34A);

    final statusPill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: (_serverRunning ? green : cs.onSurfaceVariant).withValues(
          alpha: 0.12,
        ),
        borderRadius: AppRadius.fullR,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: _serverRunning ? green : cs.onSurfaceVariant,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            _serverRunning
                ? l10n.upscaleManagerServerRunning
                : l10n.upscaleManagerServerStopped,
            style: tt.labelSmall?.copyWith(
              color: _serverRunning ? green : cs.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );

    final masterSwitch = Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh.withValues(alpha: 0.72),
        borderRadius: AppRadius.lgR,
        border: Border.all(
          color: on
              ? green.withValues(alpha: 0.35)
              : cs.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        mainAxisSize: wide ? MainAxisSize.min : MainAxisSize.max,
        children: [
          _iconBox(AppIcons.upscaleAi, cs),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        l10n.upscaleManagerRealtimeTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: (on ? green : cs.onSurfaceVariant).withValues(
                          alpha: 0.12,
                        ),
                        borderRadius: AppRadius.fullR,
                      ),
                      child: Text(
                        on
                            ? l10n.upscaleManagerEnabled
                            : l10n.upscaleManagerDisabled,
                        style: tt.labelSmall?.copyWith(
                          color: on ? green : cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  l10n.upscaleManagerRealtimeDesc,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          LiquidGlassSwitch(
            value: on,
            onChanged: _busy ? null : (v) => unawaited(_onToggleUpscale(v)),
          ),
        ],
      ),
    );

    final brandBlock = Row(
      children: [
        ClipRRect(
          borderRadius: AppRadius.lgR,
          child: Image.asset(
            _user.appLogoPath,
            width: 48,
            height: 48,
            fit: BoxFit.cover,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      l10n.upscaleManagerTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.titleLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  statusPill,
                ],
              ),
              const SizedBox(height: 3),
              Text(
                l10n.upscaleManagerSubtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: AppRadius.xlR,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            cs.primary.withValues(alpha: 0.12),
            cs.tertiary.withValues(alpha: 0.08),
          ],
        ),
        border: Border.all(color: cs.primary.withValues(alpha: 0.18)),
        boxShadow: AppShadows.sm(cs),
      ),
      child: wide
          ? Row(
              children: [
                Expanded(child: brandBlock),
                const SizedBox(width: 16),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: masterSwitch,
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [brandBlock, const SizedBox(height: 12), masterSwitch],
            ),
    );
  }

  Widget _sectionCard({
    required IconData icon,
    required String title,
    Widget? trailing,
    required Widget child,
    bool expandChild = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh.withValues(alpha: 0.55),
        borderRadius: AppRadius.xlR,
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
        boxShadow: AppShadows.sm(cs),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.10),
                  borderRadius: AppRadius.mdR,
                ),
                child: Icon(icon, size: 18, color: cs.primary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: tt.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 14),
          if (expandChild) Expanded(child: child) else child,
        ],
      ),
    );
  }

  Widget _infoBox(ColorScheme cs, List<Widget> children) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow.withValues(alpha: 0.6),
        borderRadius: AppRadius.lgR,
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.32)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  Widget _statusLine(String text, Color color) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: SelectableText(
              text,
              style: tt.bodyMedium?.copyWith(
                color: cs.onSurface,
                fontWeight: FontWeight.w500,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _iconBox(String assetPath, ColorScheme cs) {
    return Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.10),
        borderRadius: AppRadius.mdR,
      ),
      child: AppSvgIcon(assetPath, size: 18, color: cs.primary),
    );
  }

  Widget _glassActionButton({
    required ColorScheme cs,
    required VoidCallback? onPressed,
    required Widget icon,
    required String label,
    bool accent = false,
    Color? accentColor,
  }) {
    final tt = Theme.of(context).textTheme;
    final enabled = onPressed != null;
    final tint = accent ? (accentColor ?? cs.primary) : null;
    final baseFg = accent
        ? (accentColor ?? cs.primary)
        : cs.onSurface.withValues(alpha: 0.78);
    final fg = enabled ? baseFg : baseFg.withValues(alpha: 0.42);

    return LiquidGlassButton(
      onPressed: onPressed,
      selected: accent && enabled,
      tint: enabled ? tint : null,
      foregroundColor: fg,
      highlightBorderColor: enabled ? tint : null,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconTheme(
            data: IconThemeData(size: 16, color: fg),
            child: icon,
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: tt.labelMedium?.copyWith(
              fontWeight: accent ? FontWeight.w600 : FontWeight.w500,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildServiceCard(AppLocalizations l10n, ColorScheme cs) {
    const green = Color(0xFF16A34A);
    return _sectionCard(
      icon: Icons.cloud_done_outlined,
      title: l10n.upscaleManagerServiceTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              _glassActionButton(
                cs: cs,
                accent: true,
                onPressed: _busy || _startingServer || _serverRunning
                    ? null
                    : () => unawaited(_startServer()),
                icon: _startingServer
                    ? SizedBox.square(
                        dimension: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: cs.primary,
                        ),
                      )
                    : const Icon(Icons.play_arrow_rounded, size: 17),
                label: l10n.upscaleManagerStartServer,
              ),
              _glassActionButton(
                cs: cs,
                accent: true,
                accentColor: cs.error,
                onPressed: _busy || _startingServer || !_serverRunning
                    ? null
                    : () => unawaited(_stopServer()),
                icon: const Icon(Icons.stop_rounded, size: 17),
                label: l10n.upscaleManagerStopServer,
              ),
              _glassActionButton(
                cs: cs,
                onPressed: _busy ? null : () => unawaited(_openTestPage()),
                icon: const Icon(Icons.open_in_browser_rounded, size: 16),
                label: l10n.upscaleManagerOpenTestPage,
              ),
              _glassActionButton(
                cs: cs,
                onPressed: _busy ? null : () => unawaited(_openModelsDir()),
                icon: const Icon(Icons.folder_open_rounded, size: 16),
                label: l10n.upscaleManagerOpenModelsDir,
              ),
            ],
          ),
          const SizedBox(height: 14),
          _infoBox(cs, [
            _statusLine(
              _serverRunning
                  ? l10n.upscaleManagerServerRunning
                  : l10n.upscaleManagerServerStopped,
              _serverRunning ? green : cs.onSurfaceVariant,
            ),
            _statusLine(
              _pythonStatusText(l10n),
              !_pythonChecked
                  ? cs.onSurfaceVariant
                  : _python != null
                  ? green
                  : cs.error,
            ),
          ]),
        ],
      ),
    );
  }

  Widget _buildEnvCard(AppLocalizations l10n, ColorScheme cs) {
    final tt = Theme.of(context).textTheme;
    final gpuColor = !_gpuChecked
        ? cs.onSurfaceVariant
        : _gpu == null || _gpu!.kind == ManagerGpuKind.none
        ? cs.onSurfaceVariant
        : _gpu!.kind == ManagerGpuKind.other
        ? const Color(0xFFD97706)
        : const Color(0xFF16A34A);
    return _sectionCard(
      icon: Icons.memory_rounded,
      title: l10n.upscaleManagerEnvTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              _glassActionButton(
                cs: cs,
                accent: true,
                onPressed: _busy
                    ? null
                    : () => unawaited(
                        _runScript(
                          scriptName: 'install_runtime.py',
                          labelOf: (l10n) => l10n.upscaleManagerInstallRuntime,
                          autoCleanup: true,
                        ),
                      ),
                icon: const Icon(Icons.speed_rounded, size: 16),
                label: l10n.upscaleManagerInstallRuntime,
              ),
              _glassActionButton(
                cs: cs,
                onPressed: _busy
                    ? null
                    : () => unawaited(
                        _runScript(
                          scriptName: 'setup.py',
                          labelOf: (l10n) => l10n.upscaleManagerSetupModels,
                          autoCleanup: true,
                        ),
                      ),
                icon: const Icon(Icons.download_rounded, size: 16),
                label: l10n.upscaleManagerSetupModels,
              ),
              _glassActionButton(
                cs: cs,
                onPressed: _busy ? null : () => unawaited(_installPython()),
                icon: const Icon(Icons.terminal_rounded, size: 16),
                label: l10n.upscaleManagerInstallPython,
              ),
              _glassActionButton(
                cs: cs,
                onPressed: _busy
                    ? null
                    : () => unawaited(
                        _runScript(
                          scriptName: 'cleanup_unused.py',
                          labelOf: (l10n) => l10n.upscaleManagerCleanup,
                        ),
                      ),
                icon: const Icon(Icons.cleaning_services_rounded, size: 16),
                label: l10n.upscaleManagerCleanup,
              ),
              _glassActionButton(
                cs: cs,
                onPressed: _busy
                    ? null
                    : () => unawaited(
                        _runScript(
                          scriptName: 'check_env.py',
                          labelOf: (l10n) => l10n.upscaleManagerCheckEnv,
                        ),
                      ),
                icon: const Icon(Icons.fact_check_outlined, size: 16),
                label: l10n.upscaleManagerCheckEnv,
              ),
            ],
          ),
          const SizedBox(height: 14),
          _infoBox(cs, [
            _statusLine(_gpuStatusText(l10n), gpuColor),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 0, 2),
              child: SelectableText(
                l10n.upscaleManagerModelsPath(_service.resolveModelsDir()),
                style: tt.bodyMedium?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontWeight: FontWeight.w400,
                  height: 1.45,
                ),
              ),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _buildLogCard(
    AppLocalizations l10n,
    ColorScheme cs, {
    required bool expandHeight,
  }) {
    final tt = Theme.of(context).textTheme;
    final terminal = Container(
      height: expandHeight ? null : 260,
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: AppRadius.lgR,
        border: Border.all(color: const Color(0xFF1E293B)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        controller: _logScroll,
        padding: const EdgeInsets.all(14),
        child: SelectableText(
          _logLines.isEmpty ? ' ' : _logLines.join('\n'),
          style: tt.bodyMedium?.copyWith(
            color: const Color(0xFFE2E8F0),
            fontWeight: FontWeight.w400,
            height: 1.5,
          ),
        ),
      ),
    );

    return _sectionCard(
      icon: Icons.terminal_rounded,
      title: l10n.upscaleManagerLogTitle,
      expandChild: expandHeight,
      trailing: Wrap(
        spacing: 4,
        children: [
          TextButton(
            onPressed: _busy ? null : () => unawaited(_loadServerLog()),
            child: Text(l10n.upscaleManagerLoadServerLog),
          ),
          TextButton(
            onPressed: _logLines.isEmpty
                ? null
                : () => _updateState(_logLines.clear),
            child: Text(l10n.upscaleManagerClear),
          ),
        ],
      ),
      child: terminal,
    );
  }
}
