// Desktop shell for Linux / Windows / macOS.
//
// Same visual language (glass, aurora wallpaper, accent gradient) with a
// desktop layout instead of the phone one:
//   * one integrated glass top bar with the app's own window controls
//     (macOS traffic lights on the left, Windows/Linux controls on the right)
//     and quick actions (new download, video, refresh, theme),
//   * a left sidebar (mirrors to the right in RTL) with the five sections:
//     downloads, queues, history, recommendations, settings,
//   * comfortable density and keyboard shortcuts:
//       Ctrl/Cmd+N  new download          Ctrl/Cmd+F  focus search
//       Ctrl/Cmd+R  refresh               Ctrl/Cmd+,  settings
//       Ctrl/Cmd+1..5 switch section
//       arrows      move selection        Space       pause/resume
//       Delete      cancel                (handled by DownloadsScreen)

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;

import '../data/app_settings.dart';
import '../data/downloads_controller.dart';
import '../data/history_api.dart';
import '../data/video_engine.dart';
import '../l10n/odm_strings.dart';
import '../screens/add_download_sheet.dart';
import '../screens/downloads_screen.dart';
import '../screens/history_screen.dart';
import '../screens/queues_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/video_screen.dart';
import '../theme/theme.dart';
import '../utils/platform.dart';
import 'desktop_window.dart';

class DesktopShell extends StatefulWidget {
  const DesktopShell({
    super.key,
    required this.controller,
    required this.onToggleTheme,
    required this.isDark,
    this.videoEngine,
    this.settings,
    this.historyApi = const HistoryApi(),
    this.queuesApi = const QueuesApi(),
  });

  final DownloadsController controller;
  final VoidCallback onToggleTheme;
  final bool isDark;

  /// Test seam — defaults to the shared [VideoEngine.instance].
  final VideoEngine? videoEngine;

  /// Test seam — defaults to the shared [AppSettings.instance].
  final AppSettings? settings;

  /// Test seams for the embedded sections.
  final HistoryApi historyApi;
  final QueuesApi queuesApi;

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  static const int _sidebarWidth = 236;

  int _section = 0; // 0 downloads · 1 queues · 2 history · 3 recs · 4 settings
  final FocusNode _rootFocus = FocusNode(debugLabel: 'desktop-root');
  final FocusNode _listFocus = FocusNode(debugLabel: 'desktop-downloads-list');
  final FocusNode _searchFocus = FocusNode(debugLabel: 'desktop-search');

