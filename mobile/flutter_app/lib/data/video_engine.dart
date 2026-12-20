// «محرك الفيديو» — downloading videos/audio from 1000+ sites with yt-dlp
// (+ ffmpeg for merging, audio extraction and subtitle embedding).
//
// Android: the native `odm.app/video` channel wraps the bundled
// youtubedl-android runtime (Python + yt-dlp + ffmpeg inside the APK:
// probe → info, download → progress callbacks, cancel).
// Desktop: shells out to `yt-dlp` / `ffmpeg` from PATH when installed.
//
// A single [VideoEngine.instance] owns the task list so downloads keep
// running when the video screen is closed; the UI listens via ChangeNotifier.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../utils/url.dart';
import 'background_keep_alive.dart';

enum VideoHelperState { loading, ready, error, missing }

/// One entry of yt-dlp's `formats` list (video and/or audio).
class VideoFormatInfo {
  const VideoFormatInfo({
    required this.formatId,
    required this.ext,
    required this.height,
    required this.width,
    required this.fps,
    required this.vcodec,
    required this.acodec,
    required this.filesize,
    required this.note,
    required this.tbr,
    required this.abr,
    this.protocol = '',
  });

  final String formatId;
  final String ext;
  final int height;
  final int width;
  final int fps;
  final String vcodec;
  final String acodec;
  final int filesize;
  final String note;
  final int tbr;
  final int abr;

  /// Delivery protocol: `https`, `m3u8` (HLS), … Empty when unknown.
  final String protocol;

  bool get hasVideo => vcodec.isNotEmpty && vcodec != 'none';
  bool get hasAudio => acodec.isNotEmpty && acodec != 'none';
  bool get isAudioOnly => !hasVideo && hasAudio;

  /// HLS/m3u8 streams (notably YouTube's `visionos` formats) are signed
  /// against `manifest.googlevideo.com` and frequently answer HTTP 404 when
  /// merged/downloaded, while the progressive/DASH `https` formats of the
  /// same resolution work. Hide them whenever a reliable alternative exists.
  bool get isHls => protocol.toLowerCase().contains('m3u8');

  /// `1080p60`, `720p`, or `Audio` for audio-only streams.
  String get resolutionLabel {
    if (!hasVideo) return 'Audio';
    if (height <= 0) return note.isNotEmpty ? note : ext.toUpperCase();
    return fps > 30 ? '${height}p$fps' : '${height}p';
  }

  String get codecLabel {
    String short(String codec) {
      if (codec.isEmpty || codec == 'none') return '';
      return codec.split('.').first;
    }

    final parts = <String>[
      if (hasVideo) short(vcodec),
      if (hasAudio) short(acodec),
    ];
    return parts.join(' + ');
  }

  static VideoFormatInfo fromMap(Map<Object?, Object?> m) {
    int intOf(Object? value) =>
        value is num ? value.toInt() : int.tryParse('$value') ?? 0;
    String strOf(Object? value) => value is String ? value : '';
    return VideoFormatInfo(
      formatId: strOf(m['formatId'] ?? m['format_id']),
      ext: strOf(m['ext']),
      height: intOf(m['height']),
      width: intOf(m['width']),
      fps: intOf(m['fps']),
      vcodec: strOf(m['vcodec']),
      acodec: strOf(m['acodec']),
      filesize: intOf(m['filesize'] ?? m['filesize_approx']),
      note: strOf(m['note'] ?? m['format_note']),
      tbr: intOf(m['tbr']),
      abr: intOf(m['abr']),
      protocol: strOf(m['protocol']),
    );
  }

  /// Formats worth offering: no storyboards/manifests and at least one stream.
  bool get isUsable =>
      formatId.isNotEmpty &&
      ext != 'mhtml' &&
      !formatId.contains('storyboard') &&
      (hasVideo || hasAudio);
}

class VideoProbeInfo {
  const VideoProbeInfo({
    required this.title,
    required this.uploader,
    required this.duration,
    required this.thumbnail,
    required this.id,
    required this.extractor,
    required this.webpageUrl,
    required this.hasVideo,
    this.formats = const <VideoFormatInfo>[],
  });

  final String title;
  final String uploader;
  final int duration;
  final String thumbnail;
  final String id;
  final String extractor;
  final String webpageUrl;
  final bool hasVideo;
  final List<VideoFormatInfo> formats;
}

enum VideoTaskStatus { running, merging, paused, done, failed, cancelled }

