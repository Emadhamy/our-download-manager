// Tests for the quick-download sheet shown when a video link is shared into
// ODM: one-tap video/audio formats without opening the full video screen.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:odm_app/data/video_engine.dart';
import 'package:odm_app/screens/quick_video_sheet.dart';
import 'package:odm_app/theme/theme.dart';

Future<void> _settle(WidgetTester tester, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

const _probeMap = <String, Object?>{
  'title': 'فيديو تجريبي',
  'uploader': 'قناة تجريبية',
  'duration': 212,
  'thumbnail': '',
  'id': 'abc123',
  'extractor': 'youtube',
  'webpageUrl': 'https://www.youtube.com/watch?v=abc123',
  'resolution': '1920x1080',
  'hasVideo': true,
  'formats': <Map<String, Object?>>[
    <String, Object?>{
      'formatId': '313',
      'ext': 'webm',
      'height': 2160,
      'width': 3840,
      'fps': 60,
      'vcodec': 'vp09.00.51.08',
      'acodec': 'none',
      'filesize': 0,
      'note': '2160p60',
      'tbr': 18000,
      'abr': 0,
    },
    <String, Object?>{
      'formatId': '137',
      'ext': 'mp4',
      'height': 1080,
      'width': 1920,
      'fps': 30,
      'vcodec': 'avc1.640028',
      'acodec': 'none',
      'filesize': 104857600,
      'note': '1080p',
      'tbr': 2500,
      'abr': 0,
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('odm.app/video'), null);
  });

  testWidgets('quick sheet starts an MP3 download without opening the screen',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const channel = MethodChannel('odm.app/video');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final downloads = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return <String, Object?>{'state': 'ready', 'error': null};
        case 'probe':
          return _probeMap;
        case 'download':
          downloads.add(call.arguments as Map<Object?, Object?>);
          return <String, Object?>{
            'files': <String>['/tmp/out/song.mp3'],
            'elapsedMs': 100,
          };
      }
      return null;
    });

    final engine = VideoEngine(channel: channel, android: true);
    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: Scaffold(
        backgroundColor: Colors.transparent,
        body: Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () => QuickVideoSheet.show(
                context,
                url: 'https://youtu.be/abc123',
                engine: engine,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await _settle(tester, 12);

    expect(find.text('تحميل سريع'), findsOneWidget);
    expect(find.text('فيديو تجريبي'), findsOneWidget);
    expect(find.text('كل الصيغ والخيارات…'), findsOneWidget);
    expect(find.text('أفضل جودة'), findsOneWidget);
    // Main video qualities + 4K (the probe above has a 2160p stream).
    expect(find.text('4K'), findsOneWidget);
    expect(find.text('1080p'), findsOneWidget);
    expect(find.text('720p'), findsOneWidget);
    expect(find.text('480p'), findsOneWidget);
    expect(find.text('320p'), findsOneWidget);
    // MP3 quality choices + M4A.
    expect(find.text('MP3 320'), findsOneWidget);
    expect(find.text('MP3 256'), findsOneWidget);
    expect(find.text('MP3 192'), findsOneWidget);
    expect(find.text('MP3 128'), findsOneWidget);
    expect(find.text('M4A'), findsOneWidget);

    await tester.tap(find.text('MP3 320'));
    await _settle(tester, 12);

    expect(downloads, isNotEmpty);
    expect(downloads.first['quality'], 'audio');
    expect(downloads.first['audioFormat'], 'mp3');
    expect(downloads.first['audioQuality'], '320K');
    expect(downloads.first['formatId'], '');
    expect(downloads.first['url'], 'https://www.youtube.com/watch?v=abc123');
    expect(find.text('تم التحميل'), findsOneWidget);

    // Closing the sheet keeps the task in the engine (background download).
    await tester.tap(find.byTooltip('إغلاق'));
    await _settle(tester, 4);
    expect(engine.tasks.single.status, VideoTaskStatus.done);

    await tester.pumpWidget(const SizedBox());
    engine.dispose();
  });

  testWidgets('quick sheet 4K button requests the 2160 height cap',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const channel = MethodChannel('odm.app/video');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final downloads = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return <String, Object?>{'state': 'ready', 'error': null};
        case 'probe':
          return _probeMap;
        case 'download':
          downloads.add(call.arguments as Map<Object?, Object?>);
          return <String, Object?>{
            'files': <String>['/tmp/out/video.mp4'],
            'elapsedMs': 100,
          };
      }
      return null;
    });

    final engine = VideoEngine(channel: channel, android: true);
    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: Scaffold(
        backgroundColor: Colors.transparent,
        body: Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () => QuickVideoSheet.show(
                context,
                url: 'https://youtu.be/abc123',
                engine: engine,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await _settle(tester, 12);
    await tester.tap(find.text('4K'));
    await _settle(tester, 10);

    expect(downloads, isNotEmpty);
    expect(downloads.first['quality'], '2160');
    expect(downloads.first['formatId'], '');
    expect(downloads.first['formatHasVideo'], isFalse);

    await tester.pumpWidget(const SizedBox());
    engine.dispose();
  });

  testWidgets('all formats opens the full screen without probing twice',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const channel = MethodChannel('odm.app/video');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var probes = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return <String, Object?>{'state': 'ready', 'error': null};
        case 'probe':
          probes++;
          return _probeMap;
      }
      return null;
    });

    final engine = VideoEngine(channel: channel, android: true);
    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: Scaffold(
        backgroundColor: Colors.transparent,
        body: Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () => QuickVideoSheet.show(
                context,
                url: 'https://youtu.be/abc123',
                engine: engine,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await _settle(tester, 12);
    expect(probes, 1);

    await tester.tap(find.text('كل الصيغ والخيارات…'));
    await _settle(tester, 12);

    // Full screen got the probe info from the sheet: no second yt-dlp call,
    // yet the formats list is visible right away.
    expect(probes, 1);
    expect(find.text('تحميل فيديو'), findsOneWidget);
    expect(find.text('كل الصيغ المتاحة'), findsOneWidget);
    expect(find.text('فيديو تجريبي'), findsWidgets);

    await tester.pumpWidget(const SizedBox());
    engine.dispose();
  });
}
