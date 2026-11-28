import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import '../../kernel_interface.dart';
import '../../../app_logger_service.dart';
import '../../../browser_extension_monitor_service.dart';
import '../../../client_config_service.dart';

class _QueuedPopupRequest {
  final String signature;
  final Map<String, dynamic> payload;

  const _QueuedPopupRequest({
    required this.signature,
    required this.payload,
  });
}

class NsfxHttpServer {
  static const maxBodyBytes = 256 * 1024;
  static final _random = Random.secure();
  static String _randomKey() =>
      base64Encode(List.generate(32, (_) => _random.nextInt(256)));
  final _desktopToken = _randomKey();
  static final _ownedPorts = <int, NsfxHttpServer>{};
  static Map<String, String> desktopHeaders(int port) {
    final server = _ownedPorts[port];
    return server == null ? {} : {'X-Hanabi-Desktop': server._desktopToken};
  }

  static Map<String, dynamic>? takePendingDownload(int port) =>
      _ownedPorts[port]?._takePendingDownload();

  static final _cipher = AesGcm.with256bits();
  final _seen = <String, int>{};
  final _decoded = Expando<Map<String, dynamic>>();
  final _replyContext = Expando<String>();
  late SecretKey _pairKey;
  final File? pairingFile;

  Future<void> _loadPairKey() async {
    final home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;
    final file = pairingFile ?? File('$home/.hdmx/browser-pairing.key');
    await file.parent.create(recursive: true);
    if (!await file.exists()) {
      final lock = await File('${file.path}.lock').open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        if (!await file.exists()) {
          final temp = File('${file.path}.$pid.tmp');
          try {
            await temp.writeAsString(_randomKey(), flush: true);
            await temp.rename(file.path);
          } finally {
            if (await temp.exists()) await temp.delete();
          }
        }
      } finally {
        await lock.close();
      }
    }
    final bytes = base64Decode((await file.readAsString()).trim());
    if (bytes.length != 32) {
      throw const FormatException('Invalid browser pairing key');
    }
    _pairKey = SecretKey(bytes);
  }

  HttpServer? _primaryServer;
  final List<HttpServer> _compatibilityServers = [];
  final KernelInterface _kernel;
  final int port;
  final Set<int> compatibilityPorts;
  bool _isRunning = false;
  final _logger = AppLoggerService();

  // 待主窗口确认的浏览器下载请求队列
  final ListQueue<_QueuedPopupRequest> _pendingPopups =
      ListQueue<_QueuedPopupRequest>();
  final _accepting = <String>{};
  final _acceptedRequests = <String, DateTime>{};
  final Set<String> _queuedPopupSignatures = <String>{};
  final Map<String, DateTime> _recentPopupSignatures = {};
  static const Duration _popupDedupWindow = Duration(seconds: 4);

  // 队列进人时的进程内信号。HTTP 服务器和主窗口在同一个 Dart 进程里，
  // 所以主窗口不必靠轮询才能发现新请求——轮询退化成兜底，即使降到
  // 极致精简模式的低频档，浏览器点下载依然是秒开弹窗。
  static final Set<void Function()> _pendingPopupListeners = {};

  static void addPendingPopupListener(void Function() listener) {
    _pendingPopupListeners.add(listener);
  }

  static void removePendingPopupListener(void Function() listener) {
    _pendingPopupListeners.remove(listener);
  }

  static void _notifyPendingPopupQueued() {
    for (final listener in _pendingPopupListeners.toList(growable: false)) {
      try {
        listener();
      } catch (_) {
        // 单个监听者出错不能影响 HTTP 响应。
      }
    }
  }

  // 在线用户统计
  final Map<String, DateTime> _activeSessions = {};
  final Map<String, Map<String, dynamic>> _deviceFingerprints =
      {}; // fingerprint -> device info
  final Map<String, String> _sessionToFingerprint =
      {}; // session_id -> fingerprint
  final List<Map<String, dynamic>> _onlineHistory = [];
  final List<Map<String, dynamic>> _allDevices = []; // 所有历史设备
  Timer? _cleanupTimer;
  Timer? _historyTimer;
  int? _lastLoggedUniqueDeviceCount;
  int? _lastLoggedSessionCount;
  int? _lastLoggedFingerprintMappingCount;
  static const Duration _sessionTimeout = Duration(minutes: 2);
  static const Duration _historyInterval = Duration(seconds: 10);

  bool get isRunning => _isRunning;

  NsfxHttpServer(
    this._kernel, {
    this.port = 9701,
    this.pairingFile,
    Iterable<int> compatibilityPorts = const [],
  }) : compatibilityPorts = compatibilityPorts
            .where((candidate) =>
                candidate != port &&
                ClientConfigService.isValidBrowserExtensionPortValue(candidate))
            .toSet();

  Future<bool> start() async {
    if (_isRunning) return true;

    try {
      _primaryServer =
          await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      await _loadPairKey();
      _ownedPorts[port] = this;
      _primaryServer!.listen(_handleRequest);
      _isRunning = true;
      _logger.info('NSFX-HTTP', 'HTTP server started on port $port');

      await _bindCompatibilityServers();

      // 启动会话清理定时器
      _startCleanupTimer();

      // 启动历史记录定时器
      _startHistoryTimer();

      return true;
    } catch (e) {
      await _primaryServer?.close(force: true);
      _logger.error('NSFX-HTTP', 'Failed to start HTTP server: $e');
      return false;
    }
  }

  Future<void> stop() async {
    _cleanupTimer?.cancel();
    _historyTimer?.cancel();
    _activeSessions.clear();
    _pendingPopups.clear();
    _queuedPopupSignatures.clear();
    _recentPopupSignatures.clear();
    _acceptedRequests.clear();
    _deviceFingerprints.clear();
    _sessionToFingerprint.clear();
    _onlineHistory.clear();
    _lastLoggedUniqueDeviceCount = null;
    _lastLoggedSessionCount = null;
    _lastLoggedFingerprintMappingCount = null;
    // 不清空 _allDevices，保留历史记录

    for (final server in _compatibilityServers) {
      _ownedPorts.remove(server.port);
      await server.close(force: true);
    }
    _compatibilityServers.clear();
    await _primaryServer?.close(force: true);
    _primaryServer = null;
    if (identical(_ownedPorts[port], this)) _ownedPorts.remove(port);
    _isRunning = false;
    _logger.info('NSFX-HTTP', 'HTTP server stopped');
  }

  Future<void> _bindCompatibilityServers() async {
    for (final compatibilityPort in compatibilityPorts) {
      try {
        final server = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          compatibilityPort,
        );
        _ownedPorts[compatibilityPort] = this;
        server.listen(_handleRequest);
        _compatibilityServers.add(server);
        _logger.info(
          'NSFX-HTTP',
          'HTTP compatibility bridge started on port $compatibilityPort',
        );
      } catch (error) {
        _logger.warning(
          'NSFX-HTTP',
          'Failed to start compatibility bridge on port $compatibilityPort: $error',
        );
      }
    }
  }

  void _handleRequest(HttpRequest request) async {
    final origin = request.headers['origin']?.join(',');
    final path = request.uri.path;
    request.response.headers.contentType = ContentType.json;
    final host = request.headers['host']?.join(',').toLowerCase();
    final localPort = request.connectionInfo?.localPort;
    if (!{'localhost:$localPort', '127.0.0.1:$localPort'}.contains(host) ||
        origin != null &&
            !{'chrome-extension', 'moz-extension'}
                .contains(Uri.tryParse(origin)?.scheme)) {
      _sendError(request, 403, 'Forbidden origin');
      return;
    }
    if (origin != null) {
      request.response.headers.set('Access-Control-Allow-Origin', origin);
      request.response.headers.set('Vary', 'Origin');
      request.response.headers
          .set('Access-Control-Allow-Methods', 'POST, OPTIONS');
      request.response.headers.set(
          'Access-Control-Allow-Headers', 'Content-Type, X-Hanabi-Envelope');
    }
    if (request.method == 'OPTIONS') {
      await request.response.close();
      return;
    }

    // 只记录非轮询请求的日志
    if (!_isPollingPath(path)) {
      _logger.debug('NSFX-HTTP', '${request.method} $path');
    }

    try {
      if (request.headers.value('X-Hanabi-Desktop') != _desktopToken) {
        if (request.method != 'POST' ||
            request.headers.value('X-Hanabi-Envelope') != '1' ||
            !{
              '/download/add',
              '/health',
              '/extension/telemetry',
              '/stats/heartbeat'
            }.contains(path)) {
          _sendError(request, 403, 'Pairing required');
          return;
        }
        final envelope = await _readJson(request);
        final nonce = envelope['nonce'] as String;
        final timestamp = envelope['time'] as int;
        final now = DateTime.now().millisecondsSinceEpoch;
        if ((now - timestamp).abs() > 30000) {
          throw const FormatException('Expired request');
        }
        final box = SecretBox.fromConcatenation(
            base64Decode(envelope['data'] as String),
            nonceLength: 0,
            macLength: 16);
        final iv = base64Decode(nonce);
        if (iv.length != 12) throw const FormatException('Invalid nonce');
        final context = '$path|$timestamp|$nonce';
        final bytes = await _cipher.decrypt(
            SecretBox(box.cipherText, nonce: iv, mac: box.mac),
            secretKey: _pairKey,
            aad: utf8.encode('request|$context'));
        while (_seen.isNotEmpty && _seen.values.first < now) {
          _seen.remove(_seen.keys.first);
        }
        if (_seen.containsKey(nonce) || _seen.length >= 8192) {
          _sendError(request, 429, 'Retry later');
          return;
        }
        _seen[nonce] = now + 60000;
        _decoded[request] =
            jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        _replyContext[request] = context;
      }
      switch (path) {
        case '/health':
          await _handleHealth(request);
          break;
        case '/download/add':
          await _handleAddDownload(request);
          break;
        case '/download/tasks':
          await _handleGetTasks(request);
          break;
        case '/download/statistics':
          await _handleGetStatistics(request);
          break;
        case '/download/pause':
          await _handlePause(request);
          break;
        case '/download/resume':
          await _handleResume(request);
          break;
        case '/download/cancel':
          await _handleCancel(request);
          break;
        case '/settings/download-config':
          if (request.method == 'GET') {
            await _handleGetConfig(request);
          } else {
            await _handleSetConfig(request);
          }
          break;
        case '/settings/download-dir':
          if (request.method == 'GET') {
            await _handleGetDownloadDir(request);
          } else {
            await _handleSetDownloadDir(request);
          }
          break;
        case '/stats/heartbeat':
          await _handleHeartbeat(request);
          break;
        case '/stats/offline':
          await _handleOffline(request);
          break;
        case '/stats/online':
          await _handleGetOnlineStats(request);
          break;
        case '/extension/telemetry':
          if (request.method == 'GET') {
            await _handleGetExtensionTelemetry(request);
          } else {
            await _handlePostExtensionTelemetry(request);
          }
          break;
        default:
          _logger.warning('NSFX-HTTP', 'Unknown path: $path');
          _sendError(request, 404, 'Not found');
      }
    } on TimeoutException {
      _sendError(request, 408, 'Request timeout');
    } on SecretBoxAuthenticationError {
      _sendError(request, 403, 'Invalid pairing');
    } on FormatException {
      _sendError(request, 400, 'Invalid request');
    } on TypeError {
      _sendError(request, 400, 'Invalid request');
    } on HttpException {
      _sendError(request, 413, 'Request too large');
    } catch (e) {
      _logger.error('NSFX-HTTP', 'Error handling $path: $e');
      _sendError(request, 500, 'Request failed');
    }
  }

  Future<void> _handleHealth(HttpRequest request) async {
    final clientConfig = ClientConfigService();
    final languagePreference = clientConfig.getLanguagePreference();
    final localeTag = _resolveExtensionLocaleTag(languagePreference);

    await _sendJson(request, {
      'status': 'ok',
      'version': '2.0.0',
      'kernel': _kernel.name,
      'running': _kernel.isRunning,
      'language_preference': languagePreference,
      'locale': localeTag,
      'browser_download_handling_mode':
          clientConfig.getBrowserDownloadHandlingMode(),
      'browser_download_small_file_threshold':
          clientConfig.getBrowserDownloadSmallFileThreshold(),
    });
  }

  String _resolveExtensionLocaleTag(String preference) {
    final normalized = preference.trim().toLowerCase().replaceAll('-', '_');
    if (normalized.startsWith('zh')) {
      return 'zh';
    }
    if (normalized.startsWith('en')) {
      return 'en';
    }

    final systemLocale = Platform.localeName.toLowerCase().replaceAll('-', '_');
    if (systemLocale.startsWith('zh')) {
      return 'zh';
    }

    return 'en';
  }

  Future<void> _handleAddDownload(HttpRequest request) async {
    final body = await _readBody(request);

    final url = body['url'] as String?;
    final filename = body['filename'] as String?;

    if (url == null || filename == null) {
      _sendError(request, 400, 'Missing url or filename');
      return;
    }

    _logger.info('NSFX-HTTP', 'Add download request: $filename');

    final popupRequest = <String, dynamic>{
      'url': url,
      'filename': filename,
      'referer': body['referer'],
      'user_agent': body['userAgent'] ?? body['user_agent'],
      'cookies': body['cookies'],
      'headers': body['headers'],
      'save_dir': body['save_dir'] ?? body['saveDir'],
      'file_size': _readPositiveInt(
        body,
        const ['file_size', 'fileSize', 'total_bytes', 'totalBytes'],
      ),
      'mime': body['mime'],
      'danger': body['danger'],
      'browser': body['browser'],
      'from_browser': body['from_browser'],
      'timestamp': DateTime.now().toIso8601String(),
    };
    final now = DateTime.now();
    final popupSignature = _popupSignatureFor(popupRequest);
    _cleanupExpiredPopupSignatures(now);

    final requestId = body['request_id'] as String?;
    while (_acceptedRequests.isNotEmpty &&
        !_acceptedRequests.values.first.isAfter(now)) {
      _acceptedRequests.remove(_acceptedRequests.keys.first);
    }
    if (requestId != null && _acceptedRequests.containsKey(requestId)) {
      await _sendJson(
          request, {'success': true, 'handoff_action': 'duplicate_suppressed'});
      return;
    }
    void rememberAcceptance() {
      _rememberRecentPopupSignature(popupSignature, DateTime.now());
      if (requestId != null) {
        if (_acceptedRequests.length >= 8192) {
          _acceptedRequests.remove(_acceptedRequests.keys.first);
        }
        _acceptedRequests[requestId] =
            DateTime.now().add(const Duration(minutes: 5));
      }
    }

    final hasQueuedDuplicate = _queuedPopupSignatures.contains(popupSignature);
    final recentDuplicateUntil = _recentPopupSignatures[popupSignature];
    if (hasQueuedDuplicate ||
        (recentDuplicateUntil != null && recentDuplicateUntil.isAfter(now))) {
      _logger.warning(
        'NSFX-HTTP',
        'Suppress duplicate browser download request: $filename',
      );
      await _sendJson(request, {
        'success': true,
        'message': 'Duplicate browser download request suppressed',
        'handoff_action': 'duplicate_suppressed',
      });
      return;
    }

    final clientConfig = ClientConfigService();
    final handlingMode = clientConfig.getBrowserDownloadHandlingMode();
    final fileSize = popupRequest['file_size'] as int?;
    final unsafeBrowserDanger = _hasUnsafeBrowserDanger(body['danger']);
    final shouldAcceptSilently =
        ClientConfigService.shouldSilentlyAcceptBrowserDownload(
      mode: handlingMode,
      fileSizeBytes: fileSize,
      smallFileThresholdBytes:
          clientConfig.getBrowserDownloadSmallFileThreshold(),
      hasUnsafeBrowserDanger: unsafeBrowserDanger,
    );

    if (shouldAcceptSilently) {
      if (!_accepting.add(popupSignature)) {
        _sendError(request, 409, 'Download acceptance in progress');
        return;
      }
      try {
        await _acceptDownloadDirectly(request, popupRequest,
            mode: handlingMode, onAccepted: rememberAcceptance);
      } finally {
        _accepting.remove(popupSignature);
      }
      return;
    }

    // 添加到待确认队列，由主程序拉起下载对话框处理
    if (_pendingPopups.length >= 128) {
      _sendError(request, 429, 'Download queue full');
      return;
    }
    _pendingPopups.addLast(
      _QueuedPopupRequest(signature: popupSignature, payload: popupRequest),
    );
    _queuedPopupSignatures.add(popupSignature);
    rememberAcceptance();

    _logger.info(
        'NSFX-HTTP', 'Download queued for main-window confirmation: $filename');
    await _sendJson(request, {
      'success': true,
      'message': 'Queued for main-window confirmation',
      'handoff_action': 'show_popup',
    });
    _notifyPendingPopupQueued();
  }

  Map<String, dynamic>? _takePendingDownload() {
    _cleanupExpiredPopupSignatures();
    if (_pendingPopups.isEmpty) return null;
    final entry = _pendingPopups.removeFirst();
    _queuedPopupSignatures.remove(entry.signature);
    return entry.payload;
  }

  Future<void> _acceptDownloadDirectly(
    HttpRequest request,
    Map<String, dynamic> downloadData, {
    required String mode,
    required void Function() onAccepted,
  }) async {
    final url = downloadData['url']?.toString() ?? '';
    final filename = downloadData['filename']?.toString() ?? '';
    if (url.isEmpty || filename.isEmpty) {
      _sendError(request, 400, 'Missing url or filename');
      return;
    }

    final headersRaw = downloadData['headers'];
    final headers = headersRaw is Map
        ? headersRaw.map(
            (key, value) => MapEntry(key.toString(), value?.toString() ?? ''),
          )
        : null;
    final clientConfig = ClientConfigService();
    final saveDir =
        (downloadData['save_dir'] ?? downloadData['saveDir'])?.toString();
    final taskId = await _kernel.addDownload(
      url,
      filename,
      referer: downloadData['referer']?.toString(),
      userAgent:
          (downloadData['user_agent'] ?? downloadData['userAgent'])?.toString(),
      cookies: downloadData['cookies']?.toString(),
      headers: headers,
      saveDir: (saveDir?.trim().isNotEmpty ?? false) ? saveDir!.trim() : null,
      startPaused: !clientConfig.getAutoStartDownload(),
      expectedSizeHint: (downloadData['file_size'] as num?)?.toInt(),
    );

    if (taskId == null) {
      _sendError(request, 500, 'Failed to add download task');
      return;
    }

    onAccepted();
    _logger.info(
      'NSFX-HTTP',
      'Download accepted without popup: $filename (mode=$mode, task=$taskId)',
    );
    await _sendJson(request, {
      'success': true,
      'message': 'Download accepted without popup',
      'handoff_action': 'silent_add',
      'task_id': taskId,
    });
  }

  void _rememberRecentPopupSignature(String signature, DateTime now) {
    _recentPopupSignatures.remove(signature);
    _recentPopupSignatures[signature] = now.add(_popupDedupWindow);
  }

  void _cleanupExpiredPopupSignatures([DateTime? now]) {
    final current = now ?? DateTime.now();
    while (_recentPopupSignatures.isNotEmpty) {
      final firstKey = _recentPopupSignatures.keys.first;
      final expiresAt = _recentPopupSignatures[firstKey]!;
      if (expiresAt.isAfter(current)) {
        break;
      }
      _recentPopupSignatures.remove(firstKey);
    }
  }

  String _popupSignatureFor(Map<String, dynamic> popupRequest) {
    final url = _normalizePopupSignatureField(popupRequest['url']);
    final filename = _normalizePopupSignatureField(popupRequest['filename']);
    final referer = _normalizePopupSignatureField(popupRequest['referer']);
    return '$url|$filename|$referer';
  }

  String _normalizePopupSignatureField(Object? value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) {
      return '';
    }

    try {
      final parsed = Uri.parse(text);
      if (!parsed.hasScheme || !parsed.hasAuthority) {
        return text;
      }
      return parsed.removeFragment().toString();
    } catch (_) {
      return text;
    }
  }

  int? _readPositiveInt(
    Map<String, dynamic> data,
    Iterable<String> keys,
  ) {
    for (final key in keys) {
      final value = data[key];
      final parsed = value is num ? value.toInt() : int.tryParse('$value');
      if (parsed != null && parsed > 0) {
        return parsed;
      }
    }
    return null;
  }

  bool _hasUnsafeBrowserDanger(Object? value) {
    final text = value?.toString().trim().toLowerCase() ?? '';
    if (text.isEmpty ||
        text == 'safe' ||
        text == 'accepted' ||
        text == 'allowlistedbypolicy') {
      return false;
    }
    return true;
  }

  Future<void> _handleGetTasks(HttpRequest request) async {
    final tasks = await _kernel.getTasks();
    await _sendJson(request, {
      'success': true,
      'data': tasks.map(_taskToJson).toList(),
    });
  }

  Future<void> _handleGetStatistics(HttpRequest request) async {
    final stats = await _kernel.getStatistics();
    final tasks = await _kernel.getTasks();

    // 统计各状态的任务数
    int completedCount = 0;
    int failedCount = 0;

    for (final task in tasks) {
      if (task.status == DownloadStatus.completed) {
        completedCount++;
      } else if (task.status == DownloadStatus.failed) {
        failedCount++;
      }
    }

    await _sendJson(request, {
      'success': true,
      'data': stats != null
          ? {
              'total_downloads': stats.totalTasks,
              'active_tasks': stats.activeDownloads,
              'completed_tasks': completedCount,
              'failed_tasks': failedCount,
              'total_downloaded_bytes': stats.totalDownloaded,
              'total_speed': stats.totalSpeed,
            }
          : null,
    });
  }

  Future<void> _handlePause(HttpRequest request) async {
    final body = await _readBody(request);
    final taskId = body['task_id'] as String?;

    if (taskId == null) {
      _sendError(request, 400, 'Missing task_id');
      return;
    }

    _logger.info('NSFX-HTTP', 'Pause task: $taskId');
    final success = await _kernel.pauseDownload(taskId);
    await _sendJson(request, {'success': success});
  }

  Future<void> _handleResume(HttpRequest request) async {
    final body = await _readBody(request);
    final taskId = body['task_id'] as String?;

    if (taskId == null) {
      _sendError(request, 400, 'Missing task_id');
      return;
    }

    _logger.info('NSFX-HTTP', 'Resume task: $taskId');
    final success = await _kernel.resumeDownload(taskId);
    await _sendJson(request, {'success': success});
  }

  Future<void> _handleCancel(HttpRequest request) async {
    final body = await _readBody(request);
    final taskId = body['task_id'] as String?;

    if (taskId == null) {
      _sendError(request, 400, 'Missing task_id');
      return;
    }

    _logger.info('NSFX-HTTP', 'Cancel task: $taskId');
    final success = await _kernel.cancelDownload(taskId);
    await _sendJson(request, {'success': success});
  }

  Future<void> _handleGetConfig(HttpRequest request) async {
    final config = await _kernel.getConfig();
    await _sendJson(request, {
      'success': true,
      'data': config != null
          ? {
              'threads': config.threads,
              'segments': config.segments,
              'mode': config.mode,
              'max_concurrent_tasks': config.maxConcurrentTasks,
              'segment_speed_limit': config.segmentSpeedLimit,
              'global_speed_limit': config.globalSpeedLimit,
              'enable_dynamic_segments': config.enableDynamicSegments,
              'conflict_strategy': config.conflictStrategy,
              'default_user_agent': config.defaultUserAgent,
              'http_version_policy': config.httpVersionPolicy,
              'allow_insecure_tls': config.allowInsecureTls,
              'global_max_connections': config.globalMaxConnections,
              'connection_timeout': config.connectionTimeout,
              'read_timeout': config.readTimeout,
              'proxy': config.proxy != null
                  ? {
                      'enabled': config.proxy!.enabled,
                      'type': config.proxy!.type,
                      'host': config.proxy!.host,
                      'port': config.proxy!.port,
                      'username': config.proxy!.username,
                      'has_password':
                          config.proxy!.password?.isNotEmpty == true,
                      'requires_auth': config.proxy!.requiresAuth,
                    }
                  : null,
            }
          : null,
    });
  }

  Future<void> _handleSetConfig(HttpRequest request) async {
    final body = await _readBody(request);
    _logger.info('NSFX-HTTP', 'Update config');

    final current = await _kernel.getConfig();

    ProxyConfig? proxy;
    if (body['proxy'] != null) {
      final p = body['proxy'] as Map<String, dynamic>;
      proxy = ProxyConfig(
        enabled: p['enabled'] ?? false,
        type: p['type'] ?? 'http',
        host: p['host'] ?? '',
        port: p['port'] ?? 7897,
        username: p['username'],
        password: p.containsKey('password')
            ? p['password']
            : current?.proxy?.password,
        requiresAuth: p['requires_auth'] ?? false,
      );
    } else {
      proxy = current?.proxy;
    }

    final config = DownloadConfig(
      threads: body['threads'] ?? current?.threads ?? 8,
      segments: body['segments'] ?? current?.segments ?? 8,
      mode: body['mode'] ?? current?.mode ?? 'auto',
      maxConcurrentTasks:
          body['max_concurrent_tasks'] ?? current?.maxConcurrentTasks ?? 3,
      segmentSpeedLimit:
          body['segment_speed_limit'] ?? current?.segmentSpeedLimit ?? 0,
      globalSpeedLimit:
          body['global_speed_limit'] ?? current?.globalSpeedLimit ?? 0,
      enableDynamicSegments: body['enable_dynamic_segments'] ??
          current?.enableDynamicSegments ??
          true,
      conflictStrategy:
          body['conflict_strategy'] ?? current?.conflictStrategy ?? 'increment',
      defaultUserAgent: (body['default_user_agent'] ??
              current?.defaultUserAgent ??
              DownloadConfig.defaultUserAgentFallback)
          .toString(),
      httpVersionPolicy:
          (body['http_version_policy'] ?? current?.httpVersionPolicy ?? 'auto')
              .toString(),
      allowInsecureTls:
          body['allow_insecure_tls'] ?? current?.allowInsecureTls ?? false,
      globalMaxConnections:
          body['global_max_connections'] ?? current?.globalMaxConnections ?? 32,
      connectionTimeout:
          body['connection_timeout'] ?? current?.connectionTimeout ?? 30,
      readTimeout: body['read_timeout'] ?? current?.readTimeout ?? 120,
      proxy: proxy,
    );

    final success = await _kernel.setConfig(config);
    await _sendJson(request, {'success': success});
  }

  Future<void> _handleGetDownloadDir(HttpRequest request) async {
    final dir = await _kernel.getDownloadDir();
    await _sendJson(request, {'success': true, 'data': dir});
  }

  Future<void> _handleSetDownloadDir(HttpRequest request) async {
    final body = await _readBody(request);
    final path = body['path'] as String?;

    if (path == null) {
      _sendError(request, 400, 'Missing path');
      return;
    }

    _logger.info('NSFX-HTTP', 'Set download dir: $path');
    final success = await _kernel.setDownloadDir(path);
    await _sendJson(request, {'success': success});
  }

  // ========== 在线统计相关处理 ==========

  /// 启动会话清理定时器
  void _startCleanupTimer() {
    _cleanupTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      _cleanupExpiredSessions();
    });
  }

  /// 启动历史记录定时器
  void _startHistoryTimer() {
    _historyTimer = Timer.periodic(_historyInterval, (_) {
      _recordOnlineHistory();
    });
  }

  /// 清理过期会话
  void _cleanupExpiredSessions() {
    final now = DateTime.now();
    final expiredSessions = <String>[];

    _activeSessions.forEach((sessionId, lastHeartbeat) {
      if (now.difference(lastHeartbeat) > _sessionTimeout) {
        expiredSessions.add(sessionId);
      }
    });

    for (final sessionId in expiredSessions) {
      _activeSessions.remove(sessionId);
      _sessionToFingerprint.remove(sessionId); // 同时清理指纹映射
      _logger.debug('NSFX-HTTP', 'Session expired: $sessionId');
    }

    if (expiredSessions.isNotEmpty) {
      _logger.info(
          'NSFX-HTTP', 'Cleaned up ${expiredSessions.length} expired sessions');
      _logUniqueDeviceStatsIfChanged();
    }
  }

  /// 记录在线历史
  void _recordOnlineHistory() {
    final now = DateTime.now();
    final uniqueDevices = _getUniqueDeviceCount(); // 使用唯一设备数而不是会话数

    _onlineHistory.add({
      'timestamp': now.toIso8601String(),
      'count': uniqueDevices, // 记录唯一设备数
    });

    // 保留最近100个数据点（约16分钟）
    if (_onlineHistory.length > 100) {
      _onlineHistory.removeAt(0);
    }
  }

  /// 处理心跳请求
  Future<void> _handleHeartbeat(HttpRequest request) async {
    final body = await _readBody(request);
    final sessionId = body['session_id'] as String?;
    final fingerprint = body['device_fingerprint'] as String?;
    final deviceInfo = body['device_info'] as Map<String, dynamic>?;

    if (sessionId == null) {
      _sendError(request, 400, 'Missing session_id');
      return;
    }

    // 更新会话最后活跃时间
    final isNewSession = !_activeSessions.containsKey(sessionId);
    _activeSessions[sessionId] = DateTime.now();

    // 处理设备指纹
    if (fingerprint != null) {
      _sessionToFingerprint[sessionId] = fingerprint;
      _logger.debug(
          'NSFX-HTTP', 'Mapped session $sessionId to fingerprint $fingerprint');

      // 更新设备信息
      if (!_deviceFingerprints.containsKey(fingerprint)) {
        final fingerprintShort =
            fingerprint.length >= 8 ? fingerprint.substring(0, 8) : fingerprint;

        _deviceFingerprints[fingerprint] = {
          'fingerprint': fingerprint,
          'fingerprint_short': fingerprintShort,
          'device_info': deviceInfo,
          'device_summary': _getDeviceSummary(deviceInfo),
          'first_seen': DateTime.now().toIso8601String(),
          'last_seen': DateTime.now().toIso8601String(),
          'session_count': 1,
        };

        // 添加到历史设备列表
        _allDevices.add({
          ..._deviceFingerprints[fingerprint]!,
          'added_at': DateTime.now().toIso8601String(),
        });

        _logger.info('NSFX-HTTP', 'New device registered: $fingerprintShort');
      } else {
        // 更新现有设备
        _deviceFingerprints[fingerprint]!['last_seen'] =
            DateTime.now().toIso8601String();
        _deviceFingerprints[fingerprint]!['session_count'] =
            (_deviceFingerprints[fingerprint]!['session_count'] as int) + 1;
      }
    }

    if (isNewSession) {
      _logger.info('NSFX-HTTP', 'New session: $sessionId');
    }

    final telemetryRaw = body['telemetry'];
    final logsRaw = body['logs'];
    if (deviceInfo?['deviceType'] == 'browser_extension' ||
        telemetryRaw is Map ||
        logsRaw is List) {
      BrowserExtensionMonitorService().ingestPayload(
        sessionId: sessionId,
        fingerprint: fingerprint,
        deviceInfo: deviceInfo,
        telemetryMap: telemetryRaw is Map
            ? Map<String, dynamic>.from(telemetryRaw)
            : null,
        rawLogs: logsRaw is List ? logsRaw : null,
      );
    }

    // 计算唯一设备数（去重）
    final uniqueDevices = _getUniqueDeviceCount();
    _logUniqueDeviceStatsIfChanged(uniqueDevices: uniqueDevices);

    await _sendJson(request, {
      'success': true,
      'data': {
        'online_users': _activeSessions.length,
        'unique_devices': uniqueDevices,
        'session_id': sessionId,
      },
    });
  }

  /// 获取唯一设备数量
  int _getUniqueDeviceCount() {
    final activeFingerprints = <String>{};

    for (final sessionId in _activeSessions.keys) {
      final fingerprint = _sessionToFingerprint[sessionId];
      if (fingerprint != null) {
        activeFingerprints.add(fingerprint);
      }
    }

    return activeFingerprints.length;
  }

  void _logUniqueDeviceStatsIfChanged({int? uniqueDevices}) {
    final currentUniqueDevices = uniqueDevices ?? _getUniqueDeviceCount();
    final currentSessionCount = _activeSessions.length;
    final currentMappingCount = _sessionToFingerprint.length;

    if (_lastLoggedUniqueDeviceCount == currentUniqueDevices &&
        _lastLoggedSessionCount == currentSessionCount &&
        _lastLoggedFingerprintMappingCount == currentMappingCount) {
      return;
    }

    _lastLoggedUniqueDeviceCount = currentUniqueDevices;
    _lastLoggedSessionCount = currentSessionCount;
    _lastLoggedFingerprintMappingCount = currentMappingCount;

    _logger.debug('NSFX-HTTP',
        'Unique devices: $currentUniqueDevices (sessions: $currentSessionCount, mappings: $currentMappingCount)');
  }

  bool _isPollingPath(String path) {
    switch (path) {
      case '/download/pending-popup':
      case '/download/tasks':
      case '/download/statistics':
      case '/health':
      case '/stats/heartbeat':
      case '/stats/online':
      case '/extension/telemetry':
        return true;
      default:
        return false;
    }
  }

  /// 获取设备摘要信息
  String _getDeviceSummary(Map<String, dynamic>? deviceInfo) {
    if (deviceInfo == null) return 'Unknown Device';

    final browser = deviceInfo['browser'] ?? 'Unknown';
    final os = deviceInfo['os'] ?? 'Unknown';
    final deviceType = deviceInfo['deviceType'] ?? 'Unknown';

    return '$browser on $os ($deviceType)';
  }

  /// 处理下线请求
  Future<void> _handleOffline(HttpRequest request) async {
    final body = await _readBody(request);
    final sessionId = body['session_id'] as String?;

    if (sessionId == null) {
      _sendError(request, 400, 'Missing session_id');
      return;
    }

    _activeSessions.remove(sessionId);
    _sessionToFingerprint.remove(sessionId);
    _logger.info('NSFX-HTTP', 'Session offline: $sessionId');
    _logUniqueDeviceStatsIfChanged();

    await _sendJson(request, {
      'success': true,
      'data': {
        'online_users': _activeSessions.length,
        'unique_devices': _getUniqueDeviceCount(),
      },
    });
  }

  /// 获取在线统计数据
  Future<void> _handleGetOnlineStats(HttpRequest request) async {
    final uniqueDevices = _getUniqueDeviceCount();

    // 获取活跃设备列表
    final activeDevices = <Map<String, dynamic>>[];
    final activeFingerprints = <String>{};

    for (final sessionId in _activeSessions.keys) {
      final fingerprint = _sessionToFingerprint[sessionId];
      if (fingerprint != null && !activeFingerprints.contains(fingerprint)) {
        activeFingerprints.add(fingerprint);
        final deviceData = _deviceFingerprints[fingerprint];
        if (deviceData != null) {
          activeDevices.add(deviceData);
        }
      }
    }

    // 计算平均会话时间（简化版）
    final avgSessionTime = _activeSessions.isEmpty ? 0 : 5.0; // 简化计算

    await _sendJson(request, {
      'success': true,
      'data': {
        'current_online': _activeSessions.length,
        'unique_devices': uniqueDevices,
        'avg_session_time': avgSessionTime,
        'history': _onlineHistory,
        'active_sessions': _activeSessions.length,
        'devices': activeDevices,
        'total_devices_ever': _allDevices.length,
      },
    });
  }

  Future<void> _handlePostExtensionTelemetry(HttpRequest request) async {
    final body = await _readBody(request);
    final sessionId = body['session_id'] as String?;
    if (sessionId == null || sessionId.trim().isEmpty) {
      _sendError(request, 400, 'Missing session_id');
      return;
    }

    final fingerprint = body['device_fingerprint'] as String?;
    final deviceInfo = body['device_info'] is Map
        ? Map<String, dynamic>.from(body['device_info'] as Map)
        : null;
    final telemetryMap = body['telemetry'] is Map
        ? Map<String, dynamic>.from(body['telemetry'] as Map)
        : null;
    final rawLogs = body['logs'] is List ? body['logs'] as List : null;

    BrowserExtensionMonitorService().ingestPayload(
      sessionId: sessionId,
      fingerprint: fingerprint,
      deviceInfo: deviceInfo,
      telemetryMap: telemetryMap,
      rawLogs: rawLogs,
    );

    await _sendJson(request, {
      'success': true,
      'received_logs': rawLogs?.length ?? 0,
    });
  }

  Future<void> _handleGetExtensionTelemetry(HttpRequest request) async {
    await _sendJson(request, {
      'success': true,
      'data': BrowserExtensionMonitorService().toSummaryJson(),
    });
  }

  Map<String, dynamic> _taskToJson(DownloadTask task) {
    return task.toJson();
  }

  Future<Map<String, dynamic>> _readBody(HttpRequest request) async {
    return _decoded[request] ?? await _readJson(request);
  }

  Future<Map<String, dynamic>> _readJson(HttpRequest request) async {
    final bytes = BytesBuilder(copy: false);
    if (request.contentLength > maxBodyBytes) {
      throw const HttpException('Request too large');
    }
    await for (final chunk in request.timeout(const Duration(seconds: 10))) {
      if (bytes.length + chunk.length > maxBodyBytes) {
        throw const HttpException('Request too large');
      }
      bytes.add(chunk);
    }
    return jsonDecode(utf8.decode(bytes.takeBytes())) as Map<String, dynamic>;
  }

  Future<void> _sendJson(HttpRequest request, Map<String, dynamic> data) async {
    request.response.statusCode = 200;
    final enriched = <String, dynamic>{...data};
    final connectedPort = request.connectionInfo?.localPort ?? port;

    enriched.putIfAbsent('api_port', () => port);
    enriched.putIfAbsent('connected_port', () => connectedPort);
    enriched.putIfAbsent(
      'requires_port_switch',
      () => connectedPort != port,
    );
    enriched.putIfAbsent('service_host', () => '127.0.0.1:$port');

    final context = _replyContext[request];
    if (context == null) {
      request.response.write(jsonEncode(enriched));
    } else {
      final box = await _cipher.encrypt(utf8.encode(jsonEncode(enriched)),
          secretKey: _pairKey, aad: utf8.encode('response|$context'));
      request.response.write(jsonEncode({
        'nonce': base64Encode(box.nonce),
        'data': base64Encode([...box.cipherText, ...box.mac.bytes])
      }));
    }
    try {
      await request.response.close();
    } catch (_) {}
  }

  void _sendError(HttpRequest request, int code, String message) {
    try {
      request.response.statusCode = code;
      request.response.write(jsonEncode({'success': false, 'error': message}));
      unawaited(request.response.close().catchError((_) {}));
    } catch (_) {}
  }
}
