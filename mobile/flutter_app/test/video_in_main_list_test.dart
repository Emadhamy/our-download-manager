// Video/audio tasks (yt-dlp) must show up in the main downloads screen
// alongside regular downloads, with matching filter counts and search.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:odm_app/bridge/dto.dart';
import 'package:odm_app/data/downloads_controller.dart';
import 'package:odm_app/data/video_engine.dart';
import 'package:odm_app/screens/downloads_screen.dart';
import 'package:odm_app/theme/theme.dart';
import 'package:odm_app/widgets/video_task_card.dart';

class _EmptyController extends DownloadsController {
  @override
  List<BridgeDownload> get downloads => const <BridgeDownload>[];

  @override
  bool get isLoading => false;

  @override
  String? get error => null;

  @override
  bool get hasActive => false;

  @override
  double speedOf(String id) => 0;
}

Future<void> _settle(WidgetTester tester, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('odm.app/video');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  testWidgets('video task appears on the main downloads screen',
      (tester) async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return <String, Object?>{'state': 'ready', 'error': null};
        case 'download':
          return <String, Object?>{
            'files': <String>['/storage/emulated/0/Download/ODM/Videos/clip.mp4'],
            'elapsedMs': 100,
          };
      }
      return null;
    });

    final engine = VideoEngine(channel: channel, android: true);
    engine.startDownload(
      url: 'https://www.youtube.com/watch?v=abc123',
      title: 'فيديو تجريبي',
      quality: '720',
      audioFormat: 'mp4',
      subtitles: false,
      playlist: false,
      outputDir: '/storage/emulated/0/Download/ODM/Videos',
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    expect(engine.tasks.single.status, VideoTaskStatus.done);

    final controller = _EmptyController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: TickerMode(
        enabled: false,
        child: DownloadsScreen(
          controller: controller,
          onToggleTheme: () {},
          isDark: true,
          videoEngine: engine,
        ),
      ),
    ));
    await _settle(tester);

    // Not the empty state: the video task is listed as a main-list card.
    expect(find.byType(VideoTaskCard), findsOneWidget);
    expect(find.text('فيديو تجريبي'), findsOneWidget);
    expect(find.text('الكل · 1'), findsOneWidget);
    expect(find.text('مكتمل · 1'), findsOneWidget);
    expect(find.text('فشل · 0'), findsOneWidget);

    // Search covers the video title, and a miss shows the empty-results view.
    await tester.enterText(find.byType(TextField), 'تجريبي');
    await _settle(tester, 3);
    expect(find.byType(VideoTaskCard), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'zzz-no-such-video');
    await _settle(tester, 3);
    expect(find.byType(VideoTaskCard), findsNothing);
    expect(find.text('مفيش نتائج مطابقة'), findsOneWidget);

    // Filter chips include the video task's status.
    await tester.enterText(find.byType(TextField), '');
    await _settle(tester, 3);
    await tester.tap(find.text('فشل · 0'));
    await _settle(tester, 3);
    expect(find.byType(VideoTaskCard), findsNothing);
    await tester.tap(find.text('مكتمل · 1'));
    await _settle(tester, 3);
    expect(find.byType(VideoTaskCard), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    engine.dispose();
  });
}
