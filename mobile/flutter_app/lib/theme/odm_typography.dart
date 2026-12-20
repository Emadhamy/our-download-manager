// ODM «الزجاج السائل» — typography.
//
// Latin: the platform UI font (SF Pro on macOS, Segoe UI Variable on Windows,
// Roboto on Android/Linux) with `Inter` preferred when bundled. Arabic: a
// modern Kufi-inspired face (`Cairo` / `IBM Plex Sans Arabic`) when bundled,
// otherwise the system Arabic font. RTL is handled by Flutter's
// `Directionality`; digits stay LTR inside Arabic via the bidi algorithm.
//
// Bundling the brand fonts is a later asset step — until then the fallback
// stack keeps every language readable.

import 'package:material_ui/material_ui.dart';

import 'odm_colors.dart';

class OdmTypography {
  OdmTypography._();

  /// Preferred brand families (used as a fallback stack; harmless if absent).
  static const List<String> _fallback = <String>[
    'Inter',
    'SF Pro Text',
    'Segoe UI Variable Text',
    'Cairo',
    'IBM Plex Sans Arabic',
    'Roboto',
  ];

  /// Builds the full [TextTheme] for the given brightness, wired to the ODM
  /// palette. Call from `OdmTheme`.
  static TextTheme textTheme(Brightness brightness) {
    final bool isDark = brightness == Brightness.dark;
    final Color primary =
        isDark ? OdmColors.darkTextPrimary : OdmColors.lightTextPrimary;
    final Color secondary =
        isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary;
    final Color tertiary =
        isDark ? OdmColors.darkTextTertiary : OdmColors.lightTextTertiary;

    TextStyle base(double size, FontWeight w, Color color,
            {double spacing = 0, double height = 1.3}) =>
        TextStyle(
          fontSize: size,
          fontWeight: w,
          color: color,
          letterSpacing: spacing,
          height: height,
          fontFamilyFallback: _fallback,
        );

    return TextTheme(
      // Large page title (e.g. "التحميلات").
      displaySmall: base(30, FontWeight.w800, primary, spacing: -0.4),
      // Section / screen heading.
      headlineSmall: base(22, FontWeight.w700, primary, spacing: -0.2),
      headlineMedium: base(24, FontWeight.w800, primary, spacing: -0.3),
      // Card / row title.
      titleMedium: base(16, FontWeight.w600, primary),
      titleSmall: base(14, FontWeight.w600, primary),
      // Body.
      bodyLarge: base(15, FontWeight.w400, primary, height: 1.4),
      bodyMedium: base(14, FontWeight.w400, secondary, height: 1.4),
      bodySmall: base(12.5, FontWeight.w400, secondary, height: 1.4),
      // Labels / badges / meta.
      labelLarge: base(13, FontWeight.w600, primary, spacing: 0.1),
      labelMedium: base(12, FontWeight.w600, secondary, spacing: 0.2),
      labelSmall: base(11, FontWeight.w500, tertiary, spacing: 0.2),
    );
  }
}
