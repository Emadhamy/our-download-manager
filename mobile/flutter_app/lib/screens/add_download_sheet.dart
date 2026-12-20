// The "add a download" bottom sheet.
//
// Phase 9.2 additions:
//  * scrollable + height-capped body (fixes the "BOTTOM OVERFLOWED" when the
//    keyboard is open), and
//  * live link probe: when the URL field loses focus we `bridgeProbe` it and
//    show size / type / resume-support / protocol, so the user "sees" the app
//    read the link before committing.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/dto.dart';
import '../data/app_settings.dart';
import '../data/debrid.dart';
import '../data/downloads_controller.dart';
import '../l10n/odm_strings.dart';
import '../theme/theme.dart';
import '../utils/errors.dart';
import '../utils/format.dart';
import '../utils/url.dart';
import 'download_location_sheet.dart';

class AddDownloadSheet extends StatefulWidget {
  const AddDownloadSheet({
    super.key,
    required this.controller,
    this.initialUrl,
    this.fromShare = false,
  });

  final DownloadsController controller;

  /// Pre-fill the URL field (used by the recommendations screen).
  final String? initialUrl;

  /// Opened from Android's share sheet → show the «shared from another app»
  /// banner so the user knows this sheet is for the link they just shared.
  final bool fromShare;

  static Future<void> show(
    BuildContext context,
    DownloadsController controller, {
    String? initialUrl,
    bool fromShare = false,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: OdmGlass.scrimFor(Theme.of(context).brightness),
      builder: (_) => AddDownloadSheet(
        controller: controller,
        initialUrl: initialUrl,
        fromShare: fromShare,
      ),
    );
  }

  @override
  State<AddDownloadSheet> createState() => _AddDownloadSheetState();
}

class _AddDownloadSheetState extends State<AddDownloadSheet> {
  final TextEditingController _url = TextEditingController();
  final TextEditingController _name = TextEditingController();
  final FocusNode _urlFocus = FocusNode();

  int _connections = 8;
  String _category = 'general';
  bool _organize = true;
  bool _busy = false;

  // Advanced options (collapsed by default).
  bool _advancedOpen = false;
  int? _speedLimitBps; // null = Settings default, 0 = unlimited, >0 = B/s
  final TextEditingController _checksum = TextEditingController();
  String _checksumAlgo = 'sha256';
  String? _checksumError;
  bool _debridEnabled = false;
  String _debridService = 'realdebrid';
  final TextEditingController _debridKey = TextEditingController();
  bool _resolvingDebrid = false;

  static const List<int?> _speedPresets = <int?>[
    null,
    0,
    256 * 1024,
    512 * 1024,
    1024 * 1024,
    2 * 1024 * 1024,
    5 * 1024 * 1024,
    10 * 1024 * 1024,
  ];

  static const List<String> _checksumAlgorithmIds = <String>[
    'sha256',
    'sha1',
    'md5',
    'crc32',
  ];

  static String _checksumLabel(String id) => switch (id) {
        'sha256' => 'SHA-256',
        'sha1' => 'SHA-1',
        'md5' => 'MD5',
        'crc32' => 'CRC-32',
        _ => id.toUpperCase(),
      };

  static int _checksumHexLength(String id) => switch (id) {
        'md5' => 32,
        'sha1' => 40,
        'sha256' => 64,
        'crc32' => 8,
        _ => 64,
      };

  static String _speedLabel(int? bps, OdmStrings s) {
    if (bps == null) return s.t('adv_speed_default');
    if (bps == 0) return s.t('adv_speed_unlimited');
    final kb = bps ~/ 1024;
    return kb >= 1024 && kb % 1024 == 0
        ? '${kb ~/ 1024} MB/s'
        : '$kb KB/s';
  }

  // Probe state.
  bool _probing = false;
  BridgeProbeInfo? _probeInfo;
  String? _probeError;
  String? _lastProbedUrl;
  int _probeSeq = 0;
  Timer? _probeDebounce;

  @override
  void initState() {
    super.initState();
    final presets = widget.controller.connectionPresets;
    // Default connections + auto-organize follow the settings pages.
    final cfg = AppSettings.instance.config;
    if (presets.contains(cfg.defaultMaxConnections)) {
      _connections = cfg.defaultMaxConnections;
    } else if (presets.contains(8)) {
      _connections = 8;
    } else if (presets.isNotEmpty) {
      _connections = presets.first;
    }
    _organize = cfg.organizeByCategory;
    if (widget.initialUrl != null && widget.initialUrl!.isNotEmpty) {
      _url.text = widget.initialUrl!;
      // Probe right away so the user sees the link's details before pressing
      // "نزّل الآن" (the sheet was opened from a recommendation).
      _tryProbe();
    }
    // Also probe when the URL field loses focus (covers IME "done").
    _urlFocus.addListener(() {
      if (!_urlFocus.hasFocus) _tryProbe();
    });
  }

