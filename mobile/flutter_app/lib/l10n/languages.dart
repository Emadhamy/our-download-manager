// The 87 languages ODM ships with.
//
// Every locale is one that Flutter's `GlobalMaterialLocalizations` supports
// (78 base languages + 5 regional/script variants = 87), so Material widgets,
// dates and directionality are localized by the framework itself. The app's
// own strings live in `assets/i18n/<code>.json` (Arabic and English stay
// hand-written in `odm_strings.dart`); a missing asset falls back to English.
//
// RTL is driven by Flutter's locale-aware `Directionality`; the flag here is
// only used by the language picker/tests.

import 'package:material_ui/material_ui.dart';

class OdmLanguage {
  const OdmLanguage(
    this.code,
    this.nativeName,
    this.englishName, {
    this.rtl = false,
  });

  /// Stable identifier stored in settings and used for the asset file name
  /// (`assets/i18n/<code>.json`). Variants use an underscore: `en_GB`.
  final String code;

  /// Name in the language itself, shown in the picker.
  final String nativeName;

  /// English name, used for search.
  final String englishName;

  final bool rtl;

  Locale get locale {
    final parts = code.split('_');
    if (parts.length == 1) return Locale(parts[0]);
    // A 4-letter second part is a script (zh_Hant, sr_Latn), otherwise it is
    // a country/region (en_GB, pt_BR, es_419).
    return parts[1].length == 4
        ? Locale.fromSubtags(languageCode: parts[0], scriptCode: parts[1])
        : Locale(parts[0], parts[1]);
  }
}

