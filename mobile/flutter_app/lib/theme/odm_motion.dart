// ODM «الزجاج السائل» — motion system.
//
// Everything is spring-based (physical), never linear: entrances overshoot
// softly, lists reveal in a staggered cascade, state changes morph. These are
// the shared curves/durations the whole UI pulls from so motion feels like one
// organism.

import 'package:material_ui/material_ui.dart';

/// Shared motion tokens.
class OdmMotion {
  OdmMotion._();

  // ---- Curves ----------------------------------------------------------------

  /// Bouncy overshoot — buttons, the floating pill, the success check.
  static const Curve springBouncy = Cubic(0.34, 1.56, 0.64, 1);

  /// Smooth deceleration — page/section transitions, card entrances.
  static const Curve springSmooth = Cubic(0.22, 1, 0.36, 1);

  /// Default entrance curve (alias of [springSmooth]).
  static const Curve entrance = springSmooth;

  // ---- Durations --------------------------------------------------------------

  static const Duration instant = Duration(milliseconds: 100);
  static const Duration fast = Duration(milliseconds: 200);
  static const Duration normal = Duration(milliseconds: 350);
  static const Duration slow = Duration(milliseconds: 600);
  static const Duration reveal = Duration(milliseconds: 700);

  /// Per-item stagger step for cascading list entrances.
  static const Duration staggerStep = Duration(milliseconds: 60);

  /// Delay for the item at [index] in a staggered list (capped so very long
  /// lists don't wait forever).
  static Duration stagger(int index, {int cap = 8}) =>
      staggerStep * (index.clamp(0, cap));
}

/// Fades + slides its child in once, after an optional [delay] — the ODM
/// entrance primitive. Use with [OdmMotion.stagger] for cascading lists.
class OdmEntrance extends StatefulWidget {
  const OdmEntrance({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.slideY = 24,
    this.curve,
  });

  final Widget child;

  /// Wait before animating (use [OdmMotion.stagger] for lists).
  final Duration delay;

  /// Vertical slide distance in logical pixels (slides up from below).
  final double slideY;

  final Curve? curve;

  @override
  State<OdmEntrance> createState() => _OdmEntranceState();
}

class _OdmEntranceState extends State<OdmEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: OdmMotion.reveal,
  );

  @override
  void initState() {
    super.initState();
    if (widget.delay == Duration.zero) {
      _controller.forward();
    } else {
      Future<void>.delayed(widget.delay, () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(
      parent: _controller,
      curve: widget.curve ?? OdmMotion.entrance,
    );
    return AnimatedBuilder(
      animation: curved,
      builder: (context, child) {
        final t = curved.value;
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, (1 - t) * widget.slideY),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}
