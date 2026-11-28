import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hanabi_download_manager_x/services/kernel/neonsf/neonsf_process_bridge.dart';
import 'package:hanabi_download_manager_x/services/kernel/neonsf/neonsf_task_storage.dart';
import 'package:hanabi_download_manager_x/services/kernel/next/config/download_config.dart';
import 'package:hanabi_download_manager_x/services/kernel/next/downloader/bandwidth_limiter.dart';
import 'package:hanabi_download_manager_x/services/kernel/next/downloader/download_engine.dart';
import 'package:hanabi_download_manager_x/services/kernel/next/downloader/http_client.dart';
import 'package:hanabi_download_manager_x/services/kernel/next/downloader/proxy_runtime.dart';
import 'package:hanabi_download_manager_x/services/kernel/next/models/segment.dart';
import 'package:hanabi_download_manager_x/services/kernel/next/models/task.dart';
import 'package:hanabi_download_manager_x/services/kernel/next/storage/task_storage.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempRoot;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('kernel_audit_reg_');
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  group('NSFX proxy and config regressions', () {
    test('Windows ProxyOverride <-loopback> does not disable proxy globally', () {
      NsfxProxyRuntime.clearBadProxies();
      final external = NsfxProxyRuntime.resolveProxyListString(
        '127.0.0.1:7897',
        Uri.parse('https://example.com/archive.zip'),
        bypassList: 'localhost;127.*;<-loopback>',
      );
      expect(external.hasProxy, isTrue);
      expect(external.host, '127.0.0.1');
      expect(external.port, 7897);

      // With <-loopback> and no explicit localhost bypass, loopback is proxied.
      final loopbackProxied = NsfxProxyRuntime.resolveProxyListString(
        '127.0.0.1:7897',
        Uri.parse('http://localhost:8080/file.bin'),
        bypassList: '<-loopback>',
      );
      expect(loopbackProxied.hasProxy, isTrue);
    });

    test('SOCKS5 credentials are preserved for rhttp proxy settings', () {
      const proxy = NsfxResolvedProxy.manual(
        type: 'socks5',
        host: '127.0.0.1',
        port: 1080,
        username: 'alice',
        password: 's3cret@pw',
        requiresAuth: true,
      );
      expect(proxy.hasAuthCredentials, isTrue);
      expect(proxy.supportsHttpBasicAuth, isFalse);
      expect(proxy.identity, contains('alice:s3cret@pw'));
      expect(NsfxProxyRuntime.toRhttpProxySettings(proxy), isNotNull);
    });

    test('probeProxyConnectivity returns false for dead proxy without fallback',
        () async {
      // Bind and immediately close to get an unused loopback port.
      final probeSocket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = probeSocket.port;
      await probeSocket.close();

      final config = NsfxConfig(
        proxy: NsfxProxyConfig(
          enabled: true,
          type: 'http',
          host: '127.0.0.1',
          port: deadPort,
        ),
      );
      final client = NsfxHttpClient(config);
      try {
        final ok = await client.probeProxyConnectivity(
          'http://example.com/',
          const {'User-Agent': 'NSFX/2.0'},
          timeout: const Duration(seconds: 2),
        );
        expect(ok, isFalse);
      } finally {
        client.close();
      }
    });

    test('NsfxHostMetadataCache differentiates port and query parameters', () {
      expect(
        NsfxHostMetadataCache.cacheKey('https://cdn.test:8080/file?id=1'),
        isNot(
          NsfxHostMetadataCache.cacheKey('https://cdn.test:8080/file?id=2'),
        ),
      );
      expect(
        NsfxHostMetadataCache.cacheKey('https://cdn.test:8080/file?id=1'),
        isNot(
          NsfxHostMetadataCache.cacheKey('https://cdn.test:8443/file?id=1'),
        ),
      );
    });

    test('NsfxErrorClassifier recognizes localized Windows socket errnos', () {
      expect(
        NsfxErrorClassifier.isTransient(
          'SocketException: 远程主机强迫关闭了一个现有的连接。(OS Error: ..., errno = 10054)',
        ),
        isTrue,
      );
      expect(NsfxErrorClassifier.isTransient('HTTP 408'), isTrue);
      expect(NsfxErrorClassifier.isTransient('HTTP 500'), isTrue);
    });

    test('parallelBlockReason blocks size mismatch even with strong validator',
        () {
      final reason = NsfxParallelDownloadPolicy.parallelBlockReason(
        url: 'https://example.com/a.bin',
        hasStrongValidator: true,
        hasPartialProgress: true,
        resumeDataOrigin: NsfxResumeDataOrigin.persisted,
        resumeSafetyLevel: NsfxResumeSafetyLevel.strictValidator,
        supportsRange: true,
        storedTotalSize: 1000,
        observedTotalSize: 2000,
      );
      expect(reason, isNotNull);
    });
  });

  group('NSFX limiter, storage, and direct-write regressions', () {
    test('GlobalBandwidthLimiter handles acquire(0) and wakes waiters on dispose',
        () async {
      final limiter = GlobalBandwidthLimiter(bytesPerSecond: 100);
      expect(await limiter.acquire(0), 0);
      // Exhaust initial bucket.
      expect(await limiter.acquire(100), 100);
      final waiting = limiter.acquire(50);
      limiter.dispose();
      expect(await waiting.timeout(const Duration(seconds: 2)), 50);
    });

    test('TaskStorage clearAll does not lose race to preceding saveTasks',
        () async {
      final storage = TaskStorage(homePath: tempRoot.path);
      final task = Task(
        id: 'race-task',
        url: 'https://example.test/a.bin',
        filename: 'a.bin',
        filepath: p.join(tempRoot.path, 'a.bin'),
      );
      final saveFuture = storage.saveTasks({'race-task': task});
      final clearFuture = storage.clearAll();
      await Future.wait([saveFuture, clearFuture]);

      final restored = await TaskStorage(homePath: tempRoot.path).loadTasks();
      expect(restored, isEmpty);
    });

    test('NeoNsfTaskStorage clear does not lose race to preceding saveTasks',
        () async {
      final storage = NeoNsfTaskStorage(homePath: tempRoot.path);
      final saveFuture = storage.saveTasks(const {});
      final clearFuture = storage.clear();
      await Future.wait([saveFuture, clearFuture]);

      final tasksFile =
          File(p.join(tempRoot.path, '.hdmx', 'kernel', 'neo_nsf', 'tasks.json'));
      expect(await tasksFile.exists(), isFalse);
    });

    test(
        'direct-write resets stale progress markers when .nsfx_partial is missing',
        () async {
      final payload = _patternBytes(2 * 1024 * 1024);
      final server = await _startRangeServer(payload);
      addTearDown(() async => server.close(force: true));

      final filepath = p.join(tempRoot.path, 'zero-hole-guard.bin');
      const taskId = 'task-missing-partial';
      final tempDir = Directory(p.join(tempRoot.path, '.nsfx_temp', taskId));
      await tempDir.create(recursive: true);
      // Write stale progress markers claiming segment 0 is already complete,
      // while .nsfx_partial does NOT exist on disk.
      await File(p.join(tempDir.path, 'task_$taskId.prog0'))
          .writeAsString('${1024 * 1024}', flush: true);

      final completed = Completer<Task>();
      final failed = Completer<String>();
      final config = NsfxConfig(
        threads: 2,
        mode: 'manual',
        segments: 2,
        enableDynamicSegments: false,
        maxRetries: 3,
        connectionTimeout: 10,
      );
      final engine = DownloadEngine(
        config: config,
        httpClient: NsfxHttpClient(config),
        onProgress: (_) {},
        onComplete: (task) {
          if (!completed.isCompleted) completed.complete(task);
        },
        onError: (task) {
          if (!failed.isCompleted) {
            failed.complete(task.errorMessage ?? 'failed');
          }
        },
      );

      final task = Task(
        id: taskId,
        url: 'http://127.0.0.1:${server.port}/file.bin',
        filename: 'zero-hole-guard.bin',
        filepath: filepath,
        totalSize: payload.length,
        downloadedSize: 1024 * 1024,
        segments: [
          Segment(
            index: 0,
            startByte: 0,
            endByte: 1024 * 1024,
            downloadedBytes: 1024 * 1024,
            status: SegmentStatus.completed,
          ),
          Segment(
            index: 1,
            startByte: 1024 * 1024,
            endByte: payload.length,
            downloadedBytes: 0,
            status: SegmentStatus.pending,
          ),
        ],
      );

      unawaited(engine.startDownload(task));
      await Future.any<Object>([
        completed.future,
        failed.future.then((e) => throw TestFailure(e)),
      ]).timeout(const Duration(seconds: 30));

      expect(await File(filepath).readAsBytes(), payload);
    });
  });

  group('NeoNSF native engine regressions', () {
    test('strips Authorization and Cookie on cross-origin redirects', () async {
      final payload = _patternBytes(4 * 1024 * 1024);
      String? cdnAuthorization;
      String? cdnCookie;

      final cdnServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => cdnServer.close(force: true));
      cdnServer.listen((request) async {
        cdnAuthorization ??= request.headers.value(HttpHeaders.authorizationHeader);
        cdnCookie ??= request.headers.value(HttpHeaders.cookieHeader);
        await _serveRangePayload(request, payload);
      });

      final originServer =
          await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => originServer.close(force: true));
      originServer.listen((request) async {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${cdnServer.port}/cdn/file.bin',
        );
        await request.response.close();
      });

      final bridge = NeoNsfProcessBridge();
      addTearDown(() async => bridge.dispose());
      await bridge.start();

      final output = p.join(tempRoot.path, 'redirected.bin');
      const taskId = 'neo-cross-origin-auth';
      final terminal = bridge.events.firstWhere(
        (event) =>
            (event['type'] == 'completed' || event['type'] == 'failed') &&
            event['taskId'] == taskId,
      );

      expect(
        await bridge.enqueue(<String, dynamic>{
          'taskId': taskId,
          'url': 'http://127.0.0.1:${originServer.port}/download/file.bin',
          'filePath': output,
          'maxConnections': 4,
          'headers': const <String, String>{
            'Authorization': 'Bearer super-secret-token',
            'Cookie': 'session=top-secret',
          },
        }),
        isTrue,
      );

      final result = await terminal.timeout(const Duration(seconds: 20));
      expect(result['type'], 'completed', reason: result['error']?.toString());
      expect(await File(output).readAsBytes(), payload);
      expect(cdnAuthorization, isNull);
      expect(cdnCookie, isNull);
    });

    test('non-fatal lane error aborts cleanly without deadlocking idle lanes',
        () async {
      final payload = _patternBytes(16 * 1024 * 1024);
      var rangeHits = 0;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => server.close(force: true));
      server.listen((request) async {
        rangeHits++;
        if (rangeHits == 1) {
          // Answer probe with a server-capped 64 KiB 206 so NeoNSF plans
          // parallel ranges, finishes the first slice cleanly, then opens a
          // follow-up range request that hits permanent 403.
          const firstSliceLen = 64 * 1024;
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-${firstSliceLen - 1}/${payload.length}',
          );
          request.response.headers.contentLength = firstSliceLen;
          request.response.add(payload.sublist(0, firstSliceLen));
          await request.response.close();
          return;
        }
        // Subsequent range requests return permanent 403.
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
      });

      final bridge = NeoNsfProcessBridge();
      addTearDown(() async => bridge.dispose());
      await bridge.start();

      final output = p.join(tempRoot.path, 'no-deadlock.bin');
      const taskId = 'neo-no-deadlock';
      final terminal = bridge.events.firstWhere(
        (event) =>
            (event['type'] == 'completed' || event['type'] == 'failed') &&
            event['taskId'] == taskId,
      );

      expect(
        await bridge.enqueue(<String, dynamic>{
          'taskId': taskId,
          'url': 'http://127.0.0.1:${server.port}/file.bin',
          'filePath': output,
          'maxConnections': 4,
          'maxRetries': 0,
          'maxSegmentRetries': 0,
          'headers': const <String, String>{},
        }),
        isTrue,
      );

      // Must fail fast instead of deadlocking idle lanes forever.
      final result = await terminal.timeout(const Duration(seconds: 10));
      expect(result['type'], 'failed');
    });

    test('rate limiter refunds unused tokens on small network reads', () async {
      const size = 1024 * 1024; // 1 MiB
      final payload = _patternBytes(size);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => server.close(force: true));
      server.listen((request) async {
        // Drip 8 KiB chunks (simulating <=16 KiB TLS records) with flush so
        // every ReadAsync returns a short read relative to the 512 KiB buffer.
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentLength = payload.length;
        const step = 8 * 1024;
        for (var offset = 0; offset < payload.length; offset += step) {
          final end = (offset + step).clamp(0, payload.length);
          request.response.add(payload.sublist(offset, end));
          await request.response.flush();
        }
        await request.response.close();
      });

      final bridge = NeoNsfProcessBridge();
      addTearDown(() async => bridge.dispose());
      await bridge.start();
      // Cap at 512 KiB/s: 1 MiB should complete in ~1-3s, NOT 20-60s (token leak).
      await bridge.configure(maxBytesPerSecond: 512 * 1024);

      final output = p.join(tempRoot.path, 'rate-limited.bin');
      const taskId = 'neo-rate-limit-refund';
      final terminal = bridge.events.firstWhere(
        (event) =>
            (event['type'] == 'completed' || event['type'] == 'failed') &&
            event['taskId'] == taskId,
      );

      final sw = Stopwatch()..start();
      expect(
        await bridge.enqueue(<String, dynamic>{
          'taskId': taskId,
          'url': 'http://127.0.0.1:${server.port}/rate.bin',
          'filePath': output,
          'maxConnections': 1,
          'headers': const <String, String>{},
        }),
        isTrue,
      );

      final result = await terminal.timeout(const Duration(seconds: 10));
      sw.stop();
      expect(result['type'], 'completed', reason: result['error']?.toString());
      expect(await File(output).readAsBytes(), payload);
      // Without token refund, 128 x 8KiB reads consuming 512KiB each would take ~128s!
      expect(sw.elapsed.inSeconds, lessThan(8));
    });
  });
}

