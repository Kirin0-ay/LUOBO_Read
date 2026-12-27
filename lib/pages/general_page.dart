import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/user_manager.dart';
import '../repositories/novel_repository.dart';
import '../theme/app_spacing.dart';
import '../utils/app_logger.dart';
import '../utils/dialog_width.dart';
import '../utils/novel_illustration_cache.dart';
import '../utils/screen_layout.dart';
import '../utils/settings_backup.dart';
import '../utils/settings_reload.dart';
import '../utils/toast.dart';
import '../widgets/select_tile.dart';
import '../widgets/setting_tile_group.dart';
import '../widgets/settings_section.dart';

import '../widgets/liquid_ui_controls.dart';
class GeneralPage extends StatefulWidget {
  const GeneralPage({super.key});

  @override
  State<GeneralPage> createState() => _GeneralPageState();
}

class _GeneralPageState extends State<GeneralPage> {
  final _user = UserManager();
  final _settingsBackup = SettingsBackupService();
  bool _resetting = false;
  bool _clearingCache = false;
  int? _cacheSizeBytes;

  @override
  void initState() {
    super.initState();
    _user.addListener(_onChanged);
    unawaited(_refreshCacheSize());
  }

  @override
  void dispose() {
    _user.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<int> _dirSize(Directory dir) async {
    if (!await dir.exists()) return 0;
    var total = 0;
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return total;
  }

  Future<void> _refreshCacheSize() async {
    try {
      final tempDir = await getTemporaryDirectory();
      final supportDir = await getApplicationSupportDirectory();
      final sizes = await Future.wait([
        _dirSize(Directory('${tempDir.path}/readerImageCache')),
        _dirSize(Directory('${tempDir.path}/${NovelIllustrationCache.cacheKey}')),
        _dirSize(Directory('${tempDir.path}/${DefaultCacheManager.key}')),
        _dirSize(Directory('${supportDir.path}/${FileNovelCacheStore.directoryName}')),
      ]);
      final total = sizes.fold<int>(0, (sum, v) => sum + v);
      if (mounted) {
        setState(() => _cacheSizeBytes = total);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _cacheSizeBytes = 0);
      }
    }
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var value = bytes.toDouble();
    var idx = 0;
    while (value >= 1024 && idx < units.length - 1) {
      value /= 1024;
      idx++;
    }
    return idx == 0 ? '${value.round()} B' : '${value.toStringAsFixed(1)} ${units[idx]}';
  }

