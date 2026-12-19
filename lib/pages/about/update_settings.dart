part of '../about_page.dart';

extension _AboutPageLegal on _AboutPageState {
  /// 项目信息卡：使用说明 / 免责声明 / 开源许可 / 源代码。
  Widget _buildLegalCard(ColorScheme cs, AppLocalizations l10n) {
    return SettingTileGroup(
      children: [
        ListTile(
          leading: const Icon(Icons.menu_book_outlined),
          title: Text(l10n.userGuideTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.pushNamed(
            AppRoutes.userGuide,
            queryParameters: const {'from': 'about'},
          ),
        ),
        ListTile(
          leading: const Icon(Icons.gavel_outlined),
          title: Text(l10n.disclaimerTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.pushNamed(AppRoutes.disclaimer),
        ),
        ListTile(
          leading: const Icon(Icons.copyright_outlined),
          title: Text(l10n.aboutLicenseTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.pushNamed(AppRoutes.license),
        ),
        ListTile(
          leading: SvgPicture.asset(
            'assets/github.svg',
            width: AppIconSize.xl,
            height: AppIconSize.xl,
            colorFilter: ColorFilter.mode(cs.onSurfaceVariant, BlendMode.srcIn),
          ),
          title: Text(l10n.aboutRepositoryLabel),
          trailing: const Icon(Icons.open_in_new),
          onTap: () => _openExternalLink(_AboutPageState._repoUrl),
        ),
      ],
    );
  }
}
