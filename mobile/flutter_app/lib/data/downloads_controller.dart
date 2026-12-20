// The app's connection to the ODM engine: holds the download list, keeps it
// fresh while transfers are active, and exposes start/pause/resume/cancel.
//
// Live updates use a short poll of `bridgeGetDownloads` (robust, and the
// engine's registry is the source of truth); speed is derived from the
// `downloaded` delta between polls. A per-download `bridgeSubscribeEvents`
// stream can replace the poll later for sub-second smoothness.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show SystemSound, SystemSoundType;

import '../bridge/api.dart';
import 'app_settings.dart';
import '../bridge/dto.dart';
import '../utils/errors.dart';
import '../utils/organize.dart';
import 'debrid.dart';
import 'odm_storage.dart';
import '../utils/url.dart';
import 'background_keep_alive.dart';

/// Statuses that mean "a transfer is actively running" → keep polling.
const Set<String> _activeStatuses = <String>{
  'downloading',
  'retrying',
  'checking',
};

class _Sample {
  _Sample(this.downloaded, this.time);
  final BigInt downloaded;
  final DateTime time;
}

class DownloadsController extends ChangeNotifier {
  final List<BridgeDownload> _downloads = <BridgeDownload>[];
  final Map<String, double> _speeds = <String, double>{};
  final Map<String, _Sample> _samples = <String, _Sample>{};

  Timer? _timer;
  String? _baseDir;
  bool _loading = true;
  String? _error;
  List<int> _presets = const <int>[4, 8, 16, 32];
  List<String> _categories = const <String>[
    'general',
    'compressed',
    'documents',
    'music',
    'programs',
    'video',
    'torrents',
  ];

  // ---- exposed state ----------------------------------------------------

  List<BridgeDownload> get downloads => List<BridgeDownload>.unmodifiable(_downloads);
  bool get isLoading => _loading;
  String? get error => _error;
  List<int> get connectionPresets => List<int>.unmodifiable(_presets);
  List<String> get categories => List<String>.unmodifiable(_categories);
  String? get baseDir =>
      OdmStorage.info.value?.downloadDir ?? _baseDir;

  bool get hasActive =>
      _downloads.any((d) => _activeStatuses.contains(d.status));

  double speedOf(String id) => _speeds[id] ?? 0;

  // ---- lifecycle --------------------------------------------------------

  Future<void> init() async {
    try {
      final info = await OdmStorage.refresh();
      _baseDir = info.downloadDir;
      // Housekeeping: remove stray `.part.state` sidecars whose `.part` file
      // is gone (older builds' progress reporter used to leave them behind).
      unawaited(_cleanupOrphanStates(info));
    } catch (_) {
      _baseDir = null; // start() retries and surfaces any error to the user
    }
    await _loadMeta();
    await refresh();
  }

  Future<void> _cleanupOrphanStates(OdmStorageInfo info) async {
    final dirs = <String>{info.downloadDir, info.defaultDir};
    for (final dir in dirs) {
      if (dir.isEmpty) continue;
      try {
        await bridgeCleanupOrphanStates(dir: dir);
      } catch (_) {
        // Cleanup is best-effort housekeeping — never surface as an error.
      }
    }
  }

  Future<void> _loadMeta() async {
    try {
      final presets = await bridgeConnectionPresets();
      if (presets.isNotEmpty) _presets = presets.toList();
    } catch (_) {/* keep defaults */}
    try {
      final cats = await bridgeCategories();
      if (cats.isNotEmpty) _categories = cats;
    } catch (_) {/* keep defaults */}
  }

  /// Re-read the full list from the engine and recompute speeds.
  Future<void> refresh() async {
    try {
      final list = await bridgeGetDownloads();
      final now = DateTime.now();
      for (final d in list) {
        // Only genuinely active transfers have a live speed. Paused / queued /
        // finished rows must not keep showing the last speed from before the
        // pause (the stats strip and the card used to disagree with the
        // "نشط" filter because of this).
        if (!_activeStatuses.contains(d.status)) {
          _samples.remove(d.id);
          _speeds.remove(d.id);
          continue;
        }
        final prev = _samples[d.id];
        if (prev != null) {
          final dt = now.difference(prev.time).inMilliseconds / 1000.0;
          if (dt > 0.05) {
            final delta = (d.downloaded - prev.downloaded).toInt();
            _speeds[d.id] = delta > 0 ? delta / dt : 0;
          }
        }
        _samples[d.id] = _Sample(d.downloaded, now);
      }
      // Drop samples/speeds for downloads that vanished.
      final ids = list.map((d) => d.id).toSet();
      _samples.removeWhere((id, _) => !ids.contains(id));
      _speeds.removeWhere((id, _) => !ids.contains(id));

      _maybePlayFinishSounds(list);
      _sortForDisplay(list);
      _downloads
        ..clear()
        ..addAll(list);
      _error = null;
      // Keep the Android foreground service alive while any transfer runs,
      // so leaving the app does not freeze/kill the download.
      unawaited(
        BackgroundKeepAlive.setOwner(
          'bridge',
          list.any((d) => _activeStatuses.contains(d.status)),
        ),
      );
    } catch (e) {
      _error = describeError(e);
    } finally {
      _loading = false;
      notifyListeners();
      _scheduleTimer();
    }
  }

  /// Short click when a transfer we were watching finishes or fails (the
  /// «الأصوات» settings page; off by default).
  void _maybePlayFinishSounds(List<BridgeDownload> list) {
    if (!AppSettings.instance.config.notificationSounds) {
      _lastStatus.clear();
      return;
    }
    for (final d in list) {
      final prev = _lastStatus[d.id];
      final now = d.status;
      _lastStatus[d.id] = now;
      if (prev == null || prev == now) continue;
      final wasActive = _activeStatuses.contains(prev);
      final settled = now == 'completed' || now == 'failed';
      if (wasActive && settled) SystemSound.play(SystemSoundType.click);
    }
  }

