// Android share-sheet bridge: links/text shared from any browser or app into
// ODM. This is Android's replacement for the desktop floating pill.
//
// Native side (MainActivity): ACTION_SEND / ACTION_SEND_MULTIPLE (text/plain)
// texts are queued natively; the Dart side drains them through the
// `odm.app/share` channel on startup and whenever the native side pings that
// new text arrived. On platforms without the channel (desktop/tests) every
// call degrades to "nothing shared".

import 'dart:async';

import 'package:flutter/services.dart';

class ShareIntents {
  ShareIntents._();

  static const MethodChannel channel = MethodChannel('odm.app/share');
  static final StreamController<List<String>> _controller =
      StreamController<List<String>>.broadcast();
  static bool _wired = false;
  static bool _draining = false;

  /// Shared texts (links etc.) as they arrive while the app is running.
  static Stream<List<String>> get stream {
    _ensureWired();
    return _controller.stream;
  }

  static void _ensureWired() {
    if (_wired) return;
    _wired = true;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'onShareAvailable') {
        await drain();
      }
      return null;
    });
  }

  /// Take (and clear) any texts waiting on the native side.
  static Future<List<String>> takePending() async {
    _ensureWired();
    try {
      final list =
          await channel.invokeMethod<List<Object?>>('getPendingShares');
      if (list == null || list.isEmpty) return const <String>[];
      return list.map((e) => '$e').toList(growable: false);
    } on MissingPluginException {
      return const <String>[];
    } catch (_) {
      return const <String>[];
    }
  }

  /// Drain pending shared texts and broadcast them to listeners. Safe to call
  /// on startup (before any UI subscribes) and from the native ping.
  static Future<void> drain() async {
    if (_draining) return;
    _draining = true;
    try {
      final texts = await takePending();
      if (texts.isNotEmpty) _controller.add(texts);
    } finally {
      _draining = false;
    }
  }
}
