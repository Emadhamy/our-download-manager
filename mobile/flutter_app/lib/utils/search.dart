// Forgiving search helpers for the downloads list.
//
// * Latin matching is case-insensitive (`BETA` == `beta`).
// * Arabic matching ignores diacritics/tatweel and unifies alef/teh marbuta/
//   alef maksura variants so `احمد` finds `أَحْمَد`.
// * The query is split on whitespace and every token must appear somewhere in
//   the searchable text, so `mister do` finds `MisterDownloadManager.apk`.

/// Lowercase + strip Arabic diacritics/tatweel + unify common letter shapes.
String normalizeSearchText(String input) {
  var s = input.toLowerCase();
  // Harakat (fatha/damma/kasra/shadda/sukun…), superscript alef, tatweel.
  s = s.replaceAll(RegExp('[\u064B-\u065F\u0670\u0640]'), '');
  s = s
      .replaceAll(RegExp('[أإآٱ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي')
      .replaceAll('ؤ', 'و')
      .replaceAll('ئ', 'ي');
  return s;
}

/// True when every whitespace-separated token of [query] occurs in at least
/// one of [fields] (after [normalizeSearchText]). An empty query matches all.
bool matchesSearch(List<String> fields, String query) {
  final tokens = query
      .trim()
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .map(normalizeSearchText)
      .toList();
  if (tokens.isEmpty) return true;
  final haystack = fields.map(normalizeSearchText).join('\n');
  return tokens.every(haystack.contains);
}

/// Removes the engine's duplicate suffix (` (1)`) from a displayed file name.
String stripCopySuffix(String fileName) {
  return fileName.replaceFirst(RegExp(r' \(\d+\)(?=\.[^/]+$|$)'), '');
}
