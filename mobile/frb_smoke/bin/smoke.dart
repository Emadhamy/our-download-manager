// Pure-Dart end-to-end smoke test for the ODM Flutter Rust Bridge bindings.
//
// Run from the repository (requires the Rust cdylib to be built):
//   cd mobile/frb_smoke
//   dart run bin/smoke.dart
//
// PLATFORM REQUIREMENT: the Rust library and the Dart VM must share the same
// libc/ABI. On a normal Linux/macOS dev machine `cargo build -p odm-bridge`
// is enough. On this Android device (Bionic-only Rust toolchain vs glibc Dart
// SDK) use the proot Ubuntu container recipe instead — see
// crates/odm-bridge/README.md and scripts/build-gnu.sh:
//
//   ./scripts/build-gnu.sh build   # → target-gnu/debug/libodm_bridge.so
//   ODM_SMOKE_LIB_DIR=$PWD/../../target-gnu/debug/ dart run bin/smoke.dart
//
// Verified on-device 2026-12-17: all 28 checks pass.
//
// It exercises the whole stack without Flutter:
//   1. loads `libodm_bridge.so` and initialises the bridge (temp SQLite db)
//   2. checks version + connection presets (4/8/16/32)
//   3. serves a deterministic payload over a local HTTP server with Range
//   4. downloads it with 8 connections through the bridge, polls progress,
//      verifies the reassembled file byte-for-byte
//   5. exercises the queue API (create / add / list / remove-item / remove)
//   6. exercises encryption (password set/check, encrypt/decrypt round trip,
//      wrong-password rejection)

import 'dart:async';
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart';

import 'package:odm_frbsmoke/api.dart';
import 'package:odm_frbsmoke/dto.dart';
import 'package:odm_frbsmoke/frb_generated.dart';

int failures = 0;

void check(bool ok, String label) {
  print('${ok ? "PASS" : "FAIL"}: $label');
  if (!ok) failures++;
}

