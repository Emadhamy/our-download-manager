// Widget tests for the 12 settings pages: the list renders, and toggling a
// setting writes a patch through the injected fake API and updates the UI.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:odm_app/data/app_settings.dart';
import 'package:odm_app/screens/settings_screen.dart';
import 'package:odm_app/theme/theme.dart';

class _FakeSettingsApi implements SettingsApi {
  _FakeSettingsApi([Map<String, Object?>? initial])
      : _config = <String, Object?>{
          'theme': 'dark',
          'language': 'ar',
          'organize_by_category': true,
          'confirm_before_delete': true,
          'clipboard_capture': false,
          'crash_reports': false,
          'start_on_boot': false,
          'notification_sounds': false,
          'auto_extract_archives': false,
          'proxy_url': null,
          'excluded_sites': <String>[],
          'default_max_connections': 8,
          'default_speed_limit': null,
          'enable_http2': true,
          'enable_http3': true,
          'max_concurrent_downloads': 5,
          'save_interval_secs': 30,
          ...?initial,
        };

  final Map<String, Object?> _config;
  final List<Map<String, Object?>> patches = <Map<String, Object?>>[];
  bool failProxy = false;

  @override
  Future<String> read() async => jsonEncode(_config);

  @override
  Future<String> testProxy(String url) async {
    if (failProxy) throw Exception('connection refused');
    return 'HTTP 200';
  }

  @override
  Future<String> update(Map<String, Object?> patch) async {
    patches.add(patch);
    _config.addAll(patch);
    return jsonEncode(_config);
  }
}