class VideoTask {
  VideoTask({
    required this.id,
    required this.url,
    required this.title,
    required this.quality,
    required this.audioFormat,
    this.audioQuality = '0',
    required this.outputDir,
    this.subtitles = false,
    this.playlist = false,
    this.formatId = '',
    this.formatHasVideo = false,
    this.formatHasAudio = false,
    this.videoId = '',
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final String id;
  final String url;
  final String title;
  final String quality;
  final String audioFormat;
  final String audioQuality;
  final String outputDir;

  /// Options kept so a paused/failed task can be resumed with the same
  /// yt-dlp invocation (and the partial `.part` files are continued).
  final bool subtitles;
  final bool playlist;
  final String formatId;
  final bool formatHasVideo;
  final bool formatHasAudio;

  /// yt-dlp's `%(id)s` for the probed video (`abc123`). Output files are
  /// named `... [abc123].mp4`, so this lets «إزالة»/«إلغاء» find every file
  /// the task left in the output folder (including `.part` fragments).
  final String videoId;

  final DateTime createdAt;

  double progress = -1;
  int eta = -1;
  VideoTaskStatus status = VideoTaskStatus.running;
  String? error;
  List<String> files = const <String>[];

  /// Every file this task created or touched, including partial/temp files,
  /// so removing or cancelling it can clean up the output folder.
  List<String> ownedFiles = const <String>[];

  bool get isActive =>
      status == VideoTaskStatus.running || status == VideoTaskStatus.merging;

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'url': url,
        'title': title,
        'quality': quality,
        'audioFormat': audioFormat,
        'audioQuality': audioQuality,
        'outputDir': outputDir,
        'subtitles': subtitles,
        'playlist': playlist,
        'formatId': formatId,
        'formatHasVideo': formatHasVideo,
        'formatHasAudio': formatHasAudio,
        'videoId': videoId,
        'createdAt': createdAt.toIso8601String(),
        'progress': progress,
        'eta': eta,
        'status': status.name,
        'error': error,
        'files': files,
        'ownedFiles': ownedFiles,
      };

  static VideoTask? fromJson(Map<String, Object?> m) {
    final id = m['id'];
    final url = m['url'];
    if (id is! String || id.isEmpty || url is! String || url.isEmpty) {
      return null;
    }
    VideoTaskStatus parseStatus(Object? raw) {
      final name = raw is String ? raw : '';
      for (final s in VideoTaskStatus.values) {
        if (s.name == name) return s;
      }
      return VideoTaskStatus.paused;
    }

    final task = VideoTask(
      id: id,
      url: url,
      title: m['title'] is String ? m['title'] as String : url,
      quality: m['quality'] is String ? m['quality'] as String : 'best',
      audioFormat:
          m['audioFormat'] is String ? m['audioFormat'] as String : 'mp3',
      audioQuality:
          m['audioQuality'] is String ? m['audioQuality'] as String : '0',
      outputDir:
          m['outputDir'] is String ? m['outputDir'] as String : '',
      subtitles: m['subtitles'] == true,
      playlist: m['playlist'] == true,
      formatId: m['formatId'] is String ? m['formatId'] as String : '',
      formatHasVideo: m['formatHasVideo'] == true,
      formatHasAudio: m['formatHasAudio'] == true,
      videoId: m['videoId'] is String ? m['videoId'] as String : '',
      createdAt: DateTime.tryParse('${m['createdAt']}'),
    );
    task.progress = m['progress'] is num
        ? (m['progress'] as num).toDouble()
        : -1;
    task.eta = m['eta'] is num ? (m['eta'] as num).toInt() : -1;
    task.status = parseStatus(m['status']);
    // A task that was running when the app was killed can't still be
    // running; its partial files are on disk, so offer it as paused.
    if (task.status == VideoTaskStatus.running ||
        task.status == VideoTaskStatus.merging) {
      task.status = VideoTaskStatus.paused;
      task.eta = -1;
    }
    final err = m['error'];
    if (err is String && err.isNotEmpty) task.error = err;
    final files = m['files'];
    if (files is List) {
      task.files = files.whereType<String>().toList();
    }
    final owned = m['ownedFiles'];
    if (owned is List) {
      task.ownedFiles = owned.whereType<String>().toList();
    }
    return task;
  }

  /// Best-effort video id for tasks saved before [videoId] existed (YouTube
  /// links) so cleanup can still match `Title [id].mp4` files.
  static String videoIdFromUrl(String url) {
    final m = RegExp(
      r'(?:youtu\.be/|youtube\.com/(?:watch\?v=|shorts/|embed/|live/)|[?&]v=)([A-Za-z0-9_-]{6,})',
    ).firstMatch(url);
    return m?.group(1) ?? '';
  }
}

class VideoException implements Exception {
  VideoException(this.message);
  final String message;
  @override
  String toString() => message;
}

class VideoEngine extends ChangeNotifier {
  VideoEngine({MethodChannel? channel, bool? android, bool? loadStatus})
      : _channel = channel ?? const MethodChannel('odm.app/video'),
        _android = android ?? Platform.isAndroid {
    _channel.setMethodCallHandler(_onNativeCall);
    if (loadStatus ?? _android) refreshStatus();
  }

  static final VideoEngine instance = VideoEngine();

  final MethodChannel _channel;
  final bool _android;
  final List<VideoTask> _tasks = <VideoTask>[];
  final Map<String, Process> _processes = <String, Process>{};
  final Map<String, int> _attempts = <String, int>{};
  final Set<String> _refreshAfterPause = <String>{};
  final Set<String> _redownloadAfterPause = <String>{};

