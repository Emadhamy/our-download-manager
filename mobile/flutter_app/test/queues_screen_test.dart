import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:odm_app/bridge/dto.dart';
import 'package:odm_app/data/downloads_controller.dart';
import 'package:odm_app/screens/queues_screen.dart';
import 'package:odm_app/theme/theme.dart';

class _FakeDownloads extends DownloadsController {
  _FakeDownloads(this._items);
  final List<BridgeDownload> _items;

  @override
  List<BridgeDownload> get downloads => _items;

  @override
  Future<void> refresh() async {}
}

class _FakeApi extends QueuesApi {
  _FakeApi(this.queues);

  List<BridgeQueue> queues;
  final List<String> started = <String>[];
  final List<String> stopped = <String>[];
  final List<String> removed = <String>[];
  final List<(String, String)> added = <(String, String)>[];
  final List<(String, String)> removedItems = <(String, String)>[];
  Map<String, Object?>? created;

  @override
  Future<List<BridgeQueue>> list() async => queues;

  @override
  Future<void> start(String queue) async {
    started.add(queue);
  }

  @override
  Future<void> stop(String queue) async {
    stopped.add(queue);
  }

  @override
  Future<void> remove(String queue) async {
    removed.add(queue);
    queues = queues.where((q) => q.id.toString() != queue).toList();
  }

  @override
  Future<void> addItem(String queue, String downloadId) async {
    added.add((queue, downloadId));
  }

  @override
  Future<void> removeItem(String queue, String downloadId) async {
    removedItems.add((queue, downloadId));
  }

  @override
  Future<void> create({
    required String name,
    required int maxConcurrent,
    required BridgeSchedule schedule,
    required String finishAction,
    required bool startOnStartup,
  }) async {
    created = <String, Object?>{
      'name': name,
      'maxConcurrent': maxConcurrent,
      'schedule': schedule,
      'finishAction': finishAction,
      'startOnStartup': startOnStartup,
    };
  }
}

BridgeDownload _download(String id, String name, String status) => BridgeDownload(
      id: id,
      url: 'https://example.com/$name',
      finalUrl: 'https://example.com/$name',
      destination: '/storage/emulated/0/Download/ODM/$name',
      partPath: '/storage/emulated/0/Download/ODM/$name.part',
      totalSize: BigInt.from(1000),
      downloaded: BigInt.from(100),
      status: status,
      category: 'general',
      priority: 'normal',
      maxConnections: 8,
      tags: const <String>[],
      createdAt: '2026-12-18T01:00:00Z',
      updatedAt: '2026-12-18T01:00:00Z',
      progressPercent: 10,
      isTerminal: status == 'completed',
      isResumable: status != 'completed',
    );

BridgeQueue _queue() => BridgeQueue(
      id: 1,
      name: 'تحميلات الليل',
      maxConcurrent: 2,
      schedule: const BridgeSchedule.daily(hour: 2, minute: 30),
      finishAction: 'exit_app',
      startOnStartup: true,
      createdAt: '2026-12-18T01:00:00Z',
      items: const <BridgeQueueItem>[
        BridgeQueueItem(
          id: 10,
          queueId: 1,
          downloadId: 'd1',
          position: 0,
          downloadStatus: 'downloading',
          fileName: 'movie.mp4',
        ),
      ],
    );

void main() {
  testWidgets('queues screen lists queues and runs start/stop/add/remove', (tester) async {
    tester.view.physicalSize = const Size(400, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final downloads = _FakeDownloads(<BridgeDownload>[
      _download('d1', 'movie.mp4', 'downloading'),
      _download('d2', 'song.mp3', 'paused'),
      _download('d3', 'done.zip', 'completed'),
    ]);
    final api = _FakeApi(<BridgeQueue>[_queue()]);
    addTearDown(downloads.dispose);

    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      home: QueuesScreen(downloads: downloads, api: api),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('الطوابير'), findsOneWidget);
    expect(find.text('تحميلات الليل'), findsOneWidget);
    expect(find.text('يوميًا 02:30'), findsOneWidget);
    expect(find.text('إغلاق التطبيق'), findsOneWidget);
    expect(find.text('movie.mp4'), findsOneWidget);
    expect(find.text('جارٍ التحميل'), findsOneWidget);

    await tester.tap(find.text('ابدأ'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.started, <String>['1']);

    await tester.tap(find.text('إيقاف'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.stopped, <String>['1']);

    // Add an item: completed rows are not offered.
    await tester.tap(find.text('إضافة تحميل'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('song.mp3'), findsOneWidget);
    expect(find.text('done.zip'), findsNothing);
    await tester.tap(find.text('song.mp3'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.added, <(String, String)>[('1', 'd2')]);

    // Remove the item from the queue.
    await tester.tap(find.byTooltip('شيل من الطابور'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.removedItems, <(String, String)>[('1', 'd1')]);

    // Create a queue through the editor sheet.
    await tester.tap(find.text('طابور جديد'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.enterText(find.byType(TextField).first, 'ليل');
    await tester.tap(find.text('يوميًا'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('إنشاء الطابور'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(api.created, isNotNull);
    expect(api.created!['name'], 'ليل');
    expect(api.created!['maxConcurrent'], 2);
    expect(api.created!['schedule'], const BridgeSchedule.daily(hour: 2, minute: 0));
    expect(api.created!['finishAction'], 'none');
    expect(api.created!['startOnStartup'], isTrue);

    // Delete the queue after confirmation.
    await tester.tap(find.byTooltip('حذف الطابور'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('حذف الطابور'), findsWidgets);
    await tester.tap(find.text('حذف'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.removed, <String>['1']);

    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}
