// ODM app shell.
//
// Wires the design system (OdmTheme) + the engine-backed DownloadsController
// into a MaterialApp with Arabic/RTL as the default locale. The home screen is
// the real downloads list (phase 9); the design-system preview remains in
// `lib/preview/` as a visual reference.

import 'package:material_ui/material_ui.dart';

import 'data/app_settings.dart';
import 'data/downloads_controller.dart';
import 'data/video_engine.dart';
import 'desktop/desktop_shell.dart';
import 'desktop/desktop_window.dart';
import 'desktop/floating_badge.dart';
import 'screens/downloads_screen.dart';
import 'l10n/languages.dart';
import 'l10n/odm_strings.dart';
import 'theme/theme.dart';
import 'utils/platform.dart';

class OdmApp extends StatefulWidget {
  const OdmApp({super.key});

  @override
  State<OdmApp> createState() => _OdmAppState();
}

class _OdmAppState extends State<OdmApp> {
  ThemeMode _themeMode = ThemeMode.dark;
  Locale _locale = const Locale('ar');
  String _accentColor = 'blue';
  final DownloadsController _controller = DownloadsController();
  final AppSettings _settings = AppSettings.instance;

  @override
  void initState() {
    super.initState();
    // Fire-and-forget: the controller notifies listeners when ready, and the
    // screen rebuilds via ListenableBuilder.
    _controller.init();
    _settings.addListener(_syncFromSettings);
    _syncFromSettings();
    // Desktop: the floating badge listens to the shared VideoEngine and opens
    // its always-on-top window whenever a video download is pending.
    if (multiViewActive && isDesktopPlatform) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        FloatingBadgeController.instance.start(VideoEngine.instance);
      });
    }
  }

  @override
  void dispose() {
    _settings.removeListener(_syncFromSettings);
    _controller.dispose();
    super.dispose();
  }

  void _syncFromSettings() {
    // Apply the accent preset first (widgets read OdmColors statics at
    // build time, and MaterialApp themes are rebuilt below).
    OdmColors.applyAccent(_settings.config.accentColor);
    final theme = _settings.config.theme;
    final mode = switch (theme) {
      'light' => ThemeMode.light,
      'system' => ThemeMode.system,
      _ => ThemeMode.dark,
    };
    final language = languageByCode(_settings.config.language);
    final locale = language?.locale ?? const Locale('ar');
    final accent = _settings.config.accentColor;
    if (mode == _themeMode &&
        locale.toString() == _locale.toString() &&
        accent == _accentColor) {
      return;
    }
    setState(() {
      _themeMode = mode;
      _locale = locale;
      _accentColor = accent;
    });
    // Keep secondary windows (the floating badge) in sync with the main app.
    syncDesktopShell(themeMode: mode, locale: locale);
  }

  void _toggleTheme() {
    final next =
        _settings.config.theme == 'dark' ? 'light' : 'dark';
    _settings.update(<String, Object?>{'theme': next}).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = _themeMode == ThemeMode.dark;
    return MaterialApp(
      title: 'Our Download Manager',
      debugShowCheckedModeBanner: false,
      theme: OdmTheme.light,
      darkTheme: OdmTheme.dark,
      themeMode: _themeMode,
      // All 87 languages; RTL/LTR direction comes from the locale itself
      // (GlobalWidgetsLocalizations). Arabic remains the default.
      locale: _locale,
      supportedLocales:
          kOdmLanguages.map((language) => language.locale).toList(),
      localizationsDelegates: <LocalizationsDelegate<dynamic>>[
        OdmStrings.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      // Desktop (Linux/Windows/macOS) gets the sidebar + title-bar shell;
      // phones keep the single-screen layout.
      home: isDesktopPlatform
          ? DesktopShell(
              controller: _controller,
              onToggleTheme: _toggleTheme,
              isDark: isDark,
            )
          : DownloadsScreen(
              controller: _controller,
              onToggleTheme: _toggleTheme,
              isDark: isDark,
            ),
    );
  }
}
