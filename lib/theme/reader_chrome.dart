import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Immersive reader chrome tokens (clean fresh ACG style).
///
/// Translucent mist-white chrome keeps manga art readable while ink-blue
/// icons and controls stay legible over the page.
@immutable
class ReaderChrome {
  const ReaderChrome._();

  /// Canvas / toolbar / chapter bridge background.
  static const Color surface = Color(0xF5F8FAFE);

  /// Primary text and icons on [surface].
  static const Color onSurface = Color(0xFF1E2433);

  /// Secondary text (≈ white70).
  static const Color onSurfaceMuted = Color(0xCC1E2433);

  /// Hint / disabled text (≈ white54).
  static const Color onSurfaceSubtle = Color(0xFF64708A);

  /// Disabled icons (≈ white38).
  static const Color onSurfaceFaint = Color(0x661E2433);

  /// Inactive slider track / tick (≈ white24).
  static const Color trackInactive = Color(0x331E2433);

  /// Semi-transparent control chip over artwork.
  static const Color controlScrim = Color(0xEBFFFFFF);

  /// Pull-to-refresh indicator disc.
  static const Color indicatorScrim = Color(0xF2F8FAFE);

  /// Outlined chapter-action fill.
  static Color get actionFill => onSurface.withValues(alpha: 0.08);

  /// Outlined chapter-action border.
  static Color get actionBorder => onSurface.withValues(alpha: 0.28);

  /// Primary chapter-action fill.
  static Color get actionPrimaryFill => onSurface.withValues(alpha: 0.18);

  /// Dim overlay for night-mode reading.
  static Color dimOverlay(double alpha) =>
      Colors.black.withValues(alpha: alpha.clamp(0.0, 1.0));

  static const SystemUiOverlayStyle systemUiToolbar = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: surface,
    systemNavigationBarIconBrightness: Brightness.dark,
  );

  static const SystemUiOverlayStyle systemUiImmersive = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.dark,
  );

  static ButtonStyle get outlinedActionStyle => OutlinedButton.styleFrom(
    foregroundColor: onSurface,
    side: BorderSide(color: actionBorder),
    backgroundColor: actionFill,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  );

  static ButtonStyle get filledActionStyle => FilledButton.styleFrom(
    foregroundColor: onSurface,
    backgroundColor: actionPrimaryFill,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  );
}
