// Platform capability checks used to switch between the phone layout and the
// desktop shell.
//
// We intentionally use `defaultTargetPlatform` (not `dart:io` `Platform`) so
// widget tests can exercise the desktop layout with
// `debugDefaultTargetPlatformOverride`, and so the Android/iOS builds never
// import desktop-only plugins.

import 'package:flutter/foundation.dart';

bool get isDesktopPlatform =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS);

bool get isMacOsPlatform =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

bool get isWindowsPlatform =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