  @override
  void dispose() {
    _probeDebounce?.cancel();
    _url.dispose();
    _name.dispose();
    _checksum.dispose();
    _debridKey.dispose();
    _urlFocus.dispose();
    super.dispose();
  }

  /// Called on every URL edit: waits until typing/pasting settles, then
  /// probes automatically so the user sees the link's details *before*
  /// pressing "نزّل الآن".
  void _onUrlChanged(String _) {
    _probeDebounce?.cancel();
    _probeDebounce = Timer(const Duration(milliseconds: 600), _tryProbe);
  }

  Future<void> _tryProbe({bool force = false}) async {
    _probeDebounce?.cancel();
    final raw = _url.text;
    final url = normalizeUrlInput(raw);
    if (url.isEmpty) {
      if (mounted) {
        setState(() {
          _probing = false;
          _probeInfo = null;
          _probeError = null;
          _lastProbedUrl = null;
        });
      }
      return;
    }
    if (url == _lastProbedUrl && !force) return;
    _lastProbedUrl = url;
    final seq = ++_probeSeq;
    setState(() {
      _probing = true;
      _probeError = null;
      _probeInfo = null;
    });
    if (!isUsableDownloadUrl(url)) {
      setState(() {
        _probing = false;
        _probeError = context.s.t('probe_url_incomplete');
      });
      return;
    }
    try {
      final info = await widget.controller.probeUrl(url);
      if (mounted && seq == _probeSeq) {
        setState(() {
          _probeInfo = info;
          _probing = false;
        });
      }
    } catch (e) {
      if (mounted && seq == _probeSeq) {
        setState(() {
          _probeError = describeError(e);
          _probing = false;
        });
      }
    }
  }

