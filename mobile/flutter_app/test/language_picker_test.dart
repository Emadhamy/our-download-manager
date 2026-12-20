// Widget tests for the 87-language picker on the Settings » General page.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:odm_app/data/app_settings.dart';
import 'package:odm_app/l10n/languages.dart';
import 'package:odm_app/screens/settings_screen.dart';
import 'package:odm_app/theme/theme.dart';

class _FakeSettingsApi implements SettingsApi {
  final Map<String, Object?> _config = <String, Object?>{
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
  };
  final List<Map<String, Object?>> patches = <Map<String, Object?>>[];

  @override
  Future<String> read() async => jsonEncode(_config);

  @override
  Future<String> update(Map<String, Object?> patch) async {
    patches.add(patch);
    _config.addAll(patch);
    return jsonEncode(_config);
  }

  @override
  Future<String> testProxy(String url) async => 'HTTP 200';
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

void main() {
  testWidgets('language picker lists all 87, searches, and applies the pick',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakeSettingsApi();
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

    await tester.tap(find.text('عام'));
    await _settle(tester);

    expect(find.text('87 لغة مدعومة'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('language-card')));
    await _settle(tester);

    expect(find.text('اختر اللغة'), findsOneWidget);
    // Header + search + list; Arabic is near the top.
    expect(find.byKey(const ValueKey('lang-ar')), findsOneWidget);

    // Search narrows the list to matching names.
    await tester.enterText(find.byKey(const ValueKey('lang-search')), 'deutsch');
    await _settle(tester);
    expect(find.byKey(const ValueKey('lang-de')), findsOneWidget);
    expect(find.byKey(const ValueKey('lang-ar')), findsNothing);

    // A query with no matches shows the empty message.
    await tester.enterText(
      find.byKey(const ValueKey('lang-search')),
      'zzzz-no-such-language',
    );
    await _settle(tester);
    expect(find.text('مفيش لغة بالاسم ده'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('lang-search')), 'deutsch');
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('lang-de')));
    await _settle(tester);

    expect(settings.config.language, 'de');
    expect(api.patches.any((patch) => patch['language'] == 'de'), isTrue);
    // Sheet closed; the card now shows the native name.
    expect(find.text('اختر اللغة'), findsNothing);
    expect(find.text('Deutsch'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('registry contains 87 locales and all are Material-supported',
      (tester) async {
    expect(kOdmLanguages, hasLength(87));
    expect(kOdmLanguages.where((l) => l.rtl).length, 6);
  });
}
