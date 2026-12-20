// Tests for the desktop floating download badge («العلامة العائمة»):
// task selection, the collapsed pill, the expanded card, quick settings and
// the collapsed floating dot. Native window calls are disabled via
// `manageWindow: false` so the widget runs in a plain widget test.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:odm_app/data/video_engine.dart';
import 'package:odm_app/desktop/floating_badge.dart';
import 'package:odm_app/l10n/odm_strings.dart';
import 'package:odm_app/theme/theme.dart';

Future<void> _settle(WidgetTester tester, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// A real [VideoEngine] with the native channel disabled; task state is
/// loaded through the same JSON file the app uses across restarts.
class _FakeVideoEngine extends VideoEngine {
  _FakeVideoEngine() : super(android: false, loadStatus: false);

  final List<String> calls = <String>[];

  VideoTask? _find(String id) {
    for (final t in tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  @override
  Future<void> pause(String id) async {
    calls.add('pause:$id');
    final task = _find(id);
    if (task != null && task.isActive) {
      task.status = VideoTaskStatus.paused;
      task.eta = -1;
      notifyListeners();
    }
  }

  @override
  Future<void> resume(String id, {bool fresh = false}) async {
    calls.add('resume:$id');
    final task = _find(id);
    if (task != null) {
      task.status = VideoTaskStatus.running;
      notifyListeners();
    }
  }

  @override
  Future<void> cancel(String id) async {
    calls.add('cancel:$id');
    final task = _find(id);
    if (task != null) {
      task.status = VideoTaskStatus.cancelled;
      notifyListeners();
    }
  }
}

Map<String, Object?> _task({
  String id = 't1',
  String title = 'فيديو تجريبي',
  String status = 'paused',
  double progress = 42,
  int eta = 65,
  String quality = '720',
  String audioFormat = 'mp3',
  String audioQuality = '0',
  String outputDir = '/tmp/odm-out',
  String formatId = '22',
}) =>
    <String, Object?>{
      'id': id,
      'url': 'https://youtu.be/abc123',
      'title': title,
      'quality': quality,
      'audioFormat': audioFormat,
      'audioQuality': audioQuality,
      'outputDir': outputDir,
      'formatId': formatId,
      'progress': progress,
      'eta': eta,
      'status': status,
      'createdAt': '2026-12-20T10:00:00.000Z',
    };

Future<_FakeVideoEngine> _engineWith(
  List<Map<String, Object?>> tasks, {
  WidgetTester? tester,
}) async {
  final dir = Directory.systemTemp.createTempSync('odm_badge_');
  addTearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  File('${dir.path}/video_tasks.json').writeAsStringSync(jsonEncode(tasks));
  final engine = _FakeVideoEngine();
  // Widget tests run in fake async where real file I/O never completes unless
  // it is executed through `tester.runAsync`.
  if (tester != null) {
    await tester.runAsync(() => engine.attachStorage(dir.path));
  } else {
    await engine.attachStorage(dir.path);
  }
  addTearDown(engine.dispose);
  return engine;
}

Future<void> _pumpBadge(WidgetTester tester, VideoEngine engine) async {
  await tester.pumpWidget(MaterialApp(
    theme: OdmTheme.dark,
    locale: const Locale('ar'),
    supportedLocales: const <Locale>[Locale('ar'), Locale('en')],
    localizationsDelegates: <LocalizationsDelegate<dynamic>>[
      OdmStrings.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    home: Scaffold(
      backgroundColor: Colors.transparent,
      body: Center(
        child: SizedBox(
          width: kBadgeCardSize.width,
          height: kBadgeCardSize.height,
          child: FloatingBadgeView(engine: engine, manageWindow: false),
        ),
      ),
    ),
  ));
  await _settle(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    FloatingBadgeController.instance.snapToEdges = true;
    FloatingBadgeController.instance.autoHideToDot = true;
  });

  group('task selection', () {
    test('picks the newest pending task and skips finished ones', () async {
      final engine = await _engineWith(<Map<String, Object?>>[
        _task(id: 'done', status: 'done'),
        _task(id: 'cancelled', status: 'cancelled'),
        _task(id: 'paused', status: 'paused'),
        _task(id: 'failed', status: 'failed'),
      ]);
      // Newest first: failed, paused, cancelled, done.
      expect(
        FloatingBadgeController.instance.currentTask(engine)?.id,
        'failed',
      );
    });

    test('returns null when every task is finished or cancelled', () async {
      final engine = await _engineWith(<Map<String, Object?>>[
        _task(id: 'done', status: 'done'),
        _task(id: 'cancelled', status: 'cancelled'),
      ]);
      expect(FloatingBadgeController.instance.currentTask(engine), isNull);
    });
  });

  testWidgets('nothing is rendered when there is no pending task',
      (tester) async {
    final engine = await _engineWith(<Map<String, Object?>>[
      _task(status: 'done'),
    ], tester: tester);
    await _pumpBadge(tester, engine);
    expect(find.byKey(const Key('floating-badge-pill')), findsNothing);
    expect(find.byKey(const Key('floating-badge-card')), findsNothing);
    expect(find.byKey(const Key('floating-badge-dot')), findsNothing);
  });

  testWidgets('pill shows progress and expands to the full card',
      (tester) async {
    final engine = await _engineWith(<Map<String, Object?>>[_task()], tester: tester);
    await _pumpBadge(tester, engine);

    // Collapsed pill: title, percentage and liquid progress bar.
    expect(find.byKey(const Key('floating-badge-pill')), findsOneWidget);
    expect(find.text('فيديو تجريبي'), findsOneWidget);
    expect(find.text('42%'), findsOneWidget);
    expect(find.byType(OdmLiquidProgress), findsOneWidget);
    expect(find.byKey(const Key('floating-badge-gear')), findsOneWidget);

    // Tap expands into the full card with details + actions.
    await tester.tap(find.byKey(const Key('floating-badge-pill')));
    await _settle(tester);
    expect(find.byKey(const Key('floating-badge-card')), findsOneWidget);
    expect(find.text('متوقف مؤقتًا'), findsOneWidget);
    expect(find.textContaining('42%'), findsOneWidget);
    expect(find.textContaining('65'), findsOneWidget);
    expect(find.text('720p'), findsOneWidget);
    expect(find.text('22'), findsOneWidget);
    expect(find.text('/tmp/odm-out'), findsOneWidget);

    // Resume → engine called, task becomes active and the button flips to
    // pause.
    await tester.tap(find.byKey(const Key('floating-badge-resume')));
    await _settle(tester);
    expect(engine.calls, contains('resume:t1'));
    expect(find.byKey(const Key('floating-badge-pause')), findsOneWidget);

    await tester.tap(find.byKey(const Key('floating-badge-pause')));
    await _settle(tester);
    expect(engine.calls, contains('pause:t1'));
    expect(find.byKey(const Key('floating-badge-resume')), findsOneWidget);

    // Cancel → engine called; the badge disappears once nothing is pending.
    await tester.tap(find.byKey(const Key('floating-badge-cancel')));
    await _settle(tester);
    expect(engine.calls, contains('cancel:t1'));
    expect(find.byKey(const Key('floating-badge-card')), findsNothing);
  });

  testWidgets('audio tasks show the chosen audio format', (tester) async {
    final engine = await _engineWith(<Map<String, Object?>>[
      _task(quality: 'audio', audioFormat: 'm4a', audioQuality: '192'),
    ], tester: tester);
    await _pumpBadge(tester, engine);
    await tester.tap(find.byKey(const Key('floating-badge-pill')));
    await _settle(tester);
    expect(find.text('صوت'), findsOneWidget);
    expect(find.text('M4A · 192'), findsOneWidget);
  });

  testWidgets('gear opens quick settings and toggles preferences',
      (tester) async {
    final engine = await _engineWith(<Map<String, Object?>>[_task()], tester: tester);
    await _pumpBadge(tester, engine);

    await tester.tap(find.byKey(const Key('floating-badge-gear')));
    await _settle(tester);
    expect(find.byKey(const Key('floating-badge-snap-toggle')), findsOneWidget);
    expect(
      find.byKey(const Key('floating-badge-auto-dot-toggle')),
      findsOneWidget,
    );
    expect(FloatingBadgeController.instance.snapToEdges, isTrue);
    expect(FloatingBadgeController.instance.autoHideToDot, isTrue);

    final switches = find.byType(Switch);
    expect(switches, findsNWidgets(2));
    await tester.tap(switches.at(0));
    await _settle(tester);
    expect(FloatingBadgeController.instance.snapToEdges, isFalse);
    await tester.tap(switches.at(1));
    await _settle(tester);
    expect(FloatingBadgeController.instance.autoHideToDot, isFalse);

    // Back to the details view.
    await tester.tap(find.byKey(const Key('floating-badge-back-details')));
    await _settle(tester);
    expect(find.byKey(const Key('floating-badge-resume')), findsOneWidget);

    // «إخفاء الآن» closes the badge without touching the download.
    await tester.tap(find.byKey(const Key('floating-badge-collapse')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('floating-badge-gear')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('floating-badge-dismiss')));
    await _settle(tester);
    expect(engine.calls, isEmpty);
    expect(FloatingBadgeController.instance.isOpen, isFalse);
  });

  testWidgets('card collapses to a dot and the dot reopens the pill',
      (tester) async {
    final engine = await _engineWith(<Map<String, Object?>>[_task()], tester: tester);
    await _pumpBadge(tester, engine);

    await tester.tap(find.byKey(const Key('floating-badge-pill')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('floating-badge-dot-button')));
    await _settle(tester);
    expect(find.byKey(const Key('floating-badge-dot')), findsOneWidget);
    expect(find.byKey(const Key('floating-badge-card')), findsNothing);

    await tester.tap(find.byKey(const Key('floating-badge-dot')));
    await _settle(tester);
    expect(find.byKey(const Key('floating-badge-pill')), findsOneWidget);

    // Expanding and collapsing again returns to the pill.
    await tester.tap(find.byKey(const Key('floating-badge-pill')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('floating-badge-collapse')));
    await _settle(tester);
    expect(find.byKey(const Key('floating-badge-pill')), findsOneWidget);
    expect(find.byKey(const Key('floating-badge-card')), findsNothing);
  });
}
