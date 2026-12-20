// Widget tests for the desktop shell (Linux/Windows/macOS layout):
// sidebar navigation, keyboard shortcuts, list selection and RTL mirroring.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart'
    show LogicalKeyboardKey, SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:odm_app/bridge/dto.dart';
import 'package:odm_app/data/downloads_controller.dart';
import 'package:odm_app/data/history_api.dart';
import 'package:odm_app/desktop/desktop_shell.dart';
import 'package:odm_app/screens/add_download_sheet.dart';
import 'package:odm_app/screens/queues_screen.dart';
import 'package:odm_app/theme/theme.dart';

class _FakeController extends DownloadsController {
  _FakeController(this._items);

  final List<BridgeDownload> _items;
  final List<String> paused = <String>[];
  final List<String> resumed = <String>[];
  final List<String> cancelled = <String>[];
  int refreshCalls = 0;

  @override
  List<BridgeDownload> get downloads => _items;

  @override
  bool get isLoading => false;

  @override
  String? get error => null;

  @override
  bool get hasActive => false;

  @override
  double speedOf(String id) => 0;

  @override
  Future<void> refresh() async {
    refreshCalls++;
  }

  void _setStatus(String id, String status) {
    final i = _items.indexWhere((d) => d.id == id);
    if (i < 0) return;
    final old = _items[i];
    _items[i] = BridgeDownload(
      id: old.id,
      url: old.url,
      finalUrl: old.finalUrl,
      destination: old.destination,
      partPath: old.partPath,
      totalSize: old.totalSize,
      downloaded: old.downloaded,
      status: status,
      category: old.category,
      priority: old.priority,
      maxConnections: old.maxConnections,
      tags: old.tags,
      createdAt: old.createdAt,
      updatedAt: old.updatedAt,
      progressPercent: old.progressPercent,
      isTerminal: status == 'completed' || status == 'cancelled',
      isResumable: status != 'completed',
    );
    notifyListeners();
  }

  @override
  Future<void> pause(String id) async {
    paused.add(id);
    _setStatus(id, 'paused');
  }

  @override
  Future<void> resume(String id) async {
    resumed.add(id);
    _setStatus(id, 'downloading');
  }

  @override
  Future<void> cancel(String id) async {
    cancelled.add(id);
    _setStatus(id, 'cancelled');
  }
}

class _FakeHistoryApi extends HistoryApi {
  _FakeHistoryApi({
    this.entries = const <HistoryEntry>[],
    this.recs = const <SmartRecommendation>[],
  });

  final List<HistoryEntry> entries;
  final List<SmartRecommendation> recs;

  @override
  Future<List<HistoryEntry>> history({int? limit}) async => entries;

  @override
  Future<List<SmartRecommendation>> recommendations() async => recs;
}

class _FakeQueuesApi extends QueuesApi {
  @override
  Future<List<BridgeQueue>> list() async => const <BridgeQueue>[];
}

BridgeDownload _item(String id, String name, String status) => BridgeDownload(
      id: id,
      url: 'https://example.com/files/$name',
      finalUrl: 'https://example.com/files/$name',
      destination: '/home/user/Downloads/ODM/$name',
      partPath: '/home/user/Downloads/ODM/$name.part',
      totalSize: BigInt.from(1000000),
      downloaded: BigInt.from(250000),
      status: status,
      category: 'general',
      priority: 'normal',
      maxConnections: 8,
      tags: const <String>[],
      createdAt: '2026-12-18T01:00:00Z',
      updatedAt: '2026-12-18T01:00:00Z',
      progressPercent: 25,
      isTerminal: status == 'completed',
      isResumable: status != 'completed',
    );

