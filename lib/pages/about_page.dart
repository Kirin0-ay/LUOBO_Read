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
import '../utils/toast.dart';
import '../widgets/setting_action_tile.dart';
import '../widgets/setting_tile_group.dart';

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

  static const _repoUrl = 'https://github.com/Kirin0-ay/LUOBO_Readzzz';
  static const _feedbackUrl =
      'https://github.com/Kirin0-ay/LUOBO_Readzzz/issues';

  @override
  void initState() {
    super.initState();
    _user.addListener(_onChanged);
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

    return Scaffold(
      appBar: AppBar(title: Text(l10n.aboutTitle)),
      body: FutureBuilder<PackageInfo>(
        future: PackageInfo.fromPlatform(),
        builder: (context, snapshot) {
          final version = snapshot.hasData
              ? '${snapshot.data!.version}+${snapshot.data!.buildNumber}'
              : '...';

          return Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
                  children: [
                    Row(
                      children: [
                        ClipRRect(
                          borderRadius: AppRadius.lgR,
                          child: Image.asset(
                            _user.appLogoPath,
                            width: 52,
                            height: 52,
                            fit: BoxFit.cover,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'LUOBO Read',
                                style: tt.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
                                  height: 1.15,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              Text(
                                version,
                                style: tt.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                  height: 1.2,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              Text(
                                l10n.aboutBrandTagline,
                                style: tt.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                  height: 1.2,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    SettingTileGroup(
                      axis: Axis.horizontal,
                      children: [
                        SettingActionTile(
                          icon: const Icon(Icons.feedback_outlined),
                          label: l10n.aboutFeedbackLabel,
                          onTap: () => _openExternalLink(_feedbackUrl),
                        ),
                        SettingActionTile(
                          icon: const Icon(Icons.bug_report_outlined),
                          label: l10n.aboutLogTitle,
                          onTap: () => context.pushNamed(AppRoutes.appLog),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    _buildLegalCard(cs, l10n),
                  ],
                ),
              ),
              const _HitokotoFooter(),
            ],
          );
        },
      ),
    );
  }
}