const List<OdmLanguage> kOdmLanguages = <OdmLanguage>[
  OdmLanguage('af', 'Afrikaans', 'Afrikaans'),
  OdmLanguage('am', 'አማርኛ', 'Amharic'),
  OdmLanguage('ar', 'العربية', 'Arabic', rtl: true),
  OdmLanguage('as', 'অসমীয়া', 'Assamese'),
  OdmLanguage('az', 'Azərbaycanca', 'Azerbaijani'),
  OdmLanguage('be', 'Беларуская', 'Belarusian'),
  OdmLanguage('bg', 'Български', 'Bulgarian'),
  OdmLanguage('bn', 'বাংলা', 'Bengali'),
  OdmLanguage('bo', 'བོད་སྐད།', 'Tibetan'),
  OdmLanguage('bs', 'Bosanski', 'Bosnian'),
  OdmLanguage('ca', 'Català', 'Catalan'),
  OdmLanguage('cs', 'Čeština', 'Czech'),
  OdmLanguage('cy', 'Cymraeg', 'Welsh'),
  OdmLanguage('da', 'Dansk', 'Danish'),
  OdmLanguage('de', 'Deutsch', 'German'),
  OdmLanguage('el', 'Ελληνικά', 'Greek'),
  OdmLanguage('en', 'English', 'English'),
  OdmLanguage('en_GB', 'English (UK)', 'English (United Kingdom)'),
  OdmLanguage('es', 'Español', 'Spanish'),
  OdmLanguage('es_419', 'Español (Latinoamérica)', 'Spanish (Latin America)'),
  OdmLanguage('et', 'Eesti', 'Estonian'),
  OdmLanguage('eu', 'Euskara', 'Basque'),
  OdmLanguage('fa', 'فارسی', 'Persian', rtl: true),
  OdmLanguage('fi', 'Suomi', 'Finnish'),
  OdmLanguage('fil', 'Filipino', 'Filipino'),
  OdmLanguage('fr', 'Français', 'French'),
  OdmLanguage('ga', 'Gaeilge', 'Irish'),
  OdmLanguage('gl', 'Galego', 'Galician'),
  OdmLanguage('gsw', 'Schwyzerdütsch', 'Swiss German'),
  OdmLanguage('gu', 'ગુજરાતી', 'Gujarati'),
  OdmLanguage('he', 'עברית', 'Hebrew', rtl: true),
  OdmLanguage('hi', 'हिन्दी', 'Hindi'),
  OdmLanguage('hr', 'Hrvatski', 'Croatian'),
  OdmLanguage('hu', 'Magyar', 'Hungarian'),
  OdmLanguage('hy', 'Հայերեն', 'Armenian'),
  OdmLanguage('id', 'Bahasa Indonesia', 'Indonesian'),
  OdmLanguage('is', 'Íslenska', 'Icelandic'),
  OdmLanguage('it', 'Italiano', 'Italian'),
  OdmLanguage('ja', '日本語', 'Japanese'),
  OdmLanguage('ka', 'ქართული', 'Georgian'),
  OdmLanguage('kk', 'Қазақша', 'Kazakh'),
  OdmLanguage('km', 'ខ្មែរ', 'Khmer'),
  OdmLanguage('kn', 'ಕನ್ನಡ', 'Kannada'),
  OdmLanguage('ko', '한국어', 'Korean'),
  OdmLanguage('ky', 'Кыргызча', 'Kyrgyz'),
  OdmLanguage('lo', 'ລາວ', 'Lao'),
  OdmLanguage('lt', 'Lietuvių', 'Lithuanian'),
  OdmLanguage('lv', 'Latviešu', 'Latvian'),
  OdmLanguage('mk', 'Македонски', 'Macedonian'),
  OdmLanguage('ml', 'മലയാളം', 'Malayalam'),
  OdmLanguage('mn', 'Монгол', 'Mongolian'),
  OdmLanguage('mr', 'मराठी', 'Marathi'),
  OdmLanguage('ms', 'Bahasa Melayu', 'Malay'),
  OdmLanguage('my', 'မြန်မာ', 'Burmese'),
  OdmLanguage('nb', 'Norsk bokmål', 'Norwegian Bokmål'),
  OdmLanguage('ne', 'नेपाली', 'Nepali'),
  OdmLanguage('nl', 'Nederlands', 'Dutch'),
  OdmLanguage('no', 'Norsk', 'Norwegian'),
  OdmLanguage('or', 'ଓଡ଼ିଆ', 'Odia'),
  OdmLanguage('pa', 'ਪੰਜਾਬੀ', 'Punjabi'),
  OdmLanguage('pl', 'Polski', 'Polish'),
  OdmLanguage('ps', 'پښتو', 'Pashto', rtl: true),
  OdmLanguage('pt', 'Português', 'Portuguese'),
  OdmLanguage('pt_BR', 'Português (Brasil)', 'Portuguese (Brazil)'),
  OdmLanguage('ro', 'Română', 'Romanian'),
  OdmLanguage('ru', 'Русский', 'Russian'),
  OdmLanguage('si', 'සිංහල', 'Sinhala'),
  OdmLanguage('sk', 'Slovenčina', 'Slovak'),
  OdmLanguage('sl', 'Slovenščina', 'Slovenian'),
  OdmLanguage('sq', 'Shqip', 'Albanian'),
  OdmLanguage('sr', 'Српски', 'Serbian'),
  OdmLanguage('sr_Latn', 'Srpski (latinica)', 'Serbian (Latin)'),
  OdmLanguage('sv', 'Svenska', 'Swedish'),
  OdmLanguage('sw', 'Kiswahili', 'Swahili'),
  OdmLanguage('ta', 'தமிழ்', 'Tamil'),
  OdmLanguage('te', 'తెలుగు', 'Telugu'),
  OdmLanguage('th', 'ไทย', 'Thai'),
  OdmLanguage('tl', 'Tagalog', 'Tagalog'),
  OdmLanguage('tr', 'Türkçe', 'Turkish'),
  OdmLanguage('ug', 'ئۇيغۇرچە', 'Uyghur', rtl: true),
  OdmLanguage('uk', 'Українська', 'Ukrainian'),
  OdmLanguage('ur', 'اردو', 'Urdu', rtl: true),
  OdmLanguage('uz', 'Oʻzbekcha', 'Uzbek'),
  OdmLanguage('vi', 'Tiếng Việt', 'Vietnamese'),
  OdmLanguage('zh', '简体中文', 'Chinese (Simplified)'),
  OdmLanguage('zh_Hant', '繁體中文', 'Chinese (Traditional)'),
  OdmLanguage('zu', 'isiZulu', 'Zulu'),
];

final Map<String, OdmLanguage> _byCode = <String, OdmLanguage>{
  for (final language in kOdmLanguages) language.code: language,
};

OdmLanguage? languageByCode(String? code) =>
    code == null ? null : _byCode[code];

/// Resolve a Flutter [Locale] to its registry entry. Variants compare by
/// their full tag (`zh_Hant`), base languages by their language code.
OdmLanguage? languageForLocale(Locale locale) =>
    _byCode[locale.toString()] ?? _byCode[locale.languageCode];