  /// JSON file that keeps the video/audio task list across app restarts.
  File? _tasksFile;
  DateTime _lastPersist = DateTime.fromMillisecondsSinceEpoch(0);

  VideoHelperState _helper = VideoHelperState.loading;
  String? _helperError;
  String? _version;
  String? _lastUpdateStatus;
  bool _updating = false;
  Timer? _statusTimer;

  VideoHelperState get helperState => _helper;
  String? get helperError => _helperError;
  String? get engineVersion => _version;

  /// Status reported by the last [update] call (`DONE`, `ALREADY_UP_TO_DATE`, …).
  String? get lastUpdateStatus => _lastUpdateStatus;
  bool get updating => _updating;
  bool get isAndroid => _android;

  /// Newest first.
  List<VideoTask> get tasks => List<VideoTask>.unmodifiable(_tasks.reversed);

  /// Load video tasks saved by a previous run. Tasks that were downloading
  /// when the app was killed come back as paused, so the partial files can
  /// be resumed from the main list.
  Future<void> attachStorage(String dataDir) async {
    if (_tasksFile != null) return;
    _tasksFile = File('$dataDir/video_tasks.json');
    try {
      if (!await _tasksFile!.exists()) return;
      final raw = jsonDecode(await _tasksFile!.readAsString());
      if (raw is! List) return;
      final loaded = <VideoTask>[];
      for (final entry in raw.whereType<Map>()) {
        final task = VideoTask.fromJson(entry.cast<String, Object?>());
        if (task != null) loaded.add(task);
      }
      // Ignore anything that was persisted after the app already restarted.
      _tasks.removeWhere((t) => loaded.any((l) => l.id == t.id));
      _tasks.addAll(loaded);
      if (_tasks.length > 50) {
        _tasks.removeRange(0, _tasks.length - 50);
      }
      notifyListeners();
    } catch (_) {
      // A corrupt cache must never stop the downloader from working.
    }
  }

  bool _writing = false;
  bool _writePending = false;

  void _persist() {
    final file = _tasksFile;
    if (file == null) return;
    _lastPersist = DateTime.now();
    _writePending = true;
    if (_writing) return;
    _writing = true;
    // Serialise writes: a single in-flight writer always writes the newest
    // snapshot, so two quick updates can't clobber each other's temp file.
    unawaited(() async {
      try {
        while (_writePending) {
          _writePending = false;
          final payload = jsonEncode(_tasks.map((t) => t.toJson()).toList());
          await file.parent.create(recursive: true);
          final tmp = File(
            '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
          );
          await tmp.writeAsString(payload, flush: true);
          await tmp.rename(file.path);
        }
      } catch (_) {
        // Best-effort only.
      } finally {
        _writing = false;
      }
    }());
  }

  void _persistThrottled() {
    if (_tasksFile == null) return;
    if (DateTime.now().difference(_lastPersist) <
        const Duration(seconds: 3)) {
      return;
    }
    _persist();
  }

