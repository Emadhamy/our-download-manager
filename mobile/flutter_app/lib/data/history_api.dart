// Read-only data access for the history + recommendations screen.
//
// The engine records one `download_history` row whenever a download completes
// (even after an app restart), and derives local "smart recommendations" from
// repeated hosts / file types. The bridge returns JSON; this file decodes it
// into small immutable Dart models so the screen stays widget-testable with a
// fake API.

import 'dart:convert';

import '../bridge/api.dart';
import '../utils/errors.dart';

class HistoryEntry {
  const HistoryEntry({
    required this.id,
    required this.downloadId,
    required this.urlHost,
    required this.fileExtension,
    required this.fileSize,
    required this.category,
    required this.downloadedAt,
    required this.durationSecs,
    required this.avgSpeedBps,
  });

  final String id;
  final String downloadId;
  final String urlHost;
  final String fileExtension;
  final int fileSize;
  final String category;
  final DateTime downloadedAt;
  final int? durationSecs;
  final double? avgSpeedBps;

  factory HistoryEntry.fromJson(Map<String, dynamic> json) {
    return HistoryEntry(
      id: json['id'] as String? ?? '',
      downloadId: json['download_id'] as String? ?? '',
      urlHost: json['url_host'] as String? ?? '',
      fileExtension: json['file_extension'] as String? ?? '',
      fileSize: (json['file_size'] as num?)?.toInt() ?? 0,
      category: json['category'] as String? ?? 'general',
      downloadedAt: DateTime.tryParse(json['downloaded_at'] as String? ?? '')?.toLocal() ??
          DateTime.now(),
      durationSecs: (json['duration_secs'] as num?)?.toInt(),
      avgSpeedBps: (json['avg_speed_bps'] as num?)?.toDouble(),
    );
  }
}

class SmartRecommendation {
  const SmartRecommendation({
    required this.id,
    required this.suggestedUrl,
    required this.reason,
    required this.confidence,
  });

  final String id;
  final String suggestedUrl;
  final String reason;
  final double confidence;

  factory SmartRecommendation.fromJson(Map<String, dynamic> json) {
    return SmartRecommendation(
      id: json['id'] as String? ?? '',
      suggestedUrl: json['suggested_url'] as String? ?? '',
      reason: json['reason'] as String? ?? '',
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0,
    );
  }
}

/// Thin seam so the screen can be widget-tested with a fake implementation.
class HistoryApi {
  const HistoryApi();

  Future<List<HistoryEntry>> history({int? limit}) async {
    try {
      final raw = await bridgeHistoryJson(limit: limit);
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => HistoryEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw Exception(describeError(e));
    }
  }

  Future<List<SmartRecommendation>> recommendations() async {
    try {
      final raw = await bridgeRecommendationsJson();
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => SmartRecommendation.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw Exception(describeError(e));
    }
  }
}