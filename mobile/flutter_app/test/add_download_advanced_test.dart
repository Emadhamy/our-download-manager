// Tests for the add-download sheet's advanced options:
//  * per-download speed limit (incl. explicit "unlimited")
//  * optional checksum (algorithm chips + pasted `algo:hex`)
//  * optional debrid resolution (link + filename from the service)
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:odm_app/bridge/dto.dart';
import 'package:odm_app/data/debrid.dart';
import 'package:odm_app/data/downloads_controller.dart';
import 'package:odm_app/screens/add_download_sheet.dart';
import 'package:odm_app/theme/theme.dart';

class _BridgeErr {
  const _BridgeErr(this.message);
  final String message;
}

class _FakeController extends DownloadsController {
  _FakeController({this.debridResult, this.debridError});

  final DebridResult? debridResult;
  final Object? debridError;

  final List<Map<String, Object?>> starts = <Map<String, Object?>>[];
  final List<String> debridCalls = <String>[];

  @override
  List<int> get connectionPresets => const <int>[4, 8, 16, 32];

  @override
  List<String> get categories => const <String>['general', 'video'];

  @override
  Future<BridgeProbeInfo> probeUrl(String url) async => const BridgeProbeInfo(
        protocol: 'HTTP/1.1',
        sizeBytes: null,
        supportsRanges: true,
        contentType: 'application/zip',
        supportsHttp3: false,
      );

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
    starts.add(<String, Object?>{
      'url': url,
      'filename': filename,
      'connections': connections,
      'category': category,
      'speedLimitBps': speedLimitBps,
      'checksum': checksum,
    });
    return 'id-1';
  }

  @override
  Future<DebridResult> resolveDebrid({
    required String service,
    required String apiKey,
    required String url,
  }) async {
    debridCalls.add('$service|$apiKey|$url');
    if (debridError != null) throw debridError!;
    return debridResult ??
        const DebridResult(
          url: 'https://cdn.example.com/direct.zip',
          filename: 'direct.zip',
        );
  }
}

Future<void> _openSheet(WidgetTester tester, DownloadsController controller) async {
  await tester.pumpWidget(MaterialApp(
    theme: OdmTheme.dark,
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: GestureDetector(
            onTap: () => AddDownloadSheet.show(context, controller),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('advanced options pass speed limit and checksum to start',
      (tester) async {
    final controller = _FakeController();
    addTearDown(controller.dispose);
    await _openSheet(tester, controller);

    // Advanced options are collapsed by default.
    expect(find.text('حد السرعة'), findsNothing);
    await _tapVisible(tester, find.byKey(const ValueKey('adv-toggle')));
    expect(find.text('حد السرعة'), findsOneWidget);

    await tester.enterText(
      find.byType(TextField).first,
      'https://example.com/files/archive.zip',
    );
    await tester.pump(const Duration(milliseconds: 700));

    // Explicit «بدون حد» overrides any default speed cap with 0.
    await _tapVisible(tester, find.text('بدون حد'));

    // Invalid checksum: refuses to start and shows the expected length.
    await tester.enterText(
      find.byKey(const ValueKey('adv-checksum')),
      'xyz',
    );
    await _tapVisible(tester, find.text('نزّل الآن'));
    expect(controller.starts, isEmpty);
    expect(
      find.text('بصمة SHA-256 لازم تكون 64 حرف hex'),
      findsOneWidget,
    );

    // Pasting `md5:<32 hex>` switches the algorithm automatically.
    const md5 = '0123456789abcdef0123456789abcdef';
    await tester.enterText(
      find.byKey(const ValueKey('adv-checksum')),
      'md5:$md5',
    );
    await tester.pump();
    await _tapVisible(tester, find.text('نزّل الآن'));

    expect(controller.starts, hasLength(1));
    final started = controller.starts.single;
    expect(started['url'], 'https://example.com/files/archive.zip');
    expect(started['speedLimitBps'], 0);
    expect(started['checksum'], 'md5:$md5');
    // The algorithm chip followed the pasted prefix.
    expect(find.byKey(const ValueKey('adv-checksum')), findsNothing);
  });

  testWidgets('debrid resolves the link and passes its filename',
      (tester) async {
    final controller = _FakeController(
      debridResult: const DebridResult(
        url: 'https://cdn.example.com/direct.zip',
        filename: 'direct.zip',
      ),
    );
    addTearDown(controller.dispose);
    await _openSheet(tester, controller);

    await tester.enterText(
      find.byType(TextField).first,
      'https://rapidgator.net/file/abc/setup.zip',
    );
    await tester.pump(const Duration(milliseconds: 700));
    await _tapVisible(tester, find.byKey(const ValueKey('adv-toggle')));

    // Turn on the debrid switch (the second switch: organize, then debrid).
    await _tapVisible(tester, find.byType(Switch).last);
    expect(find.text('مفتاح API'), findsOneWidget);

    // Empty key → refused with a clear message.
    await _tapVisible(tester, find.text('نزّل الآن'));
    expect(controller.debridCalls, isEmpty);
    expect(controller.starts, isEmpty);

    await _tapVisible(tester, find.text('TorBox'));
    await tester.enterText(
      find.byKey(const ValueKey('adv-debrid-key')),
      'secret-key',
    );
    await tester.pump();
    await _tapVisible(tester, find.text('نزّل الآن'));

    expect(controller.debridCalls, hasLength(1));
    expect(
      controller.debridCalls.single,
      'torbox|secret-key|https://rapidgator.net/file/abc/setup.zip',
    );
    expect(controller.starts, hasLength(1));
    expect(controller.starts.single['url'], 'https://cdn.example.com/direct.zip');
    expect(controller.starts.single['filename'], 'direct.zip');
    // Debrid without explicit checksum/speed keeps them unset (defaults).
    expect(controller.starts.single['checksum'], isNull);
    expect(controller.starts.single['speedLimitBps'], isNull);
  });

  testWidgets('debrid failure surfaces the error and never starts',
      (tester) async {
    final controller = _FakeController(
      debridError: const _BridgeErr('bad API key'),
    );
    addTearDown(controller.dispose);
    await _openSheet(tester, controller);

    await tester.enterText(
      find.byType(TextField).first,
      'https://rapidgator.net/file/abc/setup.zip',
    );
    await tester.pump(const Duration(milliseconds: 700));
    await _tapVisible(tester, find.byKey(const ValueKey('adv-toggle')));
    await _tapVisible(tester, find.byType(Switch).last);
    await tester.enterText(
      find.byKey(const ValueKey('adv-debrid-key')),
      'wrong',
    );
    await tester.pump();
    await _tapVisible(tester, find.text('نزّل الآن'));

    expect(controller.starts, isEmpty);
    expect(find.textContaining('فشل الديبريد: bad API key'), findsOneWidget);
    // The sheet stays open so the user can fix the key and retry.
    expect(find.byKey(const ValueKey('adv-debrid-key')), findsOneWidget);
  });
}
