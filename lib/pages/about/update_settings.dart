part of '../about_page.dart';

extension _AboutPageLegal on _AboutPageState {
  /// 项目信息卡：使用说明 / 免责声明 / 开源许可 / 源代码。
  Widget _buildLegalCard(ColorScheme cs, AppLocalizations l10n) {
    return SettingTileGroup(
      unified: true,
      children: [
        ListTile(
          leading: const SettingIconBadge(
            icon: Icons.menu_book_outlined,
            color: Color(0xFF6366F1),
          ),
          title: Text(l10n.userGuideTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.pushNamed(
            AppRoutes.userGuide,
            queryParameters: const {'from': 'about'},
          ),
        ),
        ListTile(
          leading: const SettingIconBadge(
            icon: Icons.gavel_outlined,
            color: Color(0xFFF59E0B),
          ),
          title: Text(l10n.disclaimerTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.pushNamed(AppRoutes.disclaimer),
        ),
        ListTile(
          leading: const SettingIconBadge(
            icon: Icons.copyright_outlined,
            color: Color(0xFF10B981),
          ),
          title: Text(l10n.aboutLicenseTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.pushNamed(AppRoutes.license),
        ),
        ListTile(
          leading: SettingIconBadge(
            color: cs.onSurfaceVariant,
            child: SvgPicture.asset(
              'assets/github.svg',
              width: AppIconSize.lg,
              height: AppIconSize.lg,
              colorFilter: ColorFilter.mode(
                cs.onSurfaceVariant,
                BlendMode.srcIn,
              ),
            ),
          ),
          title: Text(l10n.aboutRepositoryLabel),
          trailing: const Icon(Icons.open_in_new),
          onTap: () => _openExternalLink(_AboutPageState._repoUrl),
        ),
      ],
    );
  }
}
