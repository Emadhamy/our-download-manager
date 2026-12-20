// Language registry + generated translation assets.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:odm_app/l10n/languages.dart';
import 'package:odm_app/l10n/odm_strings.dart';

final RegExp _placeholder = RegExp(r'\{\d+\}');

void main() {
  test('the registry has exactly 87 unique, Material-supported locales', () {
    expect(kOdmLanguages, hasLength(87));
    final codes = kOdmLanguages.map((language) => language.code).toSet();
    expect(codes, hasLength(87), reason: 'duplicate language codes');

    for (final language in kOdmLanguages) {
      expect(
        GlobalMaterialLocalizations.delegate.isSupported(language.locale),
        isTrue,
        reason: '${language.code} is missing Material localization',
      );
      expect(language.nativeName, isNotEmpty);
      expect(language.englishName, isNotEmpty);
    }

    // Arabic + English are always available.
    expect(languageByCode('ar')?.rtl, isTrue);
    expect(languageByCode('en')?.rtl, isFalse);
  });

  test('RTL languages are flagged and parse to the right Locale', () {
    final rtl = kOdmLanguages
        .where((language) => language.rtl)
        .map((language) => language.code)
        .toSet();
    expect(rtl, <String>{'ar', 'fa', 'he', 'ps', 'ug', 'ur'});

    expect(languageByCode('zh_Hant')!.locale.toString(), 'zh_Hant');
    expect(languageByCode('sr_Latn')!.locale.toString(), 'sr_Latn');
    expect(languageByCode('en_GB')!.locale.toString(), 'en_GB');
    expect(languageByCode('es_419')!.locale.toString(), 'es_419');
    expect(languageForLocale(const Locale('de'))?.code, 'de');
    expect(languageForLocale(const Locale('zh', 'Hant'))?.code, 'zh_Hant');
    expect(languageByCode('xx'), isNull);
  });

  test('every translated asset matches the English key set', () {
    final english = OdmStrings.en.values.keys.toSet();
    expect(english, isNotEmpty);

    final expectedFiles = kOdmLanguages
        .map((language) => language.code)
        .where((code) => code != 'ar' && code != 'en' && code != 'en_GB')
        .toSet();
    final directory = Directory('assets/i18n');
    expect(directory.existsSync(), isTrue);

    final actualFiles = directory
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.json'))
        .map((file) => file.uri.pathSegments.last.replaceAll('.json', ''))
        .toSet();
    expect(actualFiles, expectedFiles);

    for (final code in expectedFiles) {
      final data = jsonDecode(
        File('assets/i18n/$code.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(data.keys.toSet(), english, reason: '$code key mismatch');
      for (final entry in data.entries) {
        final value = entry.value as String;
        expect(value.trim(), isNotEmpty, reason: '$code:${entry.key} is empty');
        final source = OdmStrings.en.t(entry.key);
        expect(
          _placeholder.allMatches(value).map((m) => m.group(0)).toList(),
          _placeholder.allMatches(source).map((m) => m.group(0)).toList(),
          reason: '$code:${entry.key} placeholder mismatch',
        );
      }
    }
  });

  test('the delegate loads assets and falls back to English', () async {
    TestWidgetsFlutterBinding.ensureInitialized();

    final de = await OdmStrings.delegate.load(const Locale('de'));
    expect(de.t('settings'), 'Einstellungen');

    // en_GB reuses the hand-written English map.
    final gb = await OdmStrings.delegate.load(const Locale('en', 'GB'));
    expect(gb.t('settings'), 'Settings');

    // Unknown keys fall back to the English string.
    final ar = await OdmStrings.delegate.load(const Locale('ar'));
    expect(ar.t('settings'), 'الإعدادات');
    expect(ar.t('definitely_not_a_real_key'), 'definitely_not_a_real_key');
  });

  testWidgets('MaterialApp direction follows the selected locale',
      (tester) async {
    Future<TextDirection> pumpLocale(Locale locale) async {
      late TextDirection direction;
      await tester.pumpWidget(MaterialApp(
        key: ValueKey<String>(locale.toString()),
        locale: locale,
        supportedLocales: kOdmLanguages.map((l) => l.locale).toList(),
        // Directionality is provided by GlobalWidgetsLocalizations (inside
        // GlobalMaterialLocalizations.delegates); skip OdmStrings here since
        // its asset read is async I/O that fake-async pumps do not settle.
        localizationsDelegates: <LocalizationsDelegate<dynamic>>[
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: Builder(builder: (context) {
          direction = Directionality.of(context);
          return const SizedBox.shrink();
        }),
      ));
      await tester.pumpAndSettle();
      return direction;
    }

    expect(await pumpLocale(const Locale('ar')), TextDirection.rtl);
    expect(await pumpLocale(const Locale('fa')), TextDirection.rtl);
    expect(await pumpLocale(const Locale('de')), TextDirection.ltr);
    expect(await pumpLocale(const Locale('zh', 'Hant')), TextDirection.ltr);
  });
}
