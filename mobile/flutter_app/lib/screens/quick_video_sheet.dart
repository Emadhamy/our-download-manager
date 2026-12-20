// «تحميل سريع» — the sheet shown when a video link is shared into ODM (or
// tapped from the clipboard banner). It probes the link and offers a few
// one-tap choices (video quality / audio format) without opening the full
// video screen. «كل الصيغ والخيارات» opens [VideoScreen] for the raw yt-dlp
// format list.
//
// The download itself lives in [VideoEngine], so closing this sheet never
// stops it.

import 'dart:async';

import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';

import '../data/app_settings.dart';
import '../data/file_opener.dart';
import '../data/odm_storage.dart';
import '../data/video_engine.dart';
import '../l10n/odm_strings.dart';
import '../theme/theme.dart';
import '../utils/errors.dart';
import '../utils/format.dart';
import '../widgets/video_task_card.dart';
import 'folder_screen.dart';
import 'video_screen.dart';

class QuickVideoSheet extends StatefulWidget {
  const QuickVideoSheet({
    super.key,
    required this.url,
    required this.hostContext,
    this.engine,
  });

  final String url;
  final BuildContext hostContext;

  /// Test seam — defaults to the shared [VideoEngine.instance].
  final VideoEngine? engine;

  static Future<void> show(
    BuildContext context, {
    required String url,
    VideoEngine? engine,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: OdmGlass.scrimFor(Theme.of(context).brightness),
      builder: (_) => QuickVideoSheet(
        url: url,
        hostContext: context,
        engine: engine,
      ),
    );
  }

  @override
  State<QuickVideoSheet> createState() => _QuickVideoSheetState();
}

class _QuickVideoSheetState extends State<QuickVideoSheet> {
  late final VideoEngine _engine;
  VideoProbeInfo? _info;
  String? _error;
  bool _probing = true;
  bool _starting = false;
  VideoTask? _task;
  Timer? _retry;