  Future<void> refreshStatus() async {
    if (!_android) {
      // Desktop: check whether yt-dlp is installed on PATH.
      try {
        final r = await Process.run('yt-dlp', <String>['--version']);
        if (r.exitCode == 0) {
          _helper = VideoHelperState.ready;
          _helperError = null;
          final v = r.stdout.toString().trim();
          _version = v.isEmpty ? null : v.split('\n').first.trim();
        } else {
          _helper = VideoHelperState.missing;
          _helperError = null;
        }
      } catch (_) {
        _helper = VideoHelperState.missing;
        _helperError = null;
      }
      _statusTimer?.cancel();
      notifyListeners();
      return;
    }
    try {
      final map = await _channel.invokeMapMethod<String, Object?>('status');
      final state = map?['state'] as String? ?? 'loading';
      switch (state) {
        case 'ready':
          _helper = VideoHelperState.ready;
          _helperError = null;
          _version = map?['version'] as String?;
          _statusTimer?.cancel();
        case 'error':
          _helper = VideoHelperState.error;
          _helperError = map?['error'] as String?;
          _statusTimer?.cancel();
        default:
          _helper = VideoHelperState.loading;
          _helperError = null;
          _statusTimer ??= Timer(const Duration(milliseconds: 1200), () {
            _statusTimer = null;
            refreshStatus();
          });
      }
    } catch (e) {
      _helper = VideoHelperState.error;
      _helperError = e.toString();
      _statusTimer?.cancel();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    super.dispose();
  }

  Future<dynamic> _onNativeCall(MethodCall call) async {
    if (call.method != 'onProgress') return null;
    final map = (call.arguments as Map?)?.cast<String, Object?>() ?? const <String, Object?>{};
    final task = _taskById(map['id'] as String?);
    if (task == null || !task.isActive) return null;
    final p = (map['progress'] as num?)?.toDouble() ?? -1;
    final eta = (map['eta'] as num?)?.toInt() ?? -1;
    if (p > 0) task.progress = p;
    task.eta = eta;
    if (task.progress >= 99.5 && task.status == VideoTaskStatus.running) {
      task.status = VideoTaskStatus.merging;
    }
    _persistThrottled();
    notifyListeners();
    return null;
  }

  VideoTask? _taskById(String? id) {
    if (id == null) return null;
    for (final t in _tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// Ask yt-dlp for the title/uploader/duration/thumbnail of [rawUrl].
  Future<VideoProbeInfo> probe(String rawUrl) async {
    final url = normalizeUrlInput(rawUrl);
    if (url.isEmpty || !url.contains('://')) {
      throw VideoException('bad_url');
    }
    if (_android) {
      try {
        final map = await _channel.invokeMapMethod<String, Object?>(
          'probe',
          <String, Object?>{'url': url},
        );
        if (map == null) throw VideoException('probe_failed');
        return VideoProbeInfo(
          title: (map['title'] as String?)?.trim().isNotEmpty == true
              ? (map['title'] as String).trim()
              : url,
          uploader: (map['uploader'] as String?) ?? '',
          duration: (map['duration'] as num?)?.toInt() ?? 0,
          thumbnail: (map['thumbnail'] as String?) ?? '',
          id: (map['id'] as String?) ?? '',
          extractor: (map['extractor'] as String?) ?? '',
          webpageUrl: (map['webpageUrl'] as String?) ?? url,
          hasVideo: map['hasVideo'] as bool? ?? true,
          formats: _parseFormats(map['formats']),
        );
      } on PlatformException catch (e) {
        throw VideoException(e.message ?? e.code);
      }
    }
    // Desktop: `yt-dlp --dump-single-json`.
    final ProcessResult r;
    try {
      r = await Process.run('yt-dlp', <String>[
        '--dump-single-json',
        '--no-playlist',
        '--no-warnings',
        '--socket-timeout',
        '15',
        url,
      ]);
    } catch (_) {
      _helper = VideoHelperState.missing;
      notifyListeners();
      throw VideoException('desktop_helper_missing');
    }
    if (r.exitCode != 0) {
      throw VideoException(_tail(r.stderr?.toString() ?? r.stdout?.toString() ?? ''));
    }
    try {
      final map = jsonDecode(r.stdout.toString()) as Map<String, Object?>;
      final formats = (map['formats'] as List?) ?? const <Object?>[];
      final hasVideo = formats.isEmpty ||
          formats.any((f) {
            final v = (f as Map?)?['vcodec'];
            return v is String && v.isNotEmpty && v != 'none';
          });
      final thumbs = (map['thumbnails'] as List?) ?? const <Object?>[];
      String thumb = (map['thumbnail'] as String?) ?? '';
      if (thumb.isEmpty && thumbs.isNotEmpty) {
        thumb = ((thumbs.last as Map?)?['url'] as String?) ?? '';
      }
      return VideoProbeInfo(
        title: (map['title'] as String?)?.trim().isNotEmpty == true
            ? (map['title'] as String).trim()
            : url,
        uploader: (map['uploader'] as String?) ??
            (map['extractor'] as String?) ??
            '',
        duration: (map['duration'] as num?)?.toInt() ?? 0,
        thumbnail: thumb,
        id: (map['id'] as String?) ?? '',
        extractor: (map['extractor'] as String?) ?? '',
        webpageUrl: (map['webpage_url'] as String?) ?? url,
        hasVideo: hasVideo,
        formats: _parseFormats(map['formats']),
      );
    } catch (_) {
      throw VideoException('probe_failed');
    }
  }

  /// Keep usable formats, dropping unreliable HLS formats whenever the same
  /// kind (video / audio) is also offered over a working protocol.
  static List<VideoFormatInfo> _parseFormats(Object? raw) {
    if (raw is! List) return const <VideoFormatInfo>[];
    final usable = raw
        .whereType<Map>()
        .map((m) => VideoFormatInfo.fromMap(m.cast<Object?, Object?>()))
        .where((f) => f.isUsable)
        .toList();
    final hasReliableVideo = usable.any((f) => f.hasVideo && !f.isHls);
    final hasReliableAudio = usable.any((f) => !f.hasVideo && !f.isHls);
    if (!hasReliableVideo && !hasReliableAudio) return usable;
    return usable.where((f) {
      if (!f.isHls) return true;
      return f.hasVideo ? !hasReliableVideo : !hasReliableAudio;
    }).toList();
  }

  /// Download the latest yt-dlp release (Android only). Returns the new
  /// version string when the native side reports one.
  Future<String?> update() async {
    if (!_android) {
      throw VideoException('desktop_helper_missing');
    }
    _updating = true;
    notifyListeners();
    try {
      final map = await _channel.invokeMapMethod<String, Object?>('update');
      _lastUpdateStatus = map?['status'] as String?;
      final v = map?['version'] as String?;
      if (v != null && v.isNotEmpty) _version = v;
      return v;
    } on PlatformException catch (e) {
      throw VideoException(e.message ?? e.code);
    } finally {
      _updating = false;
      notifyListeners();
    }
  }

  /// Start downloading [info] (or the bare [url] when no probe was done).
  VideoTask startDownload({
    required String url,
    required String title,
    required String quality,
    required String audioFormat,
    String audioQuality = '0',
    required bool subtitles,
    required bool playlist,
    required String outputDir,
    String formatId = '',
    bool formatHasVideo = false,
    bool formatHasAudio = false,
    String videoId = '',
  }) {
    final id = 'v${DateTime.now().microsecondsSinceEpoch}';
    final task = VideoTask(
      id: id,
      url: normalizeUrlInput(url),
      title: title.isEmpty ? url : title,
      quality: quality,
      audioFormat: audioFormat,
      audioQuality: audioQuality,
      outputDir: outputDir,
      subtitles: subtitles,
      playlist: playlist,
      formatId: formatId,
      formatHasVideo: formatHasVideo,
      formatHasAudio: formatHasAudio,
      videoId: videoId,
    );
    _tasks.add(task);
    _beginRound(task, fresh: false);
    return task;
  }

  bool _isCurrent(VideoTask task, int attempt) =>
      _attempts[task.id] == attempt;

  void _trackOwned(VideoTask task, Object? files) {
    if (files is! List) return;
    final merged = <String>{...task.ownedFiles};
    merged.addAll(files.map((e) => e.toString()));
    task.ownedFiles = merged.toList();
  }

  /// Deletes every file this task created/left in its output folder:
  /// tracked outputs + partial/temp files, plus any file in [task.outputDir]
  /// whose name carries the video's `[id]` (this also cleans leftovers of
  /// tasks saved before `ownedFiles` existed). Never touches other files.
  Future<void> _deleteTaskFiles(VideoTask task) async {
    final paths = <String>{...task.files, ...task.ownedFiles};
    final vid = task.videoId.isNotEmpty
        ? task.videoId
        : VideoTask.videoIdFromUrl(task.url);
    if (vid.isNotEmpty && !task.playlist) {
      try {
        final dir = Directory(task.outputDir);
        if (await dir.exists()) {
          await for (final entity in dir.list(followLinks: false)) {
            if (entity is! File) continue;
            final name = entity.path.split(Platform.pathSeparator).last;
            if (name.contains('[$vid]')) paths.add(entity.path);
          }
        }
      } catch (_) {
        // Directory may be gone / unreadable — tracked paths still apply.
      }
    }
    for (final path in paths) {
      if (path.isEmpty) continue;
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (_) {
        // Best-effort: a locked file shouldn't block removing the task.
      }
    }
    task.ownedFiles = const <String>[];
    task.files = const <String>[];
  }

  /// Starts (or restarts) one yt-dlp run for [task]. Each run gets an attempt
  /// number so late callbacks from a killed process can't overwrite a newer
  /// run's state.
  void _beginRound(VideoTask task, {required bool fresh}) {
    if (fresh) {
      task.progress = -1;
      task.files = const <String>[];
    }
    task.status = VideoTaskStatus.running;
    task.error = null;
    task.eta = -1;
    final attempt = (_attempts[task.id] ?? 0) + 1;
    _attempts[task.id] = attempt;
    final startedAt = fresh
        ? DateTime.now().millisecondsSinceEpoch
        : task.createdAt.millisecondsSinceEpoch;
    _persist();
    notifyListeners();
    if (_android) {
      unawaited(_downloadAndroid(
        task,
        task.subtitles,
        task.playlist,
        task.formatId,
        task.formatHasVideo,
        task.formatHasAudio,
        fresh: fresh,
        attempt: attempt,
        startedAt: startedAt,
      ));
    } else {
      unawaited(_downloadDesktop(
        task,
        task.subtitles,
        task.playlist,
        task.formatId,
        task.formatHasVideo,
        task.formatHasAudio,
        fresh: fresh,
        attempt: attempt,
        startedAt: startedAt,
      ));
    }
  }

  Future<void> _downloadAndroid(
    VideoTask task,
    bool subtitles,
    bool playlist,
    String formatId,
    bool formatHasVideo,
    bool formatHasAudio, {
    required bool fresh,
    required int attempt,
    required int startedAt,
  }) async {
    final keepAlive = 'video:${task.id}';
    unawaited(BackgroundKeepAlive.setOwner(keepAlive, true));
    try {
      final res = await _channel.invokeMapMethod<String, Object?>(
        'download',
        <String, Object?>{
          'id': task.id,
          'url': task.url,
          'outputDir': task.outputDir,
          'quality': task.quality,
          'audioFormat': task.audioFormat,
          'audioQuality': task.audioQuality,
          'subtitles': subtitles,
          'playlist': playlist,
          'formatId': formatId,
          'formatHasVideo': formatHasVideo,
          'formatHasAudio': formatHasAudio,
          'startedAt': startedAt,
          'fresh': fresh,
        },
      );
      if (!_isCurrent(task, attempt)) return;
      _trackOwned(task, res?['owned'] ?? res?['files']);
      final files = ((res?['files'] as List?) ?? const <Object?>[])
          .map((e) => e.toString())
          .toList();
      task.files = <String>{...task.files, ...files}.toList();
      task.progress = 100;
      task.eta = 0;
      task.status = VideoTaskStatus.done;
      _refreshAfterPause.remove(task.id);
      _redownloadAfterPause.remove(task.id);
    } on PlatformException catch (e) {
      if (!_isCurrent(task, attempt)) return;
      final details = e.details;
      if (details is Map) _trackOwned(task, details['files']);
      switch (e.code) {
        case 'paused':
          task.status = VideoTaskStatus.paused;
          task.eta = -1;
        case 'cancelled':
          task.status = VideoTaskStatus.cancelled;
          task.eta = -1;
          _refreshAfterPause.remove(task.id);
          _redownloadAfterPause.remove(task.id);
          await _deleteTaskFiles(task);
        default:
          task.status = VideoTaskStatus.failed;
          task.error = e.message ?? e.code;
          task.eta = -1;
          _refreshAfterPause.remove(task.id);
          _redownloadAfterPause.remove(task.id);
      }
    } catch (e) {
      if (!_isCurrent(task, attempt)) return;
      task.status = VideoTaskStatus.failed;
      task.error = e.toString();
      task.eta = -1;
      _refreshAfterPause.remove(task.id);
      _redownloadAfterPause.remove(task.id);
    } finally {
      if (_isCurrent(task, attempt)) {
        unawaited(BackgroundKeepAlive.setOwner(keepAlive, false));
      }
    }
    if (!_isCurrent(task, attempt)) return;
    _persist();
    notifyListeners();
    if (task.status == VideoTaskStatus.paused) _maybeAutoContinue(task);
  }

  Future<void> _downloadDesktop(
    VideoTask task,
    bool subtitles,
    bool playlist,
    String formatId,
    bool formatHasVideo,
    bool formatHasAudio, {
    required bool fresh,
    required int attempt,
    required int startedAt,
  }) async {
    final started = startedAt;
    try {
      final proc = await Process.start(
        'yt-dlp',
        downloadArgs(
          url: task.url,
          outputDir: task.outputDir,
          quality: task.quality,
          audioFormat: task.audioFormat,
          audioQuality: task.audioQuality,
          subtitles: subtitles,
          playlist: playlist,
          formatId: formatId,
          formatHasVideo: formatHasVideo,
          formatHasAudio: formatHasAudio,
          fresh: fresh,
        ),
      );
      if (!_isCurrent(task, attempt)) {
        proc.kill();
        return;
      }
      _processes[task.id] = proc;
      final err = StringBuffer();
      final outSub = proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) => _applyDesktopLine(task, line, attempt));
      final errSub = proc.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        if (err.length < 4000) err.writeln(line);
        _applyDesktopLine(task, line, attempt);
      });
      final code = await proc.exitCode;
      await outSub.cancel();
      await errSub.cancel();
      if (!_isCurrent(task, attempt)) return;
      if (_processes[task.id] == proc) _processes.remove(task.id);
      if (task.status == VideoTaskStatus.cancelled ||
          task.status == VideoTaskStatus.paused) {
        _trackOwned(
          task,
          _newFiles(task.outputDir, started, includePartials: true),
        );
        if (task.status == VideoTaskStatus.cancelled) {
          await _deleteTaskFiles(task);
        }
        _persist();
        notifyListeners();
        if (task.status == VideoTaskStatus.paused) {
          _maybeAutoContinue(task);
        }
        return;
      }
      if (code == 0) {
        final produced = _newFiles(task.outputDir, started, includePartials: true);
        _trackOwned(task, produced);
        task.files = <String>{
          ...task.files,
          ..._newFiles(task.outputDir, started),
        }.toList();
        task.progress = 100;
        task.eta = 0;
        task.status = VideoTaskStatus.done;
      } else {
        _trackOwned(
          task,
          _newFiles(task.outputDir, started, includePartials: true),
        );
        task.status = VideoTaskStatus.failed;
        task.error = _tail(err.toString());
      }
      _refreshAfterPause.remove(task.id);
      _redownloadAfterPause.remove(task.id);
    } catch (_) {
      if (!_isCurrent(task, attempt)) return;
      if (task.status != VideoTaskStatus.cancelled &&
          task.status != VideoTaskStatus.paused) {
        _helper = VideoHelperState.missing;
        task.status = VideoTaskStatus.failed;
        task.error = 'desktop_helper_missing';
        _refreshAfterPause.remove(task.id);
        _redownloadAfterPause.remove(task.id);
      }
    }
    if (!_isCurrent(task, attempt)) return;
    _persist();
    notifyListeners();
    if (task.status == VideoTaskStatus.paused) _maybeAutoContinue(task);
  }

