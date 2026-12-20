// «خلفيات التطبيق» — selectable backdrops from the approved design:
//   aurora  — the default slowly drifting blue → violet → cyan aurora,
//   waves   — slow liquid gradient bands,
//   stars   — calm twinkling stars,
//   image   — the user's own picture (copied into app storage, dimmed just
//             enough for the glass + text to stay readable).
//
// [OdmWallpaper] listens to [AppSettings] so choosing a wallpaper in the
// settings updates every screen without any manual wiring. If the chosen
// image file is gone it falls back to the aurora.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../data/app_settings.dart';
import 'odm_aurora.dart';
import 'odm_colors.dart';

class OdmWallpaper extends StatelessWidget {
  const OdmWallpaper({
    super.key,
    this.intensity = 1.0,
    this.child,
    this.settings,
  });

  /// Scales the backdrop's glow opacity (lower in the light theme).
  final double intensity;
  final Widget? child;

  /// Test seam — defaults to the shared [AppSettings.instance].
  final AppSettings? settings;

  @override
  Widget build(BuildContext context) {
    final s = settings ?? AppSettings.instance;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final cfg = s.config;
        switch (cfg.wallpaper) {
          case 'waves':
          case 'stars':
            final backdrop = _PaintedBackdrop(
              kind: cfg.wallpaper,
              intensity: intensity,
            );
            return _withChild(backdrop, child);
          case 'image':
            final backdrop = _ImageBackdrop(
              path: cfg.wallpaperPath,
              intensity: intensity,
            );
            return _withChild(backdrop, child);
          default:
            return OdmAurora(intensity: intensity, child: child);
        }
      },
    );
  }

  static Widget _withChild(Widget backdrop, Widget? child) {
    if (child == null) return backdrop;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[backdrop, child],
    );
  }
}

class _ImageBackdrop extends StatelessWidget {
  const _ImageBackdrop({required this.path, required this.intensity});

  final String? path;
  final double intensity;

  @override
  Widget build(BuildContext context) {
    final p = path;
    File? file;
    if (p != null && p.isNotEmpty) {
      final f = File(p);
      try {
        if (f.existsSync()) file = f;
      } catch (_) {
        // Unreadable path → aurora fallback below.
      }
    }
    if (file == null) return OdmAurora(intensity: intensity);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Image.file(
          file,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => OdmAurora(intensity: intensity),
        ),
        // Keeps text + glass readable over bright or busy photos.
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[
                  Colors.black.withValues(alpha: isDark ? 0.35 : 0.10),
                  Colors.black.withValues(alpha: isDark ? 0.55 : 0.25),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PaintedBackdrop extends StatefulWidget {
  const _PaintedBackdrop({required this.kind, required this.intensity});

  final String kind;
  final double intensity;

  @override
  State<_PaintedBackdrop> createState() => _PaintedBackdropState();
}

class _PaintedBackdropState extends State<_PaintedBackdrop> {
  // 8 fps — these backdrops are soft and slow; repainting full-screen at
  // 60 fps was the main jank source on mid-range phones (see OdmAurora).
  static const Duration _tick = Duration(milliseconds: 125);
  static const double _cycleSeconds = 26.0;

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
    final painter = _WallpaperPainter(
      kind: widget.kind,
      phase: _phase,
      intensity: widget.intensity,
      isDark: isDark,
    );
    return LayoutBuilder(
      builder: (context, constraints) => RepaintBoundary(
        child: CustomPaint(size: constraints.biggest, painter: painter),
      ),
    );
  }
}

class _WallpaperPainter extends CustomPainter {
  _WallpaperPainter({
    required this.kind,
    required this.phase,
    required this.intensity,
    required this.isDark,
  }) : super(repaint: phase);

  final String kind;
  final ValueListenable<double> phase;
  final double intensity;
  final bool isDark;

  /// Fixed star field (normalised x, y, radius, twinkle phase) so the
  /// background is stable between rebuilds.
  static final List<(double, double, double, double)> _stars = () {
    final rnd = math.Random(20261218);
    return List<(double, double, double, double)>.generate(
      90,
      (_) => (
        rnd.nextDouble(),
        rnd.nextDouble(),
        0.5 + rnd.nextDouble() * 1.5,
        rnd.nextDouble() * math.pi * 2,
      ),
    );
  }();

  @override
  void paint(Canvas canvas, Size size) {
    final base = isDark ? OdmColors.darkBg : OdmColors.lightBg;
    canvas.drawRect(Offset.zero & size, Paint()..color = base);
    final t = phase.value * 2 * math.pi;
    if (kind == 'stars') {
      _paintStars(canvas, size, t);
    } else {
      _paintWaves(canvas, size, t);
    }
  }

  void _paintStars(Canvas canvas, Size size, double t) {
    final paint = Paint();
    final baseAlpha = (isDark ? 0.55 : 0.28) * intensity;
    final color = isDark ? Colors.white : const Color(0xFF334155);
    for (final (nx, ny, r, twinklePhase) in _stars) {
      final twinkle = 0.55 + 0.45 * math.sin(t + twinklePhase);
      paint.color = color.withValues(
        alpha: (baseAlpha * twinkle).clamp(0.0, 1.0).toDouble(),
      );
      canvas.drawCircle(
        Offset(nx * size.width, ny * size.height),
        r,
        paint,
      );
    }
  }

  void _paintWaves(Canvas canvas, Size size, double t) {
    final colors = <Color>[
      OdmColors.accentBlue,
      OdmColors.accentViolet,
      OdmColors.accentCyan,
    ];
    final alpha = (isDark ? 0.30 : 0.17) * intensity;
    for (var i = 0; i < colors.length; i++) {
      final dy =
          size.height * (0.22 + 0.22 * i + 0.07 * math.sin(t + i * 1.7));
      final rect = Rect.fromLTWH(
        -size.width * 0.2,
        dy - size.height * 0.16,
        size.width * 1.4,
        size.height * 0.32,
      );
      final shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: <Color>[
          colors[i].withValues(alpha: 0),
          colors[i].withValues(alpha: alpha),
          colors[i].withValues(alpha: 0),
        ],
        stops: const <double>[0.0, 0.5, 1.0],
      ).createShader(rect);
      canvas.drawRect(rect, Paint()..shader = shader);
    }
  }

  @override
  bool shouldRepaint(_WallpaperPainter old) =>
      old.kind != kind ||
      old.intensity != intensity ||
      old.isDark != isDark;
}