Uint8List _patternBytes(int length) {
  final bytes = Uint8List(length);
  for (var i = 0; i < length; i++) {
    bytes[i] = (i * 31 + 17) & 0xFF;
  }
  return bytes;
}

Future<HttpServer> _startRangeServer(List<int> payload) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    await _serveRangePayload(request, payload);
  });
  return server;
}

Future<void> _serveRangePayload(HttpRequest request, List<int> payload) async {
  try {
    final total = payload.length;
    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    request.response.headers.set(HttpHeaders.etagHeader, '"audit-v1"');

    if (request.method == 'HEAD') {
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentLength = total;
      request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      await request.response.close();
      return;
    }

    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final spec = rangeHeader.substring('bytes='.length);
      final parts = spec.split('-');
      final start = int.tryParse(parts[0]) ?? 0;
      var end = parts.length > 1 && parts[1].isNotEmpty
          ? (int.tryParse(parts[1]) ?? (total - 1))
          : (total - 1);
      if (end >= total) end = total - 1;
      if (start < 0 || start >= total || start > end) {
        request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        request.response.headers
            .set(HttpHeaders.contentRangeHeader, 'bytes */$total');
        await request.response.close();
        return;
      }

      final slice = payload.sublist(start, end + 1);
      request.response.statusCode = HttpStatus.partialContent;
      request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/$total',
      );
      request.response.headers.contentLength = slice.length;
      request.response.add(slice);
      await request.response.close();
      return;
    }

    request.response.statusCode = HttpStatus.ok;
    request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    request.response.headers.contentLength = total;
    request.response.add(payload);
    await request.response.close();
  } catch (_) {
    try {
      await request.response.close();
    } catch (_) {}
  }
}
