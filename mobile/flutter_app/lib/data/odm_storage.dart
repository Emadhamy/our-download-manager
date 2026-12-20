// Resolves where downloads are saved and lets the user change it.
//
// Android: the public `Download/ODM` folder (visible in Files / Downloads),
// via the native `odm.app/storage` channel. Writing there needs the "All files
// access" grant; until it is granted the app keeps working by saving into its
// own app-specific folder. The user can pick any other folder with the system
// folder picker (SAF).
//
// Desktop: `~/Downloads/ODM` by default; a custom folder is persisted in
// `~/.odm/download_dir`.
//
// `path_provider` is deliberately not used (offline toolchain).

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Immutable snapshot of the storage situation.
class OdmStorageInfo {
  const OdmStorageInfo({
    required this.downloadDir,
    required this.defaultDir,
    required this.hasAccess,
    required this.usingFallback,
    required this.isCustom,
  });

  /// Directory downloads are written to right now.
  final String downloadDir;

  /// The built-in default (`Download/ODM`).
  final String defaultDir;

  /// True when the app may write to shared storage.
  final bool hasAccess;

  /// True when [downloadDir] is the app-private fallback (no grant yet).
  final bool usingFallback;

  /// True when the user chose a folder different from the default.
  final bool isCustom;

  /// `Download/ODM` instead of `/storage/emulated/0/Download/ODM`.
  String get displayPath => shortenPath(downloadDir);

  String get defaultDisplayPath => shortenPath(defaultDir);
}

/// `/storage/emulated/0/Download/ODM` → `Download/ODM`;
/// `/data/user/0/<pkg>/files/ODM` → `مجلد التطبيق/ODM` (Android),
/// `$HOME/Downloads/ODM` → `~/Downloads/ODM` (desktop).
String shortenPath(String path, [String appFolderLabel = 'مجلد التطبيق']) {
  var p = path;
  final idx = p.indexOf('/Android/data/');
  if (idx >= 0) {
    // /storage/emulated/0/Android/data/<pkg>/files/ODM → مجلد التطبيق/ODM
    final tail = p.substring(idx + 1).split('/');
    final rest = tail.length > 4 ? tail.sublist(4).join('/') : '';
    return rest.isEmpty ? appFolderLabel : '$appFolderLabel/$rest';
  }
  const shared = '/storage/emulated/0/';
  if (p.startsWith(shared)) return p.substring(shared.length);
  final internal = RegExp(r'^/data/(user/\d+|data)/[^/]+/files/?').firstMatch(p);
  if (internal != null) {
    final rest = p.substring(internal.end).trim();
    return rest.isEmpty ? appFolderLabel : '$appFolderLabel/$rest';
  }
  final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
  if (home != null && home.isNotEmpty && p.startsWith(home)) {
    p = '~${p.substring(home.length)}';
  }
  return p;
}

class OdmStorage {
  OdmStorage._();

  static const MethodChannel _channel = MethodChannel('odm.app/storage');

  /// Current state; `null` until [refresh] completes. Listen to it in widgets
  /// so the folder label updates the moment the user changes it.
  static final ValueNotifier<OdmStorageInfo?> info =
      ValueNotifier<OdmStorageInfo?>(null);

  static bool _listening = false;
  static Future<OdmStorageInfo>? _pending;

