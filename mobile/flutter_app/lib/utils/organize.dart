// Automatic folder organization: downloads are sorted into sub-folders of the
// chosen download directory by their type (Programs / Video / Audio / …).
//
// Only the folder *under* the user's chosen base directory changes — the base
// itself still honors Download/ODM or whatever folder the user picked.

const Map<String, String> _folderByCategory = <String, String>{
  'programs': 'Programs',
  'video': 'Video',
  'music': 'Audio',
  'compressed': 'Archives',
  'documents': 'Documents',
  'torrents': 'Torrents',
};

const Set<String> _programs = <String>{
  'apk', 'xapk', 'apks', 'exe', 'msi', 'msix', 'dmg', 'pkg', 'deb', 'rpm',
  'appimage', 'ipa', 'bat', 'cmd', 'sh',
};
const Set<String> _video = <String>{
  'mp4', 'mkv', 'avi', 'mov', 'webm', 'flv', 'wmv', 'm4v', 'ts', '3gp',
  'mpg', 'mpeg', 'ogv',
};
const Set<String> _audio = <String>{
  'mp3', 'm4a', 'aac', 'flac', 'wav', 'ogg', 'opus', 'wma', 'amr', 'mid',
  'midi',
};
const Set<String> _archives = <String>{
  'zip', 'rar', '7z', 'tar', 'gz', 'bz2', 'xz', 'tgz', 'zst', 'iso', 'cab',
};
const Set<String> _documents = <String>{
  'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt', 'rtf', 'csv',
  'epub', 'mobi', 'odt', 'ods', 'md',
};
const Set<String> _images = <String>{
  'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'svg', 'heic', 'heif', 'tif',
  'tiff', 'ico',
};

String _extensionOf(String fileName) {
  final name = fileName.split('/').last.split('\\').last;
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

/// Best category (one of the engine's category ids) for a file name.
String detectCategoryForFile(String fileName) {
  final ext = _extensionOf(fileName);
  if (_programs.contains(ext)) return 'programs';
  if (_video.contains(ext)) return 'video';
  if (_audio.contains(ext)) return 'music';
  if (_archives.contains(ext)) return 'compressed';
  if (_documents.contains(ext)) return 'documents';
  return 'general';
}

/// Sub-folder name used for [category]. Images (which map to the `general`
/// engine category) still get their own `Images` folder.
String folderForCategory(String category, String fileName) {
  final mapped = _folderByCategory[category];
  if (mapped != null) return mapped;
  if (_images.contains(_extensionOf(fileName))) return 'Images';
  return 'Other';
}
