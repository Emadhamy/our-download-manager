// «مشاركة أندرويد» — glass bottom sheet listing the links shared into ODM
// from any app/browser (Android's replacement for the desktop floating pill).
//
// A single shared link opens the regular [AddDownloadSheet] pre-filled (so the
// user gets name / destination / probe / presets). Two or more links land
// here as a glass checklist with one-tap "download all" — the user can drop
// unwanted links, pick the presets count and auto-organize before starting.

import 'package:material_ui/material_ui.dart';

import '../data/app_settings.dart';
import '../data/downloads_controller.dart';
import '../l10n/odm_strings.dart';
import '../theme/theme.dart';
import '../utils/errors.dart';
import '../utils/format.dart';
import '../utils/url.dart';
import 'download_location_sheet.dart';

class SharedLinksSheet extends StatefulWidget {
  const SharedLinksSheet({
    super.key,
    required this.controller,
    required this.urls,
  });

  final DownloadsController controller;
  final List<String> urls;

  static Future<void> show(
    BuildContext context,
    DownloadsController controller, {
    required List<String> urls,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: OdmGlass.scrimFor(Theme.of(context).brightness),
      builder: (_) => SharedLinksSheet(controller: controller, urls: urls),
    );
  }

  @override
  State<SharedLinksSheet> createState() => _SharedLinksSheetState();
}

class _SharedLinksSheetState extends State<SharedLinksSheet> {
  late List<String> _urls;
  late int _connections;
  late bool _organize;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _urls = List<String>.from(widget.urls);
    final presets = widget.controller.connectionPresets;
    final cfg = AppSettings.instance.config;
    if (presets.contains(cfg.defaultMaxConnections)) {
      _connections = cfg.defaultMaxConnections;
    } else if (presets.contains(8)) {
      _connections = 8;
    } else if (presets.isNotEmpty) {
      _connections = presets.first;
    } else {
      _connections = 8;
    }
    _organize = cfg.organizeByCategory;
  }

  Future<void> _startAll() async {
    if (_busy || _urls.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final strings = context.s;
    var started = 0;
    final failed = <String>[];
    String? firstError;
    for (final url in List<String>.from(_urls)) {
      try {
        await widget.controller.start(
          url: url,
          connections: _connections,
          organize: _organize,
        );
        started++;
      } catch (e) {
        failed.add(url);
        firstError ??= describeError(e);
      }
    }
    if (!mounted) return;
    if (failed.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _urls = failed;
      _busy = false;
      _error = started > 0
          ? strings.t('share_partial_failed', <Object?>[
              localizeDigits('$started'),
              localizeDigits('${failed.length}'),
              firstError ?? '',
            ])
          : strings.t('share_failed', <Object?>[firstError ?? '']);
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final strings = context.s;
    final presets = widget.controller.connectionPresets;
    final insets = MediaQuery.of(context).viewInsets;
    final isDark = context.isDark;
    final count = localizeDigits('${_urls.length}');

    return Padding(
      padding: EdgeInsets.only(bottom: insets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height - insets.bottom,
        ),
        child: OdmGlassSurface(
          level: OdmGlassLevel.strong,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: (isDark ? Colors.white : Colors.black)
                          .withValues(alpha: isDark ? 0.35 : 0.18),
                      borderRadius: OdmShapes.pill,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        borderRadius: OdmShapes.md,
                        gradient: LinearGradient(
                          colors: OdmColors.accentGradient,
                        ),
                      ),
                      child: const Icon(
                        Icons.share_rounded,
                        size: 20,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            strings.t('share_links_title'),
                            style: text.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            strings.t(
                              'share_links_count',
                              <Object?>[count],
                            ),
                            style: text.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(strings.t('share_links_hint'), style: text.bodySmall),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: OdmShapes.md,
                      color: OdmColors.error.withValues(alpha: 0.12),
                      border: Border.all(
                        color: OdmColors.error.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Icon(
                          Icons.error_outline_rounded,
                          size: 18,
                          color: OdmColors.error,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _error!,
                            style: text.bodySmall?.copyWith(
                              color: OdmColors.error,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                if (_urls.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    child: Text(
                      strings.t('share_empty_hint'),
                      textAlign: TextAlign.center,
                      style: text.bodySmall,
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 250),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _urls.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final url = _urls[index];
                        return _SharedLinkRow(
                          url: url,
                          name: fileNameFromUrl(url),
                          text: text,
                          removeTooltip: strings.t('share_remove'),
                          onRemove: _busy
                              ? null
                              : () => setState(() {
                                    _urls = List<String>.from(_urls)
                                      ..removeAt(index);
                                  }),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 12),
                const DownloadLocationPill(),
                const SizedBox(height: 14),
                Text(strings.t('connections_label'), style: text.labelLarge),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    for (final n in presets)
                      Expanded(
                        child: _SharePresetChip(
                          label: localizeDigits('$n'),
                          active: n == _connections,
                          onTap: _busy
                              ? null
                              : () => setState(() => _connections = n),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            strings.t('organize_title'),
                            style: text.labelLarge,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            strings.t('organize_sub'),
                            style: text.labelSmall,
                          ),
                        ],
                      ),
                    ),
                    Switch.adaptive(
                      value: _organize,
                      activeTrackColor: OdmColors.accentBlue,
                      onChanged: _busy
                          ? null
                          : (v) => setState(() => _organize = v),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _ShareStartButton(
                  label: strings.t(
                    'share_download_all',
                    <Object?>[count],
                  ),
                  busy: _busy,
                  onTap: _urls.isEmpty ? null : _startAll,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SharedLinkRow extends StatelessWidget {
  const _SharedLinkRow({
    required this.url,
    required this.name,
    required this.text,
    required this.removeTooltip,
    required this.onRemove,
  });

  final String url;
  final String name;
  final TextTheme text;
  final String removeTooltip;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return OdmGlassSurface(
      level: OdmGlassLevel.subtle,
      borderRadius: OdmShapes.md,
      padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 4, 8),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.link_rounded,
            size: 19,
            color: OdmColors.accentText(isDark),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelLarge,
                ),
                const SizedBox(height: 2),
                Text(
                  url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.left,
                  style: text.labelSmall,
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onRemove,
            tooltip: removeTooltip,
            icon: const Icon(Icons.close_rounded, size: 18),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _SharePresetChip extends StatelessWidget {
  const _SharePresetChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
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
                : (isDark ? Colors.white : Colors.black)
                    .withValues(alpha: 0.05),
            border: Border.all(
              color: active
                  ? Colors.transparent
                  : (isDark ? Colors.white : Colors.black)
                      .withValues(alpha: 0.12),
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: text.titleSmall?.copyWith(
              color: active
                  ? Colors.white
                  : (isDark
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

class _ShareStartButton extends StatelessWidget {
  const _ShareStartButton({
    required this.label,
    required this.busy,
    required this.onTap,
  });

  final String label;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !busy;
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Opacity(
        opacity: enabled || busy ? 1 : 0.5,
        child: Container(
          height: 52,
          decoration: BoxDecoration(
            borderRadius: OdmShapes.md,
            gradient: LinearGradient(colors: OdmColors.accentGradient),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: OdmColors.accentBlue.withValues(alpha: busy ? 0.2 : 0.4),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          alignment: Alignment.center,
          child: busy
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.4,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    const Icon(
                      Icons.download_rounded,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