Future<void> main() async {
  // ---------------------------------------------------------------
  // 1. Load the Rust library and initialise both layers.
  // ---------------------------------------------------------------
  final scriptDir = File.fromUri(Platform.script).parent.parent;
  final repoRoot = scriptDir.parent.parent.path;
  // Override with ODM_SMOKE_LIB_DIR to point at a specific build, e.g. the
  // glibc cross-build: target/aarch64-unknown-linux-gnu/debug/
  final libDir = Platform.environment['ODM_SMOKE_LIB_DIR'] ??
      '$repoRoot/target/debug/';
  final library = await loadExternalLibrary(
    ExternalLibraryLoaderConfig(
      stem: 'odm_bridge',
      ioDirectory: libDir.endsWith('/') ? libDir : '$libDir/',
      webPrefix: 'pkg/',
    ),
  );
  await OdmBridge.init(externalLibrary: library);

  final tmp = await Directory.systemTemp.createTemp('odm_smoke_');
  await bridgeInit(dbPath: '${tmp.path}/smoke.db', startScheduler: false);
  check(await bridgeIsInitialized(), 'bridge initialised');

  final version = await bridgeVersion();
  check(version.isNotEmpty, 'version = $version');

  final presets = (await bridgeConnectionPresets()).toList();
  check(
    presets.length == 4 && presets[0] == 4 && presets[3] == 32,
    'connection presets = $presets',
  );

  // ---------------------------------------------------------------
  // 2. Local HTTP server with Range support + deterministic payload.
  // ---------------------------------------------------------------
  // 24 MiB so the download takes long enough to emit several live stream
  // events (progress ticks every 100–250 ms) after subscribing.
  final payload =
      Uint8List.fromList(List.generate(24 * 1024 * 1024 + 7, (i) => i % 251));
  final server = await spawnServer(payload);
  final baseUrl = 'http://127.0.0.1:${server.port}/payload.bin';

  // ---------------------------------------------------------------
  // 3. Probe.
  // ---------------------------------------------------------------
  final probe = await bridgeProbe(url: baseUrl);
  check(probe.supportsRanges, 'probe: ranges supported (${probe.protocol})');
  check(
    probe.sizeBytes?.toInt() == payload.length,
    'probe: size = ${probe.sizeBytes}',
  );

  // ---------------------------------------------------------------
  // 4. Multi-connection download + progress polling + verification.
  // ---------------------------------------------------------------
  final destination = '${tmp.path}/payload.bin';
  final id = await bridgeStartDownload(
    url: baseUrl,
    destination: destination,
    options: const BridgeDownloadOptions(
      connections: 8,
      category: 'general',
      priority: 'normal',
    ),
  );
  check(id.isNotEmpty, 'download started (id = $id)');

  // Live event stream (StreamSink): subscribe immediately after starting so
  // progress/completed events are captured.
  final streamEvents = <BridgeEvent>[];
  final subscription =
      bridgeSubscribeEvents(id: id).listen(streamEvents.add);

  final deadline = DateTime.now().add(const Duration(seconds: 120));
  BridgeDownload? finalDownload;
  var lastPercent = -1.0;
  while (DateTime.now().isBefore(deadline)) {
    final download = await bridgeGetDownload(id: id);
    if (download == null) break;
    final percent = download.progressPercent.roundToDouble();
    if (percent != lastPercent) {
      lastPercent = percent.toInt().toDouble();
      print('  … ${download.downloaded} / ${download.totalSize} bytes '
          '(${download.progressPercent.toStringAsFixed(1)}%)');
    }
    if (download.isTerminal) {
      finalDownload = download;
      break;
    }
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }

  check(finalDownload != null, 'download reached a terminal state');
  check(
    finalDownload?.status == 'completed',
    'status = ${finalDownload?.status} (error: ${finalDownload?.errorMessage})',
  );

  final finalPath = finalDownload?.destination ?? destination;
  final written = File(finalPath).readAsBytesSync();
  check(written.length == payload.length, 'file length = ${written.length}');
  var contentsMatch = written.length == payload.length;
  if (contentsMatch) {
    for (var i = 0; i < payload.length; i++) {
      if (written[i] != payload[i]) {
        contentsMatch = false;
        break;
      }
    }
  }
  check(contentsMatch, 'file contents match the payload byte-for-byte');
  check(
    !File('$finalPath.part').existsSync(),
    '.part file cleaned up after completion',
  );

  // ---------------------------------------------------------------
  // 4b. Live event stream verification.
  // ---------------------------------------------------------------
  // Let any in-flight events arrive, then stop listening.
  await Future<void>.delayed(const Duration(milliseconds: 500));
  await subscription.cancel();

  final sawProgress =
      streamEvents.whereType<BridgeEvent_Progress>().length;
  final sawCompleted =
      streamEvents.any((e) => e is BridgeEvent_Completed);
  check(
    sawProgress > 0,
    'stream received $sawProgress progress event(s) '
        '(${streamEvents.length} total)',
  );
  check(sawCompleted, 'stream received the completed event');

  // Progress must never go backwards within the stream.
  var monotonic = true;
  var lastDownloaded = BigInt.zero;
  for (final event in streamEvents) {
    if (event is BridgeEvent_Progress) {
      if (event.downloaded < lastDownloaded) monotonic = false;
      lastDownloaded = event.downloaded;
    }
  }
  check(monotonic, 'stream progress is monotonic');
  check(
    streamEvents.every((e) => e.downloadId == id),
    'all stream events belong to this download',
  );

  // ---------------------------------------------------------------
  // 5. Queue lifecycle.
  // ---------------------------------------------------------------
  final queueId = await bridgeQueueCreate(
    name: 'smoke-queue',
    maxConcurrent: 2,
    schedule: BridgeSchedule.daily(hour: 3, minute: 15),
    finishAction: 'none',
    startOnStartup: false,
  );
  check(queueId.toInt() > 0, 'queue created (id = $queueId)');

  await bridgeQueueAdd(queue: 'smoke-queue', downloadId: id);
  var queues = await bridgeQueueList();
  var queue = queues.where((q) => q.name == 'smoke-queue').toList();
  check(
    queue.length == 1 &&
        queue.single.items.length == 1 &&
        queue.single.items.single.downloadId == id &&
        queue.single.items.single.downloadStatus == 'completed',
    'queue item added (status visible: '
        '${queue.isNotEmpty ? queue.single.items.single.downloadStatus : "?"})',
  );

  // Duplicate add must throw.
  var duplicateRejected = false;
  try {
    await bridgeQueueAdd(queue: 'smoke-queue', downloadId: id);
  } catch (_) {
    duplicateRejected = true;
  }
  check(duplicateRejected, 'duplicate queue add rejected');

  await bridgeQueueRemoveItem(queue: 'smoke-queue', downloadId: id);
  queues = await bridgeQueueList();
  queue = queues.where((q) => q.name == 'smoke-queue').toList();
  check(
    queue.length == 1 && queue.single.items.isEmpty,
    'queue item removed',
  );

  await bridgeQueueRemove(queue: 'smoke-queue');
  queues = await bridgeQueueList();
  check(
    queues.every((q) => q.name != 'smoke-queue'),
    'queue removed',
  );

  // ---------------------------------------------------------------
  // 6. Encryption lifecycle.
  // ---------------------------------------------------------------
  check(!(await bridgePasswordConfigured()), 'password not configured yet');

  await bridgePasswordSet(password: 'smoke-test-pass');
  check(await bridgePasswordConfigured(), 'password configured after set');
  check(
    await bridgePasswordCheck(password: 'smoke-test-pass'),
    'correct password checks out',
  );
  check(
    !(await bridgePasswordCheck(password: 'wrong-pass')),
    'wrong password rejected by check',
  );

  final secretContent = 'top secret ODM data — ${DateTime.now().toIso8601String()}';
  final secret = File('${tmp.path}/secret.txt')..writeAsStringSync(secretContent);
  final encryptedPath = await bridgeEncryptFile(
    path: secret.path,
    password: 'smoke-test-pass',
    output: null,
    removeOriginal: true,
  );
  check(encryptedPath.endsWith('.enc'), 'encrypted into $encryptedPath');
  check(!File(secret.path).existsSync(), 'original removed after encrypt');

  final cipherBytes = File(encryptedPath).readAsBytesSync();
  final cipherText = String.fromCharCodes(cipherBytes);
  check(
    !cipherText.contains('top secret'),
    'ciphertext does not leak the plaintext',
  );

  // Wrong password must be rejected before touching the file.
  final secret2 = File('${tmp.path}/secret2.txt')..writeAsStringSync('x');
  var wrongPasswordThrew = false;
  try {
    await bridgeEncryptFile(
      path: secret2.path,
      password: 'wrong-pass',
      output: null,
      removeOriginal: false,
    );
  } catch (_) {
    wrongPasswordThrew = true;
  }
  check(wrongPasswordThrew, 'wrong password throws on encrypt');
  check(
    secret2.existsSync() && !File('${secret2.path}.enc').existsSync(),
    'wrong password left the file untouched',
  );
  secret2.deleteSync();

  final decryptedPath = await bridgeDecryptFile(
    path: encryptedPath,
    password: 'smoke-test-pass',
    output: null,
    removeEncrypted: true,
  );
  check(
    File(decryptedPath).readAsStringSync() == secretContent,
    'decrypted content matches the original',
  );
  check(
    !File(encryptedPath).existsSync(),
    'encrypted copy removed after decrypt',
  );

  // ---------------------------------------------------------------
  // 7. Cleanup.
  // ---------------------------------------------------------------
  await bridgeStopScheduler();
  server.close(force: true);
  await tmp.delete(recursive: true);
  OdmBridge.dispose();

  print('');
  if (failures == 0) {
    print('ALL SMOKE TESTS PASSED ✅');
    exit(0);
  } else {
    print('$failures SMOKE TEST FAILURE(S) ❌');
    exit(1);
  }
}

