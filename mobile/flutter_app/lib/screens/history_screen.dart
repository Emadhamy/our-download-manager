// «السجل + التوصيات» — glass history of completed downloads and local smart
// recommendations derived from repeated hosts / file types.
//
// Phase 9.13: the history rows are recorded by the engine whenever a download
// completes, so they survive app restarts. Recommendations are computed purely
// locally (no network) and a card can pre-fill the add-download sheet.

import 'package:material_ui/material_ui.dart';

import '../data/downloads_controller.dart';
import '../data/history_api.dart';
import '../l10n/odm_strings.dart';
import '../theme/theme.dart';
import '../utils/format.dart';
import 'add_download_sheet.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.controller,
    this.api = const HistoryApi(),
    this.embedded = false,
    this.initialTab = 0,
  });

  final DownloadsController controller;
  final HistoryApi api;

  /// When true the screen is rendered inside [DesktopShell] (no back button,
  /// no wallpaper of its own).
  final bool embedded;

  /// 0 = history, 1 = recommendations.
  final int initialTab;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<HistoryEntry> _history = const <HistoryEntry>[];
  List<SmartRecommendation> _recommendations = const <SmartRecommendation>[];
  bool _loading = true;
  String? _error;
  late int _tab; // 0 = history, 1 = recommendations

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final history = await widget.api.history();
      final recommendations = await widget.api.recommendations();
      if (!mounted) return;
      setState(() {
        _history = history;
        _recommendations = recommendations;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _openRecommendation(SmartRecommendation rec) async {
    if (rec.suggestedUrl.isEmpty) return;
    await AddDownloadSheet.show(
      context,
      widget.controller,
      initialUrl: rec.suggestedUrl,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final text = context.odmText;
    final content = SafeArea(
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Row(
              children: <Widget>[
                if (!widget.embedded) ...<Widget>[
                  OdmGlassSurface(
                    level: OdmGlassLevel.subtle,
                    borderRadius: OdmShapes.pill,
                    child: IconButton(
                      tooltip: context.s.t('back'),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_forward_rounded),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(context.s.t('history_title'), style: text.headlineSmall),
                          Text(
                            context.s.t('history_sub'),
                            style: text.labelSmall,
                          ),
                        ],
                      ),
                    ),
                    OdmGlassSurface(
                      level: OdmGlassLevel.subtle,
                      borderRadius: OdmShapes.pill,
                      child: IconButton(
                        tooltip: context.s.t('refresh'),
                        onPressed: _load,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: <Widget>[
                    _TabChip(
                      label: context.s.t('history_tab', <Object?>[_history.length]),
                      active: _tab == 0,
                      onTap: () => setState(() => _tab = 0),
                    ),
                    const SizedBox(width: 8),
                    _TabChip(
                      label: context.s.t('recs_tab', <Object?>[_recommendations.length]),
                      active: _tab == 1,
                      onTap: () => setState(() => _tab = 1),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Expanded(child: _buildBody(text)),
        ],
      ),
    );
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: widget.embedded
          ? content
          : OdmWallpaper(
              intensity: isDark ? 1.0 : 0.7,
              child: content,
            ),
    );
  }

  Widget _buildBody(TextTheme text) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _history.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.history_toggle_off_rounded, size: 42),
              const SizedBox(height: 10),
              Text(context.s.t('history_load_failed'), style: text.titleMedium),
              const SizedBox(height: 6),
              Text(_error!, textAlign: TextAlign.center, style: text.bodySmall),
              const SizedBox(height: 14),
              FilledButton(onPressed: _load, child: Text(context.s.t('retry'))),
            ],
          ),
        ),
      );
    }
    if (_tab == 1) {
      if (_recommendations.isEmpty) {
        return _Empty(
          icon: Icons.auto_awesome_rounded,
          title: context.s.t('recs_empty'),
          subtitle:
              context.s.t('recs_empty_sub'),
        );
      }
      return ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        itemCount: _recommendations.length,
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (context, i) => _RecommendationCard(
          recommendation: _recommendations[i],
          onOpen: () => _openRecommendation(_recommendations[i]),
        ),
      );
    }
    if (_history.isEmpty) {
      return _Empty(
        icon: Icons.history_rounded,
        title: context.s.t('history_empty'),
        subtitle: context.s.t('history_empty_sub'),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        itemCount: _history.length,
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (context, i) => _HistoryCard(entry: _history[i]),
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final surface = isDark ? Colors.white : Colors.black;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: OdmShapes.pill,
          gradient: active ? LinearGradient(colors: OdmColors.accentGradient) : null,
          color: active ? null : surface.withValues(alpha: isDark ? 0.07 : 0.05),
          border: Border.all(
            color: active
                ? Colors.transparent
                : surface.withValues(alpha: isDark ? 0.12 : 0.10),
          ),
        ),
        child: Text(
          label,
          style: text.labelSmall?.copyWith(
            color: active ? Colors.white : (isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary),
            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.entry});

  final HistoryEntry entry;

  String get _extension {
    final ext = entry.fileExtension.toUpperCase();
    if (ext.isEmpty) return 'FILE';
    return ext.length > 4 ? ext.substring(0, 4) : ext;
  }

  String get _when {
    final d = entry.downloadedAt;
    String two(int n) => n.toString().padLeft(2, '0');
    return localizeDigits('${two(d.day)}/${two(d.month)}/${two(d.year % 100)} · ${two(d.hour)}:${two(d.minute)}');
  }

  String _durationLabel(OdmStrings strings) {
    final secs = entry.durationSecs;
    if (secs == null || secs <= 0) return '';
    if (secs < 60) return strings.t('dur_s', <Object?>[localizeDigits('$secs')]);
    final minutes = secs ~/ 60;
    if (minutes < 60) return strings.t('dur_m', <Object?>[localizeDigits('$minutes')]);
    return strings.t('dur_hm', <Object?>[localizeDigits('${minutes ~/ 60}'), localizeDigits('${minutes % 60}')]);
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final categoryColor = OdmColors.forCategory(entry.category);
    final meta = <String>[
      formatBytes(BigInt.from(entry.fileSize)),
      if (_durationLabel(context.s).isNotEmpty) _durationLabel(context.s),
      if ((entry.avgSpeedBps ?? 0) > 0) formatSpeed(entry.avgSpeedBps!),
    ];

    return OdmGlassSurface(
      level: OdmGlassLevel.regular,
      borderRadius: OdmShapes.lg,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: <Widget>[
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              borderRadius: OdmShapes.md,
              color: categoryColor.withValues(alpha: isDark ? 0.22 : 0.18),
              border: Border.all(color: categoryColor.withValues(alpha: 0.5)),
            ),
            alignment: Alignment.center,
            child: Text(
              _extension,
              style: text.labelSmall?.copyWith(
                color: categoryColor,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  entry.urlHost,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: text.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  _when,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: text.labelSmall,
                ),
                if (meta.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    meta.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelSmall,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecommendationCard extends StatelessWidget {
  const _RecommendationCard({required this.recommendation, required this.onOpen});

  final SmartRecommendation recommendation;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final percent = (recommendation.confidence * 100).round();
    final color = percent >= 80
        ? OdmColors.success
        : percent >= 60
            ? OdmColors.accentText(context.isDark)
            : OdmColors.accentBlue;
    return OdmGlassSurface(
      level: OdmGlassLevel.regular,
      borderRadius: OdmShapes.lg,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  borderRadius: OdmShapes.md,
                  color: color.withValues(alpha: 0.18),
                  border: Border.all(color: color.withValues(alpha: 0.45)),
                ),
                alignment: Alignment.center,
                child: Icon(Icons.auto_awesome_rounded, color: color, size: 21),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  context.s.t('rec_from_history'),
                  style: text.titleSmall,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  borderRadius: OdmShapes.pill,
                  color: color.withValues(alpha: 0.16),
                  border: Border.all(color: color.withValues(alpha: 0.4)),
                ),
                child: Text(
                  '$percent%',
                  style: text.labelSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(recommendation.reason, style: text.bodySmall),
          if (recommendation.suggestedUrl.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.tonalIcon(
                onPressed: onOpen,
                icon: const Icon(Icons.add_rounded),
                label: Text(context.s.t('rec_start_here')),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, required this.subtitle});

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return SingleChildScrollView(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 56, color: OdmColors.accentCyan.withValues(alpha: 0.8)),
              const SizedBox(height: 12),
              Text(title, style: text.titleMedium),
              const SizedBox(height: 6),
              Text(subtitle, textAlign: TextAlign.center, style: text.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}