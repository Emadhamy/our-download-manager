// Widget tests for selectable app wallpapers (phase 10.2): built-in
// backdrops render, switching updates through AppSettings, and a missing
// custom image falls back to the aurora.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:odm_app/data/app_settings.dart';
import 'package:odm_app/theme/theme.dart';

class _FakeWallpaperApi implements SettingsApi {
  _FakeWallpaperApi(Map<String, Object?> initial)
      : _config = <String, Object?>{...initial};

  final Map<String, Object?> _config;

  @override
  Future<String> read() async => jsonEncode(_config);

  @override
  Future<String> testProxy(String url) async => 'HTTP 200';

  @override
  Future<String> update(Map<String, Object?> patch) async {
    _config.addAll(patch);
    return jsonEncode(_config);
  }
}

Future<AppSettings> _settingsWith(Map<String, Object?> config) async {
  final settings = AppSettings.forTest(_FakeWallpaperApi(config));
  await settings.load();
  return settings;
}

Future<void> _pumpWallpaper(
  WidgetTester tester,
  AppSettings settings,
) async {
  await tester.pumpWidget(MaterialApp(
    theme: OdmTheme.dark,
    home: OdmWallpaper(
      settings: settings,
      child: const Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(child: Text('محتوى')),
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 150));
}

void main() {
  testWidgets('waves backdrop paints and keeps the app content', (tester) async {
    final settings = await _settingsWith(<String, Object?>{
      'wallpaper': 'waves',
    });
    await _pumpWallpaper(tester, settings);

    expect(find.text('محتوى'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(OdmWallpaper),
        matching: find.byType(CustomPaint),
      ),
      findsWidgets,
    );
    expect(find.byType(OdmAurora), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stars backdrop paints, and switching back to aurora updates',
      (tester) async {
    final settings = await _settingsWith(<String, Object?>{
      'wallpaper': 'stars',
    });
    await _pumpWallpaper(tester, settings);
    expect(find.byType(OdmAurora), findsNothing);

    await settings.update(<String, Object?>{'wallpaper': 'aurora'});
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(OdmAurora), findsOneWidget);
    expect(find.text('محتوى'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing custom image falls back to the aurora', (tester) async {
    final settings = await _settingsWith(<String, Object?>{
      'wallpaper': 'image',
      'wallpaper_path': '/definitely/not/here/photo.jpg',
    });
    await _pumpWallpaper(tester, settings);

    expect(find.byType(OdmAurora), findsOneWidget);
    expect(find.text('محتوى'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