  void _applyDesktopLine(VideoTask task, String line, int attempt) {
    if (!_isCurrent(task, attempt) || !task.isActive) return;
    final pct = RegExp(r'\[download\]\s+(\d+(?:\.\d+)?)%').firstMatch(line);
    if (pct != null) {
      task.progress = double.tryParse(pct.group(1)!) ?? task.progress;
      final eta = RegExp(r'ETA\s+(\d+):(\d+)').firstMatch(line);
      if (eta != null) {
        task.eta = int.parse(eta.group(1)!) * 60 + int.parse(eta.group(2)!);
      }
      if (task.progress >= 99.5) task.status = VideoTaskStatus.merging;
      _persistThrottled();
      notifyListeners();
    } else if (line.contains('[Merger]') ||
        line.contains('ExtractAudio') ||
        line.contains('EmbedSubtitle')) {
      task.progress = 99;
      task.status = VideoTaskStatus.merging;
      _persistThrottled();
      notifyListeners();
    }
  }

  static List<String> _newFiles(
    String dir,
    int sinceMs, {
    bool includePartials = false,
  }) {
    try {
      final d = Directory(dir);
      if (!d.existsSync()) return const <String>[];
      return d
          .listSync()
          .whereType<File>()
          .where((f) {
            final name = f.uri.pathSegments.isNotEmpty
                ? f.uri.pathSegments.last
                : '';
            final partial = name.contains('.part') ||
                name.endsWith('.ytdl') ||
                name.endsWith('.temp');
            return f.lastModifiedSync().millisecondsSinceEpoch >= sinceMs - 2000 &&
                (includePartials || !partial) &&
                !name.startsWith('.');
          })
          .map((f) => f.path)
          .toList();
    } catch (_) {
      return const <String>[];
    }
  }

