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
              ? (snapshot.data!.buildNumber.isEmpty
                    ? snapshot.data!.version
                    : '${snapshot.data!.version}+${snapshot.data!.buildNumber}')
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
                            _buildUpdateActionButton(cs),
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

  Widget _buildUpdateActionButton(ColorScheme cs) {
    return ValueListenableBuilder<AppUpdateState>(
      valueListenable: AppUpdateService.state,
      builder: (context, updateState, _) {
        final isChecking = updateState.status == AppUpdateStatus.checking;
        final isAvailable =
            updateState.status == AppUpdateStatus.available &&
            updateState.info != null;

        final iconWidget = isChecking
            ? SizedBox(
                width: 15,
                height: 15,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: cs.primary,
                ),
              )
            : Icon(
                isAvailable
                    ? Icons.system_update_rounded
                    : Icons.system_update_alt_rounded,
                size: 18,
              );

        return OutlinedButton.icon(
          onPressed: isChecking
              ? null
              : () {
                  if (isAvailable) {
                    AppUpdateService.showUpdateDialog(
                      context,
                      updateState.info!,
                    );
                  } else {
                    AppUpdateService.checkAndPrompt(
                      context,
                      showDialogOnAvailable: true,
                    );
                  }
                },
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            side: isAvailable
                ? BorderSide(color: cs.primary.withValues(alpha: 0.7))
                : null,
          ),
          icon: iconWidget,
          label: Text(
            isChecking
                ? '检查中'
                : (isAvailable
                      ? '更新 v${updateState.info!.latestVersion}'
                      : '检查更新'),
          ),
        );
      },
    );
  }
}
