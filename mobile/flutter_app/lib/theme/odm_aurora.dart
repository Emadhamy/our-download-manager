// ODM «الزجاج السائل» — the animated aurora backdrop.
//
// This is the *background* light (soft colour glow), not a surface — so the
// blobs are intentionally soft. The "no blur / very transparent" rule applies
// to the glass surfaces on top (see `odm_glass.dart`), not to this backdrop.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;

import 'package:material_ui/material_ui.dart';

import 'odm_colors.dart';

/// Slow-drifting aurora: three soft radial blobs (blue → violet → cyan) over
/// the deep-navy base. Loops forever; painted on a canvas (cheap, no
/// `BackdropFilter`).
class OdmAurora extends StatefulWidget {
  const OdmAurora({
    super.key,
    this.base,
    this.intensity = 1.0,
    this.child,
  });

  /// Base canvas colour; defaults to the theme background.
  final Color? base;

  /// Scales blob opacity (use a lower value in the light theme).
  final double intensity;

  final Widget? child;

  @override
  State<OdmAurora> createState() => _OdmAuroraState();
}

class _OdmAuroraState extends State<OdmAurora> {
  // The backdrop drifts so slowly (a full cycle ≈ 24s) that repainting it at
  // 60 fps was pure waste — and on mid-range phones that full-screen repaint
  // (three radial shaders every frame) was the main source of UI jank.
  // A timer at ~8 fps is indistinguishable for this gentle motion and cuts
  // the cost by ~7×. Only the RepaintBoundary behind the content repaints.
  static const Duration _tick = Duration(milliseconds: 125);
  static const double _cycleSeconds = 24.0;

  final ValueNotifier<double> _phase = ValueNotifier<double>(0);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_tick, (_) {
      _phase.value =
          (_phase.value + (_tick.inMilliseconds / 1000.0) / _cycleSeconds) %
              1.0;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final base =
        widget.base ?? (isDark ? OdmColors.darkBg : OdmColors.lightBg);
    final painter = _AuroraPainter(
      phase: _phase,
      base: base,
      intensity: widget.intensity,
      isDark: isDark,
    );

    // LayoutBuilder guarantees the backdrop fills the available box even when
    // there is no child (CustomPaint alone would otherwise collapse to zero).
    return LayoutBuilder(
      builder: (context, constraints) {
        final backdrop = RepaintBoundary(
          child: CustomPaint(size: constraints.biggest, painter: painter),
        );
        final child = widget.child;
        if (child == null) return backdrop;
        return Stack(
          fit: StackFit.expand,
          children: <Widget>[backdrop, child],
        );
      },
    );
  }
}

class _AuroraPainter extends CustomPainter {
  _AuroraPainter({
    required this.phase,
    required this.base,
    required this.intensity,
    required this.isDark,
  }) : super(repaint: phase);

  final ValueListenable<double> phase;
  final Color base;
  final double intensity;
  final bool isDark;

  /// Blob colours follow the currently applied accent preset.
  static List<(Color, double, double)> get _blobs =>
      <(Color, double, double)>[
        (OdmColors.accentBlue, 0.55, 0.0),
        (OdmColors.accentViolet, 0.45, 2.1),
        (OdmColors.accentCyan, 0.50, 4.2),
      ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = base);
    final t = phase.value * 2 * math.pi;
    final longest = math.max(size.width, size.height);
    for (final (color, alpha, phase) in _blobs) {
      final cx = size.width * (0.5 + 0.30 * math.sin(t + phase));
      final cy = size.height * (0.45 + 0.26 * math.cos(t * 0.8 + phase));
      final radius = longest * 0.62;
      final effective = (isDark ? alpha : alpha * 0.5) * intensity;
      final rect = Rect.fromCircle(center: Offset(cx, cy), radius: radius);
      final shader = RadialGradient(
        colors: <Color>[
          color.withValues(alpha: effective),
          color.withValues(alpha: 0),
        ],
        stops: const <double>[0.0, 1.0],
      ).createShader(rect);
      canvas.drawCircle(Offset(cx, cy), radius, Paint()..shader = shader);
    }
  }

  @override
  bool shouldRepaint(_AuroraPainter old) =>
      old.phase != phase ||
      old.base != base ||
      old.intensity != intensity ||
      old.isDark != isDark;
}