/// Minimal HTTP/1.1 server with byte-range support (mirrors the Rust
/// integration test server).
Future<HttpServer> spawnServer(List<int> body) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  unawaited(() async {
    await for (final request in server) {
      try {
        var start = 0;
        var end = body.length - 1;
        var partial = false;
        final range = request.headers.value('range');

        if (range != null && range.startsWith('bytes=')) {
          final spec = range.substring('bytes='.length);
          final dash = spec.indexOf('-');
          if (dash >= 0) {
            start = int.tryParse(spec.substring(0, dash)) ?? 0;
            final last = spec.substring(dash + 1);
            if (last.isNotEmpty) {
              end = int.tryParse(last) ?? end;
            }
            if (end > body.length - 1) end = body.length - 1;
            partial = start < body.length && start <= end;
          }
        }

        await request.drain<void>();

        if (range != null && !partial && start >= body.length) {
          request.response
            ..statusCode = HttpStatus.requestedRangeNotSatisfiable
            ..headers.set('content-range', 'bytes */${body.length}')
            ..headers.contentLength = 0;
          await request.response.close();
          continue;
        }

        final slice = partial ? body.sublist(start, end + 1) : body;
        request.response.statusCode =
            partial ? HttpStatus.partialContent : HttpStatus.ok;
        if (partial) {
          request.response.headers
              .set('content-range', 'bytes $start-$end/${body.length}');
        }
        request.response.headers
          ..contentLength = slice.length
          ..set('accept-ranges', 'bytes')
          ..contentType = ContentType('application', 'octet-stream');
        if (request.method != 'HEAD') {
          // Throttle the body: the engine's progress reporter ticks every
          // 250 ms, and an unthrottled loopback download finishes in ~200 ms
          // (no progress events to observe). ~1.7 s per segment gives the
          // live stream several events to deliver.
          request.response.bufferOutput = false;
          const chunkSize = 64 * 1024;
          for (var offset = 0; offset < slice.length; offset += chunkSize) {
            final chunkEnd =
                offset + chunkSize > slice.length ? slice.length : offset + chunkSize;
            request.response.add(slice.sublist(offset, chunkEnd));
            await Future<void>.delayed(const Duration(milliseconds: 35));
          }
        }
        await request.response.close();
      } catch (_) {
        try {
          await request.response.close();
        } catch (_) {}
      }
    }
  }());
  return server;
}