  final Map<String, String> _lastStatus = <String, String>{};

  void _sortForDisplay(List<BridgeDownload> list) {
    int rank(BridgeDownload d) {
      if (_activeStatuses.contains(d.status)) return 0;
      switch (d.status) {
        case 'queued':
          return 1;
        case 'paused':
          return 2;
        case 'failed':
          return 3;
        default:
          return 4; // completed / cancelled
      }
    }

    list.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      // Within a group, newest first.
      return b.createdAt.compareTo(a.createdAt);
    });
  }

  void _scheduleTimer() {
    _timer?.cancel();
    _timer = null;
    if (hasActive) {
      _timer = Timer.periodic(
        const Duration(milliseconds: 1200),
        (_) => refresh(),
      );
    }
  }

  // ---- mutations --------------------------------------------------------

  /// Start a download. [filename] may be empty (derived from the URL).
  /// Returns the new download id.
  /// [speedLimitBps]: `null` = the default from Settings, `0` = explicitly
  /// unlimited (overrides a default limit), `> 0` = that many bytes/second.
  /// [checksum] is an optional `ALGO:HEX` string verified by the engine
  /// before the finished file is exposed under its final name.
  Future<String> start({
    required String url,
    String filename = '',
    int? connections,
    String category = 'general',
    String priority = 'normal',
    bool? organize,
    int? speedLimitBps,
    String? checksum,
  }) async {
    final cfg = AppSettings.instance.config;
    final conns = connections ?? cfg.defaultMaxConnections;
    final limit = speedLimitBps ?? cfg.defaultSpeedLimitBps;
    final base = await OdmStorage.downloadBaseDir();
    final cleanUrl = normalizeUrlInput(url);
    final name = filename.trim().isNotEmpty
        ? filename.trim()
        : _deriveName(cleanUrl);
    // When the user didn't pick a category, infer it from the extension. Then
    // put the file in a matching sub-folder (Programs/Video/Audio/…). The base
    // folder is still the user's chosen download directory.
    final effectiveCategory = category == 'general'
        ? detectCategoryForFile(name)
        : category;
    final folder = (organize ?? cfg.organizeByCategory)
        ? folderForCategory(effectiveCategory, name)
        : null;
    final destination =
        folder == null ? '$base/$name' : '$base/$folder/$name';
    final id = await bridgeStartDownload(
      url: cleanUrl,
      destination: destination,
      options: BridgeDownloadOptions(
        connections: conns,
        // `0` must be sent explicitly: the engine only falls back to the
        // global default when the limit is absent, so `Some(0)` is how a
        // single download opts out of a default speed cap.
        speedLimit: limit == null ? null : BigInt.from(limit),
        category: effectiveCategory,
        priority: priority,
        checksum: (checksum == null || checksum.trim().isEmpty)
            ? null
            : checksum.trim(),
      ),
    );
    await refresh();
    return id;
  }

  Future<void> pause(String id) async {
    await bridgePauseDownload(id: id);
    await refresh();
  }

  Future<void> resume(String id) async {
    await bridgeResumeDownload(id: id);
    await refresh();
  }

  Future<void> cancel(String id) async {
    await bridgeCancelDownload(id: id);
    await refresh();
  }

  /// Point an existing download at a fresh link (expired signed URL, mirror,
  /// …) and continue from the same `.part` file.
  Future<void> updateUrl(String id, String url) async {
    final clean = normalizeUrlInput(url);
    await bridgeUpdateDownloadUrl(id: id, url: clean);
    await refresh();
  }

  /// Stop (if active) and remove a download from the app. [deleteFiles]
  /// also deletes its partial files / finished file from storage.
  Future<void> remove(String id, {bool deleteFiles = true}) async {
    await bridgeRemoveDownload(id: id, deleteFiles: deleteFiles);
    await refresh();
  }

  /// Rename a download and move its file on disk (the finished file, or the
  /// `.part` + `.part.state` pair for an unfinished one). Returns the new path.
  Future<String> rename(String id, String name) async {
    final path = await bridgeRenameDownload(id: id, name: name);
    await refresh();
    return path;
  }

  /// Probe a URL without downloading — size, content type, range (resume)
  /// support and protocol. Used by the add-sheet to "read" the link for the
  /// user before they commit to a download.
  Future<BridgeProbeInfo> probeUrl(String url) => bridgeProbe(url: url);

  /// Resolve a file-hoster link into a direct link through a debrid service.
  /// The API key is used only for this call (never stored).
  Future<DebridResult> resolveDebrid({
    required String service,
    required String apiKey,
    required String url,
  }) async {
    final raw = await bridgeDebridUnrestrict(
      service: service,
      apiKey: apiKey,
      link: url,
    );
    final map = jsonDecode(raw);
    if (map is! Map<String, Object?>) {
      throw const FormatException('debrid response is not a JSON object');
    }
    final result = DebridResult.fromJson(map);
    if (result.url.trim().isEmpty) {
      throw const FormatException('debrid returned an empty link');
    }
    return result;
  }

  /// Validate an `ALGO:HEX` checksum string with the engine's rules.
  Future<bool> checksumValid(String value) =>
      bridgeChecksumValid(value: value);

  String _deriveName(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return 'download';
    final segments =
        uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return 'download';
    final last = segments.last;
    return last.contains('.') ? last : 'download';
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(BackgroundKeepAlive.setOwner('bridge', false));
    super.dispose();
  }
}
