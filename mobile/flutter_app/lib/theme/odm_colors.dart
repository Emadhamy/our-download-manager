// ODM «الزجاج السائل» — colour system.
//
// Final implementation note (2026-12-17): surfaces are VERY transparent —
// the aurora / wallpaper shows through clearly — with minimal blur. The
// opacity values below are therefore low; edges are defined by thin specular
// borders (see `odm_glass.dart`) rather than by frost.
//
// Two palettes (dark = default, light) share one accent identity:
// electric blue → violet → cyan.

import 'package:material_ui/material_ui.dart';

/// Immutable colour tokens for the whole app.
///
/// Nothing here reads from the bridge — these are pure design constants, so
/// the theme can be previewed and unit-tested without the native engine.
class OdmColors {
  OdmColors._();

  // ---------------------------------------------------------------------------
  // Accent identity (shared by both themes) — user-selectable in Settings.
  // The three accent colours are deliberately mutable statics: applying a
  // preset swaps them and the app rebuilds with the new values. (This means
  // they cannot appear in const expressions.)
  // ---------------------------------------------------------------------------

  /// Electric blue — the default primary accent.
  static Color accentBlue = const Color(0xFF3B82F6);

  /// Violet — the secondary accent (used in gradients / the add button).
  static Color accentViolet = const Color(0xFF8B5CF6);

  /// Cyan / sky — the tertiary accent (progress, glow).
  static Color accentCyan = const Color(0xFF22D3EE);

  /// Id of the currently applied preset (see [accentPresets]).
  static String accentId = 'blue';

  /// Primary accent gradient (primary → tertiary), used for the main CTA
  /// and the liquid progress bar.
  static List<Color> get accentGradient => <Color>[accentBlue, accentCyan];

  /// Full identity gradient (primary → secondary → tertiary) for the
  /// aurora backdrop.
  static List<Color> get auroraGradient =>
      <Color>[accentBlue, accentViolet, accentCyan];

  /// Apply an accent preset by id (unknown ids fall back to `blue`).
  static void applyAccent(String id) {
    for (final preset in accentPresets) {
      if (preset.id == id) {
        accentId = preset.id;
        accentBlue = preset.primary;
        accentViolet = preset.secondary;
        accentCyan = preset.tertiary;
        return;
      }
    }
    accentId = 'blue';
    accentBlue = const Color(0xFF3B82F6);
    accentViolet = const Color(0xFF8B5CF6);
    accentCyan = const Color(0xFF22D3EE);
  }

  /// The accent presets offered in Settings → General.
  static const List<OdmAccentPreset> accentPresets = <OdmAccentPreset>[
    OdmAccentPreset(
      id: 'blue',
      labelKey: 'acc_blue',
      primary: Color(0xFF3B82F6),
      secondary: Color(0xFF8B5CF6),
      tertiary: Color(0xFF22D3EE),
    ),
    OdmAccentPreset(
      id: 'cyan',
      labelKey: 'acc_cyan',
      primary: Color(0xFF0891B2),
      secondary: Color(0xFF06B6D4),
      tertiary: Color(0xFF2DD4BF),
    ),
    OdmAccentPreset(
      id: 'violet',
      labelKey: 'acc_violet',
      primary: Color(0xFF7C3AED),
      secondary: Color(0xFFA855F7),
      tertiary: Color(0xFFEC4899),
    ),
    OdmAccentPreset(
      id: 'green',
      labelKey: 'acc_green',
      primary: Color(0xFF059669),
      secondary: Color(0xFF10B981),
      tertiary: Color(0xFF84CC16),
    ),
    OdmAccentPreset(
      id: 'orange',
      labelKey: 'acc_orange',
      primary: Color(0xFFEA580C),
      secondary: Color(0xFFF97316),
      tertiary: Color(0xFFFBBF24),
    ),
    OdmAccentPreset(
      id: 'graphite',
      labelKey: 'acc_graphite',
      primary: Color(0xFF334155),
      secondary: Color(0xFF475569),
      tertiary: Color(0xFF64748B),
    ),
    OdmAccentPreset(
      id: 'rose',
      labelKey: 'acc_rose',
      primary: Color(0xFFE11D48),
      secondary: Color(0xFFF43F5E),
      tertiary: Color(0xFFFB7185),
    ),
  ];

