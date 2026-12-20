// «تحميل فيديو» — paste a video link, check it with yt-dlp, pick quality /
// audio format, and download with live progress (yt-dlp + ffmpeg).
//
// Android uses the bundled engine; desktop shells out to yt-dlp on PATH.
// All downloads live in [VideoEngine] so they keep going when the screen is
// closed and reappear when it is reopened.

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, PlatformException;
import 'package:material_ui/material_ui.dart';

import '../data/app_settings.dart';
import '../data/odm_storage.dart';
import '../data/video_engine.dart';
import '../l10n/odm_strings.dart';
import '../theme/theme.dart';
import '../utils/errors.dart';
import '../utils/format.dart';
import '../utils/url.dart';
import '../widgets/video_task_card.dart';

class VideoScreen extends StatefulWidget {
  const VideoScreen({
    super.key,
    this.initialUrl,
    this.initialInfo,
    this.engine,
  });

  final String? initialUrl;

  /// Already-probed info for [initialUrl] (e.g. handed over by the quick
  /// sheet): skips the redundant second probe and shows the formats directly.
  final VideoProbeInfo? initialInfo;

  /// Test seam — defaults to the shared [VideoEngine.instance].
  final VideoEngine? engine;

  static Future<void> show(
    BuildContext context, {
    String? initialUrl,
    VideoProbeInfo? initialInfo,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoScreen(
          initialUrl: initialUrl,
          initialInfo: initialInfo,
        ),
      ),
    );
  }

  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  final TextEditingController _url = TextEditingController();
  late final VideoEngine _engine;

  bool _probing = false;
  String? _probeError;
  VideoProbeInfo? _info;
  bool _subtitles = false;
  bool _playlist = false;
  bool _starting = false;
  bool _updating = false;
  bool _showFormats = true;
  VideoFormatInfo? _format;

  @override
  void initState() {
    super.initState();
    _engine = widget.engine ?? VideoEngine.instance;
    final cfg = AppSettings.instance.config;
    _subtitles = cfg.videoSubtitles;
    _playlist = cfg.videoPlaylist;
    unawaited(_engine.refreshStatus());
    final pre = widget.initialInfo;
    final initial = pre != null && pre.webpageUrl.isNotEmpty
        ? pre.webpageUrl
        : widget.initialUrl;
    if (initial != null && initial.isNotEmpty) {
      _url.text = normalizeUrlInput(initial);
    }
    if (pre != null) {
      // Handed over by the quick sheet — no need to hit yt-dlp again.
      _info = pre;
      _showFormats = true;
    } else if (initial != null && initial.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _probe();
      });
    }
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  String _friendlyError(BuildContext context, Object e) {
    final s = context.s;
    final raw = e is VideoException
        ? e.message
        : e is PlatformException
            ? (e.message ?? e.code)
            : describeError(e);
    switch (raw) {
      case 'bad_url':
        return s.t('video_bad_url');
      case 'probe_failed':
        return s.t('video_probe_failed');
      case 'desktop_helper_missing':
        return s.t('video_engine_desktop_note');
      case 'not_ready':
        return s.t('video_engine_loading');
    }
    if (raw.contains('403') || raw.toLowerCase().contains('forbidden')) {
      return s.t('video_error_403');
    }
    // Media errors are mostly English; keep them readable in English too.
    final trimmed = raw.trim();
    return trimmed.isEmpty ? s.t('video_probe_failed') : trimmed;
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    final link = extractUrlsFromText(text);
    final value = link.isNotEmpty ? link.first : text;
    setState(() {
      _url.text = normalizeUrlInput(value);
      _probeError = null;
    });
    await _probe();
  }

  Future<void> _probe() async {
    final raw = _url.text.trim();
    if (raw.isEmpty) {
      setState(() => _probeError = context.s.t('video_url_required'));
      return;
    }
    final url = normalizeUrlInput(raw);
    if (url.isEmpty || !url.contains('://')) {
      setState(() => _probeError = context.s.t('video_bad_url'));
      return;
    }
    setState(() {
      _probing = true;
      _probeError = null;
      _info = null;
      _format = null;
    });
    try {
      final info = await _engine.probe(url);
      if (!mounted) return;
      setState(() {
        _info = info;
        _showFormats = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _probeError = _friendlyError(context, e));
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  Future<void> _start() async {
    final info = _info;
    if (info == null || _starting) return;
    setState(() => _starting = true);
    try {
      final base = await OdmStorage.downloadBaseDir();
      final cfg = AppSettings.instance.config;
      final dir = cfg.organizeByCategory ? '$base/Videos' : base;
      // Remember the user's choices for next time (also in settings).
      unawaited(
        AppSettings.instance.update(<String, Object?>{
          'video_subtitles': _subtitles,
          'video_playlist': _playlist,
        }).catchError((Object _) {}),
      );
      final fmt = _format;
      // Synthetic rows like `convert:mp3:320` (or `convert:flac`) ask yt-dlp
      // to extract the best audio and convert it (site-native audio is
      // usually opus/m4a only, and MP3 is always a conversion).
      final convertParts =
          fmt != null && fmt.formatId.startsWith('convert:')
              ? fmt.formatId.split(':')
              : const <String>[];
      final converting = convertParts.isNotEmpty;
      final convertFormat = converting && convertParts.length > 1
          ? convertParts[1]
          : '';
      final convertBitrate = converting && convertParts.length > 2
          ? '${convertParts[2]}K'
          : '0';
      _engine.startDownload(
        url: info.webpageUrl.isNotEmpty ? info.webpageUrl : _url.text.trim(),
        title: info.title,
        // No preset chips: an explicit [formatId] wins; otherwise yt-dlp
        // picks the best video+audio automatically.
        quality: converting ? 'audio' : 'best',
        audioFormat: converting ? convertFormat : 'mp3',
        audioQuality: convertBitrate,
        subtitles: _subtitles,
        playlist: _playlist,
        outputDir: dir,
        formatId: converting ? '' : (fmt?.formatId ?? ''),
        formatHasVideo: converting ? false : (fmt?.hasVideo ?? false),
        formatHasAudio: converting ? false : (fmt?.hasAudio ?? false),
        videoId: info.id,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _probeError = _friendlyError(context, e));
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _updateEngine() async {
    if (_updating) return;
    setState(() => _updating = true);
    try {
      await _engine.update();
      if (!mounted) return;
      setState(() => _probeError = null);
      await _probe();
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _probeError =
            '${context.s.t('video_update_failed')}: ${_friendlyError(context, e)}',
      );
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final s = context.s;
    final isDark = context.isDark;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: OdmWallpaper(
        intensity: isDark ? 1.0 : 0.7,
        child: SafeArea(
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: <Widget>[
                    OdmGlassSurface(
                      level: OdmGlassLevel.subtle,
                      borderRadius: OdmShapes.pill,
                      child: IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back_rounded, size: 20),
                        tooltip: s.t('back'),
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints.tightFor(width: 38, height: 38),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        s.t('video_title'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.headlineSmall,
                      ),
                    ),
                    const SizedBox(width: 8),
                    ListenableBuilder(
                      listenable: _engine,
                      builder: (context, _) => _StatusChip(engine: _engine),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: _engine,
                  builder: (context, _) {
                    final helper = _engine.helperState;
                    final tasks = _engine.tasks;
                    return ListView(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                      children: <Widget>[
                        Text(
                          s.t('video_sub'),
                          style: text.bodySmall?.copyWith(
                            color: isDark
                                ? OdmColors.darkTextSecondary
                                : OdmColors.lightTextSecondary,
                          ),
                        ),
                        const SizedBox(height: 12),
                        _urlCard(context),
                        if (_probeError != null) ...<Widget>[
                          const SizedBox(height: 8),
                          Text(
                            _probeError!,
                            style: text.labelMedium
                                ?.copyWith(color: OdmColors.error),
                          ),
                          if (_engine.isAndroid &&
                              _engine.helperState == VideoHelperState.ready)
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: TextButton.icon(
                                onPressed: _updating ? null : _updateEngine,
                                icon: _updating
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.system_update_rounded,
                                        size: 16,
                                      ),
                                label: Text(
                                  _updating
                                      ? s.t('video_updating')
                                      : s.t('video_update'),
                                ),
                              ),
                            ),
                        ],
                        if (helper == VideoHelperState.loading) ...<Widget>[
                          const SizedBox(height: 12),
                          _helperNote(
                            context,
                            spinner: true,
                            title: s.t('video_engine_loading'),
                            body: s.t('video_engine_init_note'),
                          ),
                        ],
                        if (helper == VideoHelperState.missing ||
                            helper == VideoHelperState.error) ...<Widget>[
                          const SizedBox(height: 12),
                          _helperNote(
                            context,
                            title: s.t('video_engine_missing'),
                            body: !_engine.isAndroid
                                ? s.t('video_engine_desktop_note')
                                : (s.t('video_engine_error') +
                                    (_engine.helperError != null
                                        ? '\n${_engine.helperError}'
                                        : '')),
                          ),
                        ],
                        if (_info != null) ...<Widget>[
                          const SizedBox(height: 14),
                          _infoCard(context),
                        ],
                        const SizedBox(height: 18),
                        Text(s.t('video_tasks'), style: text.titleSmall),
                        const SizedBox(height: 8),
                        if (tasks.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Text(
                              s.t('video_no_tasks'),
                              style: text.labelSmall?.copyWith(
                                color: isDark
                                    ? OdmColors.darkTextSecondary
                                    : OdmColors.lightTextSecondary,
                              ),
                            ),
                          )
                        else
                          for (final t in tasks)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: VideoTaskCard(engine: _engine, task: t),
                            ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _helperNote(
    BuildContext context, {
    required String title,
    required String body,
    bool spinner = false,
  }) {
    final text = context.odmText;
    final isDark = context.isDark;
    return OdmGlassSurface(
      level: OdmGlassLevel.subtle,
      borderRadius: OdmShapes.lg,
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (spinner)
            const Padding(
              padding: EdgeInsets.all(2),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            const Icon(
              Icons.movie_filter_outlined,
              size: 20,
              color: OdmColors.warning,
            ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: text.titleSmall),
                const SizedBox(height: 2),
                Text(
                  body,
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
    );
  }

  Widget _urlCard(BuildContext context) {
    final text = context.odmText;
    final s = context.s;
    final isDark = context.isDark;
    final hint =
        isDark ? OdmColors.darkTextTertiary : OdmColors.lightTextTertiary;
    return OdmGlassSurface(
      level: OdmGlassLevel.subtle,
      borderRadius: OdmShapes.lg,
      padding: const EdgeInsets.all(12),
      child: Column(
        children: <Widget>[
          TextField(
            controller: _url,
            style: text.bodyMedium,
            textDirection: TextDirection.ltr,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _probe(),
            decoration: InputDecoration(
              hintText: s.t('video_url_hint'),
              hintStyle: text.bodyMedium?.copyWith(color: hint),
              prefixIcon: Icon(Icons.link_rounded, size: 20, color: hint),
              suffixIcon: IconButton(
                onPressed: _probing ? null : _paste,
                tooltip: s.t('video_paste'),
                icon: Icon(Icons.content_paste_rounded, size: 18, color: hint),
              ),
              border: InputBorder.none,
              isDense: true,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _probing ? null : _probe,
              icon: _probing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.search_rounded, size: 18),
              label: Text(
                _probing ? s.t('video_probing') : s.t('video_probe'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoCard(BuildContext context) {
    final text = context.odmText;
    final s = context.s;
    final isDark = context.isDark;
    final info = _info!;
    final thumb = info.thumbnail;
    return OdmGlassSurface(
      level: OdmGlassLevel.regular,
      borderRadius: OdmShapes.lg,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (thumb.isNotEmpty) ...<Widget>[
            ClipRRect(
              borderRadius: OdmShapes.md,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Image.network(
                  thumb,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => ColoredBox(
                    color: Colors.black.withValues(alpha: 0.25),
                    child: const Center(
                      child: Icon(
                        Icons.movie_rounded,
                        size: 40,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          Text(
            info.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: text.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            <String>[
              if (info.uploader.isNotEmpty) info.uploader,
              if (info.duration > 0) formatDuration(info.duration),
            ].join(' · '),
            style: text.labelSmall?.copyWith(
              color: isDark
                  ? OdmColors.darkTextSecondary
                  : OdmColors.lightTextSecondary,
            ),
          ),
          const SizedBox(height: 12),
          _formatsSection(context),
          if (_format == null || _format!.hasVideo) ...<Widget>[
            const SizedBox(height: 8),
            _switchRow(
              context,
              label: s.t('video_subs'),
              value: _subtitles,
              onChanged: (v) => setState(() => _subtitles = v),
            ),
          ],
          _switchRow(
            context,
            label: s.t('video_playlist'),
            value: _playlist,
            onChanged: (v) => setState(() => _playlist = v),
          ),
          if (_playlist)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                s.t('video_playlist_note'),
                style: text.labelSmall?.copyWith(
                  color: isDark
                      ? OdmColors.darkTextSecondary
                      : OdmColors.lightTextSecondary,
                ),
              ),
            ),
          if (_format != null) ...<Widget>[
            const SizedBox(height: 4),
            Row(
              children: <Widget>[
                Icon(
                  Icons.check_circle_rounded,
                  size: 16,
                  color: OdmColors.accentText(isDark),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${s.t('video_format_selected')}: ${_formatTitle(context, _format!)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelSmall?.copyWith(
                      color: OdmColors.accentText(isDark),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _format = null),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  child: Text(s.t('video_format_clear')),
                ),
              ],
            ),
          ],
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _starting ? null : _start,
              icon: const Icon(Icons.download_rounded, size: 20),
              label: Text(
                _format != null && !_format!.hasVideo
                    ? s.t('video_download_audio')
                    : s.t('video_download'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Site-native audio is usually opus/m4a; MP3/FLAC are conversions done by
  // ffmpeg from the best audio stream, so they always appear at the top of
  // the «صوت» group.
  static const List<VideoFormatInfo> _audioConversions = <VideoFormatInfo>[
    VideoFormatInfo(
      formatId: 'convert:mp3:320',
      ext: 'mp3',
      height: 0,
      width: 0,
      fps: 0,
      vcodec: 'none',
      acodec: 'mp3',
      filesize: 0,
      note: '',
      tbr: 0,
      abr: 320,
    ),
    VideoFormatInfo(
      formatId: 'convert:mp3:256',
      ext: 'mp3',
      height: 0,
      width: 0,
      fps: 0,
      vcodec: 'none',
      acodec: 'mp3',
      filesize: 0,
      note: '',
      tbr: 0,
      abr: 256,
    ),
    VideoFormatInfo(
      formatId: 'convert:mp3:192',
      ext: 'mp3',
      height: 0,
      width: 0,
      fps: 0,
      vcodec: 'none',
      acodec: 'mp3',
      filesize: 0,
      note: '',
      tbr: 0,
      abr: 192,
    ),
    VideoFormatInfo(
      formatId: 'convert:mp3:128',
      ext: 'mp3',
      height: 0,
      width: 0,
      fps: 0,
      vcodec: 'none',
      acodec: 'mp3',
      filesize: 0,
      note: '',
      tbr: 0,
      abr: 128,
    ),
    VideoFormatInfo(
      formatId: 'convert:flac',
      ext: 'flac',
      height: 0,
      width: 0,
      fps: 0,
      vcodec: 'none',
      acodec: 'flac',
      filesize: 0,
      note: '',
      tbr: 0,
      abr: 0,
    ),
  ];

  Widget _formatsSection(BuildContext context) {
    final text = context.odmText;
    final s = context.s;
    final isDark = context.isDark;
    final secondary = isDark
        ? Colors.white.withValues(alpha: 0.80)
        : OdmColors.lightTextSecondary;
    final formats = _sortedFormats(_info?.formats ?? const <VideoFormatInfo>[]);
    if (formats.isEmpty) return const SizedBox.shrink();
    final videos = formats.where((f) => f.hasVideo).toList();
    final audios = <VideoFormatInfo>[
      ..._audioConversions,
      ...formats.where((f) => !f.hasVideo),
    ];
    final total = videos.length + audios.length;
    // Bounded so a 60-format list can't push the download button far below
    // the fold; the inner list scrolls on its own.
    final listHeight = total <= 4 ? total * 64.0 + 80 : 340.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(s.t('video_formats'), style: text.titleSmall),
            ),
            Text(
              '$total ${s.t('video_formats_count')}',
              style: text.labelSmall?.copyWith(
                color: secondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 4),
            TextButton(
              onPressed: () => setState(() => _showFormats = !_showFormats),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              child: Text(
                _showFormats
                    ? s.t('video_hide_formats')
                    : s.t('video_show_formats'),
              ),
            ),
          ],
        ),
        Text(
          s.t('video_formats_sub'),
          style: text.labelSmall?.copyWith(color: secondary),
        ),
        if (_showFormats) ...<Widget>[
          const SizedBox(height: 8),
          SizedBox(
            height: listHeight,
            child: SingleChildScrollView(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                if (videos.isNotEmpty) ...<Widget>[
                  _formatGroupHeader(
                    context,
                    s.t('video_section_video'),
                    videos.length,
                  ),
                  for (final f in videos)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _formatRow(context, f),
                    ),
                ],
                if (videos.isNotEmpty && audios.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Divider(
                      height: 1,
                      thickness: 1,
                      color: (isDark ? Colors.white : Colors.black)
                          .withValues(alpha: 0.14),
                    ),
                  ),
                if (audios.isNotEmpty) ...<Widget>[
                  _formatGroupHeader(
                    context,
                    s.t('video_section_audio'),
                    audios.length,
                  ),
                  for (final f in audios)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _formatRow(context, f),
                    ),
                ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            s.t('video_format_note'),
            style: text.labelSmall?.copyWith(color: secondary),
          ),
          if (_format == null) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              s.t('video_auto_note'),
              style: text.labelSmall?.copyWith(color: secondary),
            ),
          ],
        ],
      ],
    );
  }

  Widget _formatGroupHeader(BuildContext context, String label, int count) {
    final text = context.odmText;
    final isDark = context.isDark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, top: 2),
      child: Row(
        children: <Widget>[
          Container(
            width: 3,
            height: 14,
            decoration: BoxDecoration(
              color: OdmColors.accentText(isDark),
              borderRadius: OdmShapes.pill,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: text.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: isDark
                  ? OdmColors.darkTextPrimary
                  : OdmColors.lightTextPrimary,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: text.labelSmall?.copyWith(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.80)
                  : OdmColors.lightTextSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  static List<VideoFormatInfo> _sortedFormats(List<VideoFormatInfo> raw) {
    final list = List<VideoFormatInfo>.of(raw);
    list.sort((a, b) {
      if (a.hasVideo != b.hasVideo) return a.hasVideo ? -1 : 1;
      if (a.hasVideo && b.hasVideo) {
        if (a.height != b.height) return b.height.compareTo(a.height);
        return b.tbr.compareTo(a.tbr);
      }
      return (b.abr > 0 ? b.abr : b.tbr)
          .compareTo(a.abr > 0 ? a.abr : a.tbr);
    });
    return list;
  }

  String _formatTitle(BuildContext context, VideoFormatInfo f) {
    if (f.formatId.startsWith('convert:')) {
      // Synthetic conversions: «MP3 · 320 kbps», or just «FLAC».
      final parts = f.formatId.split(':');
      final ext = f.ext.isEmpty ? parts[1] : f.ext;
      final title = ext.toUpperCase();
      return parts.length > 2 ? '$title · ${parts[2]} kbps' : title;
    }
    if (!f.hasVideo) {
      // Inside the «صوت» group the extension is the recognisable title.
      return f.ext.isEmpty
          ? context.s.t('video_format_audio_only')
          : f.ext.toUpperCase();
    }
    return f.ext.isEmpty
        ? f.resolutionLabel
        : '${f.resolutionLabel} · ${f.ext.toUpperCase()}';
  }

  String _formatSubtitle(BuildContext context, VideoFormatInfo f) {
    if (f.formatId.startsWith('convert:')) {
      return context.s.t('video_convert_note');
    }
    final resolution = f.resolutionLabel;
    final note = f.note.trim();
    final parts = <String>[
      if (f.codecLabel.isNotEmpty) f.codecLabel,
      if (f.filesize > 0) formatBytes(BigInt.from(f.filesize)),
      if (f.abr > 0) '${f.abr} kbps' else if (f.tbr > 0) '${f.tbr} kbps',
      if (note.isNotEmpty && note != resolution && note != '${f.height}p')
        note,
    ];
    return parts.join(' · ');
  }

  Widget _formatRow(BuildContext context, VideoFormatInfo f) {
    final text = context.odmText;
    final s = context.s;
    final isDark = context.isDark;
    final selected = _format?.formatId == f.formatId;
    // Brighter than the usual secondary text: these small labels sit on
    // translucent glass over the wallpaper, where dim grey was hard to read.
    final secondary = isDark
        ? Colors.white.withValues(alpha: 0.80)
        : OdmColors.lightTextSecondary;
    final subtitle = _formatSubtitle(context, f);
    return GestureDetector(
      onTap: () => setState(() => _format = selected ? null : f),
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: OdmMotion.fast,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: OdmShapes.md,
          color: selected
              ? OdmColors.accentBlue.withValues(alpha: isDark ? 0.26 : 0.14)
              : (isDark ? Colors.white : Colors.black)
                  .withValues(alpha: isDark ? 0.09 : 0.05),
          border: Border.all(
            color: selected
                ? OdmColors.accentBlue
                : (isDark ? Colors.white : Colors.black)
                    .withValues(alpha: isDark ? 0.16 : 0.10),
          ),
        ),
        child: Row(
          children: <Widget>[
            Icon(
              f.hasVideo
                  ? Icons.videocam_rounded
                  : Icons.audiotrack_rounded,
              size: 18,
              color: selected
                  ? OdmColors.accentText(isDark)
                  : secondary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    _formatTitle(context, f),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelMedium?.copyWith(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: isDark
                          ? OdmColors.darkTextPrimary
                          : OdmColors.lightTextPrimary,
                    ),
                  ),
                  if (subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelSmall?.copyWith(color: secondary),
                    ),
                ],
              ),
            ),
            if (f.hasVideo)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 6),
                child: _formatBadge(
                  context,
                  label: f.hasAudio
                      ? s.t('video_fmt_av')
                      : s.t('video_fmt_merge'),
                  color: f.hasAudio ? OdmColors.success : OdmColors.warning,
                ),
              ),
            if (selected)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 4),
                child: Icon(
                  Icons.check_circle_rounded,
                  size: 18,
                  color: OdmColors.accentText(isDark),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _formatBadge(
    BuildContext context, {
    required String label,
    required Color color,
  }) {
    final isDark = context.isDark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: OdmShapes.pill,
        color: color.withValues(alpha: isDark ? 0.20 : 0.14),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        style: context.odmText.labelSmall?.copyWith(
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  Widget _switchRow(
    BuildContext context, {
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Row(
      children: <Widget>[
        Expanded(child: Text(label, style: context.odmText.bodySmall)),
        Switch(value: value, onChanged: onChanged),
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.engine});
  final VideoEngine engine;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final isDark = context.isDark;
    final state = engine.helperState;
    final String label;
    final Color color;
    switch (state) {
      case VideoHelperState.ready:
        label = s.t('video_engine_ready');
        color = OdmColors.success;
      case VideoHelperState.loading:
        label = s.t('video_engine_loading');
        color = OdmColors.warning;
      case VideoHelperState.missing:
      case VideoHelperState.error:
        label = s.t('video_engine_missing');
        color = OdmColors.error;
    }
    return OdmGlassSurface(
      level: OdmGlassLevel.subtle,
      borderRadius: OdmShapes.pill,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 130),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.odmText.labelSmall?.copyWith(
                color: isDark
                    ? OdmColors.darkTextPrimary
                    : OdmColors.lightTextPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
