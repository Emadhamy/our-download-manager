// «العلامة العائمة» — desktop-only always-on-top glass pill for video downloads.
//
// Appears automatically whenever a video/audio download is active (or paused /
// failed and waiting for resume), floats above other windows, expands on tap
// into a full glass card (pause/resume, refresh, open folder, cancel +
// details), snaps to the nearest screen edge after a drag and collapses to a
// glowing dot when idle. Android keeps the system share sheet instead.
//
// Implementation: the badge is a separate frameless transparent OS window
// created through `multiview_desktop`. All windows share one Flutter engine
// and Dart isolate, so the badge listens to the same [VideoEngine.instance]
// and calls pause/resume/cancel directly — no IPC or serialisation needed.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:multiview_desktop/multiview_desktop.dart';

import '../data/file_opener.dart';
import '../data/video_engine.dart';
import '../l10n/odm_strings.dart';
import '../theme/theme.dart';
import '../utils/format.dart';
import '../utils/platform.dart';

/// Window sizes (logical pixels) for the three badge shapes.
const Size kBadgePillSize = Size(344, 68);
const Size kBadgeDotSize = Size(68, 68);
const Size kBadgeCardSize = Size(376, 320);

enum BadgeMode { pill, dot, card }

/// Owns the badge window lifecycle and listens to the shared [VideoEngine].
///
/// Also registered as a [WindowObserver] in `runMultiApp` so it can snap the
/// badge to the nearest screen edge after a native drag.
class FloatingBadgeController extends WindowObserver {
  FloatingBadgeController._();

  static final FloatingBadgeController instance = FloatingBadgeController._();

  VideoEngine? _engine;
  bool _started = false;
  int? _windowId;
  bool _syncing = false;
  bool _snapping = false;
  int _snapGeneration = 0;
  Timer? _snapTimer;
  String? _dismissedTaskId;

  /// Quick settings (in-memory; apply for the session).
  bool snapToEdges = true;
  bool autoHideToDot = true;

  bool get isOpen => _windowId != null;

  /// The task the badge currently represents: the newest video download that
  /// is still running, merging, paused or failed. Completed / cancelled tasks
  /// are not shown — the badge hides itself once nothing is pending.
  VideoTask? currentTask(VideoEngine engine) {
    for (final task in engine.tasks) {
      switch (task.status) {
        case VideoTaskStatus.running:
        case VideoTaskStatus.merging:
        case VideoTaskStatus.paused:
        case VideoTaskStatus.failed:
          return task;
        case VideoTaskStatus.done:
        case VideoTaskStatus.cancelled:
          break;
      }
    }
    return null;
  }

  /// Call once on desktop after the engine is ready. Idempotent.
  void start(VideoEngine engine) {
    if (_started || !isDesktopPlatform) return;
    _started = true;
    _engine = engine;
    engine.addListener(_sync);
    _sync();
  }

  void _sync() {
    if (!isDesktopPlatform) return;
    final engine = _engine;
    if (engine == null) return;
    final task = currentTask(engine);
    if (task == null || task.id == _dismissedTaskId) {
      unawaited(_close());
      return;
    }
    // A brand new download re-shows a badge the user dismissed earlier.
    if (task.id != _dismissedTaskId) _dismissedTaskId = null;
    if (_windowId == null) unawaited(_open());
  }

  Future<void> _open() async {
    if (_syncing || _windowId != null || !isDesktopPlatform) return;
    _syncing = true;
    try {
      final id = await openWindow(
        (context, viewId) => const FloatingBadgeView(),
        options: const WindowOptions(
          size: kBadgePillSize,
          title: 'ODM',
          titleBarStyle: TitleBarStyle.hidden,
          windowButtonVisibility: false,
          backgroundColor: Colors.transparent,
          alwaysOnTop: true,
          alignment: Alignment.topRight,
        ),
      );
      // The task may have finished while the window was being created.
      final task = _engine == null ? null : currentTask(_engine!);
      if (task == null || task.id == _dismissedTaskId) {
        _windowId = id;
        await _close();
      } else {
        _windowId = id;
        // Give the badge a comfortable margin from the screen edge.
        unawaited(_snapToNearestEdge(id, force: true));
      }
    } catch (_) {
      // Native windowing unavailable — never break downloads because of it.
    } finally {
      _syncing = false;
    }
  }

