// Debrid (file-hoster → direct link) result model.
//
// The bridge resolves the link and returns JSON; the API key is passed
// straight through and never stored by the app or the bridge.

/// Debrid services offered in the add-download sheet (display order matches
/// the engine's `DebridService::ALL`).
const List<String> kDebridServices = <String>[
  'realdebrid',
  'alldebrid',
  'premiumize',
  'torbox',
  'megadebrid',
];

/// Brand names — identical in Arabic and English.
String debridServiceLabel(String id) {
  switch (id) {
    case 'realdebrid':
      return 'Real-Debrid';
    case 'alldebrid':
      return 'AllDebrid';
    case 'premiumize':
      return 'Premiumize';
    case 'torbox':
      return 'TorBox';
    case 'megadebrid':
      return 'Mega-Debrid';
    default:
      return id;
  }
}

/// A direct download link returned by a debrid service.
class DebridResult {
  const DebridResult({required this.url, this.filename, this.filesize});

  final String url;
  final String? filename;
  final int? filesize;

  factory DebridResult.fromJson(Map<String, Object?> json) => DebridResult(
        url: (json['url'] as String?) ?? '',
        filename: json['filename'] as String?,
        filesize: (json['filesize'] as num?)?.toInt(),
      );
}
