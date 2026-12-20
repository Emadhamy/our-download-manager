// «الإعدادات» — the 13 settings pages of the liquid-glass design system
// (design/FEATURE_MATRIX.md §1). Every page writes through [AppSettings],
// which persists to the engine's config file; the pages whose feature is
// still on the roadmap say so honestly instead of pretending.

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/app_settings.dart';
import '../data/odm_storage.dart';
import '../data/video_engine.dart';
import '../l10n/languages.dart';
import '../l10n/odm_strings.dart';
import '../theme/theme.dart';
import '../utils/errors.dart';
import 'download_location_sheet.dart';

/// One row in the settings home list. Title/subtitle come from
/// [OdmStrings] keys `sec_<key>` / `sec_<key>_sub`.
class _Section {
  const _Section(this.key, this.icon);
  final String key;
  final IconData icon;
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.settings, this.embedded = false});

  static Future<void> show(BuildContext context) => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
      );

  /// When null, the shared [AppSettings.instance] is used.
  final AppSettings? settings;

  /// When true the screen is rendered inside [DesktopShell] (no back button,
  /// no wallpaper of its own).
  final bool embedded;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  AppSettings get settings => widget.settings ?? AppSettings.instance;

  static const List<_Section> _sections = <_Section>[
    _Section('general', Icons.tune_rounded),
    _Section('types', Icons.category_rounded),
    _Section('save', Icons.folder_rounded),
    _Section('downloads', Icons.download_rounded),
    _Section('video', Icons.movie_filter_rounded),
    _Section('connection', Icons.wifi_rounded),
    _Section('remote', Icons.phone_android_rounded),
    _Section('proxy', Icons.vpn_lock_rounded),
    _Section('logins', Icons.login_rounded),
    _Section('accounts', Icons.cloud_rounded),
    _Section('sounds', Icons.volume_up_rounded),
    _Section('regional', Icons.public_rounded),
    _Section('archives', Icons.folder_zip_rounded),
  ];

  Future<void> _open(BuildContext context, _Section section) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _SectionPage(section: section, settings: settings),
      ),
    );
    // Rebuild so the tile summaries reflect whatever was just changed.
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final config = settings.config;

    final content = SafeArea(
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 20, 4),
            child: Row(
              children: <Widget>[
                if (!widget.embedded)
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back_rounded),
                    tooltip: context.s.t('back'),
                  ),
                Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(context.s.t('settings'), style: text.headlineSmall),
                          Text(
                            'Our Download Manager',
                            style: text.labelSmall?.copyWith(
                              color: isDark
                                  ? OdmColors.darkTextSecondary
                                  : OdmColors.lightTextSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: _sections.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final s = _sections[i];
                    return _SectionTile(
                      section: s,
                      onTap: () => _open(context, s),
                      summary: _summaryFor(s.key, config, context.s),
                    );
                  },
                ),
              ),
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

  static String _summaryFor(String key, AppConfigModel c, OdmStrings strings) {
    switch (key) {
      case 'general':
        return c.theme == 'dark'
            ? strings.t('dark')
            : c.theme == 'light'
                ? strings.t('light')
                : strings.t('system');
      case 'save':
        return c.organizeByCategory ? strings.t('set_auto_organize_summary') : strings.t('set_single_folder');
      case 'downloads':
        return strings.t('set_conns_summary', <Object?>[c.defaultMaxConnections]);
      case 'connection':
        final h2 = c.enableHttp2 ? 'HTTP/2 ✓' : 'HTTP/2 ✗';
        final h3 = c.enableHttp3 ? 'HTTP/3 ✓' : 'HTTP/3 ✗';
        return '$h2 · $h3';
      case 'proxy':
        return c.proxyUrl == null || c.proxyUrl!.isEmpty ? strings.t('none') : strings.t('enabled_m');
      case 'sounds':
        return c.notificationSounds ? strings.t('enabled_f') : strings.t('set_sounds_off');
      case 'video':
        // Formats/quality are chosen per video on the video screen itself —
        // this page only holds the engine tools.
        return '';
      case 'regional':
        return c.numberFormat == 'arabic'
            ? strings.t('digits_arabic')
            : strings.t('digits_western');
      default:
        return '';
    }
  }
}

class _SectionTile extends StatelessWidget {
  const _SectionTile({
    required this.section,
    required this.onTap,
    required this.summary,
  });

