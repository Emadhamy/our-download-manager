// Built-in folder browser fallback for «فتح المجلد».
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:odm_app/screens/folder_screen.dart';
import 'package:odm_app/theme/theme.dart';

Future<void> _settle(WidgetTester tester, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('folder browser lists files and opens one on tap',
      (tester) async {
    late Directory dir;
    late File song;
    late File clip;
    // Real file IO must run in the real async zone in widget tests.
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('odm_folder_test_');
      song = File('${dir.path}/song.mp3');
      await song.writeAsBytes(List<int>.filled(2048, 0));
      clip = File('${dir.path}/clip.mp4');
      await clip.writeAsBytes(List<int>.filled(4096, 0));
    });
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    final opened = <String>[];
    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: FolderScreen(
        path: dir.path,
        opener: (path) async {
          opened.add(path);
          return true;
        },
      ),
    ));
    // Each real IO await (exists → list → stat per file) needs a real-async
    // slice followed by a pump to flush its continuation.
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump();
    }
    await _settle(tester);

    expect(find.text('song.mp3'), findsOneWidget);
    expect(find.text('clip.mp4'), findsOneWidget);
    expect(find.text('2.0 KB'), findsOneWidget);
    expect(find.text('4.0 KB'), findsOneWidget);
    expect(find.text('2 ملف'), findsOneWidget);

    await tester.tap(find.text('song.mp3'));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await _settle(tester, 4);

    expect(opened, isNotEmpty);
    expect(opened.first, song.path);

    await tester.pumpWidget(const SizedBox());
    await _settle(tester, 2);
  });
}
