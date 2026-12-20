// Regression tests for dialog lifecycle: the URL-update dialog used to
// dispose its TextEditingController while the dialog exit animation was
// still running, causing a red screen in debug builds.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:odm_app/bridge/dto.dart';
import 'package:odm_app/data/downloads_controller.dart';
import 'package:odm_app/theme/theme.dart';
import 'package:odm_app/widgets/download_card.dart';

class _FakeController extends DownloadsController {
  bool removed = false;
  bool? removedDeleteFiles;
  String? updatedId;
  String? updatedUrl;
  String? renamedId;
  String? renamedName;

  @override
  Future<void> remove(String id, {bool deleteFiles = true}) async {
    removed = true;
    removedDeleteFiles = deleteFiles;
  }

  @override
  Future<void> updateUrl(String id, String url) async {
    updatedId = id;
    updatedUrl = url;
  }

  @override
  Future<String> rename(String id, String name) async {
    renamedId = id;
    renamedName = name;
    return '/storage/emulated/0/Download/ODM/$name';
  }
}

BridgeDownload _download({String status = 'paused'}) => BridgeDownload(
      id: 'id-1',
      url: 'https://example.com/files/very-long-name.apk',
      finalUrl: 'https://example.com/files/very-long-name.apk',
      destination: '/storage/emulated/0/Download/ODM/very-long-name.apk',
      partPath: '/storage/emulated/0/Download/ODM/very-long-name.apk.part',
      totalSize: BigInt.from(50469783),
      downloaded: BigInt.from(12000000),
      status: status,
      category: 'programs',
      priority: 'normal',
      maxConnections: 8,
      tags: const <String>[],
      createdAt: '2026-12-18T01:00:00Z',
      updatedAt: '2026-12-18T01:00:00Z',
      progressPercent: 23.7,
      isTerminal: status == 'failed' || status == 'cancelled',
      isResumable: true,
    );

Future<void> _pumpCard(WidgetTester tester, _FakeController controller,
    {String status = 'paused'}) async {
  await tester.pumpWidget(MaterialApp(
    theme: OdmTheme.dark,
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 360,
          child: DownloadCard(download: _download(status: status), controller: controller),
        ),
      ),
    ),
  ));
}

void main() {
  testWidgets('update-link dialog can cancel, reject invalid and confirm', (tester) async {
    final controller = _FakeController();
    addTearDown(controller.dispose);
    await _pumpCard(tester, controller);

    await tester.tap(find.byIcon(Icons.link_rounded));
    await tester.pumpAndSettle();
    expect(find.text('تحديث الرابط'), findsOneWidget);

    // Invalid URL: closes dialog, shows a warning, no exception.
    await tester.enterText(find.byType(TextField), 'not a url');
    await tester.tap(find.text('تحديث ومتابعة'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('الرابط غير صالح'), findsOneWidget);
    expect(controller.updatedUrl, isNull);

    // Cancel path.
    await tester.tap(find.byIcon(Icons.link_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Confirm path: controller receives the cleaned URL.
    await tester.tap(find.byIcon(Icons.link_rounded));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'example.com/files/new-link.apk');
    await tester.tap(find.text('تحديث ومتابعة'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(controller.updatedId, 'id-1');
    expect(controller.updatedUrl, 'https://example.com/files/new-link.apk');
  });

  testWidgets('remove dialog asks before deleting files', (tester) async {
    final controller = _FakeController();
    addTearDown(controller.dispose);
    await _pumpCard(tester, controller);

    // First open and cancel: nothing removed.
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('إزالة التحميل'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(controller.removed, isFalse);
    expect(tester.takeException(), isNull);

    // Remove from list only.
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إزالة من القائمة'));
    await tester.pumpAndSettle();
    expect(controller.removed, isTrue);
    expect(controller.removedDeleteFiles, isFalse);

    // Delete files too.
    controller
      ..removed = false
      ..removedDeleteFiles = null;
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حذف الملف'));
    await tester.pumpAndSettle();
    expect(controller.removed, isTrue);
    expect(controller.removedDeleteFiles, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rename dialog validates name and renames a completed file', (tester) async {
    final controller = _FakeController();
    addTearDown(controller.dispose);
    await _pumpCard(tester, controller, status: 'completed');

    // Completed cards expose open + rename + remove.
    expect(find.byIcon(Icons.open_in_new_rounded), findsOneWidget);
    expect(find.byIcon(Icons.edit_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pumpAndSettle();
    expect(find.text('إعادة التسمية'), findsOneWidget);

    // Reject a name containing a path separator.
    await tester.enterText(find.byType(TextField), 'bad/name.apk');
    await tester.tap(find.text('حفظ الاسم'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('الاسم غير صالح'), findsOneWidget);
    expect(controller.renamedName, isNull);

    // Valid name reaches the controller.
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'new-name.apk');
    await tester.tap(find.text('حفظ الاسم'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(controller.renamedId, 'id-1');
    expect(controller.renamedName, 'new-name.apk');

    // Cancel path leaves everything untouched.
    controller.renamedName = null;
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(controller.renamedName, isNull);
    expect(tester.takeException(), isNull);
  });
}