  /// Parse + validate the optional checksum field. Accepts either the bare
  /// hex digest or a pasted `algo:hex` string (which switches the algorithm).
  /// Returns the normalized `ALGO:HEX`, or `null` when the field is empty;
  /// an invalid value sets [_checksumError] and returns an empty string.
  String? _resolveChecksum() {
    final raw = _checksum.text.trim();
    if (raw.isEmpty) {
      if (_checksumError != null) {
        setState(() => _checksumError = null);
      }
      return null;
    }
    var algo = _checksumAlgo;
    var hex = raw;
    final colon = raw.indexOf(':');
    if (colon > 0) {
      final prefix = raw
          .substring(0, colon)
          .trim()
          .toLowerCase()
          .replaceAll('-', '');
      final mapped = prefix == 'sha2' ? 'sha256' : prefix;
      if (_checksumAlgorithmIds.contains(mapped)) {
        algo = mapped;
        hex = raw.substring(colon + 1).trim();
      }
    }
    if (hex.toLowerCase().startsWith('0x')) hex = hex.substring(2);
    final expectedLen = _checksumHexLength(algo);
    final ok = hex.length == expectedLen &&
        RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex);
    if (!ok) {
      setState(() {
        _advancedOpen = true;
        _checksumAlgo = algo;
        _checksumError = context.s.t(
          'adv_checksum_invalid',
          <Object?>[_checksumLabel(algo), expectedLen],
        );
      });
      return '';
    }
    if (algo != _checksumAlgo || _checksumError != null) {
      setState(() {
        _checksumAlgo = algo;
        _checksumError = null;
      });
    }
    return '$algo:${hex.toLowerCase()}';
  }

  Future<void> _start() async {
    _probeDebounce?.cancel();
    final url = normalizeUrlInput(_url.text);
    if (url.isEmpty) {
      _toast(context.s.t('enter_url_first'), isError: true);
      return;
    }
    if (!isUsableDownloadUrl(url)) {
      _toast(
        context.s.t('url_invalid'),
        isError: true,
      );
      return;
    }
    if (_isVideoSite(url)) {
      _toast(
        context.s.t('video_site_soon'),
        isError: false,
      );
      return;
    }
    final checksum = _resolveChecksum();
    if (checksum != null && checksum.isEmpty) return; // validation failed
    if (_debridEnabled && _debridKey.text.trim().isEmpty) {
      setState(() => _advancedOpen = true);
      _toast(context.s.t('adv_debrid_key_required'), isError: true);
      return;
    }
    setState(() {
      _busy = true;
      _resolvingDebrid = _debridEnabled;
    });
    var debridResolved = false;
    try {
      var targetUrl = url;
      var resolvedName = '';
      if (_debridEnabled) {
        final resolved = await widget.controller.resolveDebrid(
          service: _debridService,
          apiKey: _debridKey.text.trim(),
          url: url,
        );
        targetUrl = normalizeUrlInput(resolved.url);
        resolvedName = resolved.filename?.trim() ?? '';
        if (!isUsableDownloadUrl(targetUrl)) {
          throw const FormatException('debrid returned an unusable link');
        }
        debridResolved = true;
      }
      if (mounted) setState(() => _resolvingDebrid = false);
      final typedName = _name.text.trim();
      await widget.controller.start(
        url: targetUrl,
        filename: typedName.isNotEmpty ? typedName : resolvedName,
        connections: _connections,
        category: _category,
        organize: _organize,
        speedLimitBps: _speedLimitBps,
        checksum: checksum,
      );
      if (mounted) Navigator.of(context).pop();
      _toast(context.s.t('started'));
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _resolvingDebrid = false;
        });
        if (_debridEnabled && !debridResolved) {
          _toast(
            context.s.t('adv_debrid_failed', <Object?>[describeError(e)]),
            isError: true,
          );
        } else {
          _toast(
            context.s.t('start_failed', <Object?>[describeError(e)]),
            isError: true,
          );
        }
      }
    }
  }

  void _toast(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        backgroundColor: isError ? OdmColors.error : OdmColors.success,
      ),
    );
  }

  static bool _isVideoSite(String url) {
    final u = url.toLowerCase();
    return u.contains('youtube.com') ||
        u.contains('youtu.be') ||
        u.contains('youtube-nocookie.com') ||
        u.contains('dailymotion.com') ||
        u.contains('vimeo.com');
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final presets = widget.controller.connectionPresets;
    final categories = widget.controller.categories;
    final insets = MediaQuery.of(context).viewInsets;

    return Padding(
      padding: EdgeInsets.only(bottom: insets.bottom),
      child: ConstrainedBox(
        // Never taller than the space left above the keyboard.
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
                      color: (context.isDark ? Colors.white : Colors.black).withValues(alpha: isDark ? 0.35 : 0.18),
                      borderRadius: OdmShapes.pill,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(context.s.t('new_download'),
                    style: text.headlineSmall, textAlign: TextAlign.center),
                if (widget.fromShare) ...<Widget>[
                  const SizedBox(height: 10),
                  OdmGlassSurface(
                    level: OdmGlassLevel.subtle,
                    borderRadius: OdmShapes.md,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.share_rounded,
                          size: 16,
                          color: OdmColors.accentText(isDark),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            context.s.t('share_from_app'),
                            style: text.labelMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                _Field(
                  controller: _url,
                  focusNode: _urlFocus,
                  hint: 'https://example.com/file.zip',
                  label: context.s.t('url_label'),
                  icon: Icons.link_rounded,
                  keyboardType: TextInputType.url,
                  onChanged: _onUrlChanged,
                  onSubmitted: (_) => _tryProbe(force: true),
                  suffix: IconButton(
                    tooltip: context.s.t('probe_title'),
                    onPressed: _probing ? null : () => _tryProbe(force: true),
                    icon: _probing
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                OdmColors.accentText(context.isDark),
                              ),
                            ),
                          )
                        : Icon(
                            Icons.travel_explore_rounded,
                            size: 21,
                            color: OdmColors.accentText(context.isDark),
                          ),
                  ),
                ),
                _ProbeSection(
                  probing: _probing,
                  info: _probeInfo,
                  error: _probeError,
                  text: text,
                ),
                const SizedBox(height: 12),
                const DownloadLocationPill(),
                const SizedBox(height: 12),
                _Field(
                  controller: _name,
                  hint: context.s.t('name_hint'),
                  label: context.s.t('name_label'),
                  icon: Icons.label_outline_rounded,
                ),
                const SizedBox(height: 16),
                Text(context.s.t('connections_label'), style: text.labelLarge),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    for (final n in presets)
                      Expanded(
                        child: _PresetChip(
                          label: '$n',
                          active: n == _connections,
                          onTap: () => setState(() => _connections = n),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(context.s.t('category_label'), style: text.labelLarge),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final c in categories)
                      _CategoryChip(
                        label: _categoryLabel(context.s, c),
                        active: c == _category,
                        onTap: () => setState(() => _category = c),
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
                            context.s.t('organize_title'),
                            style: text.labelLarge,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            context.s.t('organize_sub'),
                            style: text.labelSmall,
                          ),
                        ],
                      ),
                    ),
                    Switch.adaptive(
                      value: _organize,
                      activeTrackColor: OdmColors.accentBlue,
                      onChanged: (v) => setState(() => _organize = v),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                GestureDetector(
                  key: const ValueKey('adv-toggle'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _advancedOpen = !_advancedOpen),
                  child: OdmGlassSurface(
                    level: OdmGlassLevel.subtle,
                    borderRadius: OdmShapes.md,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.tune_rounded,
                          size: 18,
                          color: OdmColors.accentText(isDark),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            context.s.t('adv_title'),
                            style: text.labelLarge,
                          ),
                        ),
                        Icon(
                          _advancedOpen
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 22,
                          color: isDark
                              ? OdmColors.darkTextSecondary
                              : OdmColors.lightTextSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_advancedOpen) ...<Widget>[
                  const SizedBox(height: 14),
                  // ---- speed limit ----
                  Text(context.s.t('adv_speed'), style: text.labelLarge),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      for (final p in _speedPresets)
                        _CategoryChip(
                          label: _speedLabel(p, context.s),
                          active: p == _speedLimitBps,
                          onTap: () => setState(() => _speedLimitBps = p),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // ---- checksum ----
                  Text(context.s.t('adv_checksum'), style: text.labelLarge),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      for (final id in _checksumAlgorithmIds)
                        _CategoryChip(
                          label: _checksumLabel(id),
                          active: id == _checksumAlgo,
                          onTap: () => setState(() {
                            _checksumAlgo = id;
                            _checksumError = null;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _Field(
                    fieldKey: const ValueKey('adv-checksum'),
                    controller: _checksum,
                    hint: context.s.t('adv_checksum_hint'),
                    label: '',
                    icon: Icons.fingerprint_rounded,
                    onChanged: (_) {
                      if (_checksumError != null) {
                        setState(() => _checksumError = null);
                      }
                    },
                  ),
                  if (_checksumError != null) ...<Widget>[
                    const SizedBox(height: 6),
                    Text(
                      _checksumError!,
                      style: text.bodySmall?.copyWith(color: OdmColors.error),
                    ),
                  ],
                  const SizedBox(height: 16),
                  // ---- debrid ----
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              context.s.t('adv_debrid'),
                              style: text.labelLarge,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              context.s.t('adv_debrid_sub'),
                              style: text.labelSmall,
                            ),
                          ],
                        ),
                      ),
                      Switch.adaptive(
                        value: _debridEnabled,
                        activeTrackColor: OdmColors.accentBlue,
                        onChanged: (v) => setState(() => _debridEnabled = v),
                      ),
                    ],
                  ),
                  if (_debridEnabled) ...<Widget>[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        for (final svc in kDebridServices)
                          _CategoryChip(
                            label: debridServiceLabel(svc),
                            active: svc == _debridService,
                            onTap: () => setState(() => _debridService = svc),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _Field(
                      fieldKey: const ValueKey('adv-debrid-key'),
                      controller: _debridKey,
                      hint: context.s.t('adv_debrid_key_hint'),
                      label: context.s.t('adv_debrid_key'),
                      icon: Icons.vpn_key_rounded,
                      obscureText: true,
                    ),
                    if (_resolvingDebrid) ...<Widget>[
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                OdmColors.accentText(isDark),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            context.s.t('adv_debrid_wait'),
                            style: text.bodySmall,
                          ),
                        ],
                      ),
                    ],
                  ],
                ],
                const SizedBox(height: 12),
                _StartButton(busy: _busy, onTap: _start),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _categoryLabel(OdmStrings strings, String c) {
    switch (c) {
      case 'general': return strings.t('cat_general');
      case 'video': return strings.t('cat_video');
      case 'music': return strings.t('cat_music');
      case 'programs': return strings.t('cat_programs');
      case 'documents': return strings.t('cat_documents');
      case 'compressed': return strings.t('cat_compressed');
      case 'torrents': return strings.t('cat_torrents');
      default: return c;
    }
  }
}

