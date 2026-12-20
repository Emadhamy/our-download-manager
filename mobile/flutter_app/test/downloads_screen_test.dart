// Widget tests for the main screen: search box and status filter chips.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:odm_app/bridge/dto.dart';
import 'package:odm_app/data/downloads_controller.dart';
import 'package:odm_app/screens/downloads_screen.dart';
import 'package:odm_app/l10n/odm_strings.dart';
import 'package:odm_app/theme/theme.dart';
import 'package:odm_app/widgets/download_card.dart';

class _ListController extends DownloadsController {
  _ListController(this._items);
  final List<BridgeDownload> _items;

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
}

BridgeDownload _item(String id, String name, String status) => BridgeDownload(
      id: id,
      url: 'https://example.com/files/$name',
      finalUrl: 'https://example.com/files/$name',
      destination: '/storage/emulated/0/Download/ODM/$name',
      partPath: '/storage/emulated/0/Download/ODM/$name.part',
      totalSize: BigInt.from(1000000),
      downloaded: status == 'completed' ? BigInt.from(1000000) : BigInt.from(250000),
      status: status,
      category: 'general',
      priority: 'normal',
      maxConnections: 8,
      tags: const <String>[],
      createdAt: '2026-12-18T01:00:00Z',
      updatedAt: '2026-12-18T01:00:00Z',
      progressPercent: status == 'completed' ? 100 : 25,
      isTerminal: status == 'completed',
      isResumable: status != 'completed',
    );

void main() {
  testWidgets('search and status chips filter the download list', (tester) async {
    final controller = _ListController(<BridgeDownload>[
      _item('1', 'alpha-archive.zip', 'downloading'),
      _item('2', 'beta-setup.apk', 'completed'),
      _item('3', 'gamma-image.iso', 'failed'),
    ]);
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
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(DownloadCard), findsNWidgets(3));
    expect(find.text('الكل · 3'), findsOneWidget);
    expect(find.text('بيتحمّل · 1'), findsOneWidget);
    expect(find.text('مكتمل · 1'), findsOneWidget);
    expect(find.text('فشل · 1'), findsOneWidget);
    expect(find.text('موقوف · 0'), findsOneWidget);

    // Search by file name.
    await tester.enterText(find.byType(TextField), 'beta');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(DownloadCard), findsOneWidget);
    expect(find.text('beta-setup.apk'), findsOneWidget);
    expect(find.text('alpha-archive.zip'), findsNothing);

    // Search also matches the URL.
    await tester.enterText(find.byType(TextField), 'gamma-image');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(DownloadCard), findsOneWidget);
    expect(find.text('gamma-image.iso'), findsOneWidget);

    // Clear search, then filter by status chip.
    await tester.enterText(find.byType(TextField), '');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(DownloadCard), findsNWidgets(3));

    await tester.tap(find.text('مكتمل · 1'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(DownloadCard), findsOneWidget);
    expect(find.text('beta-setup.apk'), findsOneWidget);

    await tester.tap(find.text('بيتحمّل · 1'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(DownloadCard), findsOneWidget);
    expect(find.text('alpha-archive.zip'), findsOneWidget);

    // No matches → friendly empty state with a reset button.
    await tester.enterText(find.byType(TextField), 'zzz-no-such-file');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(DownloadCard), findsNothing);
    expect(find.text('مفيش نتائج مطابقة'), findsOneWidget);

    await tester.tap(find.text('مسح البحث والفلترة'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(DownloadCard), findsNWidgets(3));

    expect(tester.takeException(), isNull);
  });

  testWidgets('search ignores case/spaces and paused is not counted as active', (tester) async {
    final controller = _ListController(<BridgeDownload>[
      _item('4', 'MisterDownloadManager-0.6.0.apk', 'paused'),
    ]);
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
    await tester.pump(const Duration(milliseconds: 300));

    // A paused file is NOT active: chip and stats strip must agree.
    expect(find.text('بيتحمّل · 0'), findsOneWidget);
    expect(find.text('موقوف · 1'), findsOneWidget);
    expect(find.text('1 بيتحمّل'), findsNothing);

    // Case-insensitive and forgiving about spaces between words.
    await tester.enterText(find.byType(TextField), 'MISTER DO');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(DownloadCard), findsOneWidget);
    expect(find.textContaining('MisterDownloadManager'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'misterdo');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(DownloadCard), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'mIsTeR');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(DownloadCard), findsOneWidget);

    // Tapping the empty "بيتحمّل" filter shows the no-matches state (paused file
    // stays out of it), then reset brings it back.
    await tester.enterText(find.byType(TextField), '');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('بيتحمّل · 0'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(DownloadCard), findsNothing);
    expect(find.text('مفيش نتائج مطابقة'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow 360dp screen: chips wrap and actions do not crush the title', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = _ListController(<BridgeDownload>[
      _item('5', 'MisterDownloadManager-0.6.0-android-x86_64.apk', 'downloading'),
      _item('6', 'very-long-report-name-final-v2.pdf', 'completed'),
    ]);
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
    await tester.pump(const Duration(milliseconds: 300));

    // Every chip (including the last «ملغى · 0») is laid out on-screen, not
    // clipped off the edge by a horizontal scroller.
    for (final label in <String>[
      'الكل · 2',
      'بيتحمّل · 1',
      'مكتمل · 1',
      'موقوف · 0',
      'فشل · 0',
      'ملغى · 0',
    ]) {
      final finder = find.text(label);
      expect(finder, findsOneWidget);
      final rect = tester.getRect(finder);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(360));
    }

    // Title gets almost the full card width (icon 48 + gaps + padding), so a
    // long filename is not squeezed to a handful of characters by the buttons.
    final title = find.text('MisterDownloadManager-0.6.0-android-x86_64.apk');
    expect(title, findsOneWidget);
    expect(tester.getSize(title).width, greaterThan(210));

    // Tap the last chip to prove it is reachable on a narrow screen.
    await tester.tap(find.text('ملغى · 0'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(DownloadCard), findsNothing);

    expect(tester.takeException(), isNull);
  });

  testWidgets('completed card shows open and rename actions', (tester) async {
    final controller = _ListController(<BridgeDownload>[
      _item('2', 'beta-setup.apk', 'completed'),
    ]);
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
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byIcon(Icons.open_in_new_rounded), findsOneWidget);
    expect(find.byIcon(Icons.edit_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('english locale translates the chrome and flips to LTR', (tester) async {
    final controller = _ListController(<BridgeDownload>[
      _item('7', 'alpha-archive.zip', 'paused'),
    ]);
    addTearDown(controller.dispose);

    await tester.pumpWidget(MaterialApp(
      theme: OdmTheme.dark,
      locale: const Locale('en'),
      supportedLocales: const <Locale>[Locale('ar'), Locale('en')],
      localizationsDelegates: <LocalizationsDelegate<dynamic>>[
        OdmStrings.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: TickerMode(
        enabled: false,
        child: DownloadsScreen(
          controller: controller,
          onToggleTheme: () {},
          isDark: true,
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Downloads'), findsOneWidget);
    expect(find.text('All · 1'), findsOneWidget);
    expect(find.text('Paused · 1'), findsOneWidget);
    expect(find.text('Search by name or link…'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.text('Downloads'))),
      TextDirection.ltr,
    );
    expect(find.text('Downloads'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
