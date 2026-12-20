// Keeps downloads alive while ODM is in the background (Android foreground
// service + partial wake lock).
//
// Every active transfer registers an owner id; the native foreground service
// starts while at least one owner is present and stops when the last one
// finishes. Having a foreground service keeps the process unfrozen and stops
// Android's phantom-process killer from killing yt-dlp / ffmpeg while the
// user is in another app.

import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import 'app_settings.dart';

class BackgroundKeepAlive {
  BackgroundKeepAlive._();

  static const MethodChannel _channel = MethodChannel('odm.app/background');
  static final Set<String> _owners = <String>{};

  /// Register or unregister [owner] (e.g. `bridge`, `video:<task id>`).
  static Future<void> setOwner(String owner, bool active) async {
    final wasActive = _owners.isNotEmpty;
    if (active) {
      _owners.add(owner);
    } else {
      _owners.remove(owner);
    }
    // Only talk to Android when the overall active state flips, so polling
    // in the background never re-starts the service from a background thread.
    if (_owners.isNotEmpty == wasActive) return;
    if (!Platform.isAndroid) return;
    final english = AppSettings.instance.config.language == 'en';
    final label = english
        ? 'Downloading in the background…'
        : 'جاري التحميل في الخلفية…';
    try {
      await _channel.invokeMethod<void>('setActive', <String, Object?>{
        'active': _owners.isNotEmpty,
        'label': label,
      });
    } on PlatformException catch (_) {
      // The notification/service is a best-effort enhancement — downloads
      // still work in the foreground if the platform refuses it.
    } catch (_) {}
  }
}
