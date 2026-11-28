import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:hanabi_download_manager_x/services/app_logger_service.dart';
import 'package:hanabi_download_manager_x/services/kernel/kernel_interface.dart';
import 'package:hanabi_download_manager_x/services/kernel/neonsf/neonsf_kernel.dart';
import 'package:hanabi_download_manager_x/services/kernel/neonsf/neonsf_process_bridge.dart';
import 'package:hanabi_download_manager_x/services/kernel/neonsf/neonsf_task_storage.dart';
import 'package:hanabi_download_manager_x/services/kernel/next/config/download_config.dart';
import 'package:hanabi_download_manager_x/services/kernel/next/downloader/download_engine.dart';
import 'package:hanabi_download_manager_x/services/kernel/next/downloader/http_client.dart';
import 'package:hanabi_download_manager_x/services/kernel/next/models/task.dart';
import 'package:hanabi_download_manager_x/services/speed_history_service.dart';
import 'package:path/path.dart' as path;

import '../../../tool/download_test_server.dart';
import 'multi_env_lab_server.dart';

class _RunMetric {
  const _RunMetric({
    required this.ok,
    required this.ms,
    required this.size,
    required this.filePath,
    this.error,
    this.peakThreads = 1,
  });

  final bool ok;
  final double ms;
  final int size;
  final String filePath;
  final String? error;
  final int peakThreads;

  double get mibPerSec =>
      ms <= 0 ? 0 : (size / (1024 * 1024)) / (ms / 1000.0);
}

Future<bool> _verifyBytes(
  String filePath,
  int expectedSize, {
  int version = 1,
}) async {
  final f = File(filePath);
  if (!await f.exists() || await f.length() != expectedSize) return false;
  if (expectedSize == 0) return true;
  final raf = await f.open(mode: FileMode.read);
  try {
    var offset = 0;
    while (offset < expectedSize) {
      final len = min(512 * 1024, expectedSize - offset);
      final actual = await raf.read(len);
      if (actual.length != len) return false;
      final expected = DownloadTestPattern.bytes(offset, len, version: version);
      for (var i = 0; i < len; i++) {
        if (actual[i] != expected[i]) return false;
      }
      offset += len;
    }
    return true;
  } finally {
    await raf.close();
  }
}

Future<_RunMetric> _runNsfx({
  required String id,
  required String url,
  required Directory dir,
  required NsfxConfig config,
  Map<String, String>? headers,
  String? cookies,
  int? expectedSizeHint,
}) async {
  final filePath = path.join(dir.path, '$id.bin');
  final client = NsfxHttpClient(config);
  final task = Task(
    id: id,
    url: url,
    filename: '$id.bin',
    filepath: filePath,
    headers: headers,
    cookies: cookies,
    expectedSizeHint: expectedSizeHint,
  );
  final engine = DownloadEngine(
    config: config,
    httpClient: client,
    onProgress: (_) {},
    onComplete: (_) {},
    onError: (_) {},
  );
  final sw = Stopwatch()..start();
  try {
    await engine.startDownload(task);
  } finally {
    sw.stop();
    client.close();
  }
  final f = File(filePath);
  final len = await f.exists() ? await f.length() : 0;
  return _RunMetric(
    ok: task.status == TaskStatus.completed,
    ms: sw.elapsedMicroseconds / 1000.0,
    size: len,
    filePath: filePath,
    error: task.errorMessage,
    peakThreads: max(1, task.threadCount),
  );
}

Future<NeoNsfKernel> _startNeo(Directory home, DownloadConfig cfg) async {
  final kernel = NeoNsfKernel(
    bridge: NeoNsfProcessBridge(supervise: false),
    storage: NeoNsfTaskStorage(homePath: home.path),
  );
  await kernel.setConfig(cfg);
  expect(await kernel.start(), isTrue, reason: 'NeoNSF failed to start');
  return kernel;
}