  /// Pause an active download, keeping the partial `.part` files so
  /// [resume] (or the next launch) can continue where it stopped.
  Future<void> pause(String id) async {
    final task = _taskById(id);
    if (task == null || !task.isActive) return;
    if (_android) {
      try {
        await _channel.invokeMethod<bool>('pause', <String, Object?>{
          'id': id,
        });
      } catch (_) {
        if (!task.isActive) return;
        task.status = VideoTaskStatus.paused;
        task.eta = -1;
        _persist();
        notifyListeners();
        _maybeAutoContinue(task);
      }
    } else {
      _processes.remove(id)?.kill();
      task.status = VideoTaskStatus.paused;
      task.eta = -1;
      _persist();
      notifyListeners();
      _maybeAutoContinue(task);
    }
  }

  /// Resume a paused/cancelled/failed task (yt-dlp continues the partial
  /// files in the output folder). With [fresh] the partial files are ignored
  /// and the download starts over from the beginning.
  Future<void> resume(String id, {bool fresh = false}) async {
    final task = _taskById(id);
    if (task == null || task.isActive || task.status == VideoTaskStatus.done) {
      return;
    }
    _beginRound(task, fresh: fresh);
  }

  /// «تحديث التحميل»: restart the yt-dlp process (new connection / fresh
  /// media URLs) while keeping the partial files, so a stalled download can
  /// pick up again from where it stopped.
  Future<void> refreshTask(String id) async {
    final task = _taskById(id);
    if (task == null || task.status == VideoTaskStatus.done) return;
    if (!task.isActive) {
      await resume(id);
      return;
    }
    _refreshAfterPause.add(id);
    await pause(id);
  }