  Future<void> _close() async {
    final id = _windowId;
    if (id == null) return;
    _windowId = null;
    _snapTimer?.cancel();
    try {
      await MultiViewDesktop.fromId(id).closeWindow();
    } catch (_) {
      // Already closed / unavailable.
    }
  }

  /// Hide the badge until the next download starts (quick settings action).
  Future<void> dismiss() async {
    final engine = _engine;
    if (engine != null) {
      _dismissedTaskId = currentTask(engine)?.id;
    }
    await _close();
  }

  /// Resize the badge window (called by the badge when switching pill / dot /
  /// card) and keep it inside the visible work area.
  Future<void> resizeWindow(int viewId, Size size) async {
    if (!isDesktopPlatform) return;
    try {
      final desktop = MultiViewDesktop.fromId(viewId);
      await desktop.setSize(size);
      // Keep the badge glued to the edge it was snapped to.
      await _snapToNearestEdge(viewId, force: true);
    } catch (_) {
      // Ignore: Wayland compositors may refuse client-side placement.
    }
  }

  Rect? _workAreaFor(Rect windowRect) {
    try {
      final displays = MultiViewDesktop.screen.all();
      if (displays.isEmpty) return null;
      final center = windowRect.center;
      for (final display in displays) {
        final rect = display.visibleRect;
        if (rect.contains(center)) return rect;
      }
      return displays.first.visibleRect;
    } catch (_) {
      return null;
    }
  }

  @override
  void onWindowClosed(int viewId) {
    if (viewId == _windowId) {
      _windowId = null;
      _snapTimer?.cancel();
    }
  }

  @override
  void onWindowEvent(int viewId, String eventName) {
    if (viewId != _windowId) return;
    if (eventName != 'moved' && eventName != 'move') return;
    if (!snapToEdges || _snapping) return;
    // `move` fires continuously during a drag; snap after the drag settles.
    _snapTimer?.cancel();
    _snapTimer = Timer(const Duration(milliseconds: 140), () {
      unawaited(_snapToNearestEdge(viewId));
    });
  }

  Future<void> _snapToNearestEdge(int viewId, {bool force = false}) async {
    if (!isDesktopPlatform || (_snapping && !force)) return;
    _snapping = true;
    final generation = ++_snapGeneration;
    try {
      final desktop = MultiViewDesktop.fromId(viewId);
      final bounds = desktop.getBounds();
      final work = _workAreaFor(bounds);
      if (work == null) return;
      const margin = 12.0;
      final leftDist = (bounds.left - work.left).abs();
      final rightDist = (work.right - bounds.right).abs();
      final topDist = (bounds.top - work.top).abs();
      final bottomDist = (work.bottom - bounds.bottom).abs();
      double x = bounds.left;
      double y = bounds.top;
      final minHorizontal = leftDist <= rightDist ? leftDist : rightDist;
      final minVertical = topDist <= bottomDist ? topDist : bottomDist;
      if (minHorizontal <= minVertical) {
        x = leftDist <= rightDist ? work.left + margin : work.right - bounds.width - margin;
        y = y.clamp(work.top + margin, work.bottom - bounds.height - margin).toDouble();
      } else {
        y = topDist <= bottomDist ? work.top + margin : work.bottom - bounds.height - margin;
        x = x.clamp(work.left + margin, work.right - bounds.width - margin).toDouble();
      }
      if ((x - bounds.left).abs() > 0.5 || (y - bounds.top).abs() > 0.5) {
        await desktop.setPosition(Offset(x, y));
      }
    } catch (_) {
      // Ignore.
    } finally {
      // Let the resulting native move events settle before listening again.
      Future<void>.delayed(const Duration(milliseconds: 350), () {
        if (generation == _snapGeneration) _snapping = false;
      });
    }
  }
}

/// The badge UI itself, rendered inside its own frameless always-on-top window.
class FloatingBadgeView extends StatefulWidget {
  const FloatingBadgeView({super.key, this.engine, this.manageWindow = true});