  static void _ensureListener() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((MethodCall call) async {
      // Sent from the activity's onResume — the user may have just granted
      // "All files access" in the system settings.
      if (call.method == 'storageAccessChanged') {
        await refresh();
      }
    });
  }

  static Future<OdmStorageInfo> refresh() {
    // Share one in-flight read (onResume can fire several times in a row).
    final inFlight = _pending;
    if (inFlight != null) return inFlight;
    final future = _read().then((next) {
      info.value = next;
      return next;
    }).whenComplete(() => _pending = null);
    _pending = future;
    return future;
  }

  static Future<OdmStorageInfo> _read() async {
    if (!Platform.isAndroid) return _desktopInfo();
    _ensureListener();
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getStorageInfo');
      if (raw != null) {
        return OdmStorageInfo(
          downloadDir: (raw['downloadDir'] as String?) ?? _desktopDefault(),
          defaultDir: (raw['defaultDir'] as String?) ?? _desktopDefault(),
          hasAccess: (raw['hasAccess'] as bool?) ?? true,
          usingFallback: (raw['usingFallback'] as bool?) ?? false,
          isCustom: (raw['isCustom'] as bool?) ?? false,
        );
      }
    } catch (_) {
      // Fall through to a safe value so the UI still works.
    }
    final dir = _desktopDefault();
    return OdmStorageInfo(
      downloadDir: dir,
      defaultDir: dir,
      hasAccess: true,
      usingFallback: false,
      isCustom: false,
    );
  }

  /// The folder downloads are written to right now.
  static Future<String> downloadBaseDir() async {
    final current = info.value;
    if (current != null) return current.downloadDir;
    return (await refresh()).downloadDir;
  }

  /// Android only: open the "All files access" system screen.
  static Future<void> requestStorageAccess() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('requestStorageAccess');
  }

  /// Android only: open the system image picker, copy the chosen picture
  /// into app storage (so no long-lived content URI grant is needed) and
  /// return its absolute path. Returns `null` when cancelled / desktop.
  static Future<String?> pickWallpaper() async {
    if (!Platform.isAndroid) return null;
    final path = await _channel.invokeMethod<String>('pickWallpaper');
    return (path == null || path.isEmpty) ? null : path;
  }

  /// Open the system folder picker. Returns the chosen absolute path, or
  /// `null` when the user cancelled (or picked a cloud folder, which cannot
  /// be used as a real download target).
  static Future<String?> pickFolder() async {
    if (!Platform.isAndroid) return null;
    try {
      final path = await _channel.invokeMethod<String>('pickFolder');
      return (path == null || path.isEmpty) ? null : path;
    } catch (e) {
      throw StorageException('تعذّر فتح منتقي المجلدات: $e');
    }
  }

  /// Persist a new download folder. Returns true on success.
  static Future<bool> setFolder(String path) async {
    final ok = await _writeFolder(path);
    if (ok) await refresh();
    return ok;
  }

  /// Back to the built-in `Download/ODM`.
  static Future<void> resetFolder() async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<bool>('resetDownloadDir');
    } else {
      final file = _desktopPrefsFile();
      if (file.existsSync()) file.deleteSync();
    }
    await refresh();
  }

  static Future<bool> _writeFolder(String path) async {
    final dir = Directory(path);
    try {
      if (!dir.existsSync()) dir.createSync(recursive: true);
    } catch (_) {
      return false;
    }
    if (!Platform.isAndroid) {
      try {
        _desktopPrefsFile().writeAsStringSync(path);
        return true;
      } catch (_) {
        return false;
      }
    }
    try {
      return await _channel.invokeMethod<bool>('setDownloadDir', {'path': path}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------------------------
  // Desktop
  // ------------------------------------------------------------------

  static String _home() =>
      Platform.environment['HOME'] ??
      Platform.environment['USERPROFILE'] ??
      Directory.systemTemp.path;

  static String _desktopDefault() {
    final sep = Platform.isWindows ? r'\' : '/';
    return <String>[_home(), 'Downloads', 'ODM'].join(sep);
  }

  static File _desktopPrefsFile() {
    final sep = Platform.isWindows ? r'\' : '/';
    return File('${_home()}${sep}.odm${sep}download_dir');
  }

  static OdmStorageInfo _desktopInfo() {
    var custom = '';
    try {
      final file = _desktopPrefsFile();
      if (file.existsSync()) custom = file.readAsStringSync().trim();
    } catch (_) {}
    final defaultDir = _desktopDefault();
    final dir = custom.isEmpty ? defaultDir : custom;
    return OdmStorageInfo(
      downloadDir: dir,
      defaultDir: defaultDir,
      hasAccess: true,
      usingFallback: false,
      isCustom: custom.isNotEmpty,
    );
  }

  /// Private directory for the SQLite database. On Android this is the
  /// internal files dir (via the native channel) — the engine's own default
  /// (`dirs::data_dir()`) is `None` on Android and would fall back to an
  /// unwritable `/`, so the app must pass an explicit path.
  static Future<String> appDataDir() async {
    if (Platform.isAndroid) {
      final native = await _channel.invokeMethod<String>('getAppDataDir');
      if (native != null && native.isNotEmpty) return native;
    }
    // Desktop / fallback: a hidden dir under the home folder.
    return '${_home()}/.odm';
  }
}

class StorageException implements Exception {
  StorageException(this.message);
  final String message;
  @override
  String toString() => message;
}
