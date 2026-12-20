// Our Download Manager — Flutter app entrypoint.
//
// The design is approved (2026-12-17), so the widget layer now runs. This
// file wires the Flutter ↔ Rust bridge and launches the app shell. The engine
// initialisation is best-effort: if the native library is unavailable (e.g. a
// desktop dev run without the built .so), the UI still launches so the design
// system can be previewed; the bridge-dependent screens degrade gracefully.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart';
import 'package:multiview_desktop/multiview_desktop.dart';

import 'package:odm_app/app.dart';
import 'package:odm_app/bridge/api.dart';
import 'package:odm_app/bridge/frb_generated.dart';
import 'package:odm_app/data/app_settings.dart';
import 'package:odm_app/data/odm_storage.dart';
import 'package:odm_app/data/video_engine.dart';
import 'package:odm_app/desktop/desktop_window.dart';
import 'package:odm_app/desktop/floating_badge.dart';
import 'package:odm_app/utils/errors.dart';
import 'package:odm_app/utils/platform.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 1. Load the Rust library (libodm_bridge.so / .dylib / .dll).
  //    * Android & iOS: bundled by the native build — opened by name.
  //    * Desktop (dev): `ioDirectory` points at the cargo target directory.
  try {
    final library = await loadExternalLibrary(
      const ExternalLibraryLoaderConfig(
        stem: 'odm_bridge',
        ioDirectory: '../../target/debug/',
        webPrefix: 'pkg/',
      ),
    );

    // 2. Wire the generated FRB handler.
    await OdmBridge.init(externalLibrary: library);

    // 3. Initialise the engine with an EXPLICIT, writable SQLite path.
    //    The engine's own default (`dirs::data_dir()`) is `None` on Android,
    //    which would fall back to an unwritable `/` and fail — so we hand it
    //    the app's private internal dir (via the native storage channel).
    final dataDir = await OdmStorage.appDataDir();
    // Restore paused/finished video downloads from the previous run.
    await VideoEngine.instance.attachStorage(dataDir);
    await bridgeInit(
      dbPath: '$dataDir/odm-downloads.db',
      startScheduler: true,
      configPath: '$dataDir/config.toml',
    );
    // Settings live in the engine's config file; load them before the first
    // frame so theme/language/folders start correct.
    await AppSettings.instance.load();
  } catch (e) {
    // Engine unavailable — run the UI anyway; the downloads screen surfaces
    // the real reason (via the controller) instead of failing silently.
    debugPrint('ODM: engine init skipped (${describeError(e)}) — UI only.');
  }

  if (isDesktopPlatform) {
    // Desktop: one shared engine hosts the frameless main window (with our
    // own glass title bar) and the floating always-on-top download badge.
    multiViewActive = true;
    runMultiApp(
      home: (context, id) => const OdmApp(),
      config: MultiAppConfig(
        mainWindowOptions: const WindowOptions(
          size: Size(1280, 820),
          minimumSize: Size(960, 620),
          alignment: Alignment.center,
          title: 'Our Download Manager',
          titleBarStyle: TitleBarStyle.hidden,
          windowButtonVisibility: false,
        ),
        observers: <WindowObserver>[FloatingBadgeController.instance],
      ),
    );
  } else {
    runApp(const OdmApp());
  }
}