Future<_RunMetric> _runNeo({
  required NeoNsfKernel kernel,
  required String name,
  required String url,
  required Directory dir,
  Map<String, dynamic>? headers,
  String? cookies,
  int? expectedSizeHint,
  Duration timeout = const Duration(seconds: 60),
}) async {
  var peak = 1;
  final done = Completer<DownloadTask>();
  String? id;
  final sub = kernel.onProgress.listen((t) {
    if (id != null && t.id == id) {
      if (t.threadCount > peak) peak = t.threadCount;
      if (!done.isCompleted &&
          (t.status == DownloadStatus.completed ||
              t.status == DownloadStatus.failed ||
              t.status == DownloadStatus.cancelled)) {
        done.complete(t);
      }
    }
  });
  final sw = Stopwatch()..start();
  try {
    id = await kernel.addDownload(
      url,
      name,
      saveDir: dir.path,
      headers: headers,
      cookies: cookies,
      expectedSizeHint: expectedSizeHint,
    );
    final t = await done.future.timeout(timeout);
    sw.stop();
    final f = File(t.filepath);
    final len = await f.exists() ? await f.length() : 0;
    return _RunMetric(
      ok: t.status == DownloadStatus.completed,
      ms: sw.elapsedMicroseconds / 1000.0,
      size: len,
      filePath: t.filepath,
      error: t.errorMessage,
      peakThreads: peak,
    );
  } finally {
    await sub.cancel();
  }
}

