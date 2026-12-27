import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/liquid_glass_tokens.dart';
import 'liquid_glass_kit.dart';

/// 书架封面卡右上角的「更新」发光液态玻璃微胶囊，漫画/小说共用。
class UpdateBadge extends StatelessWidget {
  const UpdateBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 6,
      right: 6,
      child: LiquidGlassMicroBadge(
        label: AppLocalizations.of(context)!.updateBadge,
        tint: LiquidGlassTokens.emeraldGlassTint,
        solidFallback: LiquidGlassTokens.emeraldSolidFallback,
      ),
    );
  }
}

/// 书架封面卡右上角的「未读」发光液态玻璃微胶囊，漫画/小说共用。
class UnreadBadge extends StatelessWidget {
  const UnreadBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Positioned(
      top: 6,
      right: 6,
      child: LiquidGlassMicroBadge(
        label: AppLocalizations.of(context)!.unread,
        tint: cs.primary.withValues(alpha: 0.52),
        solidFallback: cs.primary,
      ),
    );
  }
}
