import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../../../tool/download_test_server.dart';

/// Real local HTTP lab server simulating tricky real-world network conditions
/// beyond [LocalDownloadTestServer]: per-connection CDN throttling, chunked
/// unknown-length streams, 429+Retry-After, 0B/1B edge files, cross-origin
/// redirects with header auditing, and a real forward HTTP proxy.
class MultiEnvLabServer {
  HttpServer? _originA;
  HttpServer? _originB;
  HttpServer? _proxy;

  int activeConnections = 0;
  int maxActiveConnections = 0;
  int proxyHitCount = 0;

  final Map<String, int> attempts = <String, int>{};
  final Map<String, List<DateTime>> attemptTimestamps =
      <String, List<DateTime>>{};
  final List<Map<String, String>> originAHeaders = <Map<String, String>>[];
  final List<Map<String, String>> originBHeaders = <Map<String, String>>[];

  Uri get uriA => Uri.parse('http://127.0.0.1:${_originA!.port}/');
  Uri get uriB => Uri.parse('http://127.0.0.1:${_originB!.port}/');
  int get proxyPort => _proxy!.port;

  Future<void> start() async {
    _originA = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _originB = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);

    unawaited(_serveOrigin(_originA!, isOriginB: false));
    unawaited(_serveOrigin(_originB!, isOriginB: true));
    unawaited(_serveProxy(_proxy!));
  }

  Future<void> close() async {
    await _proxy?.close(force: true);
    await _originB?.close(force: true);
    await _originA?.close(force: true);
  }

  void resetMetrics() {
    activeConnections = 0;
    maxActiveConnections = 0;
    proxyHitCount = 0;
    attempts.clear();
    attemptTimestamps.clear();
    originAHeaders.clear();
    originBHeaders.clear();
  }

  Future<void> _serveOrigin(HttpServer server, {required bool isOriginB}) async {
    await for (final req in server) {
      unawaited(_handleOriginRequest(req, isOriginB: isOriginB));
    }
  }

  Future<void> _handleOriginRequest(
    HttpRequest req, {
    required bool isOriginB,
  }) async {
    activeConnections++;
    if (activeConnections > maxActiveConnections) {
      maxActiveConnections = activeConnections;
    }
    try {
      final headerSnap = <String, String>{};
      req.headers.forEach((name, values) {
        headerSnap[name.toLowerCase()] = values.join(', ');
      });
      if (isOriginB) {
        originBHeaders.add(headerSnap);
      } else {
        originAHeaders.add(headerSnap);
      }

      final segs = req.uri.pathSegments;
      if (segs.isEmpty) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }

      switch (segs[0]) {
        case 'throttled':
          await _handleThrottled(req);
        case 'chunked':
          await _handleChunked(req);
        case 'tiny':
          await _handleTiny(req);
        case 'rate-limit-429':
          await _handle429(req);
        case 'redirect-start':
          // Cross-origin 302 from Origin A -> Origin B hop
          final target = uriB.resolve('redirect-hop?${req.uri.query}');
          req.response.statusCode = HttpStatus.found;
          req.response.headers.set(HttpHeaders.locationHeader, '$target');
          await req.response.close();
        case 'redirect-hop':
          // Same-origin 307 on Origin B -> final payload
          final target = uriB.resolve('payload?${req.uri.query}');
          req.response.statusCode = HttpStatus.temporaryRedirect;
          req.response.headers.set(HttpHeaders.locationHeader, '$target');
          await req.response.close();
        case 'payload':
          await _handlePayload(req);
        default:
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
      }
    } catch (_) {
      try {
        await req.response.close();
      } catch (_) {}
    } finally {
      activeConnections--;
    }
  }

  Future<void> _handleThrottled(HttpRequest req) async {
    final size = int.parse(req.uri.queryParameters['size'] ?? '${24 * 1024 * 1024}');
    final capBps = int.parse(req.uri.queryParameters['capBps'] ?? '${2 * 1024 * 1024}');
    final resource = req.uri.queryParameters['resource'] ?? 'throttled';
    final (start, end, partial) = _parseRangeHeader(req.headers.value(HttpHeaders.rangeHeader), size);
    if (start < 0) {
      req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$size');
      await req.response.close();
      return;
    }

    final length = end - start + 1;
    req.response.statusCode = partial ? HttpStatus.partialContent : HttpStatus.ok;
    req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    req.response.headers.set(HttpHeaders.etagHeader, '"lab-$resource-v1"');
    req.response.headers.contentLength = length;
    if (partial) {
      req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$size');
    }
    if (req.method == 'HEAD') {
      await req.response.close();
      return;
    }

    const chunkSize = 64 * 1024;
    final sw = Stopwatch()..start();
    var sent = 0;
    try {
      while (sent < length) {
        final take = min(chunkSize, length - sent);
        req.response.add(DownloadTestPattern.bytes(start + sent, take));
        sent += take;
        await req.response.flush().timeout(const Duration(seconds: 1));
        final expectedMs = (sent * 1000.0) / capBps;
        final waitMs = (expectedMs - sw.elapsedMilliseconds).round();
        if (waitMs > 1) {
          await Future<void>.delayed(Duration(milliseconds: waitMs));
        }
      }
      await req.response.close();
    } catch (_) {
      try {
        await req.response.close().timeout(const Duration(milliseconds: 300));
      } catch (_) {}
    }
  }

  Future<void> _handleChunked(HttpRequest req) async {
    final size = int.parse(req.uri.queryParameters['size'] ?? '${2 * 1024 * 1024}');
    req.response.statusCode = HttpStatus.ok;
    req.response.headers.set(HttpHeaders.acceptRangesHeader, 'none');
    req.response.headers.chunkedTransferEncoding = true;
    if (req.method == 'HEAD') {
      await req.response.close();
      return;
    }
    const chunkSize = 64 * 1024;
    var sent = 0;
    while (sent < size) {
      final take = min(chunkSize, size - sent);
      req.response.add(DownloadTestPattern.bytes(sent, take));
      sent += take;
      await req.response.flush();
    }
    await req.response.close();
  }

  Future<void> _handleTiny(HttpRequest req) async {
    final size = int.parse(req.uri.queryParameters['size'] ?? '0');
    final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
    if (size == 0 && rangeHeader != null) {
      req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */0');
      await req.response.close();
      return;
    }
    req.response.statusCode = HttpStatus.ok;
    req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    req.response.headers.set(HttpHeaders.etagHeader, '"tiny-$size"');
    req.response.headers.contentLength = size;
    if (size > 0 && req.method != 'HEAD') {
      req.response.add(DownloadTestPattern.bytes(0, size));
    }
    await req.response.close();
  }

  Future<void> _handle429(HttpRequest req) async {
    final resource = req.uri.queryParameters['resource'] ?? 'rl';
    final size = int.parse(req.uri.queryParameters['size'] ?? '${1024 * 1024}');
    final fail503 = int.parse(req.uri.queryParameters['fail503'] ?? '1');
    final fail429 = int.parse(req.uri.queryParameters['fail429'] ?? '2');
    final retryAfter = req.uri.queryParameters['retryAfter'] ?? '1';

    final count = (attempts[resource] ?? 0) + 1;
    attempts[resource] = count;
    attemptTimestamps.putIfAbsent(resource, () => <DateTime>[]).add(DateTime.now());

    if (count <= fail503) {
      req.response.statusCode = HttpStatus.serviceUnavailable;
      req.response.headers.set(HttpHeaders.retryAfterHeader, retryAfter);
      await req.response.close();
      return;
    }
    if (count <= fail503 + fail429) {
      req.response.statusCode = HttpStatus.tooManyRequests;
      req.response.headers.set(HttpHeaders.retryAfterHeader, retryAfter);
      await req.response.close();
      return;
    }

    await _sendPayloadBytes(req, size, resource);
  }

  Future<void> _handlePayload(HttpRequest req) async {
    final size = int.parse(req.uri.queryParameters['size'] ?? '${2 * 1024 * 1024}');
    final resource = req.uri.queryParameters['resource'] ?? 'payload';
    await _sendPayloadBytes(req, size, resource);
  }

  Future<void> _sendPayloadBytes(HttpRequest req, int size, String resource) async {
    final (start, end, partial) = _parseRangeHeader(req.headers.value(HttpHeaders.rangeHeader), size);
    if (start < 0) {
      req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$size');
      await req.response.close();
      return;
    }
    final length = end - start + 1;
    req.response.statusCode = partial ? HttpStatus.partialContent : HttpStatus.ok;
    req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    req.response.headers.set(HttpHeaders.etagHeader, '"payload-$resource"');
    req.response.headers.contentLength = length;
    if (partial) {
      req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$size');
    }
    if (req.method == 'HEAD') {
      await req.response.close();
      return;
    }
    const chunkSize = 64 * 1024;
    var sent = 0;
    while (sent < length) {
      final take = min(chunkSize, length - sent);
      req.response.add(DownloadTestPattern.bytes(start + sent, take));
      sent += take;
    }
    await req.response.close();
  }

  /// Minimal RFC 7230 HTTP forward proxy for local HTTP URLs.
  Future<void> _serveProxy(HttpServer proxy) async {
    final forwardClient = HttpClient()..autoUncompress = false;
    await for (final req in proxy) {
      unawaited(() async {
        proxyHitCount++;
        try {
          final rawTarget = req.uri.hasScheme ? req.uri : req.requestedUri;
          final targetUri = rawTarget.host == 'hdmx-proxy-test.invalid'
              ? rawTarget.replace(host: '127.0.0.1')
              : rawTarget;
          final upstreamReq = await forwardClient.openUrl(req.method, targetUri);
          upstreamReq.followRedirects = false;
          req.headers.forEach((name, values) {
            final lower = name.toLowerCase();
            if (lower == 'proxy-connection' || lower == 'host') return;
            for (final v in values) {
              upstreamReq.headers.add(name, v);
            }
          });
          final upstreamRes = await upstreamReq.close();
          req.response.statusCode = upstreamRes.statusCode;
          upstreamRes.headers.forEach((name, values) {
            final lower = name.toLowerCase();
            if (lower == 'transfer-encoding' || lower == 'connection') return;
            for (final v in values) {
              req.response.headers.add(name, v);
            }
          });
          await upstreamRes.pipe(req.response);
        } catch (_) {
          try {
            req.response.statusCode = HttpStatus.badGateway;
            await req.response.close();
          } catch (_) {}
        }
      }());
    }
    forwardClient.close(force: true);
  }

  (int, int, bool) _parseRangeHeader(String? header, int size) {
    if (header == null || header.trim().isEmpty) return (0, size - 1, false);
    final m = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(header.trim());
    if (m == null) return (-1, -1, false);
    final start = int.parse(m.group(1)!);
    final endText = m.group(2)!;
    final end = endText.isEmpty ? size - 1 : min(size - 1, int.parse(endText));
    if (start < 0 || start >= size || end < start) return (-1, -1, false);
    return (start, end, true);
  }
}
