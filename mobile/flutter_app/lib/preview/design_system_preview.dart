// ODM design-system preview (phase 8).
//
// A self-contained showcase — no engine/bridge needed — that proves the
// «الزجاج السائل» kit renders: aurora backdrop, very transparent glass
// surfaces (minimal blur, per the final note), liquid progress, the 4/8/16/32
// segmented control, accent buttons, and dark/light theming. Arabic + RTL.
//
// Later phases replace this home with the real navigation shell.

import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

class DesignSystemPreview extends StatefulWidget {
  const DesignSystemPreview({
    super.key,
    required this.themeMode,
    required this.onToggleTheme,
  });

  final ThemeMode themeMode;
  final VoidCallback onToggleTheme;

  @override
  State<DesignSystemPreview> createState() => _DesignSystemPreviewState();
}

class _DesignSystemPreviewState extends State<DesignSystemPreview> {
  int _connections = 8;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final text = context.odmText;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: OdmAurora(
        intensity: isDark ? 1.0 : 0.7,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: <Widget>[
              OdmEntrance(
                delay: OdmMotion.stagger(0),
                child: _Header(
                  isDark: isDark,
                  onToggleTheme: widget.onToggleTheme,
                ),
              ),
              const SizedBox(height: 22),
              OdmEntrance(
                delay: OdmMotion.stagger(1),
                child: _SampleCard(
                  title: 'ubuntu-26.04-desktop.iso',
                  meta: '68% · 8.1 MB/s',
                  progress: 0.68,
                  state: OdmProgressState.active,
                  badge: '$_connections اتصالات',
                  iconLabel: 'ISO',
                  iconColor: OdmColors.categoryColors['programs']!,
                ),
              ),
              const SizedBox(height: 14),
              OdmEntrance(
                delay: OdmMotion.stagger(2),
                child: _SampleCard(
                  title: 'keynote-2027.mp4',
                  meta: 'اكتمل · 1.2 GB',
                  progress: 1.0,
                  state: OdmProgressState.completed,
                  badge: '32 اتصالات',
                  iconLabel: 'MP4',
                  iconColor: OdmColors.categoryColors['video']!,
                ),
              ),
              const SizedBox(height: 14),
              OdmEntrance(
                delay: OdmMotion.stagger(3),
                child: _SampleCard(
                  title: 'photos-2026.zip',
                  meta: 'متوقف · 23%',
                  progress: 0.23,
                  state: OdmProgressState.paused,
                  badge: '4 اتصالات',
                  iconLabel: 'ZIP',
                  iconColor: OdmColors.categoryColors['compressed']!,
                ),
              ),
              const SizedBox(height: 26),
              OdmEntrance(
                delay: OdmMotion.stagger(4),
                child: _ConnectionsPanel(
                  selected: _connections,
                  onSelect: (n) => setState(() => _connections = n),
                ),
              ),
              const SizedBox(height: 22),
              OdmEntrance(
                delay: OdmMotion.stagger(5),
                child: const _ActionRow(),
              ),
              const SizedBox(height: 26),
              OdmEntrance(
                delay: OdmMotion.stagger(6),
                child: _SwatchRow(text: text),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.isDark, required this.onToggleTheme});
  final bool isDark;
  final VoidCallback onToggleTheme;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return Row(
      children: <Widget>[
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            borderRadius: OdmShapes.md,
            gradient: LinearGradient(colors: OdmColors.accentGradient),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: OdmColors.accentBlue.withValues(alpha: 0.45),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: const Icon(Icons.download_rounded, color: Colors.white, size: 24),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('Our Download Manager', style: text.titleMedium),
              Text(
                'نظام التصميم — الزجاج السائل',
                style: text.bodySmall?.copyWith(
                  color: isDark
                      ? OdmColors.darkTextSecondary
                      : OdmColors.lightTextSecondary,
                ),
              ),
            ],
          ),
        ),
        OdmGlassSurface(
          level: OdmGlassLevel.subtle,
          borderRadius: OdmShapes.pill,
          child: IconButton(
            onPressed: onToggleTheme,
            icon: Icon(isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded),
            tooltip: isDark ? 'الوضع الفاتح' : 'الوضع الداكن',
          ),
        ),
      ],
    );
  }
}

class _SampleCard extends StatelessWidget {
  const _SampleCard({
    required this.title,
    required this.meta,
    required this.progress,
    required this.state,
    required this.badge,
    required this.iconLabel,
    required this.iconColor,
  });

