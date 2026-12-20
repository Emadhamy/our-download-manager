// URL input tidying shared by the add-download sheet and the controller.
//
// Clipboard pastes and RTL keyboards regularly bring along invisible
// characters (bidi marks, zero-width joiners, BOM) and occasionally drop the
// `https://` prefix. Those made `Url::parse` fail with the cryptic
// "relative URL without a base". Mirrors `parse_user_url` in the Rust bridge
// (`crates/odm-bridge/src/api.rs`).

/// Invisible characters that may wrap a pasted link.
final RegExp _invisible = RegExp(
  '[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]',
  unicode: true,
);

final RegExp _whitespace = RegExp(r'\s+', unicode: true);

/// Clean up a user-entered URL.
///
/// * strips whitespace, zero-width and bidi control characters;
/// * fixes the single-slash typo `https:/host` → `https://host`;
/// * prepends `https://` when the scheme was dropped (`example.com/file.zip`).
///
/// Returns an empty string when nothing usable is left.
String normalizeUrlInput(String raw) {
  var s = raw.replaceAll(_invisible, '').replaceAll(_whitespace, '');
  if (s.isEmpty) return '';
  if (s.contains('://')) return s;
  if (s.startsWith('https:/')) return 'https://${s.substring('https:/'.length)}';
  if (s.startsWith('http:/')) return 'http://${s.substring('http:/'.length)}';
  // No scheme: accept `host.tld/...` (a dot before the first slash).
  final host = s.split(RegExp(r'[/?#]')).first;
  if (host.isNotEmpty && host.contains('.') && !host.startsWith('.')) {
    return 'https://$s';
  }
  return s;
}

/// Whether [url] (already normalised) is a usable absolute HTTP(S)/FTP URL.
bool isUsableDownloadUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https' && scheme != 'ftp' && scheme != 'ftps') {
    return false;
  }
  return uri.host.isNotEmpty;
}


final RegExp _sharedUrlPattern = RegExp(
  "(?:https?|ftps?)://[^\\s<>\"'\`]+",
  caseSensitive: false,
);

/// Pull every usable http(s)/ftp(s) link out of arbitrary shared text
/// (e.g. "شوف الفيديو ده https://example.com/a.mp4?v=1 رهيب!"), trimming
/// trailing punctuation/brackets that belong to the sentence, normalising
/// each link and dropping duplicates while keeping order.
List<String> extractUrlsFromText(String text) {
  const trailing = '.,;:!?\'")]}>»…،؛';
  final seen = <String>{};
  final out = <String>[];
  for (final match in _sharedUrlPattern.allMatches(text)) {
    var raw = match.group(0)!;
    final schemeEnd = raw.indexOf('://');
    if (schemeEnd > 0) {
      raw = '${raw.substring(0, schemeEnd).toLowerCase()}'
          '${raw.substring(schemeEnd)}';
    }
    while (raw.isNotEmpty && trailing.contains(raw[raw.length - 1])) {
      raw = raw.substring(0, raw.length - 1);
    }
    final clean = normalizeUrlInput(raw);
    if (clean.isNotEmpty && isUsableDownloadUrl(clean) && seen.add(clean)) {
      out.add(clean);
    }
  }
  return out;
}

/// A short, human-friendly name for a shared link: last decoded path segment
/// when it looks like a file, otherwise the host (or `download`).
String fileNameFromUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return 'download';
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segments.isNotEmpty) {
    final last = uri.pathSegments.last;
    if (last.isNotEmpty) return last;
  }
  return uri.host.isNotEmpty ? uri.host : 'download';
}

/// Hosts that yt-dlp handles as video/audio pages (a shared link from one of
/// these opens the video downloader instead of the plain file sheet).
const List<String> _videoSites = <String>[
  'youtube.com',
  'youtu.be',
  'tiktok.com',
  'instagram.com',
  'facebook.com',
  'fb.watch',
  'twitter.com',
  'x.com',
  'vimeo.com',
  'dailymotion.com',
  'twitch.tv',
  'soundcloud.com',
  'bandcamp.com',
  'reddit.com',
  'redd.it',
  'snapchat.com',
  'threads.net',
  'pinterest.com',
  'likee.video',
  'kwai.com',
  'streamable.com',
  'rumble.com',
  'bitchute.com',
  'odysee.com',
];

/// True when [raw] is an http(s) link on a known video/audio site.
bool isVideoSiteUrl(String raw) {
  final url = normalizeUrlInput(raw);
  final uri = Uri.tryParse(url);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return false;
  }
  var host = uri.host.toLowerCase();
  for (final prefix in const <String>['www.', 'm.', 'music.', 'mobile.']) {
    if (host.startsWith(prefix)) host = host.substring(prefix.length);
  }
  for (final site in _videoSites) {
    if (host == site || host.endsWith('.$site')) return true;
  }
  return false;
}
