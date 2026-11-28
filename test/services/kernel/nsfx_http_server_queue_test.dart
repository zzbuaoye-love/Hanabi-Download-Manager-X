import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cryptography/cryptography.dart';
import 'package:hanabi_download_manager_x/services/kernel/kernel_interface.dart';
import 'package:hanabi_download_manager_x/services/kernel/next/server/http_server.dart';

class _StubKernel implements KernelInterface {
  @override
  String get name => 'stub';

  @override
  bool get isRunning => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<int> _reserveLoopbackPort() async {
  final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final port = probe.port;
  await probe.close(force: true);
  return port;
}

Future<Map<String, dynamic>> _postJson(
  HttpClient client,
  int port,
  String path,
  Map<String, dynamic> body,
) async {
  final request =
      await client.postUrl(Uri.parse('http://127.0.0.1:$port$path'));
  NsfxHttpServer.desktopHeaders(port).forEach(request.headers.set);
  request.headers.contentType = ContentType.json;
  request.write(jsonEncode(body));
  final response = await request.close();
  final text = await utf8.decoder.bind(response).join();
  return jsonDecode(text) as Map<String, dynamic>;
}

void main() {
  test(
      'paired requests bind route, reply and nonce; desktop routes stay private',
      () async {
    HttpOverrides.global = null;
    final dir = await Directory.systemTemp.createTemp('hanabi_pair_test');
    final keyFile = File('${dir.path}/pairing.key');
    final port = await _reserveLoopbackPort();
    final server =
        NsfxHttpServer(_StubKernel(), port: port, pairingFile: keyFile);
    final client = HttpClient();
    try {
      expect(await server.start(), isTrue);
      final key = SecretKey(base64Decode(await keyFile.readAsString()));
      final cipher = AesGcm.with256bits();
      final iv = cipher.newNonce();
      final nonce = base64Encode(iv);
      final time = DateTime.now().millisecondsSinceEpoch;
      final context = '/health|$time|$nonce';
      final box = await cipher.encrypt(utf8.encode('{}'),
          nonce: iv, secretKey: key, aad: utf8.encode('request|$context'));
      final envelope = {
        'time': time,
        'nonce': nonce,
        'data': base64Encode([...box.cipherText, ...box.mac.bytes])
      };
      Future<(int, String)> send(String path, {String? origin}) async {
        final req =
            await client.postUrl(Uri.parse('http://127.0.0.1:$port$path'));
        req.headers.set('X-Hanabi-Envelope', '1');
        if (origin != null) req.headers.set('Origin', origin);
        req.write(jsonEncode(envelope));
        final response = await req.close();
        return (
          response.statusCode,
          await response.transform(utf8.decoder).join()
        );
      }

      expect((await send('/settings/download-config')).$1, 403);
      expect((await send('/health', origin: 'https://example.test')).$1, 403);
      expect((await send('/download/add')).$1, 403);
      final (status, body) = await send('/health');
      expect(status, 200);
      final reply = jsonDecode(body);
      final encrypted = SecretBox.fromConcatenation(
          [...base64Decode(reply['nonce']), ...base64Decode(reply['data'])],
          nonceLength: 12, macLength: 16);
      final clear = await cipher.decrypt(encrypted,
          secretKey: key, aad: utf8.encode('response|$context'));
      expect(jsonDecode(utf8.decode(clear))['status'], 'ok');
      expect((await send('/health')).$1, 429);
    } finally {
      client.close(force: true);
      await server.stop();
      await dir.delete(recursive: true);
    }
  });

  test(
      'NsfxHttpServer preserves FIFO order and suppresses duplicates in O(1) queue',
      () async {
    HttpOverrides.global = null;
    final port = await _reserveLoopbackPort();
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final server = NsfxHttpServer(_StubKernel(),
        port: port, pairingFile: File('${dir.path}/key'));
    final client = HttpClient();

    expect(await server.start(), isTrue);
    try {
      const total = 60;
      for (var i = 0; i < total; i++) {
        final res = await _postJson(client, port, '/download/add', {
          'url': 'https://cdn.example.com/pkg-$i.zip',
          'filename': 'pkg-$i.zip',
          'file_size': 64 * 1024 * 1024,
          'from_browser': true,
        });
        expect(res['success'], isTrue);
        expect(res['handoff_action'], 'show_popup');
      }

      // Duplicate of a queued item (including fragment normalization) must be suppressed.
      final queuedDup = await _postJson(client, port, '/download/add', {
        'url': 'https://cdn.example.com/pkg-42.zip#mirror',
        'filename': 'pkg-42.zip',
        'file_size': 64 * 1024 * 1024,
        'from_browser': true,
      });
      expect(queuedDup['success'], isTrue);
      expect(queuedDup['handoff_action'], 'duplicate_suppressed');

      // Drain all 60 items and verify strict FIFO ordering.
      for (var i = 0; i < total; i++) {
        final data = NsfxHttpServer.takePendingDownload(port);
        expect(data, isNotNull);
        expect(data!['filename'], 'pkg-$i.zip');
      }

      // Queue should now be empty.
      expect(NsfxHttpServer.takePendingDownload(port), isNull);

      // Recently dispatched item within 4s dedup window must still be suppressed.
      final recentDup = await _postJson(client, port, '/download/add', {
        'url': 'https://cdn.example.com/pkg-0.zip',
        'filename': 'pkg-0.zip',
        'file_size': 64 * 1024 * 1024,
        'from_browser': true,
      });
      expect(recentDup['success'], isTrue);
      expect(recentDup['handoff_action'], 'duplicate_suppressed');
    } finally {
      client.close(force: true);
      await server.stop();
    }
  });
}