  final String title;
  final String meta;
  final double progress;
  final OdmProgressState state;
  final String badge;
  final String iconLabel;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    return OdmGlassSurface(
      level: OdmGlassLevel.regular,
      borderRadius: OdmShapes.lg,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: <Widget>[
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              borderRadius: OdmShapes.md,
              color: iconColor.withValues(alpha: isDark ? 0.22 : 0.18),
              border: Border.all(color: iconColor.withValues(alpha: 0.5)),
            ),
            alignment: Alignment.center,
            child: Text(
              iconLabel,
              style: text.labelSmall?.copyWith(
                color: iconColor,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleSmall),
                const SizedBox(height: 3),
                Row(
                  children: <Widget>[
                    Text(meta, style: text.labelSmall),
                    const SizedBox(width: 8),
                    _Badge(label: badge, color: iconColor),
                  ],
                ),
                const SizedBox(height: 9),
                OdmLiquidProgress(value: progress, state: state, height: 7),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: OdmShapes.pill,
        color: color.withValues(alpha: 0.16),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(label, style: text.labelSmall?.copyWith(color: color)),
    );
  }
}

class _ConnectionsPanel extends StatelessWidget {
  const _ConnectionsPanel({required this.selected, required this.onSelect});
  final int selected;
  final ValueChanged<int> onSelect;

  static const List<int> _presets = <int>[4, 8, 16, 32];

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return OdmGlassSurface(
      level: OdmGlassLevel.regular,
      borderRadius: OdmShapes.lg,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('الاتصالات المتوازية', style: text.labelLarge),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              for (final n in _presets)
                Expanded(
                  child: _Segment(
                    label: '$n',
                    active: n == selected,
                    onTap: () => onSelect(n),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: OdmMotion.fast,
          curve: OdmMotion.springBouncy,
          height: 44,
          decoration: BoxDecoration(
            borderRadius: OdmShapes.md,
            gradient: active
                ? LinearGradient(colors: OdmColors.accentGradient)
                : null,
            color: active
                ? null
                : (context.isDark ? Colors.white : Colors.black)
                    .withValues(alpha: context.isDark ? 0.05 : 0.04),
            border: Border.all(
              color: active
                  ? Colors.transparent
                  : (context.isDark ? Colors.white : Colors.black)
                      .withValues(alpha: 0.12),
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: (active ? text.titleSmall : text.bodyMedium)?.copyWith(
              color: active
                  ? Colors.white
                  : (context.isDark
                      ? OdmColors.darkTextSecondary
                      : OdmColors.lightTextSecondary),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: _AccentButton(label: 'تحميل جديد', icon: Icons.add_rounded),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OdmGlassSurface(
            level: OdmGlassLevel.regular,
            borderRadius: OdmShapes.md,
            child: SizedBox(
              height: 50,
              child: TextButton(
                onPressed: () {},
                style: TextButton.styleFrom(
                  foregroundColor:
                      context.isDark ? Colors.white : OdmColors.lightTextPrimary,
                ),
                child: const Text('إيقاف مؤقت', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _AccentButton extends StatelessWidget {
  const _AccentButton({required this.label, required this.icon});
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 50,
      decoration: BoxDecoration(
        borderRadius: OdmShapes.md,
        gradient: LinearGradient(colors: OdmColors.accentGradient),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: OdmColors.accentBlue.withValues(alpha: 0.4),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: TextButton(
        onPressed: () {},
        style: TextButton.styleFrom(foregroundColor: Colors.white),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(icon, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Text(label,
                style: const TextStyle(
                    fontWeight: FontWeight.w700, color: Colors.white)),
          ],
        ),
      ),
    );
  }
}

class _SwatchRow extends StatelessWidget {
  const _SwatchRow({required this.text});
  final TextTheme text;

  @override
  Widget build(BuildContext context) {
    final swatches = <String, Color>{
      'أساسي': OdmColors.accentBlue,
      'سماوي': OdmColors.accentCyan,
      'بنفسجي': OdmColors.accentViolet,
      'نجاح': OdmColors.success,
      'خطأ': OdmColors.error,
    };
    return OdmGlassSurface(
      level: OdmGlassLevel.subtle,
      borderRadius: OdmShapes.lg,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('هوية الألوان', style: text.labelLarge),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              for (final e in swatches.entries)
                Expanded(
                  child: Column(
                    children: <Widget>[
                      Container(
                        height: 34,
                        decoration: BoxDecoration(
                          color: e.value,
                          borderRadius: OdmShapes.sm,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(e.key,
                          style: text.labelSmall, textAlign: TextAlign.center),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