  /// «إعادة التحميل»: start over from scratch, ignoring/deleting partial
  /// progress. If the task is active, stop the current attempt first.
  Future<void> redownload(String id) async {
    final task = _taskById(id);
    if (task == null) return;
    if (task.isActive) {
      _redownloadAfterPause.add(id);
      await pause(id);
      return;
    }
    _beginRound(task, fresh: true);
  }

  /// Called after a pause finished. If that pause was requested by
  /// [refreshTask] or [redownload], start the next run automatically.
  void _maybeAutoContinue(VideoTask task) {
    final fresh = _redownloadAfterPause.remove(task.id);
    final refresh = _refreshAfterPause.remove(task.id);
    if (!fresh && !refresh) return;
    Future<void>.microtask(() {
      if (_taskById(task.id) == task &&
          task.status == VideoTaskStatus.paused) {
        _beginRound(task, fresh: fresh);
      }
    });
  }

  Future<void> cancel(String id) async {
    final task = _taskById(id);
    if (task == null) return;
    _refreshAfterPause.remove(id);
    _redownloadAfterPause.remove(id);
    if (!task.isActive) {
      if (task.status == VideoTaskStatus.paused) {
        task.status = VideoTaskStatus.cancelled;
        task.eta = -1;
        // Cancelling discards partial work: clean the output folder.
        await _deleteTaskFiles(task);
        _persist();
        notifyListeners();
      }
      return;
    }
    if (_android) {
      try {
        await _channel.invokeMethod<bool>('cancel', <String, Object?>{
          'id': id,
        });
      } catch (_) {
        if (!task.isActive) return;
        task.status = VideoTaskStatus.cancelled;
        task.eta = -1;
        await _deleteTaskFiles(task);
        _persist();
        notifyListeners();
      }
    } else {
      _processes.remove(id)?.kill();
      task.status = VideoTaskStatus.cancelled;
      task.eta = -1;
      _persist();
      notifyListeners();
      // _downloadDesktop finishes the cleanup once the process exits.
    }
  }

