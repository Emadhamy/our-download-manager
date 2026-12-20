// Opens a downloaded file with the system's default app for its type.
//
// Android: the native `odm.app/files` channel hands out a FileProvider
// `content://` URI (file:// URIs are forbidden since Android 7) and shows the
// system "open with" chooser.
// Desktop: `xdg-open` / `open` / `start`.

import 'dart:io' show Platform, Process;

import 'package:flutter/services.dart';

class OdmFileOpener {
  OdmFileOpener._();

  static const MethodChannel _channel = MethodChannel('odm.app/files');

  /// Reveals [directory] in the system file manager.
  static Future<bool> openFolder(String directory) async {
    if (Platform.isAndroid) {
      final ok = await _channel.invokeMethod<bool>('openFolder', <String, Object>{
        'path': directory,
      });
      return ok ?? false;
    }
    try {
      if (Platform.isLinux) {
        final result = await Process.run('xdg-open', <String>[directory]);
        return result.exitCode == 0;
      }
      if (Platform.isMacOS) {
        final result = await Process.run('open', <String>[directory]);
        return result.exitCode == 0;
      }
      if (Platform.isWindows) {
        final result = await Process.run('explorer', <String>[directory]);
        return result.exitCode == 0;
      }
    } catch (_) {
      // Reported as `false` — the card shows an Arabic error message.
    }
    return false;
  }

  /// Returns true when an app was started for [path].
  static Future<bool> openFile(String path) async {
    if (Platform.isAndroid) {
      final ok = await _channel.invokeMethod<bool>('openFile', <String, Object>{
        'path': path,
      });
      return ok ?? false;
    }
    try {
      if (Platform.isLinux) {
        final result = await Process.run('xdg-open', <String>[path]);
        return result.exitCode == 0;
      }
      if (Platform.isMacOS) {
        final result = await Process.run('open', <String>[path]);
        return result.exitCode == 0;
      }
      if (Platform.isWindows) {
        final result = await Process.run('cmd', <String>['/c', 'start', '', path]);
        return result.exitCode == 0;
      }
    } catch (_) {
      // Reported as `false` — the card shows an Arabic error message.
    }
    return false;
  }
}
