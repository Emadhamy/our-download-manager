// ODM «الزجاج السائل» — the liquid progress bar.
//
// A fully-rounded track with a blue→cyan gradient fill and a slow flowing
// sheen while active. This is the signature motion of the download list, so
// it lives in the design system and is reused everywhere (cards, details,
// the floating pill, the queue rows).

import 'package:material_ui/material_ui.dart';

import 'odm_colors.dart';

/// Visual state of a progress bar; drives the fill colour and motion.
enum OdmProgressState {
  /// Actively downloading — accent gradient + flowing sheen.
  active,

  /// Finished — solid success green, no sheen.
  completed,

  /// Paused / cancelled — muted, no sheen.
  paused,

  /// Failed — error red.
  failed,
}

class OdmLiquidProgress extends StatefulWidget {
  const OdmLiquidProgress({
    super.key,
    required this.value,
    this.height = 8,
    this.state = OdmProgressState.active,
    this.color,
  });

  /// 0.0 … 1.0. Clamped.
  final double value;

  final double height;

  final OdmProgressState state;

  /// Override the fill colour (e.g. a per-category accent).
  final Color? color;

  @override
  State<OdmLiquidProgress> createState() => _OdmLiquidProgressState();
}

class _OdmLiquidProgressState extends State<OdmLiquidProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sheen = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  bool get _active => widget.state == OdmProgressState.active;

  @override
  void initState() {
    super.initState();
    if (_active) _sheen.repeat();
  }

  @override
  void didUpdateWidget(covariant OdmLiquidProgress old) {
    super.didUpdateWidget(old);
    if (_active && !_sheen.isAnimating) {
      _sheen.repeat();
    } else if (!_active && _sheen.isAnimating) {
      _sheen.stop();
    }
  }

  @override
  void dispose() {
    _sheen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final v = widget.value.clamp(0.0, 1.0);
    final radius = BorderRadius.circular(widget.height / 2);

    final Color solid;
    switch (widget.state) {
      case OdmProgressState.completed:
        solid = widget.color ?? OdmColors.success;
      case OdmProgressState.failed:
        solid = widget.color ?? OdmColors.error;
      case OdmProgressState.paused:
        solid = widget.color ??
            (isDark ? OdmColors.darkTextTertiary : OdmColors.lightTextTertiary);
      case OdmProgressState.active:
        solid = widget.color ?? OdmColors.accentBlue;
    }

    final Color track =
        (isDark ? Colors.white : Colors.black).withValues(
      alpha: isDark ? 0.10 : 0.08,
    );

    return Container(
      height: widget.height,
      decoration: BoxDecoration(color: track, borderRadius: radius),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final fillWidth =
              (constraints.maxWidth * v).clamp(0.0, constraints.maxWidth);
          if (fillWidth <= 0) return const SizedBox.expand();
          return Stack(
            children: <Widget>[
              AnimatedContainer(
                duration: const Duration(milliseconds: 450),
                curve: Curves.easeOutCubic,
                width: fillWidth,
                height: widget.height,
                decoration: BoxDecoration(
                  borderRadius: radius,
                  gradient: _active
                      ? LinearGradient(colors: OdmColors.accentGradient)
                      : null,
                  color: _active ? null : solid,
                ),
                child: _active ? _buildSheen() : null,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSheen() {
    return AnimatedBuilder(
      animation: _sheen,
      builder: (context, _) {
        final t = _sheen.value;
        return Align(
          alignment: Alignment(-2.0 + 4.0 * t, 0),
          child: FractionallySizedBox(
            widthFactor: 0.5,
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: <Color>[
                    Colors.white.withValues(alpha: 0.0),
                    Colors.white.withValues(alpha: 0.30),
                    Colors.white.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