Future<void> _settle(WidgetTester tester, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void _useDesktop(WidgetTester tester) {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.physicalSize = const Size(1280, 820);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _pressShortcut(
  WidgetTester tester,
  LogicalKeyboardKey key,
) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyDownEvent(key);
  await tester.sendKeyUpEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('desktop shell shows sidebar and switches all sections',
      (tester) async {
    _useDesktop(tester);
    // Clipboard capture runs on open; keep it empty and synchronous.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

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
    final controller = _FakeController(<BridgeDownload>[
      _item('1', 'alpha-archive.zip', 'downloading'),
    ]);
    addTearDown(controller.dispose);

    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: DesktopShell(
        controller: controller,
        onToggleTheme: () {},
        isDark: true,
        historyApi: _FakeHistoryApi(
          entries: <HistoryEntry>[entry],
          recs: <SmartRecommendation>[rec],
        ),
        queuesApi: _FakeQueuesApi(),
      ),
    ));
    await _settle(tester);

    // Title bar + sidebar brand + sidebar items exist.
    expect(find.text('Our Download Manager'), findsNWidgets(2));
    for (var i = 0; i < 5; i++) {
      expect(find.byKey(ValueKey<String>('desktop-nav-$i')), findsOneWidget);
    }
    // Window controls for Windows/Linux (right side).
    expect(find.byKey(const ValueKey<String>('win-minimize')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('win-maximize')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('win-close')), findsOneWidget);
    // Downloads section is the default and lists the download.
    expect(find.text('alpha-archive.zip'), findsOneWidget);
    // The mobile FAB is gone on desktop.
    expect(find.byType(FloatingActionButton), findsNothing);

    // History section.
    await tester.tap(find.byKey(const ValueKey<String>('desktop-nav-2')));
    await _settle(tester);
    expect(find.text('السجل · 1'), findsOneWidget);
    expect(find.text('example.com'), findsOneWidget);

    // Recommendations section opens the recommendations tab directly.
    await tester.tap(find.byKey(const ValueKey<String>('desktop-nav-3')));
    await _settle(tester);
    expect(find.text('توصية من سجلك'), findsOneWidget);

    // Queues section.
    await tester.tap(find.byKey(const ValueKey<String>('desktop-nav-1')));
    await _settle(tester);
    expect(find.text('الطوابير'), findsNWidgets(2)); // sidebar + header

    // Settings section.
    await tester.tap(find.byKey(const ValueKey<String>('desktop-nav-4')));
    await _settle(tester);
    expect(find.text('عام'), findsOneWidget);
    expect(find.text('أنواع الملفات'), findsOneWidget);

    // Back to downloads.
    await tester.tap(find.byKey(const ValueKey<String>('desktop-nav-0')));
    await _settle(tester);
    expect(find.text('alpha-archive.zip'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop keyboard: arrows select, Space pauses/resumes, Del cancels',
      (tester) async {
    _useDesktop(tester);
    final controller = _FakeController(<BridgeDownload>[
      _item('1', 'alpha.zip', 'downloading'),
    ]);
    addTearDown(controller.dispose);

    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: DesktopShell(
        controller: controller,
        onToggleTheme: () {},
        isDark: true,
      ),
    ));
    await _settle(tester);

    // Arrow down selects the first row, Space pauses it.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await _settle(tester, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await _settle(tester, 2);
    expect(controller.paused, <String>['1']);

    // Space again resumes the paused row.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await _settle(tester, 2);
    expect(controller.resumed, <String>['1']);

    // Delete cancels the selected row.
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await _settle(tester, 2);
    expect(controller.cancelled, <String>['1']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop shortcuts: Ctrl+F focuses search, Ctrl+N opens add sheet',
      (tester) async {
    _useDesktop(tester);
    final controller = _FakeController(<BridgeDownload>[
      _item('1', 'alpha.zip', 'downloading'),
    ]);
    addTearDown(controller.dispose);

    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: DesktopShell(
        controller: controller,
        onToggleTheme: () {},
        isDark: true,
      ),
    ));
    await _settle(tester);

    await _pressShortcut(tester, LogicalKeyboardKey.keyF);
    await _settle(tester, 2);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'desktop-search');

    // Typing filters the list; Space while typing must not pause anything.
    await tester.enterText(find.byType(TextField), 'zzz');
    await _settle(tester, 2);
    expect(find.text('alpha.zip'), findsNothing);
    expect(find.text('مفيش نتائج مطابقة'), findsOneWidget);
    expect(controller.paused, isEmpty);

    // Ctrl+R refreshes the controller.
    await _pressShortcut(tester, LogicalKeyboardKey.keyR);
    await _settle(tester, 2);
    expect(controller.refreshCalls, greaterThanOrEqualTo(1));

    // Ctrl+N opens the glass add-download sheet.
    await _pressShortcut(tester, LogicalKeyboardKey.keyN);
    await _settle(tester, 4);
    expect(find.byType(AddDownloadSheet), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop sidebar mirrors to the right in RTL; window controls stay put',
      (tester) async {
    _useDesktop(tester);
    final controller = _FakeController(<BridgeDownload>[
      _item('1', 'alpha.zip', 'completed'),
    ]);
    addTearDown(controller.dispose);

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('ar'),
      supportedLocales: const <Locale>[Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: OdmTheme.dark,
      home: DesktopShell(
        controller: controller,
        onToggleTheme: () {},
        isDark: true,
      ),
    ));
    await _settle(tester);

    final nav = tester.getRect(
      find.byKey(const ValueKey<String>('desktop-nav-0')),
    );
    expect(nav.left, greaterThan(640));
    // Linux/Windows window buttons stay on the physical right side.
    final close = tester.getRect(
      find.byKey(const ValueKey<String>('win-close')),
    );
    expect(close.left, greaterThan(1100));
    expect(tester.takeException(), isNull);
  });
}