/// The live probe result: loader / error / info card.
class _ProbeSection extends StatelessWidget {
  const _ProbeSection({
    required this.probing,
    required this.info,
    required this.error,
    required this.text,
  });

  final bool probing;
  final BridgeProbeInfo? info;
  final String? error;
  final TextTheme text;

  @override
  Widget build(BuildContext context) {
    if (!probing && info == null && error == null) {
      return const SizedBox.shrink();
    }
    if (probing) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(OdmColors.accentText(context.isDark)),
              ),
            ),
            const SizedBox(width: 10),
            Text(context.s.t('probe_checking'), style: text.bodySmall),
          ],
        ),
      );
    }
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(Icons.error_outline_rounded,
                size: 16, color: OdmColors.error),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                context.s.t('probe_failed', <Object?>[error ?? '']),
                style: text.bodySmall?.copyWith(color: OdmColors.error),
              ),
            ),
          ],
        ),
      );
    }
    final i = info!;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: OdmGlassSurface(
        level: OdmGlassLevel.subtle,
        borderRadius: OdmShapes.md,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          children: <Widget>[
            _ProbeRow(
              icon: Icons.http_rounded,
              label: context.s.t('probe_protocol'),
              value: i.protocol,
              text: text,
            ),
            if (i.sizeBytes != null)
              _ProbeRow(
                icon: Icons.storage_rounded,
                label: context.s.t('probe_size'),
                value: formatBytes(i.sizeBytes!),
                text: text,
              ),
            _ProbeRow(
              icon: Icons.download_done_rounded,
              label: context.s.t('probe_resume'),
              value: context.s.t(i.supportsRanges ? 'probe_supported' : 'probe_unsupported'),
              valueColor: i.supportsRanges ? OdmColors.success : null,
              text: text,
            ),
            if (i.contentType != null)
              _ProbeRow(
                icon: Icons.category_rounded,
                label: context.s.t('probe_type'),
                value: i.contentType!,
                text: text,
              ),
          ],
        ),
      ),
    );
  }
}