  Future<void> _clearCache() async {
    if (_clearingCache) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清除缓存'),
        content: const Text('将清除漫画图片缓存、轻小说插图缓存及轻小说正文缓存，不会影响收藏、阅读记录和偏好设置。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _clearingCache = true);
    try {
      final tempDir = await getTemporaryDirectory();
      final supportDir = await getApplicationSupportDirectory();

      try {
        await CacheManager(Config('readerImageCache')).emptyCache();
      } catch (_) {}
      try {
        await NovelIllustrationCache.instance.clear();
      } catch (_) {}
      try {
        await DefaultCacheManager().emptyCache();
      } catch (_) {}

      for (final dir in [
        Directory('${tempDir.path}/readerImageCache'),
        Directory('${tempDir.path}/${NovelIllustrationCache.cacheKey}'),
        Directory('${tempDir.path}/${DefaultCacheManager.key}'),
        Directory('${supportDir.path}/${FileNovelCacheStore.directoryName}'),
      ]) {
        try {
          if (await dir.exists()) {
            await dir.delete(recursive: true);
          }
        } catch (_) {}
      }

      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();

      await _refreshCacheSize();
      if (mounted) {
        showToast(context, '已清除缓存');
      }
    } catch (e) {
      if (mounted) {
        showToast(context, '清除缓存失败: $e', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _clearingCache = false);
      }
    }
  }

  Future<void> _resetApp() async {
    if (_resetting) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => const _ResetAppDialog(),
    );
    if (confirmed != true) return;

    setState(() {
      _resetting = true;
    });

    try {
      final removedCount = await _settingsBackup.clearAllPreferences();
      await AppLogger.instance.clear();
      ApiClient().user.clearAuthState();
      await reloadRuntimeSettings();
      if (mounted) {
        showToast(
          context,
          AppLocalizations.of(context)!.appResetToast(removedCount),
        );
      }
    } catch (e) {
      if (mounted) {
        showToast(
          context,
          AppLocalizations.of(context)!.resetFailed(e.toString()),
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _resetting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final screenWidth = MediaQuery.of(context).size.width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final isMobile = Platform.isAndroid || Platform.isIOS;

    final settingsGroup = SettingTileGroup(
      unified: true,
      children: [
        if (isMobile)
          LiquidGlassSwitchListTile(
            secondary: const SettingIconBadge(
              icon: Icons.exit_to_app_rounded,
              color: Color(0xFFF59E0B),
            ),
            title: Text(l10n.backExitConfirmTitle),
            value: _user.theme.backExitConfirm,
            onChanged: _user.theme.setBackExitConfirm,
          ),
        ListTile(
          leading: const SettingIconBadge(
            icon: Icons.language_rounded,
            color: Color(0xFF10B981),
          ),
          title: Text(l10n.languageTitle),
          trailing: SelectTile<String>(
            value: _user.locale,
            items: [
              SelectItem('', l10n.languageSystem),
              SelectItem('zh', l10n.languageSimplified),
              SelectItem('zh-Hant', l10n.languageTraditional),
            ],
            onChanged: _user.setLocale,
          ),
        ),
        ListTile(
          leading: const SettingIconBadge(
            icon: Icons.cleaning_services_rounded,
            color: Color(0xFF6366F1),
          ),
          title: const Text('清除缓存'),
          trailing: _clearingCache
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: cs.primary,
                  ),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_cacheSizeBytes != null)
                      Text(
                        _formatBytes(_cacheSizeBytes!),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.chevron_right,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                  ],
                ),
          onTap: _clearingCache ? null : _clearCache,
        ),
      ],
    );
    final resetGroup = SettingTileGroup(
      unified: true,
      children: [
        ListTile(
          leading: SettingIconBadge(
            icon: Icons.restart_alt_rounded,
            color: cs.error,
          ),
          title: Text(
            l10n.resetAppTitle,
            style: TextStyle(color: cs.error, fontWeight: FontWeight.w600),
          ),
          trailing: _resetting
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: cs.error,
                  ),
                )
              : Icon(Icons.chevron_right, color: cs.error.withValues(alpha: 0.7)),
          onTap: _resetting ? null : _resetApp,
        ),
      ],
    );

    return SettingsPageScaffold(
      titleText: l10n.generalTitle,
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: ListView(
            padding: EdgeInsets.fromLTRB(hp, 12, hp, 28),
            children: [
              settingsGroup,
              const SizedBox(height: AppSpacing.lg),
              resetGroup,
            ],
          ),
        ),
      ),
    );
  }
}

class _ResetAppDialog extends StatefulWidget {
  const _ResetAppDialog();

  @override
  State<_ResetAppDialog> createState() => _ResetAppDialogState();
}

class _ResetAppDialogState extends State<_ResetAppDialog> {
  late final TextEditingController _controller;

  bool _matched(String requiredText) => _controller.text.trim() == requiredText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController()..addListener(_onChanged);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onChanged)
      ..dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final requiredText = l10n.resetAppTitle;

    return AlertDialog(
      title: Text(l10n.confirmResetAppTitle),
      content: SizedBox(
        width: dialogContentWidth(context, 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.resetAppWarning),
            const SizedBox(height: AppSpacing.md),
            Text(l10n.resetAppInstruction(requiredText)),
            const SizedBox(height: AppSpacing.lg),
            TextField(
              controller: _controller,
              autofocus: true,
              decoration: InputDecoration(
                labelText: l10n.confirmTextLabel,
                hintText: requiredText,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.cancelButton),
        ),
        FilledButton(
          onPressed: _matched(requiredText)
              ? () => Navigator.pop(context, true)
              : null,
          child: Text(l10n.confirmResetButton),
        ),
      ],
    );
  }
}