  /// Test seam — defaults to the shared [VideoEngine.instance].
  final VideoEngine? engine;

  /// Whether this view may resize/configure its native window. Disabled in
  /// widget tests where no multi-view host exists.
  final bool manageWindow;

  @override
  State<FloatingBadgeView> createState() => _FloatingBadgeViewState();
}

class _FloatingBadgeViewState extends State<FloatingBadgeView> {
  VideoEngine get _engine => widget.engine ?? VideoEngine.instance;
  final FloatingBadgeController _controller = FloatingBadgeController.instance;

  BadgeMode _mode = BadgeMode.pill;
  bool _settingsOpen = false;
  Timer? _idleTimer;
  String? _lastTaskId;

  bool get _native => widget.manageWindow && isDesktopPlatform;

  @override
  void initState() {
    super.initState();
    _engine.addListener(_onEngineChanged);
    _lastTaskId = _controller.currentTask(_engine)?.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_native) return;
      try {
        final desktop = MultiViewDesktop.of(context);
        desktop.setAlwaysOnTop(true);
        desktop.hideCurrentAppTabFromTaskbar(true);
      } catch (_) {}
      _armIdleTimer();
    });
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    _engine.removeListener(_onEngineChanged);
    super.dispose();
  }

  void _onEngineChanged() {
    if (!mounted) return;
    final task = _controller.currentTask(_engine);
    if (task?.id != _lastTaskId) {
      _lastTaskId = task?.id;
      // New download → start collapsed as a pill and arm the idle timer.
      _idleTimer?.cancel();
      if (_mode == BadgeMode.dot) {
        setState(() => _mode = BadgeMode.pill);
        _resize(kBadgePillSize);
      }
      _armIdleTimer();
    }
  }

  void _armIdleTimer() {
    _idleTimer?.cancel();
    if (!_controller.autoHideToDot) return;
    final task = _controller.currentTask(_engine);
    if (task == null || !task.isActive || _mode != BadgeMode.pill) return;
    _idleTimer = Timer(const Duration(seconds: 7), () {
      if (!mounted) return;
      if (_mode == BadgeMode.pill &&
          (_controller.currentTask(_engine)?.isActive ?? false)) {
        _setMode(BadgeMode.dot);
      }
    });
  }

  void _resize(Size size) {
    if (!_native) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        final id = MultiViewDesktop.getIdByContext(context);
        await _controller.resizeWindow(id, size);
      } catch (_) {}
    });
  }

  void _setMode(BadgeMode mode) {
    if (_mode == mode) return;
    _idleTimer?.cancel();
    setState(() {
      _mode = mode;
      if (mode != BadgeMode.card) _settingsOpen = false;
    });
    final size = switch (mode) {
      BadgeMode.pill => kBadgePillSize,
      BadgeMode.dot => kBadgeDotSize,
      BadgeMode.card => kBadgeCardSize,
    };
    _resize(size);
    if (mode == BadgeMode.pill) _armIdleTimer();
  }

  Future<void> _openFolder(VideoTask task) async {
    final dir = task.outputDir;
    if (dir.isEmpty) return;
    try {
      await OdmFileOpener.openFolder(dir);
    } catch (_) {
      // Best effort — the card stays usable even when no file manager exists.
    }
  }

  String _statusText(OdmStrings s, VideoTask task) {
    switch (task.status) {
      case VideoTaskStatus.running:
        return s.t('video_task_running');
      case VideoTaskStatus.merging:
        return s.t('video_task_merging');
      case VideoTaskStatus.paused:
        return s.t('video_task_paused');
      case VideoTaskStatus.failed:
        return s.t('video_task_failed');
      case VideoTaskStatus.done:
        return s.t('video_task_done');
      case VideoTaskStatus.cancelled:
        return s.t('video_task_cancelled');
    }
  }

  double _progressOf(VideoTask task) {
    if (task.progress < 0) return 0;
    if (task.progress > 100) return 1;
    return task.progress / 100;
  }

  OdmProgressState _progressState(VideoTask task) {
    switch (task.status) {
      case VideoTaskStatus.failed:
        return OdmProgressState.failed;
      case VideoTaskStatus.paused:
      case VideoTaskStatus.cancelled:
        return OdmProgressState.paused;
      case VideoTaskStatus.done:
        return OdmProgressState.completed;
      case VideoTaskStatus.running:
      case VideoTaskStatus.merging:
        return OdmProgressState.active;
    }
  }

  String _qualityLabel(OdmStrings s, VideoTask task) {
    if (task.quality == 'audio') return s.t('video_audio_only');
    if (task.quality == 'best' || task.quality.isEmpty) {
      return s.t('video_format_auto');
    }
    return '${localizeDigits(task.quality)}p';
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: ListenableBuilder(
        listenable: _engine,
        builder: (context, _) {
          final task = _controller.currentTask(_engine);
          if (task == null) {
            return const SizedBox.shrink();
          }
          final s = context.s;
          final isDark = Theme.of(context).brightness == Brightness.dark;
          switch (_mode) {
            case BadgeMode.dot:
              return _buildDot(context, task, isDark);
            case BadgeMode.pill:
              return _buildPill(context, task, s, isDark);
            case BadgeMode.card:
              return _buildCard(context, task, s, isDark);
          }
        },
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Shapes
  // -------------------------------------------------------------------------

  Widget _glowIcon({
    required double size,
    required bool isDark,
    required VideoTask task,
  }) {
    final active = task.isActive;
    final icon = switch (task.status) {
      VideoTaskStatus.paused => Icons.play_arrow_rounded,
      VideoTaskStatus.failed => Icons.error_outline_rounded,
      _ => Icons.download_rounded,
    };
    final glowColor = task.status == VideoTaskStatus.failed
        ? OdmColors.error
        : OdmColors.accentCyan;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[OdmColors.accentBlue, OdmColors.accentCyan],
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: glowColor.withValues(alpha: active ? 0.55 : 0.25),
            blurRadius: active ? 16 : 8,
            spreadRadius: active ? 1 : 0,
          ),
        ],
      ),
      child: Icon(icon, color: Colors.white, size: size * 0.52),
    );
  }

  Widget _glassShell({
    required Widget child,
    required bool isDark,
    required BorderRadius radius,
    EdgeInsetsGeometry? padding,
    double fillBoost = 0.24,
  }) {
    final style = OdmGlass.style(OdmGlassLevel.strong, isDark ? Brightness.dark : Brightness.light, borderRadius: radius);
    // Outside the app there is no aurora behind the badge, so add a little
    // extra tint to the in-app glass fill to keep text legible over any
    // wallpaper while still letting the desktop show through.
    final base = isDark ? const Color(0xFF0B1220) : const Color(0xFFFFFFFF);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        color: Color.alphaBlend(base.withValues(alpha: fillBoost), style.fill),
        border: Border.all(color: style.border, width: 1),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.16),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[style.highlight, Colors.transparent],
                      stops: const <double>[0.0, 0.5],
                    ),
                  ),
                ),
              ),
            ),
            SizedBox.expand(
              child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
            ),
          ],
        ),
      ),
    );
  }

  Widget _draggable(Widget child) {
    if (!_native) return child;
    return DragToMoveArea(child: child);
  }

  Widget _buildDot(BuildContext context, VideoTask task, bool isDark) {
    final progress = _progressOf(task);
    return Center(
      child: GestureDetector(
        key: const Key('floating-badge-dot'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _setMode(BadgeMode.pill),
        child: _draggable(
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: (isDark ? const Color(0xFF0B1220) : Colors.white).withValues(alpha: 0.82),
              border: Border.all(
                color: OdmColors.accentCyan.withValues(alpha: 0.65),
                width: 1.4,
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: OdmColors.accentCyan.withValues(alpha: task.isActive ? 0.55 : 0.25),
                  blurRadius: 18,
                  spreadRadius: 1,
                ),
              ],
            ),
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                SizedBox(
                  width: 42,
                  height: 42,
                  child: CircularProgressIndicator(
                    value: progress > 0 ? progress : null,
                    strokeWidth: 3,
                    backgroundColor: Colors.white.withValues(alpha: 0.12),
                    valueColor: AlwaysStoppedAnimation<Color>(OdmColors.accentCyan),
                  ),
                ),
                Icon(
                  task.isActive ? Icons.download_rounded : Icons.pause_rounded,
                  color: isDark ? OdmColors.darkTextPrimary : OdmColors.lightTextPrimary,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPill(
    BuildContext context,
    VideoTask task,
    OdmStrings s,
    bool isDark,
  ) {
    final progress = _progressOf(task);
    final primary = isDark ? OdmColors.darkTextPrimary : OdmColors.lightTextPrimary;
    final secondary = isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary;
    final pct = task.progress >= 0
        ? '${localizeDigits('${task.progress.clamp(0, 100).round()}')}%'
        : '';
    return GestureDetector(
      key: const Key('floating-badge-pill'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _setMode(BadgeMode.card),
      child: _draggable(
        _glassShell(
          isDark: isDark,
          radius: BorderRadius.circular(26),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: <Widget>[
              _glowIcon(size: 40, isDark: isDark, task: task),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            task.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: primary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (pct.isNotEmpty) ...<Widget>[
                          const SizedBox(width: 6),
                          Text(
                            pct,
                            style: TextStyle(color: secondary, fontSize: 11),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    OdmLiquidProgress(
                      value: progress,
                      height: 6,
                      state: _progressState(task),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                key: const Key('floating-badge-gear'),
                tooltip: s.t('badge_quick_settings'),
                onPressed: () {
                  setState(() => _settingsOpen = true);
                  _setMode(BadgeMode.card);
                },
                icon: Icon(Icons.tune_rounded, size: 18, color: secondary),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 30, height: 30),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCard(
    BuildContext context,
    VideoTask task,
    OdmStrings s,
    bool isDark,
  ) {
    final primary = isDark ? OdmColors.darkTextPrimary : OdmColors.lightTextPrimary;
    final secondary = isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary;
    final tertiary = isDark ? OdmColors.darkTextTertiary : OdmColors.lightTextTertiary;
    final progress = _progressOf(task);
    final pct = task.progress >= 0
        ? '${localizeDigits('${task.progress.clamp(0, 100).round()}')}%'
        : '—';
    final eta = task.eta > 0
        ? ' · ${s.t('video_eta')} ${localizeDigits('${task.eta}')}${s.t('video_seconds')}'
        : '';

    Widget detailRow(IconData icon, String label, String value) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 14, color: tertiary),
            const SizedBox(width: 6),
            Text('$label: ', style: TextStyle(color: secondary, fontSize: 11.5)),
            Expanded(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: primary, fontSize: 11.5),
              ),
            ),
          ],
        ),
      );
    }

    final formatLabel = task.quality == 'audio'
        ? '${task.audioFormat.toUpperCase()} · ${localizeDigits(task.audioQuality)}'
        : (task.formatId.isNotEmpty
            ? task.formatId
            : _qualityLabel(s, task));

    final active = task.isActive;
    final isPaused = task.status == VideoTaskStatus.paused;
    final isFailed = task.status == VideoTaskStatus.failed;

    return _draggable(
      _glassShell(
        isDark: isDark,
        radius: BorderRadius.circular(24),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          key: const Key('floating-badge-card'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Header
            Row(
              children: <Widget>[
                _glowIcon(size: 34, isDark: isDark, task: task),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    task.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: primary, fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  key: const Key('floating-badge-collapse'),
                  tooltip: s.t('badge_collapse'),
                  onPressed: () => _setMode(BadgeMode.pill),
                  icon: Icon(Icons.expand_more_rounded, color: secondary),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                ),
                IconButton(
                  key: const Key('floating-badge-dot-button'),
                  tooltip: s.t('badge_to_dot'),
                  onPressed: () => _setMode(BadgeMode.dot),
                  icon: Icon(Icons.circle, size: 12, color: secondary),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(width: 26, height: 30),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _statusText(s, task),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isFailed ? OdmColors.error : OdmColors.accentText(isDark),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text('$pct$eta', style: TextStyle(color: secondary, fontSize: 11.5)),
              ],
            ),
            const SizedBox(height: 6),
            OdmLiquidProgress(value: progress, height: 8, state: _progressState(task)),
            const SizedBox(height: 10),
            if (_settingsOpen) ..._buildSettings(s, isDark, primary, secondary) else ...<Widget>[
              detailRow(Icons.high_quality_rounded, s.t('badge_quality'), _qualityLabel(s, task)),
              detailRow(Icons.audio_file_rounded, s.t('badge_format'), formatLabel),
              detailRow(
                Icons.folder_rounded,
                s.t('badge_saved_to'),
                task.outputDir.isEmpty ? '—' : task.outputDir,
              ),
              const Spacer(),
              _buildActions(s, task, isDark: isDark, active: active, isPaused: isPaused, isFailed: isFailed),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildSettings(
    OdmStrings s,
    bool isDark,
    Color primary,
    Color secondary,
  ) {
    Widget toggle(String key, String label, bool value, ValueChanged<bool> onChanged) {
      return SizedBox(
        height: 34,
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                s.t(label),
                key: Key(key),
                style: TextStyle(color: primary, fontSize: 12.5),
              ),
            ),
            Transform.scale(
              scale: 0.72,
              child: Switch(
                value: value,
                onChanged: (v) {
                  onChanged(v);
                  if (mounted) setState(() {});
                },
              ),
            ),
          ],
        ),
      );
    }

    return <Widget>[
      toggle(
        'floating-badge-snap-toggle',
        'badge_snap_edges',
        _controller.snapToEdges,
        (v) => _controller.snapToEdges = v,
      ),
      toggle(
        'floating-badge-auto-dot-toggle',
        'badge_auto_dot',
        _controller.autoHideToDot,
        (v) {
          _controller.autoHideToDot = v;
          if (!v) {
            _idleTimer?.cancel();
          } else {
            _armIdleTimer();
          }
        },
      ),
      const Spacer(),
      Row(
        children: <Widget>[
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('floating-badge-back-details'),
              onPressed: () => setState(() => _settingsOpen = false),
              icon: const Icon(Icons.info_outline_rounded, size: 16),
              label: Text(s.t('badge_details')),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextButton.icon(
              key: const Key('floating-badge-dismiss'),
              onPressed: () async {
                await _controller.dismiss();
              },
              icon: Icon(Icons.visibility_off_rounded, size: 16, color: secondary),
              label: Text(s.t('badge_hide_now'), style: TextStyle(color: secondary)),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
        ],
      ),
    ];
  }

  Widget _buildActions(
    OdmStrings s,
    VideoTask task, {
    required bool isDark,
    required bool active,
    required bool isPaused,
    required bool isFailed,
  }) {
    final Widget primaryAction;
    if (active) {
      primaryAction = FilledButton.icon(
        key: const Key('floating-badge-pause'),
        onPressed: () => _engine.pause(task.id),
        icon: const Icon(Icons.pause_rounded, size: 16),
        label: Text(s.t('video_pause')),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          visualDensity: VisualDensity.compact,
          minimumSize: const Size(0, 34),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );
    } else {
      final label = isPaused
          ? s.t('video_resume')
          : (isFailed ? s.t('video_retry') : s.t('video_resume'));
      primaryAction = FilledButton.icon(
        key: const Key('floating-badge-resume'),
        onPressed: () => _engine.resume(task.id),
        icon: Icon(isPaused ? Icons.play_arrow_rounded : Icons.refresh_rounded, size: 16),
        label: Text(label),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          visualDensity: VisualDensity.compact,
          minimumSize: const Size(0, 34),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );
    }

    return Row(
      children: <Widget>[
        Expanded(child: primaryAction),
        const SizedBox(width: 6),
        IconButton(
          key: const Key('floating-badge-open-folder'),
          tooltip: s.t('video_open_folder'),
          onPressed: () => _openFolder(task),
          icon: Icon(Icons.folder_open_rounded, size: 19, color: isDark ? OdmColors.darkTextPrimary : OdmColors.lightTextPrimary),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
        ),
        const SizedBox(width: 2),
        IconButton(
          key: const Key('floating-badge-cancel'),
          tooltip: s.t('video_cancel'),
          onPressed: () => _engine.cancel(task.id),
          icon: const Icon(Icons.close_rounded, size: 19, color: OdmColors.error),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
        ),
      ],
    );
  }
}
