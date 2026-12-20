// ODM «الزجاج السائل» — the theme builder.
//
// Ties the whole design system together into two `ThemeData`s (dark =
// default, light). Surfaces stay transparent (see `odm_glass.dart`); the
// scaffold background is the deep navy / pale canvas the aurora sits on.

import 'package:material_ui/material_ui.dart';

import 'odm_colors.dart';
import 'odm_glass.dart';
import 'odm_shapes.dart';
import 'odm_typography.dart';

class OdmTheme {
  OdmTheme._();

  /// Default theme — space-navy canvas, transparent glass, blue→cyan accent.
  static ThemeData get dark => _build(Brightness.dark);

  /// Pale canvas variant — same identity, lighter tints.
  static ThemeData get light => _build(Brightness.light);

  static ThemeData _build(Brightness brightness) {
    final bool isDark = brightness == Brightness.dark;
    final Color bg = isDark ? OdmColors.darkBg : OdmColors.lightBg;
    final Color lifted =
        isDark ? OdmColors.darkBgLifted : OdmColors.lightBgLifted;
    final Color textPrimary =
        isDark ? OdmColors.darkTextPrimary : OdmColors.lightTextPrimary;
    final Color textSecondary =
        isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary;

    final ColorScheme scheme = ColorScheme.fromSeed(
      seedColor: OdmColors.accentBlue,
      brightness: brightness,
    ).copyWith(
      primary: OdmColors.accentBlue,
      onPrimary: Colors.white,
      secondary: OdmColors.accentCyan,
      onSecondary: Colors.white,
      error: OdmColors.error,
      onError: Colors.white,
      surface: lifted,
      onSurface: textPrimary,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      textTheme: OdmTypography.textTheme(brightness),
      splashFactory: InkSparkle.splashFactory,
      // Platform-default page transitions (Android/Windows/Linux fade+slide
      // up, iOS/macOS cupertino slide) — curated glass transitions land with
      // the navigation shell in a later phase.
      dividerTheme: DividerThemeData(
        color: textSecondary.withValues(alpha: isDark ? 0.12 : 0.16),
        thickness: 1,
        space: 1,
      ),
      iconTheme: IconThemeData(color: textPrimary),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: isDark ? OdmColors.darkBgLifted : OdmColors.lightBgLifted,
          borderRadius: OdmShapes.sm,
          border: Border.all(
            color: textSecondary.withValues(alpha: isDark ? 0.2 : 0.3),
          ),
        ),
        textStyle: TextStyle(color: textPrimary, fontSize: 12),
      ),
    );
  }
}

/// Quick access to the design system from anywhere with a [BuildContext].
extension OdmThemeX on BuildContext {
  ThemeData get odmTheme => Theme.of(this);
  Brightness get odmBrightness => Theme.of(this).brightness;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;

  /// Resolve a glass style for the current brightness.
  OdmGlassStyle odmGlass(
    OdmGlassLevel level, {
    BorderRadius? borderRadius,
    double blurSigma = 0,
  }) =>
      OdmGlass.style(
        level,
        odmBrightness,
        borderRadius: borderRadius,
        blurSigma: blurSigma,
      );

  TextTheme get odmText => Theme.of(this).textTheme;
}