  VideoEngine get _videoEngine => widget.videoEngine ?? VideoEngine.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _listFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _rootFocus.dispose();
    _listFocus.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _select(int section) {
    if (_section != section) {
      setState(() => _section = section);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (section == 0) {
        _listFocus.requestFocus();
      } else {
        _rootFocus.requestFocus();
      }
    });
  }

  void _focusSearch() {
    _select(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _newDownload() {
    AddDownloadSheet.show(context, widget.controller);
  }

  void _openVideo() {
    VideoScreen.show(context);
  }

  void _refresh() {
    widget.controller.refresh();
    _videoEngine.refreshStatus();
  }

  Map<ShortcutActivator, VoidCallback> _shortcuts() {
    final bindings = <ShortcutActivator, VoidCallback>{};
    for (final meta in const <bool>[false, true]) {
      SingleActivator key(LogicalKeyboardKey k) =>
          SingleActivator(k, control: !meta, meta: meta);
      bindings[key(LogicalKeyboardKey.keyN)] = _newDownload;
      bindings[key(LogicalKeyboardKey.keyF)] = _focusSearch;
      bindings[key(LogicalKeyboardKey.keyR)] = _refresh;
      bindings[key(LogicalKeyboardKey.comma)] = () => _select(4);
      bindings[key(LogicalKeyboardKey.digit1)] = () => _select(0);
      bindings[key(LogicalKeyboardKey.digit2)] = () => _select(1);
      bindings[key(LogicalKeyboardKey.digit3)] = () => _select(2);
      bindings[key(LogicalKeyboardKey.digit4)] = () => _select(3);
      bindings[key(LogicalKeyboardKey.digit5)] = () => _select(4);
    }
    return bindings;
  }

  Widget _buildSection() {
    switch (_section) {
      case 1:
        return QueuesScreen(
          downloads: widget.controller,
          api: widget.queuesApi,
          embedded: true,
        );
      case 2:
        return HistoryScreen(
          controller: widget.controller,
          api: widget.historyApi,
          embedded: true,
          initialTab: 0,
        );
      case 3:
        return HistoryScreen(
          controller: widget.controller,
          api: widget.historyApi,
          embedded: true,
          initialTab: 1,
        );
      case 4:
        return SettingsScreen(settings: widget.settings, embedded: true);
      case 0:
      default:
        return DownloadsScreen(
          controller: widget.controller,
          onToggleTheme: widget.onToggleTheme,
          isDark: widget.isDark,
          videoEngine: widget.videoEngine,
          embedded: true,
          searchFocusNode: _searchFocus,
          listFocusNode: _listFocus,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Focus(
        focusNode: _rootFocus,
        child: CallbackShortcuts(
          bindings: _shortcuts(),
          child: OdmWallpaper(
            intensity: isDark ? 1.0 : 0.7,
            child: Column(
              children: <Widget>[
                _DesktopTitleBar(
                  isDark: isDark,
                  onNewDownload: _newDownload,
                  onOpenVideo: _openVideo,
                  onRefresh: _refresh,
                  onToggleTheme: widget.onToggleTheme,
                ),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      _DesktopSidebar(
                        width: _sidebarWidth.toDouble(),
                        isDark: isDark,
                        selected: _section,
                        onSelect: _select,
                      ),
                      Expanded(
                        child: KeyedSubtree(
                          key: ValueKey<String>('desktop-section-$_section'),
                          child: _buildSection(),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Title bar
// ---------------------------------------------------------------------------

class _DesktopTitleBar extends StatelessWidget {
  const _DesktopTitleBar({
    required this.isDark,
    required this.onNewDownload,
    required this.onOpenVideo,
    required this.onRefresh,
    required this.onToggleTheme,
  });

  final bool isDark;
  final VoidCallback onNewDownload;
  final VoidCallback onOpenVideo;
  final VoidCallback onRefresh;
  final VoidCallback onToggleTheme;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final text = context.odmText;
    final mac = isMacOsPlatform;
    final foreground =
        isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary;

    // The bar keeps physical LTR order so the window buttons stay where the OS
    // puts them (macOS left / Windows-Linux right) in both Arabic and English.
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.045)
            : Colors.white.withValues(alpha: 0.42),
        border: Border(
          bottom: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : const Color(0xFF0F172A).withValues(alpha: 0.08),
          ),
        ),
      ),
      child: DesktopDragArea(
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Row(
            children: <Widget>[
              if (mac) ...<Widget>[
                const SizedBox(width: 14),
                _MacTrafficLights(isDark: isDark),
                const SizedBox(width: 12),
              ] else
                const SizedBox(width: 14),
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  borderRadius: OdmShapes.xs,
                  gradient: LinearGradient(colors: OdmColors.accentGradient),
                ),
                child: const Icon(
                  Icons.download_rounded,
                  size: 15,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Our Download Manager',
                style: text.labelMedium?.copyWith(
                  color: isDark
                      ? OdmColors.darkTextPrimary
                      : OdmColors.lightTextPrimary,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.2,
                ),
              ),
              const Spacer(),
              _TitleAction(
                key: const ValueKey<String>('desktop-new-download'),
                tooltip: s.t('new_download'),
                label: s.t('new_download'),
                icon: Icons.add_rounded,
                primary: true,
                onTap: onNewDownload,
              ),
              _TitleAction(
                key: const ValueKey<String>('desktop-video'),
                tooltip: s.t('video_entry'),
                icon: Icons.movie_filter_rounded,
                onTap: onOpenVideo,
              ),
              _TitleAction(
                key: const ValueKey<String>('desktop-refresh'),
                tooltip: s.t('refresh'),
                icon: Icons.refresh_rounded,
                onTap: onRefresh,
              ),
              _TitleAction(
                key: const ValueKey<String>('desktop-theme'),
                tooltip: isDark ? s.t('to_light') : s.t('to_dark'),
                icon: isDark
                    ? Icons.light_mode_rounded
                    : Icons.dark_mode_rounded,
                onTap: onToggleTheme,
              ),
              const SizedBox(width: 6),
              if (!mac) _WindowControls(foreground: foreground),
              if (mac) const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class _TitleAction extends StatefulWidget {
  const _TitleAction({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.label,
    this.primary = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final String? label;
  final bool primary;

  @override
  State<_TitleAction> createState() => _TitleActionState();
}

class _TitleActionState extends State<_TitleAction> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final fg = isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary;
    final label = widget.label;
    final child = widget.primary
        ? Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: OdmShapes.pill,
              gradient: LinearGradient(
                colors: _hover
                    ? OdmColors.accentGradient.reversed.toList()
                    : OdmColors.accentGradient,
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: OdmColors.accentBlue.withValues(alpha: 0.35),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(widget.icon, size: 16, color: Colors.white),
                if (label != null) ...<Widget>[
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ],
            ),
          )
        : Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _hover
                  ? (isDark
                      ? Colors.white.withValues(alpha: 0.10)
                      : const Color(0xFF0F172A).withValues(alpha: 0.08))
                  : Colors.transparent,
            ),
            child: Icon(
              widget.icon,
              size: 18,
              color: label != null ? fg : (isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary),
            ),
          );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Tooltip(
        message: widget.tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: child,
          ),
        ),
      ),
    );
  }
}

class _WindowControls extends StatefulWidget {
  const _WindowControls({required this.foreground});
  final Color foreground;

  @override
  State<_WindowControls> createState() => _WindowControlsState();
}

class _WindowControlsState extends State<_WindowControls> {
  bool _closeHover = false;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _WindowButton(
          key: const ValueKey<String>('win-minimize'),
          tooltip: s.t('win_minimize'),
          onTap: DesktopWindow.minimize,
          child: Icon(Icons.remove_rounded, size: 16, color: widget.foreground),
        ),
        _WindowButton(
          key: const ValueKey<String>('win-maximize'),
          tooltip: s.t('win_maximize'),
          onTap: DesktopWindow.toggleMaximize,
          child: Icon(
            Icons.crop_square_rounded,
            size: 14,
            color: widget.foreground,
          ),
        ),
        _WindowButton(
          key: const ValueKey<String>('win-close'),
          tooltip: s.t('close'),
          onTap: DesktopWindow.close,
          hoverColor: const Color(0xFFE81123),
          onHover: (v) => setState(() => _closeHover = v),
          child: Icon(
            Icons.close_rounded,
            size: 16,
            color: _closeHover ? Colors.white : widget.foreground,
          ),
        ),
      ],
    );
  }
}

class _WindowButton extends StatefulWidget {
  const _WindowButton({
    super.key,
    required this.tooltip,
    required this.onTap,
    required this.child,
    this.hoverColor,
    this.onHover,
  });

  final String tooltip;
  final VoidCallback onTap;
  final Widget child;
  final Color? hoverColor;
  final ValueChanged<bool>? onHover;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          setState(() => _hover = true);
          widget.onHover?.call(true);
        },
        onExit: (_) {
          setState(() => _hover = false);
          widget.onHover?.call(false);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: 46,
            height: 46,
            alignment: Alignment.center,
            color: _hover
                ? (widget.hoverColor ??
                    (isDark
                        ? Colors.white.withValues(alpha: 0.10)
                        : const Color(0xFF0F172A).withValues(alpha: 0.08)))
                : Colors.transparent,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _MacTrafficLights extends StatelessWidget {
  const _MacTrafficLights({required this.isDark});
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    Widget dot(Color color, String tooltip, VoidCallback onTap) => Tooltip(
          message: tooltip,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.black.withValues(alpha: 0.18),
                    width: 0.6,
                  ),
                ),
              ),
            ),
          ),
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        dot(const Color(0xFFFF5F57), s.t('win-close'), DesktopWindow.close),
        const SizedBox(width: 8),
        dot(
          const Color(0xFFFEBC2E),
          s.t('win_minimize'),
          DesktopWindow.minimize,
        ),
        const SizedBox(width: 8),
        dot(
          const Color(0xFF28C840),
          s.t('win_maximize'),
          DesktopWindow.toggleMaximize,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Sidebar
// ---------------------------------------------------------------------------

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.width,
    required this.isDark,
    required this.selected,
    required this.onSelect,
  });

  final double width;
  final bool isDark;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final text = context.odmText;
    final items = <({IconData icon, String label})>[
      (icon: Icons.download_rounded, label: s.t('downloads')),
      (icon: Icons.playlist_play_rounded, label: s.t('queues_title')),
      (icon: Icons.history_rounded, label: s.t('history_title')),
      (icon: Icons.auto_awesome_rounded, label: s.t('nav_recs')),
      (icon: Icons.settings_rounded, label: s.t('settings')),
    ];
    final primary =
        isDark ? OdmColors.darkTextPrimary : OdmColors.lightTextPrimary;
    final secondary =
        isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary;

    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 6, 12),
        child: OdmGlassSurface(
          level: OdmGlassLevel.regular,
          borderRadius: OdmShapes.lg,
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        borderRadius: OdmShapes.md,
                        gradient: LinearGradient(colors: OdmColors.accentGradient),
                      ),
                      child: const Icon(
                        Icons.download_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Our Download Manager',
                            maxLines: 2,
                            style: text.labelMedium?.copyWith(
                              color: primary,
                              fontWeight: FontWeight.w800,
                              height: 1.15,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'ODM',
                            style: text.labelSmall?.copyWith(
                              color: secondary,
                              letterSpacing: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              for (var i = 0; i < items.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _DesktopNavItem(
                    key: ValueKey<String>('desktop-nav-$i'),
                    icon: items[i].icon,
                    label: items[i].label,
                    selected: selected == i,
                    isDark: isDark,
                    onTap: () => onSelect(i),
                  ),
                ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(
                  'v0.0.1',
                  style: text.labelSmall?.copyWith(
                    color: secondary.withValues(alpha: 0.7),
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

class _DesktopNavItem extends StatefulWidget {
  const _DesktopNavItem({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  @override
  State<_DesktopNavItem> createState() => _DesktopNavItemState();
}

class _DesktopNavItemState extends State<_DesktopNavItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final text = context.odmText;
    final isDark = widget.isDark;
    final selected = widget.selected;
    final secondary =
        isDark ? OdmColors.darkTextSecondary : OdmColors.lightTextSecondary;
    final fg = selected
        ? Colors.white
        : (_hover
            ? (isDark ? OdmColors.darkTextPrimary : OdmColors.lightTextPrimary)
            : secondary);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: OdmShapes.md,
            gradient: selected
                ? LinearGradient(colors: OdmColors.accentGradient)
                : null,
            color: selected
                ? null
                : _hover
                    ? (isDark
                        ? Colors.white.withValues(alpha: 0.07)
                        : const Color(0xFF0F172A).withValues(alpha: 0.05))
                    : Colors.transparent,
            boxShadow: selected
                ? <BoxShadow>[
                    BoxShadow(
                      color: OdmColors.accentBlue.withValues(alpha: 0.30),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: <Widget>[
              Icon(widget.icon, size: 20, color: fg),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium?.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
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