Future<void> _settle(WidgetTester tester) async {
  // The aurora backdrop repaints on a repeating timer, so pumpAndSettle
  // would never settle; pump a few frames instead (also lets route
  // transitions finish).
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<AppSettings> _pumpScreen(WidgetTester tester, _FakeSettingsApi api) async {
  // Tall surface so the whole 12-item settings list is on-screen (the last
  // tiles would otherwise be below the fold and skipped as offstage).
  tester.view.physicalSize = const Size(800, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final settings = AppSettings.forTest(api);
  await settings.load();
  await tester.pumpWidget(MaterialApp(
    theme: OdmTheme.dark,
    home: TickerMode(
      enabled: false,
      child: SettingsScreen(settings: settings),
    ),
  ));
  await _settle(tester);
  return settings;
}

void main() {
  testWidgets('settings home lists all 13 pages', (tester) async {
    final api = _FakeSettingsApi();
    await _pumpScreen(tester, api);

    for (final title in <String>[
      'عام',
      'أنواع الملفات',
      'مكان الحفظ',
      'التنزيلات',
      'الفيديو',
      'الاتصال',
      'التحكم عن بعد',
      'بروكسي / SOCKS',
      'حسابات المواقع',
      'الحسابات (ديبريد)',
      'الأصوات',
      'الإقليمي',
      'الأرشيف',
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('theme choice writes a patch and updates the summary', (tester) async {
    final api = _FakeSettingsApi();
    final settings = await _pumpScreen(tester, api);

    await tester.tap(find.text('عام'));
    await _settle(tester);
    expect(find.text('الثيم'), findsOneWidget);

    await tester.tap(find.text('فاتح'));
    await _settle(tester);

    expect(settings.config.theme, 'light');
    expect(api.patches.any((patch) => patch['theme'] == 'light'), isTrue, reason: 'theme patch: ${api.patches}');

    await tester.tap(find.byTooltip('رجوع').first);
    await _settle(tester);
    // The home tile summary follows the stored setting.
    expect(find.text('فاتح'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('save-to page toggles auto-organize', (tester) async {
    final api = _FakeSettingsApi();
    final settings = await _pumpScreen(tester, api);

    await tester.tap(find.text('مكان الحفظ'));
    await _settle(tester);
    expect(find.text('مجلد الحفظ'), findsOneWidget);
    expect(find.text('ترتيب تلقائي في مجلدات'), findsOneWidget);

    await tester.tap(find.byType(Switch).first);
    await _settle(tester);

    expect(settings.config.organizeByCategory, isFalse);
expect(api.patches.any((patch) => patch['organize_by_category'] == false), isTrue, reason: 'organize patch: ${api.patches}');
    expect(tester.takeException(), isNull);
  });

  testWidgets('proxy page saves an http proxy url', (tester) async {
    final api = _FakeSettingsApi();
    await _pumpScreen(tester, api);

    await tester.tap(find.text('بروكسي / SOCKS'));
    await _settle(tester);
    await tester.tap(find.text('HTTP'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, '127.0.0.1:8080');
    await tester.tap(find.text('حفظ وتطبيق'));
    await _settle(tester);

expect(api.patches.any((patch) => patch['proxy_url'] == 'http://127.0.0.1:8080'), isTrue, reason: 'proxy patch: ${api.patches}');
    expect(tester.takeException(), isNull);
  });

  testWidgets('sounds page toggles notification sounds', (tester) async {
    final api = _FakeSettingsApi();
    final settings = await _pumpScreen(tester, api);

    await tester.tap(find.text('الأصوات'));
    await _settle(tester);
    await tester.tap(find.byType(Switch).first);
    await _settle(tester);

    expect(settings.config.notificationSounds, isTrue);
expect(api.patches.any((patch) => patch['notification_sounds'] == true), isTrue, reason: 'sounds patch: ${api.patches}');
    expect(tester.takeException(), isNull);
  });

  testWidgets('accent swatch writes the accent_color patch', (tester) async {
    final api = _FakeSettingsApi();
    await _pumpScreen(tester, api);

    await tester.tap(find.text('عام'));
    await _settle(tester);
    expect(find.text('لون التمييز'), findsOneWidget);
    expect(find.text('رصاصي داكن'), findsOneWidget);
    await tester.tap(find.text('بنفسجي'));
    await _settle(tester);

    expect(api.patches.any((patch) => patch['accent_color'] == 'violet'), isTrue,
        reason: 'patches: ${api.patches}');
    expect(tester.takeException(), isNull);
  });

  testWidgets('wallpaper tiles persist the chosen backdrop', (tester) async {
    final api = _FakeSettingsApi();
    final settings = await _pumpScreen(tester, api);
    await tester.tap(find.text('عام'));
    await _settle(tester);

    expect(find.text('خلفية التطبيق'), findsOneWidget);
    expect(find.text('شفق قطبي'), findsOneWidget);
    expect(find.text('موجة سائلة'), findsOneWidget);
    expect(find.text('نجوم هادئة'), findsOneWidget);
    expect(find.text('صورتك'), findsOneWidget);

    await tester.tap(find.text('موجة سائلة'));
    await _settle(tester);
    expect(settings.config.wallpaper, 'waves');
    expect(api.patches.any((patch) => patch['wallpaper'] == 'waves'), isTrue,
        reason: 'patches: ${api.patches}');

    await tester.tap(find.text('نجوم هادئة'));
    await _settle(tester);
    expect(settings.config.wallpaper, 'stars');
    expect(tester.takeException(), isNull);
  });

  testWidgets('video settings page only holds the engine card', (tester) async {
    final api = _FakeSettingsApi();
    await _pumpScreen(tester, api);

    await tester.tap(find.text('الفيديو'));
    await _settle(tester);
    expect(find.text('محرك الفيديو'), findsOneWidget);
    // Quality/audio presets moved out: formats are chosen per video, so the
    // page only carries the engine update tool.
    expect(find.text('الجودة'), findsNothing);
    expect(find.text('صيغة الصوت'), findsNothing);
    expect(api.patches, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('regional number format writes the number_format patch', (tester) async {
    final api = _FakeSettingsApi();
    final settings = await _pumpScreen(tester, api);

    await tester.tap(find.text('الإقليمي'));
    await _settle(tester);
    // Language lives only in General — Regional is digits/dates only.
    expect(find.text('اللغة'), findsNothing);
    await tester.tap(find.text('أرقام عربية (٠١٢٣)'));
    await _settle(tester);

    expect(settings.config.numberFormat, 'arabic');
    expect(api.patches.any((patch) => patch['number_format'] == 'arabic'), isTrue,
        reason: 'patches: ${api.patches}');
    expect(tester.takeException(), isNull);
  });

  testWidgets('dead proxy is tested first and refused without saving', (tester) async {
    final api = _FakeSettingsApi()..failProxy = true;
    await _pumpScreen(tester, api);

    await tester.tap(find.text('بروكسي / SOCKS'));
    await _settle(tester);
    await tester.tap(find.text('HTTP'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, '127.0.0.1:59999');
    await tester.tap(find.text('حفظ وتطبيق'));
    await _settle(tester);

    // The dead proxy must NOT be persisted (it would break probes/downloads).
    expect(api.patches.any((patch) => patch.containsKey('proxy_url')), isFalse,
        reason: 'patches: ${api.patches}');
    expect(find.textContaining('البروكسي لا يستجيب'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