void main() {
  late LocalDownloadTestServer baseSrv;
  late MultiEnvLabServer lab;
  late Directory tmp;

  setUpAll(() {
    HttpOverrides.global = null;
    AppLoggerService().setConsoleOutputEnabled(false);
    AppLoggerService().setPersistenceEnabled(false);
    SpeedHistoryService().setPersistenceEnabled(false);
  });

  setUp(() async {
    NsfxHttpClient.clearAdaptivePolicyHints();
    NsfxHttpClient.clearSharedProxyState();
    baseSrv = LocalDownloadTestServer(port: 0, quiet: true);
    lab = MultiEnvLabServer();
    await Future.wait([baseSrv.start(), lab.start()]);
    tmp = await Directory.systemTemp.createTemp('hdmx_stress_');
  });

  tearDown(() async {
    await Future.wait([baseSrv.close(), lab.close()]);
    if (await tmp.exists()) {
      for (var attempt = 0; attempt < 5; attempt++) {
        try {
          await tmp.delete(recursive: true);
          break;
        } catch (_) {
          await Future<void>.delayed(const Duration(milliseconds: 80));
        }
      }
    }
  });

  test('Env 1: High-throughput 64 MiB multi-connection benchmark', () async {
    const size = 64 * 1024 * 1024;
    final url = baseSrv.baseUri
        .resolve('download/normal/64m.bin?resource=e1-64m')
        .toString();

    final nsfx = await _runNsfx(
      id: 'e1-nsfx',
      url: url,
      dir: tmp,
      config: NsfxConfig(mode: 'manual', threads: 8, segments: 8),
    );
    expect(nsfx.ok, isTrue, reason: nsfx.error);
    expect(await _verifyBytes(nsfx.filePath, size), isTrue);
    expect(await File('${nsfx.filePath}.nsfx_partial').exists(), isFalse);

    final neo = await _startNeo(tmp, DownloadConfig(threads: 8, globalMaxConnections: 16));
    try {
      final res = await _runNeo(
        kernel: neo,
        name: 'e1-neo.bin',
        url: url,
        dir: tmp,
        expectedSizeHint: size,
      );
      expect(res.ok, isTrue, reason: res.error);
      expect(await _verifyBytes(res.filePath, size), isTrue);
      expect(await File('${res.filePath}.neonsf.partial').exists(), isFalse);
      expect(await File('${res.filePath}.neonsf.state').exists(), isFalse);
      stdout.writeln(
        '[Env 1: 64MiB Local Fast] '
        'NSFX=${nsfx.mibPerSec.toStringAsFixed(1)} MiB/s (${nsfx.ms.toStringAsFixed(0)}ms) | '
        'NeoNSF=${res.mibPerSec.toStringAsFixed(1)} MiB/s (${res.ms.toStringAsFixed(0)}ms)',
      );
    } finally {
      await neo.stop();
    }
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('Env 2: Per-connection capped CDN (2 MiB/s/conn, 32 MiB, max 8 conns)',
      () async {
    const size = 32 * 1024 * 1024;
    const capBps = 2 * 1024 * 1024;
    final url = lab.uriA
        .resolve('throttled?size=$size&capBps=$capBps&resource=e2')
        .toString();

    lab.resetMetrics();
    final nsfx = await _runNsfx(
      id: 'e2-nsfx',
      url: url,
      dir: tmp,
      config: NsfxConfig(mode: 'manual', threads: 8, segments: 8),
    );
    final nsfxPeakConns = lab.maxActiveConnections;
    expect(nsfx.ok, isTrue, reason: nsfx.error);
    expect(await _verifyBytes(nsfx.filePath, size), isTrue);

    lab.resetMetrics();
    final neo = await _startNeo(tmp, DownloadConfig(threads: 8, globalMaxConnections: 16));
    try {
      final res = await _runNeo(
        kernel: neo,
        name: 'e2-neo.bin',
        url: url,
        dir: tmp,
        expectedSizeHint: size,
      );
      final neoPeakConns = lab.maxActiveConnections;
      expect(res.ok, isTrue, reason: res.error);
      expect(await _verifyBytes(res.filePath, size), isTrue);
      stdout.writeln(
        '[Env 2: CDN 2MiB/s/conn 32MiB (max 8)] '
        'NSFX=${nsfx.mibPerSec.toStringAsFixed(2)} MiB/s (${nsfx.ms.toStringAsFixed(0)}ms, peakConns=$nsfxPeakConns) | '
        'NeoNSF=${res.mibPerSec.toStringAsFixed(2)} MiB/s (${res.ms.toStringAsFixed(0)}ms, peakConns=$neoPeakConns)',
      );
      expect(nsfx.mibPerSec, greaterThan(4.0));
      expect(res.mibPerSec, greaterThan(3.0));
    } finally {
      await neo.stop();
    }
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('Env 3: No-Range, Chunked unknown-length, and 0B/1B edge files',
      () async {
    final neo = await _startNeo(tmp, DownloadConfig(threads: 4));
    try {
      const nrSize = 4 * 1024 * 1024;
      final nrUrl = baseSrv.baseUri
          .resolve('download/no-range/4m.bin?resource=e3-nr')
          .toString();
      final nsfxNr = await _runNsfx(
          id: 'e3-nr-n', url: nrUrl, dir: tmp, config: NsfxConfig(threads: 4));
      final neoNr =
          await _runNeo(kernel: neo, name: 'e3-nr-o.bin', url: nrUrl, dir: tmp);
      expect(nsfxNr.ok, isTrue, reason: nsfxNr.error);
      expect(neoNr.ok, isTrue, reason: neoNr.error);
      expect(await _verifyBytes(nsfxNr.filePath, nrSize), isTrue);
      expect(await _verifyBytes(neoNr.filePath, nrSize), isTrue);

      const chSize = 2 * 1024 * 1024;
      final chUrl = lab.uriA.resolve('chunked?size=$chSize').toString();
      final nsfxCh = await _runNsfx(
          id: 'e3-ch-n', url: chUrl, dir: tmp, config: NsfxConfig(threads: 4));
      final neoCh =
          await _runNeo(kernel: neo, name: 'e3-ch-o.bin', url: chUrl, dir: tmp);
      expect(nsfxCh.ok, isTrue, reason: nsfxCh.error);
      expect(neoCh.ok, isTrue, reason: neoCh.error);
      expect(await _verifyBytes(nsfxCh.filePath, chSize), isTrue);
      expect(await _verifyBytes(neoCh.filePath, chSize), isTrue);

      for (final edgeSize in const [0, 1]) {
        final u = lab.uriA.resolve('tiny?size=$edgeSize').toString();
        final nsfxT = await _runNsfx(
            id: 'e3-t$edgeSize-n', url: u, dir: tmp, config: NsfxConfig(threads: 4));
        final neoT = await _runNeo(
            kernel: neo, name: 'e3-t$edgeSize-o.bin', url: u, dir: tmp);
        expect(nsfxT.ok, isTrue, reason: 'NSFX $edgeSize B: ${nsfxT.error}');
        expect(neoT.ok, isTrue, reason: 'NeoNSF $edgeSize B: ${neoT.error}');
        expect(await _verifyBytes(nsfxT.filePath, edgeSize), isTrue);
        expect(await _verifyBytes(neoT.filePath, edgeSize), isTrue);
      }
      stdout.writeln('[Env 3: No-Range + Chunked + 0B/1B] NSFX=PASS | NeoNSF=PASS');
    } finally {
      await neo.stop();
    }
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('Env 4: Unstable network (TCP disconnect, 503+429 Retry-After, stall timeout)',
      () async {
    final neo = await _startNeo(
      tmp,
      DownloadConfig(threads: 4, readTimeout: 2, connectionTimeout: 5),
    );
    try {
      const dSize = 4 * 1024 * 1024;
      final nsfxD = await _runNsfx(
        id: 'e4a-n',
        url: baseSrv.baseUri
            .resolve('download/disconnect-once/4m.bin?resource=e4a-n&failAfterBytes=524288')
            .toString(),
        dir: tmp,
        config: NsfxConfig(mode: 'manual', threads: 2, segments: 2, maxRetries: 4),
      );
      final neoD = await _runNeo(
        kernel: neo,
        name: 'e4a-o.bin',
        url: baseSrv.baseUri
            .resolve('download/disconnect-once/4m.bin?resource=e4a-o&failAfterBytes=524288')
            .toString(),
        dir: tmp,
        expectedSizeHint: dSize,
      );
      expect(nsfxD.ok, isTrue, reason: nsfxD.error);
      expect(neoD.ok, isTrue, reason: neoD.error);
      expect(await _verifyBytes(nsfxD.filePath, dSize), isTrue);
      expect(await _verifyBytes(neoD.filePath, dSize), isTrue);

      const fSize = 1024 * 1024;
      final nsfx429 = await _runNsfx(
        id: 'e4b-n',
        url: lab.uriA
            .resolve('rate-limit-429?resource=e4b-n&size=$fSize&fail503=1&fail429=2&retryAfter=1')
            .toString(),
        dir: tmp,
        config: NsfxConfig(threads: 2, maxRetries: 6),
      );
      final neo429 = await _runNeo(
        kernel: neo,
        name: 'e4b-o.bin',
        url: lab.uriA
            .resolve('rate-limit-429?resource=e4b-o&size=$fSize&fail503=1&fail429=2&retryAfter=1')
            .toString(),
        dir: tmp,
        expectedSizeHint: fSize,
      );
      expect(nsfx429.ok, isTrue, reason: nsfx429.error);
      expect(neo429.ok, isTrue, reason: neo429.error);
      expect(await _verifyBytes(nsfx429.filePath, fSize), isTrue);
      expect(await _verifyBytes(neo429.filePath, fSize), isTrue);

      const sSize = 1024 * 1024;
      final nsfxS = await _runNsfx(
        id: 'e4c-n',
        url: baseSrv.baseUri
            .resolve('download/stall-once/1m.bin?resource=e4c-n&failAfterBytes=131072&stallMs=3500')
            .toString(),
        dir: tmp,
        config: NsfxConfig(threads: 1, readTimeout: 2, maxRetries: 3),
      );
      final neoS = await _runNeo(
        kernel: neo,
        name: 'e4c-o.bin',
        url: baseSrv.baseUri
            .resolve('download/stall-once/1m.bin?resource=e4c-o&failAfterBytes=131072&stallMs=3500')
            .toString(),
        dir: tmp,
        expectedSizeHint: sSize,
      );
      expect(nsfxS.ok, isTrue, reason: nsfxS.error);
      expect(neoS.ok, isTrue, reason: neoS.error);
      expect(await _verifyBytes(nsfxS.filePath, sSize), isTrue);
      expect(await _verifyBytes(neoS.filePath, sSize), isTrue);

      stdout.writeln(
        '[Env 4: Unstable] Disconnect + 503/429(Retry-After) + Stall: '
        'NSFX=PASS (${nsfx429.ms.toStringAsFixed(0)}ms) | '
        'NeoNSF=PASS (${neo429.ms.toStringAsFixed(0)}ms)',
      );
    } finally {
      await neo.stop();
    }
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('Env 5: Cross-origin 302->307 redirects strip Authorization & Cookie',
      () async {
    const size = 2 * 1024 * 1024;
    final url = lab.uriA.resolve('redirect-start?size=$size&resource=e5').toString();

    lab.resetMetrics();
    final nsfx = await _runNsfx(
      id: 'e5-nsfx',
      url: url,
      dir: tmp,
      config: NsfxConfig(threads: 2),
      headers: const {'Authorization': 'Bearer secret-nsfx'},
      cookies: 'sid=nsfx-cookie',
    );
    expect(nsfx.ok, isTrue, reason: nsfx.error);
    expect(await _verifyBytes(nsfx.filePath, size), isTrue);
    final nsfxOriginAGotAuth = lab.originAHeaders.any(
      (h) => h.containsKey('authorization') && h.containsKey('cookie'),
    );
    final nsfxLeakedToB = lab.originBHeaders.any(
      (h) => h.containsKey('authorization') || h.containsKey('cookie'),
    );

    lab.resetMetrics();
    final neo = await _startNeo(tmp, DownloadConfig(threads: 2));
    try {
      final res = await _runNeo(
        kernel: neo,
        name: 'e5-neo.bin',
        url: url,
        dir: tmp,
        headers: const {'Authorization': 'Bearer secret-neo'},
        cookies: 'sid=neo-cookie',
      );
      expect(res.ok, isTrue, reason: res.error);
      expect(await _verifyBytes(res.filePath, size), isTrue);
      final neoOriginAGotAuth = lab.originAHeaders.any(
        (h) => h.containsKey('authorization') && h.containsKey('cookie'),
      );
      final neoLeakedToB = lab.originBHeaders.any(
        (h) => h.containsKey('authorization') || h.containsKey('cookie'),
      );
      stdout.writeln(
        '[Env 5: Cross-Origin Redirect] '
        'NSFX(originA=$nsfxOriginAGotAuth, leakedToB=$nsfxLeakedToB) | '
        'NeoNSF(originA=$neoOriginAGotAuth, leakedToB=$neoLeakedToB)',
      );
      expect(nsfxOriginAGotAuth, isTrue);
      expect(neoOriginAGotAuth, isTrue);
      expect(nsfxLeakedToB, isFalse, reason: 'NSFX leaked credentials cross-origin');
      expect(neoLeakedToB, isFalse, reason: 'NeoNSF leaked credentials cross-origin');
    } finally {
      await neo.stop();
    }
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('Env 6: Pause/Resume & ETag change prevents mixed-version corruption',
      () async {
    const size = 3 * 1024 * 1024;
    final neo = await _startNeo(tmp, DownloadConfig(threads: 2));
    try {
      const resNeo = 'e6-neo';
      final urlNeo = baseSrv.baseUri
          .resolve('download/changing/3m.bin?resource=$resNeo&chunkBytes=32768&delayMs=20')
          .toString();
      final hit = Completer<void>();
      final done = Completer<DownloadTask>();
      String? neoId;
      final sub = neo.onProgress.listen((t) {
        if (neoId != null && t.id == neoId) {
          if (t.downloadedSize > 0 && !hit.isCompleted) hit.complete();
          if (!done.isCompleted &&
              (t.status == DownloadStatus.completed ||
                  t.status == DownloadStatus.failed)) {
            done.complete(t);
          }
        }
      });
      neoId = await neo.addDownload(urlNeo, 'e6-neo.bin',
          saveDir: tmp.path, expectedSizeHint: size);
      await hit.future.timeout(const Duration(seconds: 10));
      expect(await neo.pauseDownload(neoId!), isTrue);
      baseSrv.setResourceVersion(resNeo, 2);
      expect(await neo.resumeDownload(neoId), isTrue);
      final neoDone = await done.future.timeout(const Duration(seconds: 25));
      await sub.cancel();
      expect(neoDone.status, DownloadStatus.completed, reason: neoDone.errorMessage);
      expect(await _verifyBytes(neoDone.filepath, size, version: 2), isTrue);

      const resNsfx = 'e6-nsfx';
      final urlNsfx = baseSrv.baseUri
          .resolve('download/changing/3m.bin?resource=$resNsfx&chunkBytes=32768&delayMs=20')
          .toString();
      final cfg = NsfxConfig(threads: 1);
      final client = NsfxHttpClient(cfg);
      final task = Task(
        id: 'e6-nsfx',
        url: urlNsfx,
        filename: 'e6-nsfx.bin',
        filepath: path.join(tmp.path, 'e6-nsfx.bin'),
      );
      final hitN = Completer<void>();
      final engine = DownloadEngine(
        config: cfg,
        httpClient: client,
        onProgress: (t) {
          if (t.downloadedSize > 0 && !hitN.isCompleted) hitN.complete();
        },
        onComplete: (_) {},
        onError: (_) {},
      );
      final run1 = engine.startDownload(task);
      await hitN.future.timeout(const Duration(seconds: 10));
      await engine.pauseDownload(task.id);
      await run1;
      expect(task.status, TaskStatus.paused);
      baseSrv.setResourceVersion(resNsfx, 2);
      await engine.startDownload(task);
      client.close();
      if (task.status == TaskStatus.completed) {
        expect(await _verifyBytes(task.filepath, size, version: 2), isTrue);
      } else {
        expect(task.status, TaskStatus.failed);
        expect(
          task.errorMessage,
          contains('ETag/Last-Modified mismatch'),
        );
        expect(await File(task.filepath).length(), lessThan(size));
      }
      stdout.writeln(
        '[Env 6: Validator Change] NSFX=${task.status.name} (safe) | NeoNSF=restarted_v2_exact',
      );
    } finally {
      await neo.stop();
    }
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('Env 7: Hostile server (404/403 fail-fast + bad-content-range integrity)',
      () async {
    final neo = await _startNeo(tmp, DownloadConfig(threads: 2));
    try {
      for (final code in const [404, 403]) {
        final u = baseSrv.baseUri
            .resolve('download/status/512k.bin?code=$code&resource=e7-$code')
            .toString();
        final nsfx = await _runNsfx(
          id: 'e7-n-$code',
          url: u,
          dir: tmp,
          config: NsfxConfig(threads: 2, maxRetries: 5),
        );
        final res = await _runNeo(kernel: neo, name: 'e7-o-$code.bin', url: u, dir: tmp);
        expect(nsfx.ok, isFalse);
        expect(res.ok, isFalse);
        expect(nsfx.ms, lessThan(3000), reason: 'NSFX $code not fail-fast');
        expect(res.ms, lessThan(3000), reason: 'NeoNSF $code not fail-fast');
      }

      final badUrl = baseSrv.baseUri
          .resolve('download/bad-content-range/4m.bin?resource=e7-badcr')
          .toString();
      final nsfxBad = await _runNsfx(
        id: 'e7-n-badcr',
        url: badUrl,
        dir: tmp,
        config: NsfxConfig(mode: 'manual', threads: 2, segments: 2),
      );
      final neoBad = await _runNeo(
        kernel: neo,
        name: 'e7-o-badcr.bin',
        url: badUrl,
        dir: tmp,
        expectedSizeHint: 4 * 1024 * 1024,
      );
      if (nsfxBad.ok) {
        expect(await _verifyBytes(nsfxBad.filePath, 4 * 1024 * 1024), isTrue);
      } else {
        expect(await File(nsfxBad.filePath).exists(), isFalse);
      }
      if (neoBad.ok) {
        expect(await _verifyBytes(neoBad.filePath, 4 * 1024 * 1024), isTrue);
      } else {
        expect(await File(neoBad.filePath).exists(), isFalse);
      }
      stdout.writeln(
        '[Env 7: Hostile Server] 404/403 fail-fast PASS | bad-CR: '
        'NSFX=${nsfxBad.ok ? "ok_verified" : "rejected_clean"} '
        'NeoNSF=${neoBad.ok ? "ok_verified" : "rejected_clean"}',
      );
    } finally {
      await neo.stop();
    }
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('Env 8: Concurrent queue + Cancel cleanup + Speed limit + HTTP Proxy',
      () async {
    // 8A: 8 concurrent tasks (maxConcurrentTasks=3), cancel 2 mid-flight
    final neoQ = await _startNeo(tmp, DownloadConfig(maxConcurrentTasks: 3, threads: 2));
    try {
      final ids = <String>[];
      final terminalTasks = <String, DownloadTask>{};
      final doneMap = <String, Completer<DownloadTask>>{};
      final sub = neoQ.onProgress.listen((t) {
        if (t.status == DownloadStatus.completed ||
            t.status == DownloadStatus.failed ||
            t.status == DownloadStatus.cancelled) {
          terminalTasks[t.id] = t;
          final c = doneMap[t.id];
          if (c != null && !c.isCompleted) {
            c.complete(t);
          }
        }
      });
      for (var i = 0; i < 8; i++) {
        final slow = i < 2;
        final u = baseSrv.baseUri
            .resolve(slow
                ? 'download/slow/4m.bin?resource=q-$i&chunkBytes=32768&delayMs=25'
                : 'download/normal/2m.bin?resource=q-$i')
            .toString();
        final id = await neoQ.addDownload(
          u,
          'q-$i.bin',
          saveDir: tmp.path,
          expectedSizeHint: slow ? 4 * 1024 * 1024 : 2 * 1024 * 1024,
        );
        ids.add(id!);
        final c = Completer<DownloadTask>();
        if (terminalTasks.containsKey(id)) {
          c.complete(terminalTasks[id]!);
        }
        doneMap[id] = c;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final cancelPaths = <String>[];
      for (var i = 0; i < 2; i++) {
        final all = await neoQ.getTasks();
        cancelPaths.add(all.firstWhere((t) => t.id == ids[i]).filepath);
        expect(await neoQ.cancelDownload(ids[i]), isTrue);
      }
      for (var i = 2; i < 8; i++) {
        final t = await doneMap[ids[i]]!.future.timeout(const Duration(seconds: 30));
        expect(t.status, DownloadStatus.completed, reason: t.errorMessage);
        expect(await _verifyBytes(t.filepath, 2 * 1024 * 1024), isTrue);
      }
      await sub.cancel();
      for (final p in cancelPaths) {
        expect(await File(p).exists(), isFalse);
        expect(await File('$p.neonsf.partial').exists(), isFalse);
        expect(await File('$p.neonsf.state').exists(), isFalse);
      }
    } finally {
      await neoQ.stop();
    }

    // 8B: Global speed limit (1.5 MiB/s on 4 MiB file)
    const limitBps = 1536 * 1024;
    const limitSize = 4 * 1024 * 1024;
    final limUrl = baseSrv.baseUri
        .resolve('download/normal/4m.bin?resource=e8-lim')
        .toString();
    final nsfxLim = await _runNsfx(
      id: 'e8-n-lim',
      url: limUrl,
      dir: tmp,
      config: NsfxConfig(
        mode: 'manual',
        threads: 2,
        segments: 2,
        globalSpeedLimit: limitBps,
      ),
    ).timeout(
      const Duration(seconds: 25),
      onTimeout: () => throw TimeoutException('Env 8B NSFX speed-limit hung'),
    );
    final neoLimK = await _startNeo(
      tmp,
      DownloadConfig(threads: 2, globalSpeedLimit: limitBps),
    );
    late _RunMetric neoLim;
    try {
      neoLim = await _runNeo(
        kernel: neoLimK,
        name: 'e8-o-lim.bin',
        url: limUrl,
        dir: tmp,
        expectedSizeHint: limitSize,
        timeout: const Duration(seconds: 25),
      );
    } finally {
      await neoLimK.stop();
    }
    expect(nsfxLim.ok, isTrue, reason: nsfxLim.error);
    expect(neoLim.ok, isTrue, reason: neoLim.error);
    expect(await _verifyBytes(nsfxLim.filePath, limitSize), isTrue);
    expect(await _verifyBytes(neoLim.filePath, limitSize), isTrue);

    // 8C: Local forward HTTP proxy routing (non-loopback host forces proxy traversal in NSFX & NeoNSF)
    const proxySize = 2 * 1024 * 1024;
    final proxyUrl =
        'http://hdmx-proxy-test.invalid:${lab.uriA.port}/payload?size=$proxySize&resource=e8-proxy';
    lab.resetMetrics();
    final nsfxP = await _runNsfx(
      id: 'e8-n-proxy',
      url: proxyUrl,
      dir: tmp,
      config: NsfxConfig(
        threads: 2,
        proxy: NsfxProxyConfig(
          enabled: true,
          type: 'http',
          host: '127.0.0.1',
          port: lab.proxyPort,
        ),
      ),
    ).timeout(
      const Duration(seconds: 25),
      onTimeout: () => throw TimeoutException('Env 8C NSFX HTTP-proxy hung'),
    );
    final nsfxProxyHits = lab.proxyHitCount;

    lab.resetMetrics();
    final neoPK = await _startNeo(
      tmp,
      DownloadConfig(
        threads: 2,
        proxy: ProxyConfig(
          enabled: true,
          type: 'http',
          host: '127.0.0.1',
          port: lab.proxyPort,
        ),
      ),
    );
    late _RunMetric neoP;
    try {
      neoP = await _runNeo(
        kernel: neoPK,
        name: 'e8-o-proxy.bin',
        url: proxyUrl,
        dir: tmp,
        expectedSizeHint: proxySize,
        timeout: const Duration(seconds: 25),
      );
    } finally {
      await neoPK.stop();
    }
    final neoProxyHits = lab.proxyHitCount;

    stdout.writeln(
      '[Env 8: Queue+Limit+Proxy] '
      'Limit(1.50 MiB/s): NSFX=${nsfxLim.mibPerSec.toStringAsFixed(2)} MiB/s, '
      'NeoNSF=${neoLim.mibPerSec.toStringAsFixed(2)} MiB/s | '
      'ProxyHits: NSFX=$nsfxProxyHits, NeoNSF=$neoProxyHits',
    );
    expect(nsfxP.ok, isTrue, reason: nsfxP.error);
    expect(neoP.ok, isTrue, reason: neoP.error);
    expect(await _verifyBytes(nsfxP.filePath, proxySize), isTrue);
    expect(await _verifyBytes(neoP.filePath, proxySize), isTrue);
    expect(nsfxProxyHits, greaterThan(0), reason: 'NSFX bypassed HTTP proxy');
    expect(neoProxyHits, greaterThan(0), reason: 'NeoNSF bypassed HTTP proxy');
    expect(nsfxLim.mibPerSec, lessThan(2.5));
    expect(neoLim.mibPerSec, lessThan(2.8));
  }, timeout: const Timeout(Duration(seconds: 120)));
}