  final _Section section;
  final VoidCallback onTap;
  final String summary;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    return OdmGlassSurface(
      level: OdmGlassLevel.subtle,
      borderRadius: OdmShapes.lg,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Row(
          children: <Widget>[
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                borderRadius: OdmShapes.md,
                color: OdmColors.accentBlue.withValues(alpha: isDark ? 0.18 : 0.12),
              ),
              child: Icon(section.icon, size: 20, color: OdmColors.accentBlue),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(context.s.t('sec_${section.key}'), style: text.titleSmall),
                  Text(
                    context.s.t('sec_${section.key}_sub'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelSmall?.copyWith(
                        color: isDark
                            ? OdmColors.darkTextSecondary
                            : OdmColors.lightTextSecondary,
                      ),
                    ),
                ],
              ),
            ),
            if (summary.isNotEmpty)
              Text(
                summary,
                style: text.labelSmall?.copyWith(
                  color: OdmColors.accentText(isDark),
                  fontWeight: FontWeight.w700,
                ),
              ),
            const SizedBox(width: 6),
            Icon(
              Icons.chevron_left_rounded,
              size: 20,
              color: isDark ? OdmColors.darkTextTertiary : OdmColors.lightTextTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared shell for the 12 detail pages.
class _SectionPage extends StatelessWidget {
  const _SectionPage({
    required this.section,
    required this.settings,
  });

  final _Section section;
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: OdmWallpaper(
        intensity: isDark ? 1.0 : 0.7,
        child: SafeArea(
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 20, 4),
                child: Row(
                  children: <Widget>[
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_back_rounded),
                      tooltip: context.s.t('back'),
                    ),
                    Icon(section.icon, size: 20, color: OdmColors.accentBlue),
                    const SizedBox(width: 10),
                    Expanded(child: Text(context.s.t('sec_${section.key}'), style: text.titleLarge)),
                  ],
                ),
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: settings,
                  builder: (context, _) => ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: _children(context),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _children(BuildContext context) {
    final c = settings.config;
    switch (section.key) {
      case 'general':
        return <Widget>[
          _ChoiceCard(
            title: context.s.t('theme'),
            options: <({String value, String label})>[
              (value: 'dark', label: context.s.t('dark')),
              (value: 'light', label: context.s.t('light')),
              (value: 'system', label: context.s.t('system')),
            ],
            selected: c.theme,
            onChanged: (v) => settings.update(<String, Object?>{'theme': v}),
          ),
          _AccentCard(settings: settings),
          _WallpaperCard(settings: settings),
          _LanguageCard(settings: settings),
          _SwitchCard(
            title: context.s.t('set_confirm_delete'),
            subtitle: context.s.t('set_confirm_delete_sub'),
            value: c.confirmBeforeDelete,
            onChanged: (v) =>
                settings.update(<String, Object?>{'confirm_before_delete': v}),
          ),
          _SwitchCard(
            title: context.s.t('set_clipboard'),
            subtitle: context.s.t('set_clipboard_sub'),
            value: c.clipboardCapture,
            onChanged: (v) =>
                settings.update(<String, Object?>{'clipboard_capture': v}),
          ),
          _SwitchCard(
            title: context.s.t('set_crash'),
            subtitle: context.s.t('set_crash_sub'),
            value: c.crashReports,
            onChanged: (v) =>
                settings.update(<String, Object?>{'crash_reports': v}),
          ),
          _SwitchCard(
            title: context.s.t('set_boot'),
            subtitle: context.s.t('set_boot_sub'),
            value: c.startOnBoot,
            onChanged: (v) =>
                settings.update(<String, Object?>{'start_on_boot': v}),
          ),
        ];
      case 'types':
        return <Widget>[
          _ExcludedSitesCard(settings: settings),
          _NoteCard(
            title: context.s.t('set_min_size'),
            body: context.s.t('set_min_size_body'),
          ),
        ];
      case 'save':
        return <Widget>[
          const _FolderCard(),
          _SwitchCard(
            title: context.s.t('set_organize'),
            subtitle: context.s.t('set_organize_sub'),
            value: c.organizeByCategory,
            onChanged: (v) =>
                settings.update(<String, Object?>{'organize_by_category': v}),
          ),
        ];
      case 'downloads':
        return <Widget>[
          _ConnectionPresetCard(settings: settings),
          _SpeedLimitCard(settings: settings),
          _NoteCard(
            title: context.s.t('set_dup_title'),
            body: context.s.t('set_dup_body'),
          ),
          _NoteCard(
            title: context.s.t('set_later_title'),
            body: context.s.t('set_later_body'),
          ),
        ];
      case 'video':
        return <Widget>[
          _VideoEngineCard(),
        ];
      case 'connection':
        return <Widget>[
          _SwitchCard(
            title: 'HTTP/2',
            subtitle: context.s.t('set_http2_sub'),
            value: c.enableHttp2,
            onChanged: (v) =>
                settings.update(<String, Object?>{'enable_http2': v}),
          ),
          _SwitchCard(
            title: 'HTTP/3 (QUIC)',
            subtitle: context.s.t('set_http3_sub'),
            value: c.enableHttp3,
            onChanged: (v) =>
                settings.update(<String, Object?>{'enable_http3': v}),
          ),
          _NoteCard(
            title: context.s.t('set_mirrors'),
            body: context.s.t('set_mirrors_body'),
          ),
        ];
      case 'remote':
        return <Widget>[
          _NoteCard(
            title: context.s.t('set_remote_title'),
            body: context.s.t('set_remote_body'),
          ),
        ];
      case 'proxy':
        return <Widget>[_ProxyCard(settings: settings)];
      case 'logins':
        return <Widget>[
          _NoteCard(
            title: context.s.t('set_logins_title'),
            body: context.s.t('set_logins_body'),
          ),
        ];
      case 'accounts':
        return <Widget>[
          _NoteCard(
            title: context.s.t('set_accounts_title'),
            body: context.s.t('set_accounts_body'),
          ),
        ];
      case 'sounds':
        return <Widget>[
          _SwitchCard(
            title: context.s.t('set_sounds'),
            subtitle: context.s.t('set_sounds_sub'),
            value: c.notificationSounds,
            onChanged: (v) =>
                settings.update(<String, Object?>{'notification_sounds': v}),
          ),
        ];
      case 'regional':
        return <Widget>[
          _ChoiceCard(
            title: context.s.t('set_number_format'),
            options: <({String value, String label})>[
              (value: 'western', label: context.s.t('digits_western')),
              (value: 'arabic', label: context.s.t('digits_arabic')),
            ],
            selected: c.numberFormat,
            onChanged: (v) =>
                settings.update(<String, Object?>{'number_format': v}),
          ),
          _NoteCard(
            title: context.s.t('set_number_format'),
            body: context.s.t('set_number_format_body'),
          ),
        ];
      case 'archives':
        return <Widget>[
          _SwitchCard(
            title: context.s.t('set_extract'),
            subtitle: context.s.t('set_extract_sub'),
            value: c.autoExtractArchives,
            onChanged: (v) => settings.update(
              <String, Object?>{'auto_extract_archives': v},
            ),
          ),
        ];
      default:
        return <Widget>[_NoteCard(title: '', body: '')];
    }
  }
}

// ---------------------------------------------------------------------------
// Reusable setting cards
// ---------------------------------------------------------------------------

class _NoteCard extends StatelessWidget {
  _NoteCard({required this.title, required this.body});
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: OdmGlassSurface(
        level: OdmGlassLevel.subtle,
        borderRadius: OdmShapes.lg,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title, style: text.titleSmall),
            const SizedBox(height: 4),
            Text(
              body,
              style: text.bodySmall?.copyWith(
                color: isDark
                    ? OdmColors.darkTextSecondary
                    : OdmColors.lightTextSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SwitchCard extends StatelessWidget {
  const _SwitchCard({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: OdmGlassSurface(
        level: OdmGlassLevel.subtle,
        borderRadius: OdmShapes.lg,
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: text.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: text.labelSmall?.copyWith(
                      color: isDark
                          ? OdmColors.darkTextSecondary
                          : OdmColors.lightTextSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Switch.adaptive(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

class _VideoEngineCard extends StatefulWidget {
  const _VideoEngineCard();

  @override
  State<_VideoEngineCard> createState() => _VideoEngineCardState();
}

class _VideoEngineCardState extends State<_VideoEngineCard> {
  final VideoEngine _engine = VideoEngine.instance;
  String? _message;
  bool _failed = false;

  Future<void> _update() async {
    setState(() {
      _message = null;
      _failed = false;
    });
    try {
      final version = await _engine.update();
      if (!mounted) return;
      final s = context.s;
      final upToDate = _engine.lastUpdateStatus == 'ALREADY_UP_TO_DATE';
      final suffix = version == null || version.isEmpty ? '' : ' ($version)';
      setState(() {
        _failed = false;
        _message =
            '${s.t(upToDate ? 'video_update_up_to_date' : 'video_update_done')}$suffix';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _message = '${context.s.t('video_update_failed')}: ${describeError(e)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final s = context.s;
    final isDark = context.isDark;
    final secondary =
        isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary;
    return ListenableBuilder(
      listenable: _engine,
      builder: (context, _) {
        final state = _engine.helperState;
        final (String label, Color color) = switch (state) {
          VideoHelperState.ready => (s.t('video_engine_ready'), OdmColors.success),
          VideoHelperState.loading => (
              s.t('video_engine_loading'),
              OdmColors.warning,
            ),
          VideoHelperState.missing => (
              s.t('video_engine_missing'),
              OdmColors.error,
            ),
          VideoHelperState.error => (
              s.t('video_engine_error'),
              OdmColors.error,
            ),
        };
        return OdmGlassSurface(
          level: OdmGlassLevel.regular,
          borderRadius: OdmShapes.lg,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    Icons.movie_filter_rounded,
                    size: 20,
                    color: OdmColors.accentBlue,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(s.t('video_engine_section'), style: text.titleSmall),
                  ),
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: text.labelSmall?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                s.t('video_update_note'),
                style: text.labelSmall?.copyWith(color: secondary),
              ),
              if (_engine.engineVersion != null) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  '${s.t('video_engine_version')}: ${_engine.engineVersion}',
                  style: text.labelSmall?.copyWith(color: secondary),
                ),
              ],
              if (state == VideoHelperState.error &&
                  _engine.helperError != null) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  _engine.helperError!,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelSmall?.copyWith(color: OdmColors.error),
                ),
              ],
              const SizedBox(height: 10),
              if (_engine.isAndroid)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed:
                        _engine.updating || state != VideoHelperState.ready
                            ? null
                            : _update,
                    icon: _engine.updating
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.system_update_rounded, size: 18),
                    label: Text(
                      _engine.updating
                          ? s.t('video_updating')
                          : s.t('video_update'),
                    ),
                  ),
                )
              else
                Text(
                  s.t('video_engine_desktop_note'),
                  style: text.labelSmall?.copyWith(color: secondary),
                ),
              if (_message != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  _message!,
                  style: text.labelSmall?.copyWith(
                    color: _failed ? OdmColors.error : OdmColors.success,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _LanguageCard extends StatelessWidget {
  const _LanguageCard({required this.settings});

  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final current =
        languageByCode(settings.config.language) ?? kOdmLanguages.first;
    final surface = isDark ? Colors.white : Colors.black;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: OdmGlassSurface(
        level: OdmGlassLevel.subtle,
        borderRadius: OdmShapes.lg,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(context.s.t('language'), style: text.titleSmall),
            const SizedBox(height: 4),
            Text(
              context.s.t('lang_count', <Object?>[kOdmLanguages.length]),
              style: text.labelSmall,
            ),
            const SizedBox(height: 10),
            GestureDetector(
              key: const ValueKey('language-card'),
              behavior: HitTestBehavior.opaque,
              onTap: () => _showLanguageSheet(context),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                decoration: BoxDecoration(
                  color: surface.withValues(alpha: isDark ? 0.06 : 0.04),
                  borderRadius: OdmShapes.md,
                  border: Border.all(
                    color: surface.withValues(alpha: 0.12),
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.translate_rounded,
                      size: 18,
                      color: OdmColors.accentText(isDark),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(current.nativeName, style: text.bodyMedium),
                    ),
                    Text(current.englishName, style: text.labelSmall),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.expand_more_rounded,
                      size: 20,
                      color: isDark
                          ? OdmColors.darkTextSecondary
                          : OdmColors.lightTextSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showLanguageSheet(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: OdmGlass.scrimFor(Theme.of(context).brightness),
      builder: (_) => _LanguageSheet(
        selected: settings.config.language,
        onPick: (code) =>
            settings.update(<String, Object?>{'language': code}),
      ),
    );
  }
}

class _LanguageSheet extends StatefulWidget {
  const _LanguageSheet({required this.selected, required this.onPick});

  final String selected;
  final Future<void> Function(String code) onPick;

  @override
  State<_LanguageSheet> createState() => _LanguageSheetState();
}

class _LanguageSheetState extends State<_LanguageSheet> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<OdmLanguage> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return kOdmLanguages;
    return kOdmLanguages
        .where((language) =>
            language.nativeName.toLowerCase().contains(q) ||
            language.englishName.toLowerCase().contains(q) ||
            language.code.toLowerCase().contains(q))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final surface = isDark ? Colors.white : Colors.black;
    final results = _filtered;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.78,
      child: OdmGlassSurface(
        level: OdmGlassLevel.strong,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: surface.withValues(alpha: isDark ? 0.35 : 0.18),
                  borderRadius: OdmShapes.pill,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              context.s.t('lang_pick'),
              style: text.headlineSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('lang-search'),
              controller: _search,
              onChanged: (v) => setState(() => _query = v),
              style: text.bodyMedium?.copyWith(
                color: isDark ? Colors.white : OdmColors.lightTextPrimary,
              ),
              decoration: InputDecoration(
                hintText: context.s.t('lang_search'),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  size: 20,
                  color: OdmColors.accentText(isDark),
                ),
                filled: true,
                fillColor: surface.withValues(alpha: isDark ? 0.06 : 0.04),
                border: OutlineInputBorder(
                  borderRadius: OdmShapes.md,
                  borderSide: BorderSide(color: surface.withValues(alpha: 0.14)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: OdmShapes.md,
                  borderSide: BorderSide(color: surface.withValues(alpha: 0.14)),
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: results.isEmpty
                  ? Center(
                      child: Text(
                        context.s.t('lang_no_results'),
                        style: text.bodySmall,
                      ),
                    )
                  : ListView.builder(
                      itemCount: results.length,
                      itemBuilder: (context, index) {
                        final language = results[index];
                        final selected = language.code == widget.selected;
                        return Material(
                          type: MaterialType.transparency,
                          child: ListTile(
                            key: ValueKey('lang-${language.code}'),
                            dense: true,
                            onTap: () async {
                              await widget.onPick(language.code);
                              if (context.mounted) {
                                Navigator.of(context).pop();
                              }
                            },
                            leading: Icon(
                              language.rtl
                                  ? Icons.format_textdirection_r_to_l
                                  : Icons.format_textdirection_l_to_r,
                              size: 18,
                              color: OdmColors.accentText(isDark),
                            ),
                            title: Text(language.nativeName),
                            subtitle: Text(language.englishName),
                            trailing: selected
                                ? Icon(
                                    Icons.check_rounded,
                                    color: OdmColors.accentText(isDark),
                                  )
                                : null,
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.title,
    required this.options,
    required this.selected,
    required this.onChanged,
  });

  final String title;
  final List<({String value, String label})> options;
  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: OdmGlassSurface(
        level: OdmGlassLevel.subtle,
        borderRadius: OdmShapes.lg,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title, style: text.titleSmall),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final o in options)
                  _ChoiceChip(
                    label: o.label,
                    selected: o.value == selected,
                    onTap: () => onChanged(o.value),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ChoiceChip extends StatelessWidget {
  const _ChoiceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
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
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: OdmShapes.pill,
          gradient: selected
              ? LinearGradient(colors: OdmColors.accentGradient)
              : null,
          color: selected
              ? null
              : surface.withValues(alpha: isDark ? 0.07 : 0.05),
          border: Border.all(
            color: selected
                ? Colors.transparent
                : surface.withValues(alpha: isDark ? 0.12 : 0.10),
          ),
        ),
        child: Text(
          label,
          style: text.labelSmall?.copyWith(
            color: selected
                ? Colors.white
                : (isDark
                    ? OdmColors.darkTextSecondary
                    : OdmColors.lightTextSecondary),
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// Accent colour picker: six gradient swatches. Picking one persists
/// `accent_color`; the app shell applies it via `OdmColors.applyAccent`.
/// «خلفية التطبيق» — 3 built-in backdrops (aurora / waves / stars) plus
/// the user's own picture (picked natively and copied into app storage).
class _WallpaperCard extends StatefulWidget {
  const _WallpaperCard({required this.settings});
  final AppSettings settings;

  @override
  State<_WallpaperCard> createState() => _WallpaperCardState();
}

class _WallpaperCardState extends State<_WallpaperCard> {
  static const List<({String id, String labelKey})> _options =
      <({String id, String labelKey})>[
    (id: 'aurora', labelKey: 'wp_aurora'),
    (id: 'waves', labelKey: 'wp_waves'),
    (id: 'stars', labelKey: 'wp_stars'),
    (id: 'image', labelKey: 'wp_image'),
  ];

  bool _picking = false;
  String? _error;

  Future<void> _pickImage() async {
    if (_picking) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final path = await OdmStorage.pickWallpaper();
      if (!mounted) return;
      if (path != null && path.isNotEmpty) {
        await widget.settings.update(<String, Object?>{
          'wallpaper': 'image',
          'wallpaper_path': path,
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = context.s.t('wp_pick_failed'));
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _select(String id) {
    if (id == 'image') {
      _pickImage();
      return;
    }
    widget.settings
        .update(<String, Object?>{'wallpaper': id}).catchError((_) {});
  }

  Widget _preview(BuildContext context, String id, String? imagePath) {
    switch (id) {
      case 'waves':
        return const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[
                Color(0xFF0B1220),
                Color(0xFF1D4ED8),
                Color(0xFF0F172A),
                Color(0xFF0E7490),
                Color(0xFF0B1220),
              ],
              stops: <double>[0.0, 0.25, 0.5, 0.75, 1.0],
            ),
          ),
        );
      case 'stars':
        const dots = <(double, double, double)>[
          (0.18, 0.25, 2.4),
          (0.42, 0.18, 1.8),
          (0.68, 0.32, 2.2),
          (0.30, 0.65, 1.6),
          (0.58, 0.72, 2.5),
          (0.82, 0.55, 1.7),
        ];
        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[Color(0xFF060B18), Color(0xFF14213D)],
                ),
              ),
            ),
            for (final d in dots)
              Align(
                alignment: Alignment(d.$1 * 2 - 1, d.$2 * 2 - 1),
                child: Container(
                  width: d.$3,
                  height: d.$3,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        );
      case 'image':
        File? file;
        if (imagePath != null && imagePath.isNotEmpty) {
          final f = File(imagePath);
          try {
            if (f.existsSync()) file = f;
          } catch (_) {}
        }
        if (file != null) {
          return Image.file(
            file,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const _ImagePlaceholder(),
          );
        }
        return const _ImagePlaceholder();
      default:
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[
                OdmColors.accentBlue,
                OdmColors.accentViolet,
                OdmColors.accentCyan,
              ],
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final strings = context.s;
    final cfg = widget.settings.config;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: OdmGlassSurface(
        level: OdmGlassLevel.subtle,
        borderRadius: OdmShapes.lg,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(strings.t('wallpaper_title'), style: text.titleSmall),
            const SizedBox(height: 4),
            Text(strings.t('wallpaper_sub'), style: text.labelSmall),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final tileWidth = (constraints.maxWidth - 8) / 2;
                return Wrap(
                  spacing: 8,
                  runSpacing: 10,
                  children: <Widget>[
                    for (final o in _options)
                      SizedBox(
                        width: tileWidth,
                        child: _WallpaperTile(
                          label: strings.t(o.labelKey),
                          showCamera: o.id == 'image',
                          selected: cfg.wallpaper == o.id,
                          busy: o.id == 'image' && _picking,
                          onTap: () => _select(o.id),
                          preview: _preview(
                            context,
                            o.id,
                            cfg.wallpaperPath,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
            if (cfg.wallpaper == 'image') ...<Widget>[
              const SizedBox(height: 8),
              Text(strings.t('wp_image_note'), style: text.labelSmall),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: text.labelSmall?.copyWith(color: OdmColors.error),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFF334155), Color(0xFF0F172A)],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.add_photo_alternate_outlined,
          color: Colors.white70,
          size: 26,
        ),
      ),
    );
  }
}

class _WallpaperTile extends StatelessWidget {
  const _WallpaperTile({
    required this.label,
    required this.preview,
    required this.selected,
    required this.busy,
    required this.showCamera,
    required this.onTap,
  });

  final String label;
  final Widget preview;
  final bool selected;
  final bool busy;
  final bool showCamera;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final border = selected
        ? OdmColors.accentBlue
        : (isDark ? Colors.white : Colors.black).withValues(alpha: 0.16);
    return GestureDetector(
      onTap: busy ? null : onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          AnimatedContainer(
            duration: OdmMotion.fast,
            height: 76,
            decoration: BoxDecoration(
              borderRadius: OdmShapes.md,
              border: Border.all(color: border, width: selected ? 2 : 1),
              boxShadow: selected
                  ? <BoxShadow>[
                      BoxShadow(
                        color: OdmColors.accentBlue.withValues(alpha: 0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 3),
                      ),
                    ]
                  : null,
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                preview,
                if (busy)
                  ColoredBox(
                    color: Colors.black.withValues(alpha: 0.35),
                    child: const Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor:
                              AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      ),
                    ),
                  ),
                if (selected)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: OdmColors.accentBlue,
                      ),
                      child: const Icon(
                        Icons.check_rounded,
                        size: 15,
                        color: Colors.white,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 5),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (showCamera) ...<Widget>[
                Icon(
                  Icons.photo_camera_outlined,
                  size: 13,
                  color: selected ? OdmColors.accentText(isDark) : null,
                ),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelMedium?.copyWith(
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected ? OdmColors.accentText(isDark) : null,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AccentCard extends StatelessWidget {
  const _AccentCard({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final strings = context.s;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: OdmGlassSurface(
        level: OdmGlassLevel.subtle,
        borderRadius: OdmShapes.lg,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(strings.t('accent_title'), style: text.titleSmall),
            const SizedBox(height: 12),
            Wrap(
              spacing: 14,
              runSpacing: 10,
              children: <Widget>[
                for (final preset in OdmColors.accentPresets)
                  _AccentSwatch(
                    preset: preset,
                    label: strings.t(preset.labelKey),
                    selected: settings.config.accentColor == preset.id,
                    onTap: () => settings.update(
                      <String, Object?>{'accent_color': preset.id},
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.preset,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final OdmAccentPreset preset;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(colors: preset.gradient),
              border: Border.all(
                color: selected ? Colors.white : Colors.transparent,
                width: 3,
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: preset.primary.withValues(alpha: 0.45),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: selected
                ? const Icon(Icons.check_rounded, color: Colors.white, size: 22)
                : null,
          ),
          const SizedBox(height: 5),
          Text(
            label,
            style: text.labelSmall?.copyWith(
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ConnectionPresetCard extends StatelessWidget {
  const _ConnectionPresetCard({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    return _ChoiceCard(
      title: context.s.t('set_default_conns'),
      options: <({String value, String label})>[
        (value: '4', label: '4'),
        (value: '8', label: '8'),
        (value: '16', label: '16'),
        (value: '32', label: '32'),
      ],
      selected: '${settings.config.defaultMaxConnections}',
      onChanged: (v) => settings.update(
        <String, Object?>{'default_max_connections': int.parse(v)},
      ),
    );
  }
}

class _SpeedLimitCard extends StatefulWidget {
  const _SpeedLimitCard({required this.settings});
  final AppSettings settings;

  @override
  State<_SpeedLimitCard> createState() => _SpeedLimitCardState();
}

class _SpeedLimitCardState extends State<_SpeedLimitCard> {
  AppSettings get settings => widget.settings;

  late final TextEditingController _controller =
      TextEditingController(text: _initial());

  String _initial() {
    final limit = settings.config.defaultSpeedLimitBps;
    if (limit == null || limit <= 0) return '';
    return (limit / 1024).toStringAsFixed(0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _apply(String raw) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      await widget.settings.update(<String, Object?>{'default_speed_limit': null});
      return;
    }
    final kb = int.tryParse(trimmed);
    if (kb == null || kb <= 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.s.t('set_speed_invalid')),
            behavior: SnackBarBehavior.floating,
            backgroundColor: OdmColors.error,
          ),
        );
      }
      return;
    }
    await widget.settings
        .update(<String, Object?>{'default_speed_limit': kb * 1024});
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: OdmGlassSurface(
        level: OdmGlassLevel.subtle,
        borderRadius: OdmShapes.lg,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(context.s.t('set_speed_limit'), style: text.titleSmall),
            const SizedBox(height: 4),
            Text(
              context.s.t('set_speed_limit_sub'),
              style: text.labelSmall?.copyWith(
                color: isDark
                    ? OdmColors.darkTextSecondary
                    : OdmColors.lightTextSecondary,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _controller,
              keyboardType: TextInputType.number,
              style: text.bodyMedium,
              onSubmitted: _apply,
              decoration: InputDecoration(
                hintText: context.s.t('set_speed_hint'),
                prefixIcon: Icon(Icons.speed_rounded),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton(
                onPressed: () => _apply(_controller.text),
                child: Text(context.s.t('apply')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProxyCard extends StatefulWidget {
  const _ProxyCard({required this.settings});
  final AppSettings settings;

  @override
  State<_ProxyCard> createState() => _ProxyCardState();
}

class _ProxyCardState extends State<_ProxyCard> {
  AppSettings get settings => widget.settings;

  late final TextEditingController _controller =
      TextEditingController(text: settings.config.proxyUrl ?? '');
  late String _mode = _modeOf(settings.config.proxyUrl);

  static String _modeOf(String? url) {
    final u = url?.toLowerCase() ?? '';
    if (u.startsWith('socks5://')) return 'socks5';
    if (u.startsWith('socks4://')) return 'socks4';
    if (u.startsWith('https://') || u.startsWith('http://')) return 'http';
    return 'none';
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool _busy = false;

  String? _candidateUrl(String mode) {
    final raw = _controller.text.trim();
    if (raw.isEmpty || mode == 'none') return null;
    if (mode == 'http') return _withScheme(raw, 'http://');
    if (mode == 'socks5') return _withScheme(raw, 'socks5://');
    if (mode == 'socks4') return _withScheme(raw, 'socks4://');
    return null;
  }

  /// Short Arabic reason for a failed proxy test (the raw reqwest error is
  /// long, English and bidi-garbled inside an Arabic sentence).
  String _proxyReason(OdmStrings strings, Object e) {
    final msg = describeError(e).toLowerCase();
    if (msg.contains('refused')) return strings.t('proxy_reason_refused');
    if (msg.contains('timed out') || msg.contains('timeout')) {
      return strings.t('proxy_reason_timeout');
    }
    if (msg.contains('dns') ||
        msg.contains('lookup') ||
        msg.contains('resolve') ||
        msg.contains('name or service not known')) {
      return strings.t('proxy_reason_dns');
    }
    return strings.t('proxy_reason_generic');
  }

  void _snack(String message, {required bool isError}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        backgroundColor: isError ? OdmColors.error : OdmColors.success,
      ),
    );
  }

  Future<void> _test() async {
    final url = _candidateUrl(_mode);
    final strings = context.s;
    if (url == null) {
      _snack(strings.t('set_proxy_removed'), isError: false);
      return;
    }
    setState(() => _busy = true);
    try {
      final status = await widget.settings.testProxy(url);
      _snack(strings.t('set_proxy_ok', <Object?>[status]), isError: false);
    } catch (e) {
      _snack(
        strings.t('set_proxy_unreachable', <Object?>[_proxyReason(strings, e)]),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(String mode) async {
    final strings = context.s;
    final url = _candidateUrl(mode);
    setState(() => _busy = true);
    try {
      // Refuse to save a proxy that does not answer: a dead proxy would
      // otherwise break every later probe/download with a cryptic error.
      if (url != null) {
        try {
          await widget.settings.testProxy(url);
        } catch (e) {
          _snack(
            strings.t('set_proxy_unreachable', <Object?>[_proxyReason(strings, e)]),
            isError: true,
          );
          return;
        }
      }
      await widget.settings.update(<String, Object?>{'proxy_url': url});
      _snack(
        url == null ? strings.t('set_proxy_removed') : strings.t('set_proxy_saved'),
        isError: false,
      );
    } catch (e) {
      _snack(
        strings.t('set_proxy_failed', <Object?>[describeError(e)]),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _withScheme(String raw, String scheme) {
    if (raw.contains('://')) return raw;
    return '$scheme$raw';
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    return OdmGlassSurface(
      level: OdmGlassLevel.subtle,
      borderRadius: OdmShapes.lg,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(context.s.t('set_proxy_type'), style: text.titleSmall),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final entry in <({String value, String label})>[
                (value: 'none', label: context.s.t('none')),
                (value: 'http', label: 'HTTP'),
                (value: 'socks5', label: 'SOCKS5'),
                (value: 'socks4', label: 'SOCKS4'),
              ])
                _ChoiceChip(
                  label: entry.label,
                  selected: _mode == entry.value,
                  onTap: () => setState(() => _mode = entry.value),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            style: text.bodyMedium,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              hintText: context.s.t('set_proxy_hint'),
              prefixIcon: Icon(Icons.vpn_lock_rounded),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: _busy ? null : _test,
                icon: const Icon(Icons.network_check_rounded, size: 18),
                label: Text(context.s.t('set_proxy_test')),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _busy ? null : () => _save(_mode),
                child: Text(context.s.t('set_proxy_save')),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            context.s.t('set_proxy_note'),
            style: text.labelSmall?.copyWith(
              color: isDark
                  ? OdmColors.darkTextSecondary
                  : OdmColors.lightTextSecondary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            context.s.t('proxy_local_note'),
            style: text.labelSmall?.copyWith(
              color: isDark
                  ? OdmColors.darkTextSecondary
                  : OdmColors.lightTextSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ExcludedSitesCard extends StatefulWidget {
  const _ExcludedSitesCard({required this.settings});
  final AppSettings settings;

  @override
  State<_ExcludedSitesCard> createState() => _ExcludedSitesCardState();
}

class _ExcludedSitesCardState extends State<_ExcludedSitesCard> {
  AppSettings get settings => widget.settings;

  final TextEditingController _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final site = _input.text.trim().toLowerCase();
    if (site.isEmpty) return;
    final sites = <String>[...settings.config.excludedSites];
    if (!sites.contains(site)) {
      sites.add(site);
      await widget.settings.update(<String, Object?>{'excluded_sites': sites});
    }
    _input.clear();
  }

  Future<void> _remove(String site) async {
    final sites = <String>[...settings.config.excludedSites]..remove(site);
    await widget.settings.update(<String, Object?>{'excluded_sites': sites});
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final sites = settings.config.excludedSites;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: OdmGlassSurface(
        level: OdmGlassLevel.subtle,
        borderRadius: OdmShapes.lg,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(context.s.t('set_excluded_title'), style: text.titleSmall),
            const SizedBox(height: 4),
            Text(
              context.s.t('set_excluded_sub'),
              style: text.labelSmall?.copyWith(
                color: isDark
                    ? OdmColors.darkTextSecondary
                    : OdmColors.lightTextSecondary,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _input,
                    style: text.bodyMedium,
                    onSubmitted: (_) => _add(),
                    decoration: const InputDecoration(
                      hintText: 'example.com',
                      prefixIcon: Icon(Icons.add_link_rounded),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(onPressed: _add, child: Text(context.s.t('add'))),
              ],
            ),
            if (sites.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final site in sites)
                    InputChip(
                      label: Text(site),
                      onDeleted: () => _remove(site),
                      deleteIcon: const Icon(Icons.close_rounded, size: 16),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FolderCard extends StatelessWidget {
  const _FolderCard();

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return ValueListenableBuilder<OdmStorageInfo?>(
      valueListenable: OdmStorage.info,
      builder: (context, info, _) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: OdmGlassSurface(
          level: OdmGlassLevel.subtle,
          borderRadius: OdmShapes.lg,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(context.s.t('set_folder'), style: text.titleSmall),
              const SizedBox(height: 4),
              Text(
                info?.downloadDir ?? '…',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(
                  color: OdmColors.accentText(context.isDark),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => DownloadLocationSheet.show(context),
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: Text(context.s.t('set_change_folder')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        await OdmStorage.resetFolder();
                        await OdmStorage.refresh();
                      },
                      icon: const Icon(Icons.settings_backup_restore_rounded,
                          size: 18),
                      label: Text(context.s.t('set_reset_folder')),
                    ),
                  ),
                ],
              ),
              if (info != null && info.usingFallback && !info.hasAccess) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  context.s.t('set_folder_fallback_note'),
                  style: text.labelSmall?.copyWith(color: OdmColors.warning),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}