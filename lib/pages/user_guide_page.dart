import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../utils/user_guide_gate.dart';

class _GuideSection {
  const _GuideSection({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;
}

/// 内置使用说明书：Windows 宽屏与 Android 竖屏自适应展示。
class UserGuidePage extends StatefulWidget {
  const UserGuidePage({super.key, this.fromAbout = false});

  final bool fromAbout;

  @override
  State<UserGuidePage> createState() => _UserGuidePageState();
}

class _UserGuidePageState extends State<UserGuidePage> {
  bool _allowPop = false;
  bool _finishing = false;

  Future<void> _finish() async {
    if (_finishing) return;
    _finishing = true;
    await UserGuideGate.markSeen();
    if (!mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).maybePop();
    });
  }

  List<_GuideSection> _sections(AppLocalizations l10n) => [
    _GuideSection(
      icon: Icons.auto_stories_outlined,
      title: l10n.userGuideQuickStartTitle,
      body: l10n.userGuideQuickStartBody,
    ),
    _GuideSection(
      icon: Icons.keyboard_outlined,
      title: l10n.userGuideDesktopTitle,
      body: l10n.userGuideDesktopBody,
    ),
    _GuideSection(
      icon: Icons.computer_outlined,
      title: l10n.userGuideRemoteLibraryTitle,
      body: l10n.userGuideRemoteLibraryBody,
    ),
    _GuideSection(
      icon: Icons.auto_awesome_outlined,
      title: l10n.userGuideUpscaleTitle,
      body: l10n.userGuideUpscaleBody,
    ),
    _GuideSection(
      icon: Icons.help_outline_rounded,
      title: l10n.userGuideFaqTitle,
      body: l10n.userGuideFaqBody,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final sections = _sections(l10n);

    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_finish());
      },
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.userGuideTitle)),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 900;
              final horizontalPadding = wide
                  ? (constraints.maxWidth - 880) / 2
                  : AppSpacing.lg;
              return ListView(
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  AppSpacing.lg,
                  horizontalPadding,
                  AppSpacing.xxl,
                ),
                children: [
                  _GuideHeader(
                    title: 'LUOBO Read',
                    subtitle: l10n.userGuideSubtitle,
                    intro: l10n.userGuideIntro,
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  for (final section in sections) ...[
                    _GuideSectionCard(section: section),
                    const SizedBox(height: AppSpacing.md),
                  ],
                ],
              );
            },
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.lg,
            ),
            child: Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: SizedBox(
                  width: double.infinity,
                  child: widget.fromAbout
                      ? OutlinedButton.icon(
                          key: const ValueKey('user-guide-back-button'),
                          onPressed: () => unawaited(_finish()),
                          icon: const Icon(Icons.arrow_back_rounded),
                          label: Text(l10n.userGuideBackButton),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(50),
                            textStyle: tt.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        )
                      : FilledButton.icon(
                          key: const ValueKey('user-guide-start-button'),
                          onPressed: () => unawaited(_finish()),
                          icon: const Icon(Icons.check_circle_outline_rounded),
                          label: Text(l10n.userGuideStartButton),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(50),
                            textStyle: tt.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
        backgroundColor: cs.surface,
      ),
    );
  }
}

class _GuideHeader extends StatelessWidget {
  const _GuideHeader({
    required this.title,
    required this.subtitle,
    required this.intro,
  });

  final String title;
  final String subtitle;
  final String intro;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: cs.surfaceBright,
        borderRadius: AppRadius.xlR,
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.8)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: AppRadius.lgR,
            child: Image.asset(
              'assets/ic_launcher.png',
              width: 56,
              height: 56,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: tt.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  subtitle,
                  style: tt.titleSmall?.copyWith(color: cs.primary),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  intro,
                  style: tt.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                    height: 1.55,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GuideSectionCard extends StatelessWidget {
  const _GuideSectionCard({required this.section});

  final _GuideSection section;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: cs.surfaceBright,
        borderRadius: AppRadius.xlR,
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.75)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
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
                child: Icon(
                  section.icon,
                  size: AppIconSize.md,
                  color: cs.primary,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  section.title,
                  style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(section.body, style: tt.bodyMedium?.copyWith(height: 1.65)),
        ],
      ),
    );
  }
}
