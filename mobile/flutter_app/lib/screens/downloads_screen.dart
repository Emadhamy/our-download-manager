// The main screen: the live downloads list. Wired to [DownloadsController],
// so it shows real transfers with real progress, and the FAB opens the
// add-download sheet.
//
// Phase 9.9: instant search (file name / URL) + status filter chips.

import 'dart:async';

import 'package:flutter/services.dart'
    show Clipboard, KeyDownEvent, KeyEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../bridge/dto.dart';
import '../data/app_settings.dart';
import '../data/share_intents.dart';
import '../data/downloads_controller.dart';
import '../data/video_engine.dart';
import '../l10n/odm_strings.dart';
import '../data/odm_storage.dart';
import '../theme/theme.dart';
import '../utils/format.dart';
import '../utils/url.dart';
import '../utils/search.dart';
import '../widgets/download_card.dart';
import '../widgets/video_task_card.dart';
import 'add_download_sheet.dart';
import 'download_location_sheet.dart';
import 'settings_screen.dart';
import 'shared_links_sheet.dart';
import 'history_screen.dart';
import 'queues_screen.dart';
import 'quick_video_sheet.dart';
import 'video_screen.dart';

class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({
    super.key,
    required this.controller,
    required this.onToggleTheme,
    required this.isDark,
    this.videoEngine,
    this.embedded = false,
    this.searchFocusNode,
    this.listFocusNode,
  });

  final DownloadsController controller;
  final VoidCallback onToggleTheme;
  final bool isDark;

  /// Test seam — defaults to the shared [VideoEngine.instance].
  final VideoEngine? videoEngine;

  /// When true the screen is rendered inside [DesktopShell]: the mobile
  /// header, FAB and wallpaper are hidden and the list gains keyboard
  /// selection (arrows + Space = pause/resume, Delete = cancel).
  final bool embedded;

  /// Optional focus node for the search field (Ctrl+F on desktop).
  final FocusNode? searchFocusNode;

  /// Optional focus node for the list (desktop keyboard selection).
  final FocusNode? listFocusNode;

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen>
    with WidgetsBindingObserver {
  final TextEditingController _search = TextEditingController();
  late final VideoEngine _videoEngine;
  String _filter = 'all';

  String? _lastClipboardSuggestion;
  String? _clipboardUrl;
  Timer? _clipboardTimer;
  bool _checkingClipboard = false;

  // Desktop keyboard selection: the key of the highlighted row
  // (`d:<download id>` or `v:<video task id>`).
  late final FocusNode _listFocus;
  late final bool _ownsListFocus;
  String? _selectedKey;

  // Android share-sheet: links shared into ODM from any app/browser.
  StreamSubscription<List<String>>? _shareSub;
  final List<String> _pendingSharedUrls = <String>[];
  bool _showingShared = false;

  @override
  void initState() {
    super.initState();
    _videoEngine = widget.videoEngine ?? VideoEngine.instance;
    _ownsListFocus = widget.listFocusNode == null;
    _listFocus = widget.listFocusNode ?? FocusNode(debugLabel: 'downloads-list');
    WidgetsBinding.instance.addObserver(this);
    // Clipboard capture (Settings → General): if a link was copied, offer
    // to download it as soon as the app opens / returns to foreground.
    // Android share intents: links shared to ODM (any browser/app) open the
    // glass add-sheet (single) or the multi-link glass sheet (several).
    _shareSub = ShareIntents.stream.listen(_onSharedTexts);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkClipboard();
      ShareIntents.drain();
    });
  }

  Future<void> _onSharedTexts(List<String> texts) async {
    final urls = <String>[];
    for (final t in texts) {
      for (final u in extractUrlsFromText(t)) {
        if (!urls.contains(u)) urls.add(u);
      }
    }
    if (urls.isEmpty || !mounted) return;
    for (final u in urls) {
      if (!_pendingSharedUrls.contains(u)) _pendingSharedUrls.add(u);
    }
    await _drainSharedUrls();
  }

  Future<void> _drainSharedUrls() async {
    if (_showingShared || !mounted || _pendingSharedUrls.isEmpty) return;
    _showingShared = true;
    try {
      while (mounted && _pendingSharedUrls.isNotEmpty) {
        final batch = List<String>.from(_pendingSharedUrls);
        _pendingSharedUrls.clear();
        if (batch.length == 1) {
          if (isVideoSiteUrl(batch.single)) {
            // A video page shared from a browser → a compact quick-download
            // sheet (video quality / audio format, or «all formats» for the
            // full video screen) — the Android replacement for the desktop
            // floating pill.
            await QuickVideoSheet.show(context, url: batch.single);
            if (mounted) widget.controller.refresh();
          } else {
            await AddDownloadSheet.show(
              context,
              widget.controller,
              initialUrl: batch.single,
              fromShare: true,
            );
          }
        } else {
          await SharedLinksSheet.show(
            context,
            widget.controller,
            urls: batch,
          );
        }
      }
    } finally {
      _showingShared = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkClipboard();
    }
  }

  Future<void> _checkClipboard() async {
    if (_checkingClipboard) return;
    if (!AppSettings.instance.config.clipboardCapture) return;
    _checkingClipboard = true;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.isEmpty || !mounted) return;
      final match =
          RegExp(r'https?://[^\s]+|ftp://[^\s]+').firstMatch(text);
      if (match == null) return;
      var url = match.group(0)!;
      while (url.isNotEmpty && ')]}>,.;'.contains(url[url.length - 1])) {
        url = url.substring(0, url.length - 1);
      }
      if (url.isEmpty || url == _lastClipboardSuggestion) return;
      _lastClipboardSuggestion = url;
      if (!mounted) return;
      // Glass banner (same language as the app), not a stock SnackBar.
      setState(() => _clipboardUrl = url);
      _clipboardTimer?.cancel();
      _clipboardTimer = Timer(const Duration(seconds: 12), () {
        if (mounted && _clipboardUrl == url) {
          setState(() => _clipboardUrl = null);
        }
      });
    } catch (_) {
      // Clipboard unavailable (tests, restricted platforms) — stay silent.
    } finally {
      _checkingClipboard = false;
    }
  }

  static const List<({String key, String labelKey})> _filters =
      <({String key, String labelKey})>[
    (key: 'all', labelKey: 'f_all'),
    (key: 'active', labelKey: 'f_active'),
    (key: 'completed', labelKey: 'f_completed'),
    (key: 'paused', labelKey: 'f_paused'),
    (key: 'failed', labelKey: 'f_failed'),
    (key: 'cancelled', labelKey: 'f_cancelled'),
  ];

  @override
  void dispose() {
    _shareSub?.cancel();
    _clipboardTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _search.dispose();
    if (_ownsListFocus) _listFocus.dispose();
    super.dispose();
  }

  // ---- desktop keyboard selection -----------------------------------------

  static String _entryKey(Object entry) => entry is VideoTask
      ? 'v:${entry.id}'
      : 'd:${(entry as BridgeDownload).id}';

  /// The same filtered + sorted list the builder renders, recomputed for key
  /// handling (selection, Space, Delete).
  List<Object> _visibleEntries() {
    final all = widget.controller.downloads;
    final videos = _videoEngine.tasks;
    final query = _search.text;
    return <Object>[
      ...all.where((d) => _matchesFilter(d) && _matchesQuery(d, query)),
      ...videos.where((t) => _videoMatchesFilter(t) && _videoMatchesQuery(t, query)),
    ]..sort((a, b) {
        final r = _entryRank(a).compareTo(_entryRank(b));
        if (r != 0) return r;
        return _entryTime(b).compareTo(_entryTime(a));
      });
  }

  static bool _isActiveStatus(String status) =>
      status == 'downloading' ||
      status == 'queued' ||
      status == 'retrying' ||
      status == 'checking';

  void _toggleEntry(Object entry) {
    if (entry is VideoTask) {
      if (entry.status == VideoTaskStatus.running ||
          entry.status == VideoTaskStatus.merging) {
        _videoEngine.pause(entry.id);
      } else if (entry.status == VideoTaskStatus.paused ||
          entry.status == VideoTaskStatus.failed) {
        _videoEngine.resume(entry.id);
      }
      return;
    }
    final download = entry as BridgeDownload;
    if (_isActiveStatus(download.status)) {
      widget.controller.pause(download.id);
    } else if (download.status == 'paused' ||
        download.status == 'failed' ||
        download.status == 'cancelled') {
      widget.controller.resume(download.id);
    }
  }

  void _cancelEntry(Object entry) {
    if (entry is VideoTask) {
      if (entry.status == VideoTaskStatus.running ||
          entry.status == VideoTaskStatus.merging ||
          entry.status == VideoTaskStatus.paused ||
          entry.status == VideoTaskStatus.failed) {
        _videoEngine.cancel(entry.id);
      }
      return;
    }
    final download = entry as BridgeDownload;
    if (_isActiveStatus(download.status) ||
        download.status == 'paused' ||
        download.status == 'failed') {
      widget.controller.cancel(download.id);
    }
  }

  KeyEventResult _onListKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // Never steal keys while the user is typing in search or any text field.
    final primary = FocusManager.instance.primaryFocus;
    if (primary != null) {
      final ctx = primary.context;
      if (ctx != null &&
          (ctx.widget is EditableText ||
              ctx.findAncestorWidgetOfExactType<EditableText>() != null)) {
        return KeyEventResult.ignored;
      }
    }
    final entries = _visibleEntries();
    if (entries.isEmpty) return KeyEventResult.ignored;
    final key = event.logicalKey;
    var index = entries.indexWhere((e) => _entryKey(e) == _selectedKey);

    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      if (index < 0) {
        index = 0;
      } else {
        index += key == LogicalKeyboardKey.arrowDown ? 1 : -1;
        index = index.clamp(0, entries.length - 1);
      }
      setState(() => _selectedKey = _entryKey(entries[index]));
      return KeyEventResult.handled;
    }
    if (index < 0) return KeyEventResult.ignored;
    final selected = entries[index];
    if (key == LogicalKeyboardKey.space) {
      _toggleEntry(selected);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.delete) {
      _cancelEntry(selected);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static bool _isActive(String status) =>
      status == 'downloading' || status == 'retrying' || status == 'checking';

  bool _matchesFilter(BridgeDownload d) {
    switch (_filter) {
      case 'active':
        return _isActive(d.status);
      case 'completed':
        return d.status == 'completed';
      case 'paused':
        return d.status == 'paused';
      case 'failed':
        return d.status == 'failed';
      case 'cancelled':
        return d.status == 'cancelled';
      default:
        return true;
    }
  }

  bool _matchesQuery(BridgeDownload d, String query) {
    if (query.trim().isEmpty) return true;
    final name = d.destination.split('/').last;
    return matchesSearch(
      <String>[name, stripCopySuffix(name), d.url, d.finalUrl],
      query,
    );
  }

  bool _videoMatchesFilter(VideoTask t) {
    switch (_filter) {
      case 'active':
        return t.isActive;
      case 'completed':
        return t.status == VideoTaskStatus.done;
      case 'failed':
        return t.status == VideoTaskStatus.failed;
      case 'paused':
        return t.status == VideoTaskStatus.paused;
      case 'cancelled':
        return t.status == VideoTaskStatus.cancelled;
      default:
        return true;
    }
  }

  bool _videoMatchesQuery(VideoTask t, String query) {
    if (query.trim().isEmpty) return true;
    final names = <String>[
      for (final f in t.files)
        if (f.split('/').last.isNotEmpty) f.split('/').last,
    ];
    return matchesSearch(
      <String>[t.title, t.url, t.outputDir, ...names],
      query,
    );
  }

  int _videoCountFor(List<VideoTask> videos, String key) {
    switch (key) {
      case 'all':
        return videos.length;
      case 'active':
        return videos.where((t) => t.isActive).length;
      case 'completed':
        return videos
            .where((t) => t.status == VideoTaskStatus.done)
            .length;
      case 'paused':
        return videos
            .where((t) => t.status == VideoTaskStatus.paused)
            .length;
      case 'failed':
        return videos
            .where((t) => t.status == VideoTaskStatus.failed)
            .length;
      case 'cancelled':
        return videos
            .where((t) => t.status == VideoTaskStatus.cancelled)
            .length;
      default:
        return 0;
    }
  }

  int _countFor(
    List<BridgeDownload> all,
    List<VideoTask> videos,
    String key,
  ) {
    int bridge;
    switch (key) {
      case 'all':
        bridge = all.length;
      case 'active':
        bridge = all.where((d) => _isActive(d.status)).length;
      case 'completed':
        bridge = all.where((d) => d.status == 'completed').length;
      case 'paused':
        bridge = all.where((d) => d.status == 'paused').length;
      case 'failed':
        bridge = all.where((d) => d.status == 'failed').length;
      case 'cancelled':
        bridge = all.where((d) => d.status == 'cancelled').length;
      default:
        bridge = 0;
    }
    return bridge + _videoCountFor(videos, key);
  }

  static int _entryRank(Object entry) {
    if (entry is BridgeDownload) {
      if (_isActive(entry.status)) return 0;
      switch (entry.status) {
        case 'queued':
          return 1;
        case 'paused':
          return 2;
        case 'failed':
          return 3;
        default:
          return 4;
      }
    }
    final task = entry as VideoTask;
    if (task.isActive) return 0;
    if (task.status == VideoTaskStatus.paused) return 2;
    if (task.status == VideoTaskStatus.failed) return 3;
    return 4;
  }

  static DateTime _entryTime(Object entry) {
    if (entry is BridgeDownload) {
      return DateTime.tryParse(entry.createdAt) ??
          DateTime.fromMillisecondsSinceEpoch(0);
    }
    return (entry as VideoTask).createdAt;
  }

  void _clearSearchAndFilter() {
    _search.clear();
    setState(() => _filter = 'all');
  }

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = widget.isDark;

    final content = SafeArea(
      child: Column(
        children: <Widget>[
          if (!widget.embedded) ...<Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
              child: _Header(
                  isDark: isDark,
                  onToggleTheme: widget.onToggleTheme,
                  onOpenQueues: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            QueuesScreen(downloads: widget.controller),
                      ),
                    );
                    if (mounted) widget.controller.refresh();
                  },
                  onOpenHistory: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            HistoryScreen(controller: widget.controller),
                      ),
                    );
                    if (mounted) widget.controller.refresh();
                  },
                  text: text,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                child: _VideoEntryButton(
                  onTap: () async {
                    await VideoScreen.show(context);
                    if (mounted) widget.controller.refresh();
                  },
                ),
              ),
            ],
          ValueListenableBuilder<OdmStorageInfo?>(
                valueListenable: OdmStorage.info,
                builder: (context, info, _) => info != null &&
                        info.usingFallback &&
                        !info.hasAccess
                    ? _StorageBanner(text: text)
                    : const SizedBox.shrink(),
              ),
              if (_clipboardUrl != null)
                _ClipboardBanner(
                  url: _clipboardUrl!,
                  onDownload: () {
                    final url = _clipboardUrl!;
                    _clipboardTimer?.cancel();
                    setState(() => _clipboardUrl = null);
                    if (isVideoSiteUrl(url)) {
                      QuickVideoSheet.show(context, url: url);
                    } else {
                      AddDownloadSheet.show(
                        context,
                        widget.controller,
                        initialUrl: url,
                      );
                    }
                  },
                  onDismiss: () {
                    _clipboardTimer?.cancel();
                    setState(() => _clipboardUrl = null);
                  },
                ),
              Expanded(
                child: ListenableBuilder(
                  listenable: Listenable.merge(
                    <Listenable>[widget.controller, _videoEngine],
                  ),
                  builder: (context, _) {
                    final controller = widget.controller;
                    if (controller.isLoading) {
                      return const _CenterMessage(
                        child: CircularProgressIndicator(),
                      );
                    }
                    final all = controller.downloads;
                    final videos = _videoEngine.tasks;
                    if (all.isEmpty && videos.isEmpty) {
                      if (controller.error != null) {
                        return _CenterMessage(
                          icon: Icons.engineering_rounded,
                          title: context.s.t('engine_unavailable'),
                          subtitle: controller.error,
                        );
                      }
                      return _EmptyState(
                        onTap: () => AddDownloadSheet.show(context, controller),
                      );
                    }
                    final query = _search.text;
                    // Main list = bridge downloads + video/audio tasks (yt-dlp),
                    // filtered and sorted together so video downloads started
                    // from the quick sheet or video screen show up right here.
                    final visible = <Object>[
                      ...all.where(
                        (d) => _matchesFilter(d) && _matchesQuery(d, query),
                      ),
                      ...videos.where(
                        (t) =>
                            _videoMatchesFilter(t) &&
                            _videoMatchesQuery(t, query),
                      ),
                    ]..sort((a, b) {
                        final r = _entryRank(a).compareTo(_entryRank(b));
                        if (r != 0) return r;
                        return _entryTime(b).compareTo(_entryTime(a));
                      });
                    return Column(
                      children: <Widget>[
                        _SearchField(
                          controller: _search,
                          focusNode:
                              widget.embedded ? widget.searchFocusNode : null,
                          onChanged: (_) => setState(() {}),
                        ),
                        _FilterBar(
                          filters: _filters,
                          selected: _filter,
                          countFor: (key) => _countFor(all, videos, key),
                          onSelect: (key) => setState(() => _filter = key),
                        ),
                        _StatsStrip(
                          controller: controller,
                          activeVideoCount:
                              videos.where((t) => t.isActive).length,
                          text: text,
                        ),
                        Expanded(
                          child: Focus(
                            focusNode: _listFocus,
                            onKeyEvent: _onListKey,
                            child: visible.isEmpty
                                ? _NoMatches(onClear: _clearSearchAndFilter)
                                : ListView.separated(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      8,
                                      16,
                                      100,
                                    ),
                                    itemCount: visible.length,
                                    separatorBuilder: (_, __) =>
                                        const SizedBox(height: 12),
                                    itemBuilder: (context, i) {
                                      final entry = visible[i];
                                      final entryKey = _entryKey(entry);
                                      final selected = _selectedKey == entryKey;
                                      return GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () {
                                          setState(
                                            () => _selectedKey = entryKey,
                                          );
                                          _listFocus.requestFocus();
                                        },
                                        child: AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 140,
                                          ),
                                          decoration: BoxDecoration(
                                            borderRadius: OdmShapes.lg,
                                            border: Border.all(
                                              color: selected
                                                  ? OdmColors.accentBlue
                                                      .withValues(alpha: 0.85)
                                                  : Colors.transparent,
                                              width: 1.6,
                                            ),
                                            boxShadow: selected
                                                ? <BoxShadow>[
                                                    BoxShadow(
                                                      color: OdmColors
                                                          .accentBlue
                                                          .withValues(
                                                            alpha: 0.22,
                                                          ),
                                                      blurRadius: 16,
                                                    ),
                                                  ]
                                                : null,
                                          ),
                                          child: entry is VideoTask
                                              ? VideoTaskCard(
                                                  engine: _videoEngine,
                                                  task: entry,
                                                )
                                              : DownloadCard(
                                                  download:
                                                      entry as BridgeDownload,
                                                  controller: controller,
                                                ),
                                        ),
                                      );
                                    },
                                  ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: widget.embedded
          ? null
          : _AddFab(
              onTap: () => AddDownloadSheet.show(context, widget.controller),
            ),
      body: widget.embedded
          ? content
          : OdmWallpaper(
              intensity: isDark ? 1.0 : 0.7,
              child: content,
            ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.onChanged,
    this.focusNode,
  });
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final hintColor =
        isDark ? OdmColors.darkTextTertiary : OdmColors.lightTextTertiary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: OdmGlassSurface(
        level: OdmGlassLevel.subtle,
        borderRadius: OdmShapes.pill,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: SizedBox(
          height: 42,
          child: Row(
            children: <Widget>[
              Icon(Icons.search_rounded, size: 20, color: hintColor),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  onChanged: onChanged,
                  style: text.bodyMedium,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: context.s.t('search_hint'),
                    hintStyle: text.bodySmall?.copyWith(color: hintColor),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
              if (controller.text.isNotEmpty)
                GestureDetector(
                  onTap: () {
                    controller.clear();
                    onChanged('');
                  },
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: hintColor,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.filters,
    required this.selected,
    required this.countFor,
    required this.onSelect,
  });

  final List<({String key, String labelKey})> filters;
  final String selected;
  final int Function(String key) countFor;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    // Wrap instead of a horizontal scroller: on 360dp screens the last chips
    // used to be cut off at the edge ("فش…") with no hint that they scroll.
    // Wrapping shows every filter and its count at a glance.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          children: <Widget>[
            for (final f in filters)
              _FilterChip(
                label: context.s.t(f.labelKey),
                count: countFor(f.key),
                selected: f.key == selected,
                onTap: () => onSelect(f.key),
              ),
          ],
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final secondary =
        isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary;
    final surface = isDark ? Colors.white : Colors.black;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: OdmShapes.pill,
          gradient: selected
              ? LinearGradient(colors: OdmColors.accentGradient)
              : null,
          color:
              selected ? null : surface.withValues(alpha: isDark ? 0.07 : 0.05),
          border: Border.all(
            color: selected
                ? Colors.transparent
                : surface.withValues(alpha: isDark ? 0.12 : 0.10),
          ),
        ),
        child: Text(
          '$label · ${localizeDigits('$count')}',
          style: text.labelSmall?.copyWith(
            color: selected ? Colors.white : secondary,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _NoMatches extends StatelessWidget {
  const _NoMatches({required this.onClear});
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    final secondary =
        isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.search_off_rounded, size: 46, color: secondary),
            const SizedBox(height: 12),
            Text(context.s.t('no_matches'), style: text.titleMedium),
            const SizedBox(height: 6),
            Text(
              context.s.t('no_matches_sub'),
              style: text.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: onClear,
              child: Text(context.s.t('clear_search')),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.isDark,
    required this.onToggleTheme,
    required this.onOpenQueues,
    required this.onOpenHistory,
    required this.text,
  });

  final bool isDark;
  final VoidCallback onToggleTheme;
  final VoidCallback onOpenQueues;
  final VoidCallback onOpenHistory;
  final TextTheme text;

  Widget _headerButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    // 38px + tight spacing so four buttons still fit on 360dp screens
    // without squeezing the title.
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 4),
      child: OdmGlassSurface(
        level: OdmGlassLevel.subtle,
        borderRadius: OdmShapes.pill,
        child: IconButton(
          onPressed: onPressed,
          icon: Icon(icon, size: 20),
          tooltip: tooltip,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 38, height: 38),
          visualDensity: VisualDensity.compact,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Container(
          width: 42,
          height: 42,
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
          child: const Icon(Icons.download_rounded, color: Colors.white, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                context.s.t('downloads'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.headlineSmall,
              ),
              Text(
                'Our Download Manager',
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
        _headerButton(
          icon: Icons.playlist_play_rounded,
          tooltip: context.s.t('queues_tip'),
          onPressed: onOpenQueues,
        ),
        _headerButton(
          icon: Icons.settings_rounded,
          tooltip: context.s.t('settings'),
          onPressed: () => SettingsScreen.show(context),
        ),
        _headerButton(
          icon: Icons.history_rounded,
          tooltip: context.s.t('history_tip'),
          onPressed: onOpenHistory,
        ),
        _headerButton(
          icon: isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
          tooltip: isDark ? context.s.t('to_light') : context.s.t('to_dark'),
          onPressed: onToggleTheme,
        ),
      ],
    );
  }
}

/// Discoverable entry for the video downloader (the header already holds 4
/// icon buttons, so this sits as a slim glass pill between the header and
/// the list).
class _VideoEntryButton extends StatelessWidget {
  const _VideoEntryButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = context.isDark;
    return OdmGlassSurface(
      level: OdmGlassLevel.subtle,
      borderRadius: OdmShapes.pill,
      child: InkWell(
        onTap: onTap,
        borderRadius: OdmShapes.pill,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.movie_filter_rounded,
                size: 18,
                color: OdmColors.accentText(isDark),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.s.t('video_entry'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall?.copyWith(
                    color: isDark
                        ? OdmColors.darkTextPrimary
                        : OdmColors.lightTextPrimary,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_left_rounded,
                size: 20,
                color: isDark
                    ? OdmColors.darkTextTertiary
                    : OdmColors.lightTextTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Glass banner offering to download a link found in the clipboard.
/// Matches the app's design language (unlike a stock SnackBar).
class _ClipboardBanner extends StatelessWidget {
  const _ClipboardBanner({
    required this.url,
    required this.onDownload,
    required this.onDismiss,
  });

  final String url;
  final VoidCallback onDownload;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final strings = context.s;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: OdmGlassSurface(
        level: OdmGlassLevel.strong,
        borderRadius: OdmShapes.lg,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: <Widget>[
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: OdmColors.accentCyan.withValues(alpha: 0.18),
                border: Border.all(
                  color: OdmColors.accentCyan.withValues(alpha: 0.5),
                ),
              ),
              child: Icon(
                Icons.link_rounded,
                size: 18,
                color: OdmColors.accentText(context.isDark),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(strings.t('clipboard_title'), style: text.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.left,
                    style: text.labelSmall?.copyWith(
                      color: OdmColors.accentText(context.isDark),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: onDownload,
              child: Text(strings.t('start_download')),
            ),
            IconButton(
              onPressed: onDismiss,
              icon: const Icon(Icons.close_rounded, size: 18),
              tooltip: strings.t('cancel'),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown while downloads are stuck in the app-private folder because
/// "All files access" is not granted yet (Android only).
class _StorageBanner extends StatelessWidget {
  const _StorageBanner({required this.text});
  final TextTheme text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: GestureDetector(
        onTap: () => DownloadLocationSheet.show(context),
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: OdmShapes.lg,
            color: OdmColors.warning.withValues(alpha: 0.10),
            border: Border.all(
              color: OdmColors.warning.withValues(alpha: 0.4),
            ),
          ),
          child: Row(
            children: <Widget>[
              const Icon(
                Icons.folder_off_outlined,
                size: 18,
                color: OdmColors.warning,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
  context.s.t('storage_banner'),
                  style: text.labelSmall?.copyWith(color: OdmColors.warning),
                ),
              ),
              const SizedBox(width: 6),
              const Icon(
                Icons.chevron_left_rounded,
                size: 18,
                color: OdmColors.warning,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatsStrip extends StatelessWidget {
  const _StatsStrip({
    required this.controller,
    required this.text,
    this.activeVideoCount = 0,
  });
  final DownloadsController controller;
  final TextTheme text;
  final int activeVideoCount;

  @override
  Widget build(BuildContext context) {
    // Same definition of "active" as the «بيتحمّل · N» filter chip — otherwise
    // a paused download keeps the strip saying "1 بيتحمّل" with its old speed
    // while the «بيتحمّل» chip correctly shows 0.
    final activeDownloads = controller.downloads
        .where((d) => _DownloadsScreenState._isActive(d.status))
        .toList();
    final active = activeDownloads.length + activeVideoCount;
    final totalSpeed = activeDownloads.fold<double>(
      0,
      (sum, d) => sum + controller.speedOf(d.id),
    );

    if (active == 0 && totalSpeed <= 0) return const SizedBox(height: 4);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
      child: Row(
        children: <Widget>[
          _StatPill(
            icon: Icons.swap_vert_rounded,
            label: context.s.t('stats_active', <Object?>[localizeDigits('$active')]),
            color: OdmColors.accentText(context.isDark),
          ),
          const SizedBox(width: 8),
          if (totalSpeed > 0)
            _StatPill(
              icon: Icons.speed_rounded,
              label: formatSpeed(totalSpeed),
              color: OdmColors.accentBlue,
            ),
        ],
      ),
    );
  }
}

class _StatPill extends StatelessWidget {
  const _StatPill({required this.icon, required this.label, required this.color});
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return OdmGlassSurface(
      level: OdmGlassLevel.subtle,
      borderRadius: OdmShapes.pill,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(label, style: text.labelMedium?.copyWith(color: color)),
        ],
      ),
    );
  }
}

class _AddFab extends StatelessWidget {
  const _AddFab({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 60,
        height: 60,
        decoration: BoxDecoration(
          borderRadius: OdmShapes.lg,
          gradient: LinearGradient(colors: OdmColors.accentGradient),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: OdmColors.accentBlue.withValues(alpha: 0.5),
              blurRadius: 22,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        alignment: Alignment.center,
        child: const Icon(Icons.add_rounded, color: Colors.white, size: 30),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    return Center(
      child: OdmEntrance(
        child: OdmGlassSurface(
          level: OdmGlassLevel.regular,
          borderRadius: OdmShapes.xl,
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: OdmColors.accentBlue.withValues(alpha: 0.16),
                  border: Border.all(
                    color: OdmColors.accentBlue.withValues(alpha: 0.4),
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.download_rounded,
                  size: 34,
                  color: OdmColors.accentText(context.isDark),
                ),
              ),
              const SizedBox(height: 18),
              Text(context.s.t('empty_title'), style: text.titleMedium),
              const SizedBox(height: 6),
              Text(
                context.s.t('empty_sub'),
                style: text.bodySmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              GestureDetector(
                onTap: onTap,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                  decoration: BoxDecoration(
                    borderRadius: OdmShapes.md,
                    gradient:
                        LinearGradient(colors: OdmColors.accentGradient),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Icon(Icons.add_rounded, color: Colors.white, size: 20),
                      const SizedBox(width: 6),
                      Text(
                        context.s.t('new_download'),
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CenterMessage extends StatelessWidget {
  const _CenterMessage({this.icon, this.title, this.subtitle, this.child});
  final IconData? icon;
  final String? title;
  final String? subtitle;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    if (child != null) return Center(child: child!);
    final isDark = context.isDark;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (icon != null) ...<Widget>[
              Icon(
                icon,
                size: 44,
                color: isDark
                    ? OdmColors.darkTextSecondary
                    : OdmColors.lightTextSecondary,
              ),
              const SizedBox(height: 14),
            ],
            if (title != null)
              Text(title!, style: text.titleMedium, textAlign: TextAlign.center),
            if (subtitle != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                subtitle!,
                style: text.bodySmall,
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