  @override
  void initState() {
    super.initState();
    _engine = widget.engine ?? VideoEngine.instance;
    unawaited(_probe());
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  Future<void> _probe({int attempt = 0}) async {
    if (!mounted) return;
    setState(() {
      _probing = true;
      _error = null;
    });
    try {
      final info = await _engine.probe(widget.url);
      if (!mounted) return;
      setState(() {
        _info = info;
        _probing = false;
      });
    } catch (e) {
      if (!mounted) return;
      final raw = e is VideoException ? e.message : e.toString();
      final stillLoading = raw.contains('not_ready') ||
          _engine.helperState == VideoHelperState.loading;
      if (stillLoading && attempt < 6) {
        _retry?.cancel();
        _retry = Timer(const Duration(milliseconds: 1500), () {
          if (mounted) unawaited(_probe(attempt: attempt + 1));
        });
        setState(() => _probing = true);
        return;
      }
      setState(() {
        _probing = false;
        _error = raw;
      });
    }
  }

  Future<void> _start({
    required String quality,
    String audioFormat = 'mp3',
    String audioQuality = '0',
  }) async {
    final info = _info;
    if (info == null || _starting) return;
    setState(() => _starting = true);
    try {
      final base = await OdmStorage.downloadBaseDir();
      final cfg = AppSettings.instance.config;
      final dir = cfg.organizeByCategory ? '$base/Videos' : base;
      final task = _engine.startDownload(
        url: info.webpageUrl.isNotEmpty ? info.webpageUrl : widget.url,
        title: info.title,
        quality: quality,
        audioFormat: audioFormat,
        audioQuality: audioQuality,
        subtitles: cfg.videoSubtitles,
        playlist: false,
        outputDir: dir,
        videoId: info.id,
      );
      if (!mounted) return;
      setState(() => _task = task);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e is VideoException ? e.message : e.toString());
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  void _openFullScreen() {
    final navigator = Navigator.of(context);
    final info = _info;
    navigator.pop();
    // Hand over the probe result so the full screen doesn't search twice.
    VideoScreen.show(
      widget.hostContext,
      initialUrl: widget.url,
      initialInfo: info,
    );
  }

  String _friendlyError(BuildContext context, String raw) {
    if (raw.contains('not_ready') || raw.contains('loading')) {
      return context.s.t('video_engine_loading');
    }
    if (raw.contains('403') || raw.toLowerCase().contains('forbidden')) {
      return context.s.t('video_error_403');
    }
    if (raw == 'bad_url') return context.s.t('video_bad_url');
    if (raw == 'desktop_helper_missing') {
      return context.s.t('video_engine_desktop_note');
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? context.s.t('quick_failed') : trimmed;
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final s = context.s;
    final isDark = context.isDark;
    final secondary =
        isDark ? Colors.white.withValues(alpha: 0.76) : OdmColors.lightTextSecondary;
    return Padding(
      padding: EdgeInsets.only(
        left: 10,
        right: 10,
        bottom: 10 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: OdmGlassSurface(
        level: OdmGlassLevel.strong,
        borderRadius: OdmShapes.xl,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    borderRadius: OdmShapes.pill,
                    color: (isDark ? Colors.white : Colors.black)
                        .withValues(alpha: 0.22),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Icon(
                    Icons.bolt_rounded,
                    size: 20,
                    color: OdmColors.accentText(isDark),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(s.t('quick_title'), style: text.titleLarge),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    tooltip: s.t('quick_close'),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
              Text(
                s.t('quick_sub'),
                style: text.labelSmall?.copyWith(color: secondary),
              ),
              const SizedBox(height: 12),
              if (_task != null)
                ListenableBuilder(
                  listenable: _engine,
                  builder: (context, _) => _progress(context, _task!),
                )
              else if (_probing)
                _loading(context)
              else if (_error != null)
                _errorCard(context)
              else if (_info != null)
                _choices(context, _info!),
              const SizedBox(height: 10),
              Text(
                s.t('quick_background'),
                style: text.labelSmall?.copyWith(color: secondary),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _loading(BuildContext context) {
    final text = context.odmText;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        children: <Widget>[
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Text(context.s.t('quick_probing'), style: text.bodySmall),
        ],
      ),
    );
  }

  Widget _errorCard(BuildContext context) {
    final text = context.odmText;
    final s = context.s;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          s.t('quick_failed'),
          style: text.titleSmall?.copyWith(color: OdmColors.error),
        ),
        const SizedBox(height: 4),
        Text(
          _friendlyError(context, _error!),
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: text.labelSmall?.copyWith(
            color: context.isDark
                ? Colors.white.withValues(alpha: 0.76)
                : OdmColors.lightTextSecondary,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _openFullScreen,
                icon: const Icon(Icons.tune_rounded, size: 18),
                label: Text(s.t('quick_open_full')),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: Text(s.t('quick_close')),
            ),
          ],
        ),
      ],
    );
  }

  Widget _choices(BuildContext context, VideoProbeInfo info) {
    final text = context.odmText;
    final s = context.s;
    final isDark = context.isDark;
    final secondary =
        isDark ? Colors.white.withValues(alpha: 0.76) : OdmColors.lightTextSecondary;
    // Offer 4K only when the source actually has a 4K stream.
    final show4k = info.formats.any((f) => f.hasVideo && f.height >= 2160);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            if (info.thumbnail.isNotEmpty)
              ClipRRect(
                borderRadius: OdmShapes.sm,
                child: SizedBox(
                  width: 92,
                  height: 52,
                  child: Image.network(
                    info.thumbnail,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => ColoredBox(
                      color: Colors.black.withValues(alpha: 0.25),
                      child: const Icon(
                        Icons.movie_rounded,
                        size: 24,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ),
              ),
            if (info.thumbnail.isNotEmpty) const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    info.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    <String>[
                      if (info.uploader.isNotEmpty) info.uploader,
                      if (info.duration > 0) formatDuration(info.duration),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelSmall?.copyWith(color: secondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(s.t('quick_video_group'), style: text.titleSmall),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            _option(
              context,
              icon: Icons.auto_awesome_rounded,
              label: s.t('quick_best'),
              onTap: () => _start(quality: 'best'),
            ),
            if (show4k)
              _option(
                context,
                icon: Icons.four_k_rounded,
                label: '4K',
                onTap: () => _start(quality: '2160'),
              ),
            _option(
              context,
              icon: Icons.hd_rounded,
              label: '1080p',
              onTap: () => _start(quality: '1080'),
            ),
            _option(
              context,
              icon: Icons.hd_outlined,
              label: '720p',
              onTap: () => _start(quality: '720'),
            ),
            _option(
              context,
              icon: Icons.sd_rounded,
              label: '480p',
              onTap: () => _start(quality: '480'),
            ),
            _option(
              context,
              icon: Icons.sd_outlined,
              label: '320p',
              onTap: () => _start(quality: '320'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(s.t('quick_audio_group'), style: text.titleSmall),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final kbps in const <int>[320, 256, 192, 128])
              _option(
                context,
                icon: Icons.audiotrack_rounded,
                label: 'MP3 $kbps',
                onTap: () => _start(
                  quality: 'audio',
                  audioFormat: 'mp3',
                  audioQuality: '${kbps}K',
                ),
              ),
            _option(
              context,
              icon: Icons.audiotrack_outlined,
              label: 'M4A',
              onTap: () => _start(quality: 'audio', audioFormat: 'm4a'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _openFullScreen,
            icon: const Icon(Icons.list_rounded, size: 18),
            label: Text(s.t('quick_open_full')),
          ),
        ),
      ],
    );
  }

  Widget _option(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return OutlinedButton.icon(
      onPressed: _starting ? null : onTap,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        visualDensity: VisualDensity.compact,
      ),
      icon: Icon(icon, size: 16),
      label: Text(label),
    );
  }

  Future<void> _openFolder(BuildContext context, String dir) async {
    final s = context.s;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final ok = await OdmFileOpener.openFolder(dir);
      if (!ok && context.mounted) {
        await FolderScreen.show(context, dir);
      }
    } on PlatformException catch (e) {
      final message = e.message?.trim();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            message != null && message.isNotEmpty
                ? message
                : s.t('open_folder_failed', <Object?>[describeError(e)]),
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.error,
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(s.t('open_folder_failed', <Object?>[describeError(e)])),
          behavior: SnackBarBehavior.floating,
          backgroundColor: OdmColors.error,
        ),
      );
    }
  }

  Widget _progress(BuildContext context, VideoTask task) {
    final text = context.odmText;
    final s = context.s;
    final isDark = context.isDark;
    final secondary =
        isDark ? Colors.white.withValues(alpha: 0.76) : OdmColors.lightTextSecondary;
    final pct = task.progress >= 0 ? task.progress : null;
    final String status;
    final Color color;
    switch (task.status) {
      case VideoTaskStatus.running:
        status = s.t('video_task_running');
        color = OdmColors.accentText(isDark);
      case VideoTaskStatus.merging:
        status = s.t('video_task_merging');
        color = OdmColors.warning;
      case VideoTaskStatus.paused:
        status = s.t('video_task_paused');
        color = OdmColors.warning;
      case VideoTaskStatus.done:
        status = s.t('video_task_done');
        color = OdmColors.success;
      case VideoTaskStatus.failed:
        status = s.t('video_task_failed');
        color = OdmColors.error;
      case VideoTaskStatus.cancelled:
        status = s.t('video_task_cancelled');
        color = secondary;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          task.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: text.titleSmall,
        ),
        const SizedBox(height: 4),
        Text(
          status,
          style: text.labelSmall?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (task.isActive ||
            task.status == VideoTaskStatus.paused ||
            task.status == VideoTaskStatus.cancelled) ...<Widget>[
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: OdmShapes.pill,
            child: LinearProgressIndicator(
              value: pct != null ? (pct / 100).clamp(0.0, 1.0) : null,
              minHeight: 6,
              backgroundColor: (isDark ? Colors.white : Colors.black)
                  .withValues(alpha: 0.12),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Text(
                pct != null ? localizeDigits('${pct.round()}%') : '…',
                style: text.labelSmall?.copyWith(color: secondary),
              ),
              if (task.eta > 0 && task.isActive) ...<Widget>[
                const SizedBox(width: 8),
                Text(
                  '${s.t('video_eta')} ${formatDuration(task.eta)}',
                  style: text.labelSmall?.copyWith(color: secondary),
                ),
              ],
            ],
          ),
        ],
        if (task.status == VideoTaskStatus.failed && task.error != null) ...[
          const SizedBox(height: 6),
          Text(
            task.error!,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: text.labelSmall?.copyWith(color: OdmColors.error),
          ),
        ],
        if (task.status != VideoTaskStatus.done) ...[
          const SizedBox(height: 4),
          VideoTaskActions(engine: _engine, task: task),
        ],
        if (task.status == VideoTaskStatus.done) ...<Widget>[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              if (task.files.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => OdmFileOpener.openFile(task.files.first)
                      .catchError((Object _) => false),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(s.t('video_open_file')),
                ),
              OutlinedButton.icon(
                onPressed: () => _openFolder(context, task.outputDir),
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: Text(s.t('video_open_folder')),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
