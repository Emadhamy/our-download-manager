// Tests for Android share-sheet support: URL extraction from shared text,
// the multi-link glass sheet and the DownloadsScreen wiring (single link →
// prefilled add sheet, several links → batch glass sheet).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:odm_app/bridge/dto.dart';
import 'package:odm_app/data/downloads_controller.dart';
import 'package:odm_app/data/share_intents.dart';
import 'package:odm_app/screens/add_download_sheet.dart';
import 'package:odm_app/screens/downloads_screen.dart';
import 'package:odm_app/screens/shared_links_sheet.dart';
import 'package:odm_app/theme/theme.dart';
import 'package:odm_app/utils/url.dart';

class _FakeShareController extends DownloadsController {
  final List<String> started = <String>[];
  final List<int?> startedConnections = <int?>[];

  @override
  List<int> get connectionPresets => const <int>[4, 8, 16, 32];

  @override
  Future<String> start({
    required String url,
    String filename = '',
    int? connections,
    String category = 'general',
    String priority = 'normal',
    bool? organize,
    int? speedLimitBps,
    String? checksum,
  }) async {
    started.add(url);
    startedConnections.add(connections);
    return 'id-${started.length}';
  }

  @override
  Future<BridgeProbeInfo> probeUrl(String url) async {
    throw StateError('offline in tests');
  }
}

void main() {
  group('extractUrlsFromText', () {
    test('pulls links out of Arabic text and strips trailing punctuation', () {
      final urls = extractUrlsFromText(
        'شوف الفيديو ده https://example.com/watch?v=abc123. '
        'وكمان (http://files.example.com/a.zip) رهيب!',
      );
      expect(urls, <String>[
        'https://example.com/watch?v=abc123',
        'http://files.example.com/a.zip',
      ]);
    });

    test('deduplicates, keeps order and accepts ftp + uppercase scheme', () {
      final urls = extractUrlsFromText(
        'HTTPS://example.com/one.zip\n'
        'ftp://example.com/two.bin\n'
        'https://example.com/one.zip',
      );
      expect(urls, <String>[
        'https://example.com/one.zip',
        'ftp://example.com/two.bin',
      ]);
    });

    test('returns nothing for plain text without a link', () {
      expect(extractUrlsFromText('نص عادي بدون روابط'), isEmpty);
      expect(extractUrlsFromText(''), isEmpty);
    });

    test('trailing Arabic comma / ellipsis are removed', () {
      expect(
        extractUrlsFromText('الرابط https://example.com/file.mp4، تمام'),
        <String>['https://example.com/file.mp4'],
      );
    });
  });

  group('fileNameFromUrl', () {
    test('uses the last path segment when present', () {
      expect(fileNameFromUrl('https://example.com/a/b/report.pdf?dl=1'), 'report.pdf');
    });
    test('falls back to the host for a bare site link', () {
      expect(fileNameFromUrl('https://example.com/'), 'example.com');
    });
  });

  testWidgets('multi-link glass sheet lists links and downloads all', (tester) async {
    final controller = _FakeShareController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: Scaffold(
        body: SharedLinksSheet(
          controller: controller,
          urls: const <String>[
            'https://example.com/one.zip',
            'https://example.com/two.iso',
          ],
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('روابط تمت مشاركتها'), findsOneWidget);
    expect(find.text('one.zip'), findsOneWidget);
    expect(find.text('two.iso'), findsOneWidget);

    // Remove the second link, then start whatever remains.
    final removeButtons = find.byTooltip('إزالة الرابط');
    expect(removeButtons, findsNWidgets(2));
    await tester.tap(removeButtons.last);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('two.iso'), findsNothing);
    expect(find.text('نزّل الكل (1)'), findsOneWidget);

    await tester.tap(find.text('نزّل الكل (1)'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(controller.started, <String>['https://example.com/one.zip']);
    expect(controller.startedConnections.single, isIn(<int>[4, 8, 16, 32]));
    expect(tester.takeException(), isNull);
  });

  testWidgets('single shared link opens the prefilled add sheet', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var pending = <String>['شوف https://example.com/shared-file.zip'];
    messenger.setMockMethodCallHandler(ShareIntents.channel, (call) async {
      if (call.method == 'getPendingShares') {
        final out = pending;
        pending = <String>[];
        return out;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(ShareIntents.channel, null),
    );

    final controller = _FakeShareController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: TickerMode(
        enabled: false,
        child: DownloadsScreen(
          controller: controller,
          onToggleTheme: () {},
          isDark: true,
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(AddDownloadSheet), findsOneWidget);
    expect(find.text('https://example.com/shared-file.zip'), findsOneWidget);
    expect(find.text('رابط تمت مشاركته من تطبيق آخر'), findsOneWidget);
    expect(controller.started, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('multiple shared links open the batch glass sheet', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var pending = <String>[
      'https://example.com/one.zip https://example.com/two.iso',
    ];
    messenger.setMockMethodCallHandler(ShareIntents.channel, (call) async {
      if (call.method == 'getPendingShares') {
        final out = pending;
        pending = <String>[];
        return out;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(ShareIntents.channel, null),
    );

    final controller = _FakeShareController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: TickerMode(
        enabled: false,
        child: DownloadsScreen(
          controller: controller,
          onToggleTheme: () {},
          isDark: true,
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(SharedLinksSheet), findsOneWidget);
    expect(find.text('one.zip'), findsOneWidget);
    expect(find.text('two.iso'), findsOneWidget);

    await tester.tap(find.text('نزّل الكل (2)'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.started, <String>[
      'https://example.com/one.zip',
      'https://example.com/two.iso',
    ]);
    expect(tester.takeException(), isNull);
  });
}
