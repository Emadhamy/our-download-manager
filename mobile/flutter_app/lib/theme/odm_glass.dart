// ODM «الزجاج السائل» — transparency system.
//
// ⚠️ FINAL IMPLEMENTATION RULE (user, 2026-12-17): surfaces must be VERY
// transparent — the aurora / wallpaper reads through them clearly — with
// minimal or no blur. This is *not* frosted glass. Depth is expressed by the
// tint/opacity and thin specular borders, NOT by heavy `BackdropFilter`
// frost. `blurSigma` defaults to 0 and exists only as an escape hatch.

import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

/// How "forward" a surface sits. Depth is conveyed by tint strength and
/// border brightness — not by blur.
enum OdmGlassLevel {
  /// Top bar / side rail — barely-there tint.
  subtle,

  /// Download cards, list rows — the workhorse surface.
  regular,

  /// Sheets, dialogs, the floating pill — the most present surface.
  strong,
}

/// The resolved paint for one glass surface.
@immutable
class OdmGlassStyle {
  const OdmGlassStyle({
    required this.fill,
    required this.border,
    required this.highlight,
    required this.blurSigma,
    required this.borderRadius,
  });

  /// Semi-transparent fill. Kept very low-alpha so the background shows
  /// through (the whole point of the look).
  final Color fill;

  /// Thin edge that defines the surface in the absence of frost.
  final Color border;

  /// Specular top sheen — a faint light line along the top edge.
  final Color highlight;

  /// Gaussian blur radius. **0 by default** (pure transparency). Raise only
  /// if a specific surface truly needs it.
  final double blurSigma;

  final BorderRadius borderRadius;
}

/// Resolves an [OdmGlassStyle] for a [OdmGlassLevel] + [Brightness].
class OdmGlass {
  OdmGlass._();

  /// Dimming behind sheets/dialogs. Dark mode needs a deeper scrim: with a
  /// transparent glass sheet the screen behind (empty-state text etc.) would
  /// otherwise ghost through and fight the sheet's own text.
  static Color scrimFor(Brightness brightness) =>
      Colors.black.withValues(
        alpha: brightness == Brightness.dark ? 0.72 : 0.45,
      );

  static OdmGlassStyle style(
    OdmGlassLevel level,
    Brightness brightness, {
    BorderRadius? borderRadius,
    double blurSigma = 0,
  }) {
    final radius = borderRadius ?? const BorderRadius.all(Radius.circular(20));
    final isDark = brightness == Brightness.dark;

    // Fill alpha: dark theme stays very low (4–9%) so the aurora glows
    // through; the light theme is near-opaque instead — white-on-white at
    // low alpha let the screen behind sheets bleed through and ghosted the
    // text (user feedback, phases 9.16–9.19), so readability wins there.
    final double fillAlpha;
    final double borderAlpha;
    final double highlightAlpha;
    switch (level) {
      case OdmGlassLevel.subtle:
        fillAlpha = isDark ? 0.30 : 0.85;
        borderAlpha = isDark ? 0.16 : 0.60;
        highlightAlpha = isDark ? 0.08 : 0.55;
      case OdmGlassLevel.regular:
        fillAlpha = isDark ? 0.42 : 0.93;
        borderAlpha = isDark ? 0.20 : 0.75;
        highlightAlpha = isDark ? 0.12 : 0.65;
      case OdmGlassLevel.strong:
        fillAlpha = isDark ? 0.56 : 0.98;
        borderAlpha = isDark ? 0.24 : 0.85;
        highlightAlpha = isDark ? 0.16 : 0.75;
    }

    const white = Colors.white;
    // Light theme: near-white fill → a faint slate edge defines it.
    // Dark theme: a deep-navy tint (not white) — a low-alpha *white* fill read
    // as grey haze and let the screen behind ghost through the sheet text.
    final fillColor = isDark
        ? const Color(0xFF0B1220).withValues(alpha: fillAlpha)
        : white.withValues(alpha: fillAlpha);
    final borderColor = isDark
        ? white.withValues(alpha: borderAlpha)
        : const Color(0xFF0F172A).withValues(alpha: 0.12);
    return OdmGlassStyle(
      fill: fillColor,
      border: borderColor,
      highlight: white.withValues(alpha: highlightAlpha),
      blurSigma: blurSigma,
      borderRadius: radius,
    );
  }
}

/// A transparent surface: low-alpha tint + thin specular border + optional
/// (off-by-default) blur. Wrap any content in it to give it the ODM look.
class OdmGlassSurface extends StatelessWidget {
  const OdmGlassSurface({
    super.key,
    required this.child,
    this.level = OdmGlassLevel.regular,
    this.borderRadius,
    this.blurSigma = 0,
    this.padding,
  });

  final Widget child;
  final OdmGlassLevel level;
  final BorderRadius? borderRadius;

  /// Escape hatch — keep at 0 for the intended pure-transparent look.
  final double blurSigma;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final style = OdmGlass.style(
      level,
      Theme.of(context).brightness,
      borderRadius: borderRadius,
      blurSigma: blurSigma,
    );

    final radius = style.borderRadius;

    // IMPORTANT: never put `color` and `gradient` in the same BoxDecoration —
    // Flutter ignores `color` whenever a gradient is present, which silently
    // dropped the whole glass fill and left only the faint sheen (the root
    // cause of the washed-out light theme, phases 9.16–9.20). The fill is a
    // solid tinted box; the top sheen is a separate overlay stacked above it.
    final fill = BoxDecoration(
      color: style.fill,
      borderRadius: radius,
      border: Border.all(color: style.border, width: 1),
    );
    final sheen = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[style.highlight, Colors.transparent],
          stops: const <double>[0.0, 0.5],
        ),
      ),
    );

    final content = Padding(
      padding: padding ?? EdgeInsets.zero,
      child: child,
    );

    Widget surface = DecoratedBox(
      decoration: fill,
      child: Stack(
        children: <Widget>[
          Positioned.fill(child: IgnorePointer(child: sheen)),
          content,
        ],
      ),
    );

    if (style.blurSigma > 0) {
      surface = BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: style.blurSigma,
          sigmaY: style.blurSigma,
        ),
        child: surface,
      );
    }

    return ClipRRect(borderRadius: radius, child: surface);
  }
}

/// Dimming overlay behind sheets / dialogs. Even with transparent surfaces a
/// modal needs *some* separation, so this is a near-black scrim (not a frost).
class OdmGlassScrim extends StatelessWidget {
  const OdmGlassScrim({super.key, this.opacity = 0.45, this.onTap});

  final double opacity;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = Colors.black.withValues(alpha: opacity);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: ColoredBox(color: color, child: const SizedBox.expand()),
    );
  }
}