  /// Accent colour safe for *text* on the current background: the bright
  /// tertiary (cyan) glares on the pale light theme, so light mode uses the
  /// deeper primary instead.
  static Color accentText(bool isDark) => isDark ? accentCyan : accentBlue;

  // ---------------------------------------------------------------------------
  // Semantic status colours
  // ---------------------------------------------------------------------------

  static const Color success = Color(0xFF34D399);
  static const Color warning = Color(0xFFFBBF24);
  static const Color error = Color(0xFFF87171);
  static const Color info = Color(0xFF22D3EE);

  /// Colour for a download `status` string (matches the engine's vocabulary:
  /// queued / downloading / paused / completed / failed / cancelled /
  /// retrying / checking — see `BridgeDownload.status`).
  static Color forStatus(String status) {
    switch (status) {
      case 'downloading':
        return accentBlue;
      case 'completed':
        return success;
      case 'failed':
        return error;
      case 'paused':
      case 'cancelled':
        return warning;
      case 'retrying':
        return warning;
      case 'checking':
        return accentCyan;
      case 'queued':
      default:
        return slateGrey;
    }
  }

  // ---------------------------------------------------------------------------
  // Dark palette (default)
  // ---------------------------------------------------------------------------

  /// Space-navy base behind everything.
  static const Color darkBg = Color(0xFF0B0E14);

  /// Slightly lifted navy for layered surfaces that still need to read as
  /// "on top of" the aurora (used sparingly — prefer transparent glass).
  static const Color darkBgLifted = Color(0xFF11151F);

  static const Color darkTextPrimary = Color(0xFFF8FAFC);
  static const Color darkTextSecondary = Color(0xFF94A3B8);
  static const Color darkTextTertiary = Color(0xFF64748B);

  /// Neutral grey for "queued"/idle states in the dark theme.
  static const Color slateGrey = Color(0xFF94A3B8);

  // ---------------------------------------------------------------------------
  // Light palette
  // ---------------------------------------------------------------------------

  static const Color lightBg = Color(0xFFE7EDF7);
  static const Color lightBgLifted = Color(0xFFFFFFFF);

  static const Color lightTextPrimary = Color(0xFF0F172A);
  static const Color lightTextSecondary = Color(0xFF334155);
  static const Color lightTextTertiary = Color(0xFF3E4C63);

  // ---------------------------------------------------------------------------
  // File-category accents (the squircle icon chip per download).
  // Keys mirror `BridgeDownload.category`.
  // ---------------------------------------------------------------------------

  static const Map<String, Color> categoryColors = <String, Color>{
    'general': Color(0xFF3B82F6),
    'video': Color(0xFFF472B6),
    'music': Color(0xFFA78BFA),
    'programs': Color(0xFF22D3EE),
    'documents': Color(0xFF60A5FA),
    'compressed': Color(0xFFFBBF24),
    'torrents': Color(0xFF34D399),
  };

  static Color forCategory(String category) {
    if (category.startsWith('custom:')) return accentViolet;
    if (category == 'general') return accentBlue;
    return categoryColors[category] ?? accentBlue;
  }
}

/// One user-selectable accent colour scheme.
class OdmAccentPreset {
  const OdmAccentPreset({
    required this.id,
    required this.labelKey,
    required this.primary,
    required this.secondary,
    required this.tertiary,
  });

  /// Setting value persisted in the engine config (`accent_color`).
  final String id;

  /// [OdmStrings] key for the preset's display name.
  final String labelKey;
  final Color primary;
  final Color secondary;
  final Color tertiary;

  /// Gradient used for the settings swatch.
  List<Color> get gradient => <Color>[primary, tertiary];
}
