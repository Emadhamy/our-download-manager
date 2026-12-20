// The app's live settings, persisted by the engine in its config file
// (`config.toml`, or the app-private path passed to `bridgeInit` on Android).
//
// `AppSettings` is a singleton `ChangeNotifier`: the app shell listens to it
// for theme/language, the settings screen writes patches through it, and the
// downloads controller reads defaults (connections, organize, sounds…) from it.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../bridge/api.dart';

/// Thin seam over the bridge config calls so widget tests can inject a fake.
class SettingsApi {
  const SettingsApi();

  Future<String> read() => bridgeConfigJson();

  Future<String> update(Map<String, Object?> patch) =>
      bridgeUpdateConfig(patchJson: jsonEncode(patch));

  /// Fetch a page through [url] (e.g. `http://127.0.0.1:8080`); throws when
  /// the proxy is unreachable so the UI can refuse to save a dead proxy.
  Future<String> testProxy(String url) => bridgeTestProxy(url: url);
}

/// Typed view of the engine's `AppConfig` (JSON keys match the Rust struct).
class AppConfigModel {
  const AppConfigModel({
    required this.theme,
    required this.language,
    required this.organizeByCategory,
    required this.confirmBeforeDelete,
    required this.clipboardCapture,
    required this.crashReports,
    required this.startOnBoot,
    required this.notificationSounds,
    required this.autoExtractArchives,
    required this.proxyUrl,
    required this.excludedSites,
    required this.defaultMaxConnections,
    required this.defaultSpeedLimitBps,
    required this.enableHttp2,
    required this.enableHttp3,
    required this.maxConcurrentDownloads,
    required this.saveIntervalSecs,
    required this.accentColor,
    required this.numberFormat,
    required this.wallpaper,
    required this.wallpaperPath,
    required this.videoQuality,
    required this.videoAudioFormat,
    required this.videoSubtitles,
    required this.videoPlaylist,
  });

  factory AppConfigModel.fromJson(Map<String, Object?> json) {
    final speed = json['default_speed_limit'];
    return AppConfigModel(
      theme: json['theme'] as String? ?? 'dark',
      language: json['language'] as String? ?? 'ar',
      organizeByCategory: json['organize_by_category'] as bool? ?? true,
      confirmBeforeDelete: json['confirm_before_delete'] as bool? ?? true,
      clipboardCapture: json['clipboard_capture'] as bool? ?? false,
      crashReports: json['crash_reports'] as bool? ?? false,
      startOnBoot: json['start_on_boot'] as bool? ?? false,
      notificationSounds: json['notification_sounds'] as bool? ?? false,
      autoExtractArchives: json['auto_extract_archives'] as bool? ?? false,
      proxyUrl: json['proxy_url'] as String?,
      excludedSites: (json['excluded_sites'] as List<Object?>? ?? const <Object?>[])
          .map((e) => e.toString())
          .toList(),
      defaultMaxConnections: (json['default_max_connections'] as num?)?.toInt() ?? 8,
      defaultSpeedLimitBps: speed is num ? speed.toInt() : null,
      enableHttp2: json['enable_http2'] as bool? ?? true,
      enableHttp3: json['enable_http3'] as bool? ?? true,
      maxConcurrentDownloads:
          (json['max_concurrent_downloads'] as num?)?.toInt() ?? 5,
      saveIntervalSecs: (json['save_interval_secs'] as num?)?.toInt() ?? 30,
      accentColor: json['accent_color'] as String? ?? 'blue',
      numberFormat: json['number_format'] as String? ?? 'western',
      wallpaper: json['wallpaper'] as String? ?? 'aurora',
      wallpaperPath: json['wallpaper_path'] as String?,
      videoQuality: json['video_quality'] as String? ?? 'best',
      videoAudioFormat: json['video_audio_format'] as String? ?? 'mp3',
      videoSubtitles: json['video_subtitles'] as bool? ?? false,
      videoPlaylist: json['video_playlist'] as bool? ?? false,
    );
  }

  /// Used before the first load completes (or when the bridge is unavailable).
  factory AppConfigModel.defaults() => AppConfigModel.fromJson(const <String, Object?>{});

  final String theme;
  final String language;
  final bool organizeByCategory;
  final bool confirmBeforeDelete;
  final bool clipboardCapture;
  final bool crashReports;
  final bool startOnBoot;
  final bool notificationSounds;
  final bool autoExtractArchives;
  final String? proxyUrl;
  final List<String> excludedSites;
  final int defaultMaxConnections;
  final int? defaultSpeedLimitBps;
  final bool enableHttp2;
  final bool enableHttp3;
  final int maxConcurrentDownloads;
  final int saveIntervalSecs;
  final String accentColor;
  final String numberFormat;
  final String wallpaper;
  final String? wallpaperPath;
  final String videoQuality;
  final String videoAudioFormat;
  final bool videoSubtitles;
  final bool videoPlaylist;

  AppConfigModel copyWith({String? theme, String? language}) => AppConfigModel.fromJson(<String, Object?>{
        'theme': theme ?? this.theme,
        'language': language ?? this.language,
        'organize_by_category': organizeByCategory,
        'confirm_before_delete': confirmBeforeDelete,
        'clipboard_capture': clipboardCapture,
        'crash_reports': crashReports,
        'start_on_boot': startOnBoot,
        'notification_sounds': notificationSounds,
        'auto_extract_archives': autoExtractArchives,
        'proxy_url': proxyUrl,
        'excluded_sites': excludedSites,
        'default_max_connections': defaultMaxConnections,
        'default_speed_limit': defaultSpeedLimitBps,
        'enable_http2': enableHttp2,
        'enable_http3': enableHttp3,
        'max_concurrent_downloads': maxConcurrentDownloads,
        'save_interval_secs': saveIntervalSecs,
        'accent_color': accentColor,
        'number_format': numberFormat,
        'wallpaper': wallpaper,
        'wallpaper_path': wallpaperPath,
        'video_quality': videoQuality,
        'video_audio_format': videoAudioFormat,
        'video_subtitles': videoSubtitles,
        'video_playlist': videoPlaylist,
      });
}

class AppSettings extends ChangeNotifier {
  AppSettings._(this._api);

  /// Test seam: an isolated instance backed by a fake API.
  AppSettings.forTest(SettingsApi api) : _api = api;

  static final AppSettings instance = AppSettings._(const SettingsApi());

  final SettingsApi _api;
  AppConfigModel _config = AppConfigModel.defaults();
  bool _loaded = false;
  String? _loadError;

  AppConfigModel get config => _config;
  bool get isLoaded => _loaded;
  String? get loadError => _loadError;

  /// Read the persisted config once at startup. Never throws: without the
  /// bridge the app still runs with sane defaults.
  Future<void> load() async {
    try {
      _config = AppConfigModel.fromJson(
        jsonDecode(await _api.read()) as Map<String, Object?>,
      );
      _loadError = null;
    } catch (e) {
      _loadError = e.toString();
    }
    _loaded = true;
    notifyListeners();
  }

  /// Test a proxy URL through the engine (see [SettingsApi.testProxy]).
  Future<String> testProxy(String url) => _api.testProxy(url);

  /// Apply [patch] (e.g. `{'theme': 'light'}`), persist it and notify.
  Future<void> update(Map<String, Object?> patch) async {
    final next = await _api.update(patch);
    _config = AppConfigModel.fromJson(jsonDecode(next) as Map<String, Object?>);
    notifyListeners();
  }
}