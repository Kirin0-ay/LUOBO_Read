import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/hitokoto_api.dart';
import '../l10n/app_localizations.dart';
import '../models/user_manager.dart';
import '../routing/app_router.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../utils/app_logger.dart';
import '../utils/app_update.dart';
import '../utils/toast.dart';
import '../widgets/setting_tile_group.dart';
import '../widgets/settings_section.dart';
import '../widgets/studio_motion.dart';

part 'about/update_card_actions.dart';
part 'about/update_card_builders.dart';
part 'about/update_settings.dart';
part 'about/widgets.dart';

class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  final _user = UserManager();

  static const _repoUrl = 'https://github.com/Kirin0-ay/LUOBO_Read';
  static const _feedbackUrl = 'https://github.com/Kirin0-ay/LUOBO_Read/issues';

  @override
  void initState() {
    super.initState();
    _user.addListener(_onChanged);
    AppUpdateService.markUpdateBadgeSeen();
  }

  @override
  void dispose() {
    _user.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _openExternalLink(String url) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!opened && mounted) {
        showToast(context, l10n.aboutOpenLinkFailed, isError: true);
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'about.open_link',
          context: {'url': url},
        ),
      );
      if (!mounted) return;
      final detail = error.toString().trim();
      showToast(
        context,
        detail.isEmpty ? l10n.aboutOpenLinkFailed : detail,
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return SettingsPageScaffold(
      titleText: l10n.aboutTitle,
      body: FutureBuilder<PackageInfo>(
        future: PackageInfo.fromPlatform(),
        builder: (context, snapshot) {
          final version = snapshot.hasData
              ? '${snapshot.data!.version}+${snapshot.data!.buildNumber}'
              : '...';

          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final compactActions = constraints.maxWidth < 540;
                        final actionButtons = Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: () => _openExternalLink(_feedbackUrl),
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                              ),
                              icon: const Icon(
                                Icons.feedback_outlined,
                                size: 18,
                              ),
                              label: Text(l10n.aboutFeedbackLabel),
                            ),
                            OutlinedButton.icon(
                              onPressed: () =>
                                  context.pushNamed(AppRoutes.appLog),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                              ),
                              icon: const Icon(
                                Icons.bug_report_outlined,
                                size: 18,
                              ),
                              label: Text(l10n.aboutLogTitle),
                            ),
                          ],
                        );

                        final brandRow = Row(
                          children: [
                            ClipRRect(
                              borderRadius: AppRadius.lgR,
                              child: Image.asset(
                                _user.appLogoPath,
                                width: 56,
                                height: 56,
                                fit: BoxFit.cover,
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        'LUOBO Read',
                                        style: tt.titleLarge?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: -0.2,
                                          height: 1.15,
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: cs.primary.withValues(
                                            alpha: 0.14,
                                          ),
                                          borderRadius: AppRadius.fullR,
                                        ),
                                        child: Text(
                                          'v$version',
                                          style: tt.labelSmall?.copyWith(
                                            color: cs.primary,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    l10n.aboutBrandTagline,
                                    style: tt.bodySmall?.copyWith(
                                      color: cs.onSurfaceVariant,
                                      height: 1.3,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );

                        return ListView(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                          children: [
                            StudioGlassSurface(
                              borderRadius: BorderRadius.circular(22),
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: compactActions
                                    ? Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          brandRow,
                                          const SizedBox(height: 16),
                                          actionButtons,
                                        ],
                                      )
                                    : Row(
                                        children: [
                                          Expanded(child: brandRow),
                                          const SizedBox(width: 16),
                                          actionButtons,
                                        ],
                                      ),
                              ),
                            ),
                            const SizedBox(height: AppSpacing.lg),
                            _buildUpdateCard(cs, tt),
                            const SizedBox(height: AppSpacing.lg),
                            _buildLegalCard(cs, l10n),
                          ],
                        );
                      },
                    ),
                  ),
                  const _HitokotoFooter(),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildUpdateCard(ColorScheme cs, TextTheme tt) {
    return ValueListenableBuilder<AppUpdateState>(
      valueListenable: AppUpdateService.state,
      builder: (context, updateState, _) {
        final isChecking = updateState.status == AppUpdateStatus.checking;
        final isAvailable =
            updateState.status == AppUpdateStatus.available &&
            updateState.info != null;
        final isLatest = updateState.status == AppUpdateStatus.latest;
        final isFailed = updateState.status == AppUpdateStatus.failed;

        String title;
        String subtitle;
        IconData icon;
        Color iconColor;

        if (isChecking) {
          title = '正在检查更新…';
          subtitle = '正在获取 GitHub 最新版本信息';
          icon = Icons.sync_rounded;
          iconColor = cs.primary;
        } else if (isAvailable) {
          final info = updateState.info!;
          title = '发现新版本 v${info.latestVersion}';
          subtitle = '当前版本 v${info.currentVersion}，点击查看更新内容与下载地址';
          icon = Icons.system_update_rounded;
          iconColor = cs.primary;
        } else if (isLatest) {
          title = '当前已是最新版本';
          subtitle = '每次启动时将自动检测新版本';
          icon = Icons.check_circle_outline_rounded;
          iconColor = cs.primary;
        } else if (isFailed) {
          title = '检查更新失败';
          subtitle = (updateState.errorDetail ?? '请检查网络连接或代理设置').trim();
          icon = Icons.error_outline_rounded;
          iconColor = cs.error;
        } else {
          title = '检查版本更新';
          subtitle = '每次启动自动检测新版本，也可随时手动检查';
          icon = Icons.system_update_alt_rounded;
          iconColor = cs.primary;
        }

        return StudioGlassSurface(
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: iconColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: isChecking
                      ? Padding(
                          padding: const EdgeInsets.all(10),
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: iconColor,
                          ),
                        )
                      : Icon(icon, color: iconColor, size: 20),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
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
                if (isAvailable)
                  FilledButton.tonalIcon(
                    onPressed: () => AppUpdateService.showUpdateDialog(
                      context,
                      updateState.info!,
                    ),
                    icon: const Icon(Icons.download_rounded, size: 17),
                    label: const Text('查看更新'),
                  )
                else
                  FilledButton.tonalIcon(
                    onPressed: isChecking
                        ? null
                        : () => AppUpdateService.checkAndPrompt(
                            context,
                            showDialogOnAvailable: true,
                          ),
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: Text(isFailed ? '重试' : '检查更新'),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
