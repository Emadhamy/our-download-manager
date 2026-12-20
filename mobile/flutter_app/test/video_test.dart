// Tests for the video downloader (phase 10.3): yt-dlp argument building,
// video-site link detection, the Android video channel bridge (probe,
// download progress, cancellation) and the VideoScreen flow.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:odm_app/data/video_engine.dart';
import 'package:odm_app/screens/video_screen.dart';
import 'package:odm_app/theme/theme.dart';
import 'package:odm_app/utils/url.dart';

Future<void> _settle(WidgetTester tester, [int frames = 6]) async {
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
    <String, Object?>{
      'formatId': '22',
      'ext': 'mp4',
      'height': 720,
      'width': 1280,
      'fps': 30,
      'vcodec': 'avc1.4d401f',
      'acodec': 'mp4a.40.2',
      'filesize': 20971520,
      'note': '720p',
      'tbr': 1200,
      'abr': 0,
    },
    <String, Object?>{
      'formatId': '140',
      'ext': 'm4a',
      'height': 0,
      'width': 0,
      'fps': 0,
      'vcodec': 'none',
      'acodec': 'mp4a.40.2',
      'filesize': 3145728,
      'note': 'medium',
      'tbr': 0,
      'abr': 128,
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('odm.app/video'), null);
  });

  group('video sites', () {
    test('recognises common video hosts, including mobile subdomains', () {
      expect(isVideoSiteUrl('https://www.youtube.com/watch?v=abc'), isTrue);
      expect(isVideoSiteUrl('youtu.be/abc'), isTrue);
      expect(isVideoSiteUrl('https://m.youtube.com/shorts/xyz'), isTrue);
      expect(isVideoSiteUrl('https://music.youtube.com/watch?v=1'), isTrue);
      expect(isVideoSiteUrl('https://vt.tiktok.com/ZS123/'), isTrue);
      expect(isVideoSiteUrl('https://x.com/user/status/1'), isTrue);
      expect(isVideoSiteUrl('https://www.instagram.com/reel/abc/'), isTrue);
    });

    test('leaves plain file links for the regular downloader', () {
      expect(isVideoSiteUrl('https://example.com/file.zip'), isFalse);
      expect(isVideoSiteUrl('https://notyoutube.com/watch?v=1'), isFalse);
      expect(isVideoSiteUrl('ftp://youtube.com/file.zip'), isFalse);
      expect(isVideoSiteUrl(''), isFalse);
    });
  });

  group('yt-dlp arguments', () {
    test('best video merges to mp4 and disables playlists by default', () {
      final args = VideoEngine.downloadArgs(
        url: 'https://youtu.be/abc',
        outputDir: '/tmp/out',
        quality: 'best',
        audioFormat: 'mp3',
        subtitles: false,
        playlist: false,
      );
      expect(args, containsAll(<String>['--no-playlist', '--merge-output-format', 'mp4']));
      expect(args, isNot(contains('--audio-format')));
      expect(args.last, 'https://youtu.be/abc');
      expect(args, contains('/tmp/out/%(title).150B [%(id)s].%(ext)s'));
    });

    test('720p caps height and asks for subtitles when enabled', () {
      final args = VideoEngine.downloadArgs(
        url: 'https://youtu.be/abc',
        outputDir: '/tmp/out',
        quality: '720',
        audioFormat: 'mp3',
        subtitles: true,
        playlist: true,
      );
      final fmt = args[args.indexOf('-f') + 1];
      expect(fmt, contains('height<=720'));
      expect(args, containsAll(<String>['--write-subs', '--embed-subs', '--yes-playlist']));
      expect(args, isNot(contains('--no-playlist')));
    });

    test('audio mode extracts to the chosen format', () {
      final args = VideoEngine.downloadArgs(
        url: 'https://youtu.be/abc',
        outputDir: '/tmp/out',
        quality: 'audio',
        audioFormat: 'flac',
        subtitles: true,
        playlist: false,
      );
      expect(args, containsAll(<String>['-x', '--audio-format', 'flac', '--audio-quality']));
      expect(args, isNot(contains('--merge-output-format')));
      expect(args, isNot(contains('--write-subs')));
      expect(args[args.indexOf('-f') + 1], 'ba[protocol^=https]/ba/b');
    });

    test('explicit video-only format prefers HTTPS m4a audio for merging', () {
      final args = VideoEngine.downloadArgs(
        url: 'https://youtu.be/abc',
        outputDir: '/tmp/out',
        quality: 'best',
        audioFormat: 'mp3',
        subtitles: false,
        playlist: false,
        formatId: '134',
        formatHasVideo: true,
        formatHasAudio: false,
      );
      expect(
        args[args.indexOf('-f') + 1],
        '134+ba[protocol^=https][ext=m4a]/134+ba[protocol^=https]/134+ba/b',
      );
      expect(args, containsAll(<String>['--merge-output-format', 'mp4']));
    });

    test('auto selectors prefer HTTPS streams over HLS', () {
      final args = VideoEngine.downloadArgs(
        url: 'https://youtu.be/abc',
        outputDir: '/tmp/out',
        quality: '720',
        audioFormat: 'mp3',
        subtitles: false,
        playlist: false,
      );
      final fmt = args[args.indexOf('-f') + 1];
      expect(
        fmt,
        startsWith('bv*[protocol^=https][height<=720][ext=mp4]+'
            'ba[protocol^=https][ext=m4a]/'),
      );
    });
  });

  group('HLS format filtering', () {
    testWidgets('probe hides HLS formats when HTTPS formats exist',
        (tester) async {
      const channel = MethodChannel('odm.app/video');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'status':
            return <String, Object?>{'state': 'ready', 'error': null};
          case 'probe':
            return <String, Object?>{
              ..._probeMap,
              'formats': <Map<String, Object?>>[
                // YouTube visionos HLS stream (manifest.googlevideo.com) —
                // used to fail with `HTTP Error 404` during download.
                <String, Object?>{
                  'formatId': '605',
                  'ext': 'mp4',
                  'height': 360,
                  'width': 640,
                  'fps': 24,
                  'vcodec': 'vp09.00.21.08',
                  'acodec': 'none',
                  'filesize': 0,
                  'filesizeApprox': 10840000,
                  'note': '360p',
                  'tbr': 380,
                  'abr': 0,
                  'protocol': 'm3u8',
                },
                <String, Object?>{
                  'formatId': '134',
                  'ext': 'mp4',
                  'height': 360,
                  'width': 640,
                  'fps': 24,
                  'vcodec': 'avc1.4D401E',
                  'acodec': 'none',
                  'filesize': 6029312,
                  'note': '360p',
                  'tbr': 212,
                  'abr': 0,
                  'protocol': 'https',
                },
                <String, Object?>{
                  'formatId': '140',
                  'ext': 'm4a',
                  'height': 0,
                  'width': 0,
                  'fps': 0,
                  'vcodec': 'none',
                  'acodec': 'mp4a.40.2',
                  'filesize': 3690000,
                  'note': 'medium',
                  'tbr': 0,
                  'abr': 130,
                  'protocol': 'https',
                },
              ],
            };
        }
        return null;
      });

      final engine = VideoEngine(channel: channel, android: true);
      await tester.runAsync(() async {});
      final info = await engine.probe('https://youtu.be/abc123');
      final ids = info.formats.map((f) => f.formatId).toList();
      expect(ids, isNot(contains('605')));
      expect(ids, containsAll(<String>['134', '140']));
      engine.dispose();
    });

    testWidgets('HLS-only probes keep their formats', (tester) async {
      const channel = MethodChannel('odm.app/video');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'status':
            return <String, Object?>{'state': 'ready', 'error': null};
          case 'probe':
            return <String, Object?>{
              ..._probeMap,
              'formats': <Map<String, Object?>>[
                <String, Object?>{
                  'formatId': 'hls-720',
                  'ext': 'mp4',
                  'height': 720,
                  'width': 1280,
                  'fps': 30,
                  'vcodec': 'avc1',
                  'acodec': 'mp4a',
                  'filesize': 0,
                  'note': '720p',
                  'tbr': 1200,
                  'abr': 0,
                  'protocol': 'm3u8_native',
                },
              ],
            };
        }
        return null;
      });

      final engine = VideoEngine(channel: channel, android: true);
      await tester.runAsync(() async {});
      final info = await engine.probe('https://example.com/hls-video');
      expect(info.formats.map((f) => f.formatId), <String>['hls-720']);
      engine.dispose();
    });
  });

  group('engine update', () {
    Future<Map<String, Object?>> runUpdate(
      WidgetTester tester,
      Map<String, Object?> Function() onUpdate,
    ) async {
      const channel = MethodChannel('odm.app/video');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'status':
            return <String, Object?>{
              'state': 'ready',
              'error': null,
              'version': '2026.12.12',
            };
          case 'update':
            return onUpdate();
        }
        return null;
      });
      final engine = VideoEngine(channel: channel, android: true);
      await tester.runAsync(() async {});
      final version = await engine.update();
      final result = <String, Object?>{
        'version': version,
        'engineVersion': engine.engineVersion,
        'status': engine.lastUpdateStatus,
      };
      engine.dispose();
      return result;
    }

    testWidgets('already-current engine reports ALREADY_UP_TO_DATE',
        (tester) async {
      final r = await runUpdate(
        tester,
        () => <String, Object?>{
          'status': 'ALREADY_UP_TO_DATE',
          'version': '2026.12.12',
        },
      );
      expect(r['version'], '2026.12.12');
      expect(r['engineVersion'], '2026.12.12');
      expect(r['status'], 'ALREADY_UP_TO_DATE');
    });

    testWidgets('update failure surfaces the native reason', (tester) async {
      const channel = MethodChannel('odm.app/video');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'status') {
          return <String, Object?>{'state': 'ready', 'error': null};
        }
        if (call.method == 'update') {
          throw PlatformException(
            code: 'update_failed',
            message: 'المحرك المثبّت (2026.12.12) لسه شغّال',
          );
        }
        return null;
      });
      final engine = VideoEngine(channel: channel, android: true);
      await tester.runAsync(() async {});
      await expectLater(
        engine.update(),
        throwsA(
          isA<VideoException>().having(
            (e) => e.message,
            'message',
            contains('لسه شغّال'),
          ),
        ),
      );
      engine.dispose();
    });
  });

  testWidgets('engine probes, tracks progress, completes and cancels via the channel',
      (tester) async {
    const channel = MethodChannel('odm.app/video');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    Completer<Map<String, Object?>>? downloadGate;
    var cancelNext = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'status':
          return <String, Object?>{
            'state': 'ready',
            'error': null,
            'version': '2025.11.12',
          };
        case 'update':
          return <String, Object?>{
            'status': 'DONE',
            'version': '2026.12.12',
          };
        case 'probe':
          return _probeMap;
        case 'download':
          if (cancelNext) {
            cancelNext = false;
            throw PlatformException(code: 'cancelled', message: 'cancel');
          }
          final gate = downloadGate;
          if (gate != null) return gate.future;
          return <String, Object?>{
            'files': <String>['/tmp/out/video.mp4'],
            'elapsedMs': 1200,
          };
        case 'cancel':
          return true;
      }
      return null;
    });

    final engine = VideoEngine(channel: channel, android: true);
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(engine.helperState, VideoHelperState.ready);
    expect(engine.engineVersion, '2025.11.12');

    final updated = await engine.update();
    expect(updated, '2026.12.12');
    expect(engine.engineVersion, '2026.12.12');
    expect(engine.lastUpdateStatus, 'DONE');

    final info = await engine.probe('youtu.be/abc');
    expect(info.title, 'فيديو تجريبي');
    expect(info.uploader, 'قناة تجريبية');
    expect(info.duration, 212);
    expect(info.webpageUrl, 'https://www.youtube.com/watch?v=abc123');
    expect(info.formats.length, 3);
    expect(info.formats.first.hasVideo, isTrue);
    expect(info.formats.first.resolutionLabel, '1080p');
    expect(info.formats.where((f) => f.isAudioOnly).length, 1);
    expect(info.formats.where((f) => f.hasVideo && f.hasAudio).length, 1);

    // Download with live progress injected from the native side.
    downloadGate = Completer<Map<String, Object?>>();
    final task = engine.startDownload(
      url: 'https://youtu.be/abc',
      title: 'فيديو تجريبي',
      quality: 'best',
      audioFormat: 'mp3',
      subtitles: false,
      playlist: false,
      outputDir: '/tmp/out',
    );
    expect(task.isActive, isTrue);

    Future<void> progress(double pct, int eta) async {
      final data = const StandardMethodCodec().encodeMethodCall(
        MethodCall('onProgress', <String, Object?>{
          'id': task.id,
          'progress': pct,
          'eta': eta,
        }),
      );
      await messenger.handlePlatformMessage('odm.app/video', data, (_) {});
    }

    await progress(42.5, 30);
    expect(task.progress, 42.5);
    expect(task.eta, 30);
    await progress(99.8, 1);
    expect(task.status, VideoTaskStatus.merging);

    downloadGate.complete(<String, Object?>{
      'files': <String>['/tmp/out/video.mp4'],
      'elapsedMs': 1500,
    });
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(task.status, VideoTaskStatus.done);
    expect(task.files, <String>['/tmp/out/video.mp4']);

    // A cancelled native download surfaces as `cancelled`, not `failed`.
    cancelNext = true;
    final cancelled = engine.startDownload(
      url: 'https://youtu.be/abc',
      title: 'cancel me',
      quality: 'best',
      audioFormat: 'mp3',
      subtitles: false,
      playlist: false,
      outputDir: '/tmp/out',
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(cancelled.status, VideoTaskStatus.cancelled);
    expect(cancelled.error, isNull);

    engine.dispose();
  });

  testWidgets('VideoScreen probes a prefilled link and downloads audio',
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
      home: VideoScreen(
        engine: engine,
        initialUrl: 'https://youtu.be/abc123',
      ),
    ));
    await _settle(tester, 8);

    expect(find.text('تحميل فيديو'), findsOneWidget);
    expect(find.text('فيديو تجريبي'), findsOneWidget);
    // No preset quality/audio chips anymore — the format list replaces them.
    expect(find.text('أفضل جودة'), findsNothing);
    expect(find.text('صوت فقط'), findsNothing);
    expect(find.text('كل الصيغ المتاحة'), findsOneWidget);
    expect(find.text('فيديو'), findsOneWidget);
    expect(find.text('صوت'), findsOneWidget);

    final audioRow = find.text('M4A');
    await tester.ensureVisible(audioRow);
    await tester.tap(audioRow);
    await _settle(tester, 3);

    final downloadButton = find.text('نزّل الصوت');
    await tester.ensureVisible(downloadButton);
    await tester.tap(downloadButton);
    await _settle(tester, 10);

    expect(downloads, isNotEmpty);
    expect(downloads.first['formatId'], '140');
    expect(downloads.first['formatHasVideo'], isFalse);
    expect(downloads.first['formatHasAudio'], isTrue);
    expect(downloads.first['quality'], 'best');
    expect(downloads.first['url'], 'https://www.youtube.com/watch?v=abc123');
    expect(find.text('تم التحميل'), findsOneWidget);
    expect(find.text('فتح الملف'), findsOneWidget);

    // Tear the tree down so the aurora timer is disposed.
    await tester.pumpWidget(const SizedBox());
    engine.dispose();
    await _settle(tester, 2);
  });

  testWidgets('VideoScreen downloads the exact format picked from the list',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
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
      home: VideoScreen(
        engine: engine,
        initialUrl: 'https://youtu.be/abc123',
      ),
    ));
    await _settle(tester, 8);

    expect(find.text('كل الصيغ المتاحة'), findsOneWidget);
    // Video rows say whether they already carry audio or get merged with it.
    expect(find.text('هيتدمج مع صوت'), findsOneWidget);
    expect(find.text('صوت + صورة'), findsOneWidget);
    final row = find.text('1080p · MP4');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await _settle(tester, 3);

    final downloadButton = find.text('نزّل الفيديو');
    await tester.ensureVisible(downloadButton);
    await tester.tap(downloadButton);
    await _settle(tester, 10);

    expect(downloads, isNotEmpty);
    expect(downloads.first['formatId'], '137');
    expect(downloads.first['formatHasVideo'], isTrue);
    expect(downloads.first['formatHasAudio'], isFalse);

    await tester.pumpWidget(const SizedBox());
    engine.dispose();
    await _settle(tester, 2);
  });

  testWidgets('VideoScreen audio group starts with MP3 bitrates and FLAC',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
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
      home: VideoScreen(
        engine: engine,
        initialUrl: 'https://youtu.be/abc123',
      ),
    ));
    await _settle(tester, 8);

    // MP3 bitrate choices always exist because MP3 is converted by ffmpeg.
    for (final kbps in const <int>[320, 256, 192, 128]) {
      expect(find.text('MP3 · $kbps kbps'), findsOneWidget);
    }
    expect(find.text('FLAC'), findsOneWidget);
    expect(find.text('تحويل من أفضل صوت متاح'), findsWidgets);
    final mp3 = find.text('MP3 · 256 kbps');
    await tester.ensureVisible(mp3);
    await tester.tap(mp3);
    await _settle(tester, 3);

    final downloadButton = find.text('نزّل الصوت');
    await tester.ensureVisible(downloadButton);
    await tester.tap(downloadButton);
    await _settle(tester, 10);

    expect(downloads, isNotEmpty);
    expect(downloads.first['quality'], 'audio');
    expect(downloads.first['audioFormat'], 'mp3');
    expect(downloads.first['audioQuality'], '256K');
    expect(downloads.first['formatId'], '');

    await tester.pumpWidget(const SizedBox());
    engine.dispose();
    await _settle(tester, 2);
  });

  testWidgets('VideoScreen does not offer HLS rows when HTTPS rows exist',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const channel = MethodChannel('odm.app/video');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return <String, Object?>{'state': 'ready', 'error': null};
        case 'probe':
          return <String, Object?>{
            ..._probeMap,
            'formats': <Map<String, Object?>>[
              // HLS 360p mp4/vp09 (used to 404 with "unable to download
              // video data"), listed above the working DASH 360p avc1 row.
              <String, Object?>{
                'formatId': '605',
                'ext': 'mp4',
                'height': 360,
                'width': 640,
                'fps': 24,
                'vcodec': 'vp09.00.21.08',
                'acodec': 'none',
                'filesize': 0,
                'filesizeApprox': 10840000,
                'note': '360p',
                'tbr': 380,
                'abr': 0,
                'protocol': 'm3u8',
              },
              <String, Object?>{
                'formatId': '134',
                'ext': 'mp4',
                'height': 360,
                'width': 640,
                'fps': 24,
                'vcodec': 'avc1.4D401E',
                'acodec': 'none',
                'filesize': 6029312,
                'note': '360p',
                'tbr': 212,
                'abr': 0,
                'protocol': 'https',
              },
              <String, Object?>{
                'formatId': '140',
                'ext': 'm4a',
                'height': 0,
                'width': 0,
                'fps': 0,
                'vcodec': 'none',
                'acodec': 'mp4a.40.2',
                'filesize': 3690000,
                'note': 'medium',
                'tbr': 0,
                'abr': 130,
                'protocol': 'https',
              },
            ],
          };
        case 'download':
          return <String, Object?>{'files': <String>[], 'elapsedMs': 10};
      }
      return null;
    });

    final engine = VideoEngine(channel: channel, android: true);
    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: VideoScreen(
        engine: engine,
        initialUrl: 'https://youtu.be/abc123',
      ),
    ));
    await _settle(tester, 8);

    expect(find.text('360p · MP4'), findsOneWidget);
    expect(find.textContaining('vp09'), findsNothing);
    expect(find.textContaining('avc1'), findsOneWidget);
    expect(find.text('M4A'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    engine.dispose();
    await _settle(tester, 2);
  });

  test('VideoTask survives JSON round-trip and restores interrupted work as paused',
      () {
    final task = VideoTask(
      id: 'v1',
      url: 'https://youtu.be/x',
      title: 't',
      quality: 'best',
      audioFormat: 'mp3',
      outputDir: '/d',
      subtitles: true,
      playlist: true,
      formatId: '137',
      formatHasVideo: true,
      formatHasAudio: false,
      videoId: 'x1234567',
      createdAt: DateTime(2026, 12, 19, 10),
    )
      ..progress = 40
      ..status = VideoTaskStatus.paused
      ..ownedFiles = <String>['/d/partial.part'];
    final restored = VideoTask.fromJson(task.toJson())!;
    expect(restored.status, VideoTaskStatus.paused);
    expect(restored.progress, 40);
    expect(restored.videoId, 'x1234567');
    expect(restored.ownedFiles, <String>['/d/partial.part']);
    expect(restored.subtitles, isTrue);
    expect(restored.playlist, isTrue);
    expect(restored.formatId, '137');
    expect(restored.formatHasVideo, isTrue);
    expect(restored.formatHasAudio, isFalse);
    expect(restored.createdAt, DateTime(2026, 12, 19, 10));

    // A task that was running when the app was killed comes back paused.
    final interrupted = VideoTask(
      id: 'v2',
      url: 'https://youtu.be/y',
      title: 'u',
      quality: 'best',
      audioFormat: 'mp3',
      outputDir: '/d',
    )..status = VideoTaskStatus.merging;
    expect(
      VideoTask.fromJson(interrupted.toJson())!.status,
      VideoTaskStatus.paused,
    );

    // Desktop yt-dlp resumes partial files with --continue.
    expect(VideoEngine.downloadArgs(
      url: 'https://youtu.be/x',
      outputDir: '/d',
      quality: 'best',
      audioFormat: 'mp3',
      subtitles: false,
      playlist: false,
    ), contains('--continue'));
  });

  testWidgets('pause, resume, cancel and retry keep partial work',
      (tester) async {
    const channel = MethodChannel('odm.app/video');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final gates = <Completer<Map<String, Object?>>>[];
    final downloadCalls = <Map<Object?, Object?>>[];
    var failNext = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return <String, Object?>{'state': 'ready', 'error': null};
        case 'download':
          downloadCalls.add(call.arguments as Map<Object?, Object?>);
          if (failNext) {
            failNext = false;
            throw PlatformException(
              code: 'download_failed',
              message: 'الشبكة قطعت',
            );
          }
          final gate = Completer<Map<String, Object?>>();
          gates.add(gate);
          return gate.future;
        case 'pause':
          // Emulate youtubedl-android: killing the process makes the active
          // download finish with `paused` while the `.part` stays on disk.
          final gate = gates.removeLast();
          if (!gate.isCompleted) {
            gate.completeError(
              PlatformException(code: 'paused', message: 'متوقف مؤقتًا'),
            );
          }
          return true;
        case 'cancel':
          if (gates.isNotEmpty) {
            final gate = gates.removeLast();
            if (!gate.isCompleted) {
              gate.completeError(
                PlatformException(code: 'cancelled', message: 'ملغي'),
              );
            }
          }
          return true;
      }
      return null;
    });

    final engine = VideoEngine(channel: channel, android: true);
    await tester.pump();

    Future<VideoTask> start(String title) async {
      final t = engine.startDownload(
        url: 'https://youtu.be/abc',
        title: title,
        quality: 'best',
        audioFormat: 'mp3',
        subtitles: false,
        playlist: false,
        outputDir: '/tmp/out',
      );
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      return t;
    }

    // Pause → paused, then resume → re-runs the same download to completion.
    final a = await start('a');
    expect(a.isActive, isTrue);
    expect(downloadCalls, hasLength(1));
    await engine.pause(a.id);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(a.status, VideoTaskStatus.paused);
    expect(a.isActive, isFalse);
    await engine.resume(a.id);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(a.status, VideoTaskStatus.running);
    expect(downloadCalls, hasLength(2));
    expect(downloadCalls.last['formatId'], '');
    expect(downloadCalls.last['startedAt'], a.createdAt.millisecondsSinceEpoch);
    gates.removeLast().complete(<String, Object?>{
      'files': <String>['/tmp/out/a.mp4'],
    });
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(a.status, VideoTaskStatus.done);
    expect(a.files, <String>['/tmp/out/a.mp4']);

    // Cancel while active → cancelled, and it can still be resumed.
    final b = await start('b');
    await engine.cancel(b.id);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(b.status, VideoTaskStatus.cancelled);
    await engine.resume(b.id);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(b.status, VideoTaskStatus.running);
    gates.removeLast().complete(<String, Object?>{
      'files': <String>['/tmp/out/b.mp4'],
    });
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(b.status, VideoTaskStatus.done);

    // Failure keeps the error + a retry action (resume) that clears it.
    failNext = true;
    final c = await start('c');
    expect(c.status, VideoTaskStatus.failed);
    expect(c.error, contains('الشبكة'));
    await engine.resume(c.id);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(c.status, VideoTaskStatus.running);
    expect(c.error, isNull);
    gates.removeLast().complete(<String, Object?>{
      'files': <String>['/tmp/out/c.mp4'],
    });
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(c.status, VideoTaskStatus.done);

    // A paused task may be dismissed with cancel without touching native.
    final d = await start('d');
    await engine.pause(d.id);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(d.status, VideoTaskStatus.paused);
    await engine.cancel(d.id);
    expect(d.status, VideoTaskStatus.cancelled);

    engine.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  testWidgets('refresh and re-download restart the run with the right flags',
      (tester) async {
    const channel = MethodChannel('odm.app/video');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final gates = <Completer<Map<String, Object?>>>[];
    final downloadCalls = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return <String, Object?>{'state': 'ready', 'error': null};
        case 'download':
          downloadCalls.add(call.arguments as Map<Object?, Object?>);
          final gate = Completer<Map<String, Object?>>();
          gates.add(gate);
          return gate.future;
        case 'pause':
          final gate = gates.removeLast();
          if (!gate.isCompleted) {
            gate.completeError(
              PlatformException(code: 'paused', message: 'متوقف مؤقتًا'),
            );
          }
          return true;
      }
      return null;
    });

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        });
      }
    }

    final engine = VideoEngine(channel: channel, android: true);
    await tester.pump();

    VideoTask start(String title) => engine.startDownload(
          url: 'https://youtu.be/abc',
          title: title,
          quality: 'best',
          audioFormat: 'mp3',
          subtitles: false,
          playlist: false,
          outputDir: '/tmp/out',
        );

    // «تحديث التحميل» while running: the old yt-dlp process is stopped and
    // a new run continues the same partial files (fresh=false).
    final a = start('a');
    await settle();
    expect(downloadCalls, hasLength(1));
    expect(downloadCalls.last['fresh'], isFalse);
    await engine.refreshTask(a.id);
    await settle();
    expect(downloadCalls, hasLength(2));
    expect(downloadCalls.last['fresh'], isFalse);
    expect(downloadCalls.last['startedAt'],
        a.createdAt.millisecondsSinceEpoch);
    expect(a.status, VideoTaskStatus.running);
    gates.removeLast().complete(<String, Object?>{'files': <String>[]});
    await settle();
    expect(a.status, VideoTaskStatus.done);

    // «إعادة التحميل» from paused: clears progress and forces a fresh run
    // (--no-continue / --force-overwrites + fresh=true).
    final b = start('b');
    await settle();
    b.progress = 55;
    await engine.pause(b.id);
    await settle();
    expect(b.status, VideoTaskStatus.paused);
    final callsBefore = downloadCalls.length;
    await engine.redownload(b.id);
    await settle();
    expect(downloadCalls, hasLength(callsBefore + 1));
    expect(downloadCalls.last['fresh'], isTrue);
    expect(b.status, VideoTaskStatus.running);
    expect(b.progress, -1);
    expect(b.error, isNull);
    gates.removeLast().complete(<String, Object?>{
      'files': <String>['/tmp/out/b.mp4'],
    });
    await settle();
    expect(b.status, VideoTaskStatus.done);

    // «إعادة التحميل» while active stops the current run then starts fresh.
    final c = start('c');
    await settle();
    final callsBeforeC = downloadCalls.length;
    await engine.redownload(c.id);
    await settle();
    expect(downloadCalls, hasLength(callsBeforeC + 1));
    expect(downloadCalls.last['fresh'], isTrue);
    expect(c.status, VideoTaskStatus.running);
    gates.removeLast().complete(<String, Object?>{
      'files': <String>['/tmp/out/c.mp4'],
    });
    await settle();
    expect(c.status, VideoTaskStatus.done);

    // Desktop equivalent turns --continue into --no-continue + overwrite.
    final freshArgs = VideoEngine.downloadArgs(
      url: 'https://youtu.be/x',
      outputDir: '/d',
      quality: 'best',
      audioFormat: 'mp3',
      subtitles: false,
      playlist: false,
      fresh: true,
    );
    expect(freshArgs, containsAll(<String>['--no-continue', '--force-overwrites']));
    expect(freshArgs, isNot(contains('--continue')));

    engine.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  testWidgets('cancel and remove delete the task files from the download folder',
      (tester) async {
    const channel = MethodChannel('odm.app/video');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final gates = <Completer<Map<String, Object?>>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return <String, Object?>{'state': 'ready', 'error': null};
        case 'download':
          final gate = Completer<Map<String, Object?>>();
          gates.add(gate);
          return gate.future;
        case 'pause':
          final gate = gates.removeLast();
          if (!gate.isCompleted) {
            gate.completeError(
              PlatformException(code: 'paused', message: 'paused'),
            );
          }
          return true;
        case 'cancel':
          final gate = gates.removeLast();
          if (!gate.isCompleted) {
            gate.completeError(
              PlatformException(code: 'cancelled', message: 'cancelled'),
            );
          }
          return true;
      }
      return null;
    });
    final dir = Directory.systemTemp.createTempSync('odm_video_cleanup_');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> settle() async {
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        });
      }
    }

    final engine = VideoEngine(channel: channel, android: true);
    await tester.pump();

    // Cancel: every file carrying the video's `[id]` (final, `.part`,
    // HLS fragment parts) is removed; other videos are untouched.
    final keep = File('${dir.path}/Other [zzz999].mp4')
      ..writeAsStringSync('keep');
    final finalFile = File('${dir.path}/Song [abc123].mp4');
    final partFile = File('${dir.path}/Song [abc123].f136.mp4.part');
    final fragFile = File('${dir.path}/Song [abc123].f140.mp4.part-Frag1');
    for (final f in <File>[finalFile, partFile, fragFile]) {
      f.writeAsStringSync('x');
    }
    // No explicit videoId: the YouTube link still lets cleanup find the id
    // (also covers tasks saved by older versions).
    final a = engine.startDownload(
      url: 'https://www.youtube.com/watch?v=abc123',
      title: 'Song',
      quality: 'best',
      audioFormat: 'mp3',
      subtitles: false,
      playlist: false,
      outputDir: dir.path,
    );
    await settle();
    await engine.cancel(a.id);
    await settle();
    expect(a.status, VideoTaskStatus.cancelled);
    expect(finalFile.existsSync(), isFalse);
    expect(partFile.existsSync(), isFalse);
    expect(fragFile.existsSync(), isFalse);
    expect(keep.existsSync(), isTrue);

    // Cancel from paused also discards the partial files.
    final partB = File('${dir.path}/Clip [def456].mp4.part')
      ..writeAsStringSync('x');
    final b = engine.startDownload(
      url: 'https://youtu.be/def456',
      title: 'Clip',
      quality: 'best',
      audioFormat: 'mp3',
      subtitles: false,
      playlist: false,
      outputDir: dir.path,
      videoId: 'def456',
    );
    await settle();
    await engine.pause(b.id);
    await settle();
    expect(b.status, VideoTaskStatus.paused);
    expect(partB.existsSync(), isTrue);
    unawaited(engine.cancel(b.id));
    await settle();
    expect(b.status, VideoTaskStatus.cancelled);
    expect(partB.existsSync(), isFalse);

    // «إزالة» on a paused/failed task deletes its partial file and removes
    // the entry from the list.
    final partC = File('${dir.path}/Talk [ghi789].mp4.part')
      ..writeAsStringSync('x');
    final c = engine.startDownload(
      url: 'https://youtu.be/ghi789',
      title: 'Talk',
      quality: 'best',
      audioFormat: 'mp3',
      subtitles: false,
      playlist: false,
      outputDir: dir.path,
      videoId: 'ghi789',
    );
    await settle();
    await engine.pause(c.id);
    await settle();
    expect(c.status, VideoTaskStatus.paused);
    unawaited(engine.removeTask(c.id, deleteFiles: true));
    await settle();
    expect(engine.tasks.any((t) => t.id == c.id), isFalse);
    expect(partC.existsSync(), isFalse);
    expect(keep.existsSync(), isTrue);

    engine.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  testWidgets('video tasks are persisted across app restarts', (tester) async {
    const channel = MethodChannel('odm.app/video');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final gates = <Completer<Map<String, Object?>>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return <String, Object?>{'state': 'ready', 'error': null};
        case 'download':
          final gate = Completer<Map<String, Object?>>();
          gates.add(gate);
          return gate.future;
        case 'pause':
          final gate = gates.removeLast();
          if (!gate.isCompleted) {
            gate.completeError(
              PlatformException(code: 'paused', message: 'متوقف مؤقتًا'),
            );
          }
          return true;
      }
      return null;
    });
    final dir = Directory.systemTemp.createTempSync('odm_video_tasks_');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    final first = VideoEngine(channel: channel, android: true);
    await tester.runAsync(() async {
      await first.attachStorage(dir.path);
    });
    final task = first.startDownload(
      url: 'https://youtu.be/abc',
      title: 'مقطع طويل',
      quality: 'best',
      audioFormat: 'mp3',
      subtitles: true,
      playlist: false,
      outputDir: '/tmp/out',
      formatId: '137',
      formatHasVideo: true,
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await first.pause(task.id);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    final tasksFile = File('${dir.path}/video_tasks.json');
    for (var i = 0; i < 60 && !tasksFile.existsSync(); i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
    }
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
    }
    expect(task.status, VideoTaskStatus.paused);
    expect(tasksFile.existsSync(), isTrue);
    first.dispose();

    // Fresh engine, as after the app is killed and reopened.
    final second = VideoEngine(channel: channel, android: true);
    await tester.runAsync(() async {
      await second.attachStorage(dir.path);
    });
    expect(second.tasks, hasLength(1));
    final restored = second.tasks.single;
    expect(restored.id, task.id);
    expect(restored.title, 'مقطع طويل');
    expect(restored.status, VideoTaskStatus.paused);
    expect(restored.formatId, '137');
    expect(restored.formatHasVideo, isTrue);
    expect(restored.subtitles, isTrue);

    // Resuming the restored task re-invokes the same download.
    await second.resume(restored.id);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(gates, hasLength(1));
    expect(gates.last.isCompleted, isFalse);
    gates.last.complete(<String, Object?>{
      'files': <String>['/tmp/out/video.mp4'],
    });
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(restored.status, VideoTaskStatus.done);

    second.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });
}
