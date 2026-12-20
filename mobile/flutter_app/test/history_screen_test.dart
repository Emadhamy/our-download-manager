// Widget tests for the history + recommendations screen.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:odm_app/bridge/dto.dart';
import 'package:odm_app/data/downloads_controller.dart';
import 'package:odm_app/data/history_api.dart';
import 'package:odm_app/screens/history_screen.dart';
import 'package:odm_app/theme/theme.dart';

class _FakeHistoryApi extends HistoryApi {
  _FakeHistoryApi({this.entries = const <HistoryEntry>[], this.recs = const <SmartRecommendation>[]});

  final List<HistoryEntry> entries;
  final List<SmartRecommendation> recs;

  @override
  Future<List<HistoryEntry>> history({int? limit}) async => entries;

  @override
  Future<List<SmartRecommendation>> recommendations() async => recs;
}

class _NoopController extends DownloadsController {
  @override
  List<BridgeDownload> get downloads => const <BridgeDownload>[];
}

void main() {
  final entry = HistoryEntry(
    id: 'h1',
    downloadId: 'd1',
    urlHost: 'example.com',
    fileExtension: 'apk',
    fileSize: 46 * 1024 * 1024,
    category: 'programs',
    downloadedAt: DateTime.parse('2026-12-18T10:30:00Z').toLocal(),
    durationSecs: 125,
    avgSpeedBps: 380 * 1024,
  );
  final rec = SmartRecommendation(
    id: 'r1',
    suggestedUrl: 'https://example.com',
    reason: 'بتحمّل من example.com بشكل متكرر',
    confidence: 0.8,
  );

  testWidgets('history lists completed downloads with metadata', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: HistoryScreen(
        controller: _NoopController(),
        api: _FakeHistoryApi(entries: <HistoryEntry>[entry]),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('السجل · 1'), findsOneWidget);
    expect(find.text('example.com'), findsOneWidget);
    expect(find.textContaining('46.0 MB'), findsOneWidget);
    expect(find.textContaining('2 دقيقة'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('recommendations tab shows confidence and reason', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: HistoryScreen(
        controller: _NoopController(),
        api: _FakeHistoryApi(recs: <SmartRecommendation>[rec]),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('التوصيات · 1'), findsOneWidget);
    await tester.tap(find.text('التوصيات · 1'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('توصية من سجلك'), findsOneWidget);
    expect(find.text('80%'), findsOneWidget);
    expect(find.textContaining('example.com'), findsOneWidget);
    expect(find.text('ابدأ تحميل من هنا'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty states are friendly', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: HistoryScreen(controller: _NoopController(), api: _FakeHistoryApi()),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('السجل فاضي'), findsOneWidget);
    await tester.tap(find.text('التوصيات · 0'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('مفيش توصيات لسه'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}