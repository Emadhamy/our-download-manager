// Error-message helpers for the bridge/engine boundary.
//
// Flutter Rust Bridge surfaces a Rust `BridgeError` as a Dart object with a
// `message` field, but its default `toString()` is the useless
// "Instance of 'BridgeError'". Always unwrap `.message` before showing an
// error to the user or logging it.

/// Extract a human-readable message from a bridge/engine error.
String describeError(Object error) {
  try {
    final dynamic dynamicError = error;
    final Object? message = dynamicError.message;
    if (message is String && message.isNotEmpty) return message;
  } catch (_) {
    // Not a BridgeError-like object — fall through to toString().
  }
  return '$error';
}