class _ProbeRow extends StatelessWidget {
  const _ProbeRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.text,
    this.valueColor,
  });

  final IconData icon;
  final String label;
  final String value;
  final TextTheme text;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: <Widget>[
          Icon(
            icon,
            size: 15,
            color: OdmColors.accentText(context.isDark),
          ),
          const SizedBox(width: 8),
          Text(label, style: text.labelMedium),
          const Spacer(),
          Text(
            value,
            style: text.labelMedium?.copyWith(
              color: valueColor ??
                  (context.isDark
                      ? OdmColors.darkTextPrimary
                      : OdmColors.lightTextPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({
    required this.controller,
    required this.hint,
    required this.icon,
    this.label = '',
    this.fieldKey,
    this.obscureText = false,
    this.focusNode,
    this.keyboardType,
    this.onSubmitted,
    this.onChanged,
    this.suffix,
  });

  final TextEditingController controller;
  final String hint;
  final String label;
  final IconData icon;
  final Key? fieldKey;
  final bool obscureText;
  final FocusNode? focusNode;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final Widget? suffix;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final edge = (isDark ? Colors.white : Colors.black)
        .withValues(alpha: 0.14);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (label.isNotEmpty) ...<Widget>[
          Text(label, style: text.labelMedium),
          const SizedBox(height: 6),
        ],
        TextField(
          key: fieldKey,
          controller: controller,
          focusNode: focusNode,
          keyboardType: keyboardType,
          obscureText: obscureText,
          onSubmitted: onSubmitted,
          onChanged: onChanged,
          style: text.bodyMedium?.copyWith(
            color: isDark ? Colors.white : OdmColors.lightTextPrimary,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: text.bodyMedium?.copyWith(
              color: (isDark ? Colors.white : Colors.black)
                  .withValues(alpha: isDark ? 0.35 : 0.45),
            ),
            prefixIcon: Icon(icon, size: 20, color: OdmColors.accentText(context.isDark)),
            suffixIcon: suffix,
            filled: true,
            fillColor: (isDark ? Colors.white : Colors.black)
                .withValues(alpha: isDark ? 0.06 : 0.04),
            border: OutlineInputBorder(
              borderRadius: OdmShapes.md,
              borderSide: BorderSide(color: edge),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: OdmShapes.md,
              borderSide: BorderSide(color: edge),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: OdmShapes.md,
              borderSide: BorderSide(
                  color: OdmColors.accentBlue, width: 1.5),
            ),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          ),
        ),
      ],
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip(
      {required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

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

class _CategoryChip extends StatelessWidget {
  const _CategoryChip(
      {required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: OdmMotion.fast,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: OdmShapes.pill,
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
        child: Text(
          label,
          style: text.labelMedium?.copyWith(
            color: active
                ? Colors.white
                : (isDark
                    ? OdmColors.darkTextSecondary
                    : OdmColors.lightTextSecondary),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _StartButton extends StatelessWidget {
  const _StartButton({required this.busy, required this.onTap});
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: busy ? null : onTap,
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
                  const Icon(Icons.download_rounded, color: Colors.white),
                  const SizedBox(width: 8),
                  Text(
                    context.s.t('start_download'),
                    style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 15),
                  ),
                ],
              ),
      ),
    );
  }
}
