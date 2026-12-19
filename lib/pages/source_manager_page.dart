import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../sources/custom_source_manifest.dart';
import '../sources/custom_source_store.dart';
import '../sources/source_registry.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/network_error.dart';
import '../widgets/setting_tile_group.dart';

/// 漫画源管理：展示内置源与自定义源，支持导入/删除 JSON 源配置。
class SourceManagerPage extends StatefulWidget {
  const SourceManagerPage({super.key, this.registry, this.store});

  final SourceRegistry? registry;
  final CustomSourceStore? store;

  @override
  State<SourceManagerPage> createState() => _SourceManagerPageState();
}

class _SourceManagerPageState extends State<SourceManagerPage> {
  late final SourceRegistry _registry =
      widget.registry ?? SourceRegistry.instance;
  late final CustomSourceStore _store =
      widget.store ?? CustomSourceStore.instance;

  @override
  void initState() {
    super.initState();
    _registry.addListener(_onChanged);
    _store.addListener(_onChanged);
    if (widget.store == null) {
      unawaited(_store.load());
    }
  }

  @override
  void dispose() {
    _registry.removeListener(_onChanged);
    _store.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _showImportDialog() async {
    final l10n = AppLocalizations.of(context)!;
    final input = await showDialog<String>(
      context: context,
      builder: (_) => _ImportSourceDialog(l10n: l10n),
    );
    if (!mounted || input == null) return;
    try {
      final manifest = await _store.importJson(input);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.sourceManagerImportSuccess(manifest.displayName)),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            l10n.sourceManagerImportFailed(
              NetworkError.describe(error, l10n: l10n),
            ),
          ),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    }
  }

  Future<void> _confirmDelete(CustomSourceManifest manifest) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.sourceManagerDeleteConfirmTitle),
        content: Text(
          l10n.sourceManagerDeleteConfirmBody(manifest.displayName),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.sourceManagerCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.sourceManagerDelete),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _store.remove(manifest.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.sourceManagerDeleteSuccess(manifest.displayName)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final builtIns = _registry.all
        .where((source) => SourceRegistry.builtInIds.contains(source.id))
        .toList(growable: false);
    final custom = _store.manifests;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.sourceManagerTitle),
        actions: [
          IconButton(
            tooltip: l10n.sourceManagerImportAction,
            onPressed: _showImportDialog,
            icon: const Icon(Icons.add_link_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          _SectionHeader(title: l10n.sourceManagerBuiltIn),
          SettingTileGroup(
            children: [
              for (final source in builtIns)
                ListTile(
                  leading: const Icon(Icons.public_rounded),
                  title: Text(source.displayName),
                  subtitle: Text(source.id),
                  trailing: Chip(
                    label: Text(l10n.sourceManagerReadOnly),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          _SectionHeader(title: l10n.sourceManagerCustom),
          if (custom.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
              child: Column(
                children: [
                  Icon(Icons.extension_outlined, size: 48, color: cs.outline),
                  const SizedBox(height: AppSpacing.sm),
                  Text(l10n.sourceManagerEmpty, style: tt.titleSmall),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    l10n.sourceManagerEmptyHint,
                    style: AppTypography.meta(
                      tt,
                    )?.copyWith(color: cs.onSurfaceVariant),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            )
          else
            SettingTileGroup(
              children: [
                for (final manifest in custom)
                  ListTile(
                    leading: const Icon(Icons.extension_rounded),
                    title: Text(manifest.displayName),
                    subtitle: Text(manifest.id),
                    trailing: IconButton(
                      tooltip: l10n.sourceManagerDelete,
                      onPressed: () => _confirmDelete(manifest),
                      icon: const Icon(Icons.delete_outline_rounded),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xs,
        0,
        AppSpacing.xs,
        AppSpacing.sm,
      ),
      child: Text(
        title,
        style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _ImportSourceDialog extends StatefulWidget {
  const _ImportSourceDialog({required this.l10n});

  final AppLocalizations l10n;

  @override
  State<_ImportSourceDialog> createState() => _ImportSourceDialogState();
}

class _ImportSourceDialogState extends State<_ImportSourceDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    return AlertDialog(
      title: Text(l10n.sourceManagerImportTitle),
      content: SizedBox(
        width: 520,
        child: TextField(
          controller: _controller,
          maxLines: 12,
          minLines: 8,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: InputDecoration(
            hintText: l10n.sourceManagerImportHint,
            helperText: l10n.sourceManagerConfigFormatHint,
            border: const OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.sourceManagerCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(l10n.sourceManagerImportAction),
        ),
      ],
    );
  }
}
