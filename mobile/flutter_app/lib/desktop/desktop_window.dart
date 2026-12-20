// Native window setup for the desktop builds (Linux / Windows / macOS).
//
// Uses `multiview_desktop`: one shared Flutter engine hosts the main window
// and the always-on-top floating download badge (see `floating_badge.dart`).
// The main window is frameless and draws its own glass title bar in
// [DesktopShell]. Everything is wrapped in try/catch so widget tests (where
// the multi-view host is absent) and unsupported environments degrade to the
// normal layout instead of crashing.

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:multiview_desktop/multiview_desktop.dart';

import '../utils/platform.dart';

/// True once `runMultiApp` has started the desktop multi-window host. Widget
/// tests and mobile builds keep this false so every native call is a no-op.
bool multiViewActive = false;

bool get _canControlWindow => multiViewActive && isDesktopPlatform && !kIsWeb;

/// The draggable region of the custom title bar (and of the floating badge).
/// Renders its child untouched when no multi-view window is active (phones,
/// tests).
class DesktopDragArea extends StatelessWidget {
  const DesktopDragArea({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!_canControlWindow) return child;
    return DragToMoveArea(child: child);
  }
}

/// Guarded wrappers around the main native window used by the custom title
/// bar. Every call is a no-op when the multi-view host is unavailable (tests).
class DesktopWindow {
  DesktopWindow._();

  static Future<void> minimize() async {
    if (!_canControlWindow) return;
    try {
      MultiViewDesktop.main.minimize();
    } catch (_) {}
  }

  static Future<void> toggleMaximize() async {
    if (!_canControlWindow) return;
    try {
      final window = MultiViewDesktop.main;
      if (window.isMaximized()) {
        window.unmaximize();
      } else {
        window.maximize();
      }
    } catch (_) {}
  }

  static Future<void> close() async {
    if (!_canControlWindow) return;
    try {
      await MultiViewDesktop.main.closeWindow();
    } catch (_) {}
  }
}

/// Pushes theme/locale changes to secondary windows (the floating badge) so
/// they follow the main window immediately.
void syncDesktopShell({
  required ThemeMode themeMode,
  required Locale locale,
}) {
  if (!multiViewActive) return;
  try {
    MultiViewDesktop.appShell.patch(
      AppShellPatch(themeMode: themeMode, locale: locale),
    );
  } catch (_) {
    // Registry not ready yet — MainAppShellCapture syncs it on the next frame.
  }
}
