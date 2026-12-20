// ODM «الزجاج السائل» — shapes.
//
// Everything is a squircle / soft rounded rectangle. Most of the UI uses the
// radius tokens below (cheap, crisp). For hero icons or avatars where the
// true superellipse silhouette matters, use [SquircleClipper].

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Standard corner radii. Pick the token that matches the element's role.
class OdmShapes {
  OdmShapes._();

  static const BorderRadius xs = BorderRadius.all(Radius.circular(8));
  static const BorderRadius sm = BorderRadius.all(Radius.circular(12));
  static const BorderRadius md = BorderRadius.all(Radius.circular(16));
  static const BorderRadius lg = BorderRadius.all(Radius.circular(20));
  static const BorderRadius xl = BorderRadius.all(Radius.circular(26));

  /// Fully rounded (progress tracks, pills, badges).
  static const BorderRadius pill = BorderRadius.all(Radius.circular(999));

  /// A radius proportional to the smaller side — keeps the squircle look
  /// consistent across sizes. [factor] ≈ 0.22–0.30 reads as "soft squircle".
  static BorderRadius proportional(
    double size, {
    double factor = 0.26,
  }) =>
      BorderRadius.all(Radius.circular(size * factor));
}

/// True superellipse (squircle) clip. [n] controls flatness: higher = more
/// rectangular corners, lower = rounder. n=4 is the classic iOS-style
/// squircle; n=5 is a touch flatter.
class SquircleClipper extends CustomClipper<Path> {
  const SquircleClipper({this.n = 4, this.steps = 72});

  final double n;
  final int steps;

  @override
  Path getClip(Size size) {
    final double cx = size.width / 2;
    final double cy = size.height / 2;
    final double rx = cx;
    final double ry = cy;
    final double exp = 2 / n;

    final path = Path();
    for (int i = 0; i <= steps; i++) {
      final double theta = 2 * math.pi * i / steps;
      final double cosT = math.cos(theta);
      final double sinT = math.sin(theta);
      final double x =
          cx + rx * cosT.sign * math.pow(cosT.abs(), exp).toDouble();
      final double y =
          cy + ry * sinT.sign * math.pow(sinT.abs(), exp).toDouble();
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    return path;
  }

  @override
  bool shouldReclip(covariant SquircleClipper oldDelegate) =>
      oldDelegate.n != n || oldDelegate.steps != steps;
}