  /// Removes a finished/failed/paused/cancelled task from the list.
  /// With [deleteFiles] any outputs or partial files left by the task are
  /// deleted from the download folder too (used by «إزالة» on incomplete
  /// tasks; completed downloads are only hidden from the list).
  Future<void> removeTask(String id, {bool deleteFiles = false}) async {
    final task = _taskById(id);
    if (task != null && task.isActive) return;
    _refreshAfterPause.remove(id);
    _redownloadAfterPause.remove(id);
    if (task != null && deleteFiles) {
      await _deleteTaskFiles(task);
    }
    _attempts.remove(id);
    _tasks.removeWhere((t) => t.id == id);
    _persist();
    notifyListeners();
  }

  /// Arguments for `yt-dlp` (desktop backend; also unit-tested).
  static List<String> downloadArgs({
    required String url,
    required String outputDir,
    required String quality,
    required String audioFormat,
    String audioQuality = '0',
    required bool subtitles,
    required bool playlist,
    String formatId = '',
    bool formatHasVideo = false,
    bool formatHasAudio = false,
    bool fresh = false,
  }) {
    final args = <String>[
      '--no-mtime',
      if (fresh) ...<String>['--no-continue', '--force-overwrites'] else '--continue',
      '--socket-timeout',
      '20',
      '--retries',
      '3',
      '-o',
      '$outputDir/%(title).150B [%(id)s].%(ext)s',
    ];
    if (playlist) {
      args.addAll(<String>['--yes-playlist', '--ignore-errors']);
    } else {
      args.add('--no-playlist');
    }
    if (formatId.isNotEmpty) {
      // Exact format picked by the user from the probe's format list. When
      // the video stream needs a separate audio track, prefer HTTPS + m4a
      // (DASH) audio and avoid m3u8/HLS streams that 404 on some networks.
      args.addAll(<String>[
        '-f',
        formatHasVideo && !formatHasAudio
            ? '$formatId+ba[protocol^=https][ext=m4a]/'
                '$formatId+ba[protocol^=https]/$formatId+ba/b'
            : formatId,
      ]);
      if (formatHasVideo) {
        args.addAll(<String>['--merge-output-format', 'mp4']);
        if (subtitles) {
          args.addAll(<String>[
            '--write-subs',
            '--write-auto-subs',
            '--sub-langs',
            'ar.*,en.*',
            '--embed-subs',
            '--convert-subs',
            'srt',
          ]);
        }
      }
    } else if (quality == 'audio') {
      args.addAll(<String>[
        '-f',
        'ba[protocol^=https]/ba/b',
        '-x',
        '--audio-format',
        audioFormat.isEmpty ? 'mp3' : audioFormat,
        '--audio-quality',
        audioQuality.isEmpty ? '0' : audioQuality,
      ]);
    } else {
      final height = switch (quality) {
        '2160' => 2160,
        '1080' => 1080,
        '720' => 720,
        '480' => 480,
        '320' => 320,
        _ => 0,
      };
      args.addAll(<String>[
        '-f',
        height > 0
            ? 'bv*[protocol^=https][height<=$height][ext=mp4]+'
                'ba[protocol^=https][ext=m4a]/'
                'bv*[protocol^=https][height<=$height]+'
                'ba[protocol^=https]/'
                'bv*[height<=$height][ext=mp4]+ba[ext=m4a]/'
                'b[height<=$height][ext=mp4]/'
                'bv*[height<=$height]+ba/b[height<=$height]/b'
            : 'bv*[protocol^=https][ext=mp4]+ba[protocol^=https][ext=m4a]/'
                'bv*[protocol^=https]+ba[protocol^=https]/'
                'bv*[ext=mp4]+ba[ext=m4a]/b[ext=mp4]/bv*+ba/b',
        '--merge-output-format',
        'mp4',
      ]);
      if (subtitles) {
        args.addAll(<String>[
          '--write-subs',
          '--write-auto-subs',
          '--sub-langs',
          'ar.*,en.*',
          '--embed-subs',
          '--convert-subs',
          'srt',
        ]);
      }
    }
    args.add(url);
    return args;
  }

  static String _tail(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'\x1B\[[0-9;]*[A-Za-z]'), '')
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final important = cleaned
        .where((l) =>
            l.startsWith('ERROR:') ||
            l.contains('Unsupported URL') ||
            l.contains('Sign in') ||
            l.toLowerCase().contains('not available'))
        .toList();
    final pick = (important.isEmpty ? cleaned : important).reversed
        .take(3)
        .toList()
        .reversed
        .join('\n');
    return pick.length > 600 ? pick.substring(pick.length - 600) : pick;
  }
}
