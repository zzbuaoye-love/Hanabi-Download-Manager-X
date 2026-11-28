import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as path;

import '../../../utils/constants.dart';
import '../../app_logger_service.dart';
import '../kernel_interface.dart';
import '../next/downloader/download_header_builder.dart';
import 'neonsf_process_bridge.dart';
import 'neonsf_task_storage.dart';

class NeoNsfKernel implements KernelInterface {
  NeoNsfKernel({
    NeoNsfProcessBridge? bridge,
    NeoNsfTaskStorage? storage,
  })  : _bridge = bridge ?? NeoNsfProcessBridge(),
        _storage = storage ?? NeoNsfTaskStorage();

  final NeoNsfProcessBridge _bridge;
  final NeoNsfTaskStorage _storage;
  final AppLoggerService _logger = AppLoggerService();
  final Map<String, DownloadTask> _tasks = <String, DownloadTask>{};
  final Map<String, Map<String, String>> _requestHeaders =
      <String, Map<String, String>>{};
  final Map<String, Map<String, String>> _resumeValidators =
      <String, Map<String, String>>{};
  final Map<String, int> _taskConfigRevision = <String, int>{};
  final Set<String> _detachingTasks = <String>{};

  /// Tasks that were mid-flight when the sidecar died, replayed once it is back.
  final Set<String> _interruptedTasks = <String>{};

  static const int _supportedProtocolVersion = 2;
  final StreamController<DownloadTask> _progressController =
      StreamController<DownloadTask>.broadcast(sync: true);
  final StreamController<DownloadTask> _completeController =
      StreamController<DownloadTask>.broadcast(sync: true);
  final StreamController<DownloadStatistics> _statisticsController =
      StreamController<DownloadStatistics>.broadcast(sync: true);

  StreamSubscription<Map<String, dynamic>>? _eventSubscription;
  Timer? _statisticsTimer;
  Timer? _saveTimer;
  bool _isRunning = false;
  bool _dirty = false;
  bool _disposed = false;
  int _configRevision = 0;
  DownloadConfig _config = DownloadConfig();
  late String _downloadDir;

  static Future<bool> hasPersistedTasks() async =>
      (await NeoNsfTaskStorage().loadTasks()).isNotEmpty;

  @override
  String get name =>
      '${AppConstants.neoKernelName} ${AppConstants.neoKernelVersion}';

  @override
  bool get isRunning => _isRunning;

  @override
  Stream<DownloadTask> get onProgress => _progressController.stream;

  @override
  Stream<DownloadTask> get onComplete => _completeController.stream;

  @override
  Stream<DownloadStatistics> get onStatistics => _statisticsController.stream;

  bool canAccept({required String url, int? expectedSizeHint}) {
    final scheme = Uri.tryParse(url)?.scheme.toLowerCase();
    return scheme == 'http' || scheme == 'https';
  }

  @override
  Future<bool> start() async {
    if (_isRunning) return true;
    try {
      final home = Platform.environment['USERPROFILE'] ??
          Platform.environment['HOME'] ??
          Directory.current.path;
      _downloadDir = path.join(home, 'Downloads');
      _tasks
        ..clear()
        ..addAll(await _storage.loadTasks());
      _requestHeaders
        ..clear()
        ..addEntries(
          _tasks.keys.map(
            (taskId) => MapEntry(taskId, _storage.requestHeadersFor(taskId)),
          ),
        );
      _resumeValidators
        ..clear()
        ..addEntries(
          _tasks.keys.map(
            (taskId) => MapEntry(
              taskId,
              _storage.resumeValidatorsFor(taskId),
            ),
          ),
        );
      _eventSubscription = _bridge.events.listen(_handleEvent);
      final ready = await _bridge.start();
      if (ready['protocolVersion'] != _supportedProtocolVersion) {
        throw StateError(
          'Unsupported NeoNSF protocol version '
          '${ready['protocolVersion']} (expected $_supportedProtocolVersion).',
        );
      }
      await _pushEngineConfig();
      _statisticsTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _emitStatistics(),
      );
      _saveTimer = Timer.periodic(
        const Duration(seconds: 10),
        (_) {
          if (_dirty && _hasActiveWork()) {
            _saveInBackground();
          }
        },
      );
      _isRunning = true;
      _logger.info('NeoNSF', 'NeoNSF kernel started');
      return true;
    } catch (error) {
      _logger.warning('NeoNSF', 'NeoNSF startup failed: $error');
      await _eventSubscription?.cancel();
      _eventSubscription = null;
      await _bridge.stop(force: true);
      return false;
    }
  }

  @override
  Future<void> stop() async {
    if (!_isRunning && !_bridge.isRunning) return;
    _statisticsTimer?.cancel();
    _statisticsTimer = null;
    _saveTimer?.cancel();
    _saveTimer = null;
    for (final task in _tasks.values) {
      if (task.status == DownloadStatus.downloading ||
          task.status == DownloadStatus.pending) {
        try {
          await _bridge.pause(task.id);
        } catch (_) {}
        task.status = DownloadStatus.paused;
        task.speed = 0;
        task.eta = 0;
      }
    }
    await _saveTasks();
    await _bridge.stop();
    await _eventSubscription?.cancel();
    _eventSubscription = null;
    _isRunning = false;
  }

  @override
  Future<String?> addDownload(
    String url,
    String filename, {
    String? referer,
    String? userAgent,
    String? cookies,
    Map<String, dynamic>? headers,
    String? saveDir,
    bool startPaused = false,
    int? expectedSizeHint,
  }) async {
    if (!_isRunning) {
      throw StateError('NeoNSF is not running. Did it crash?');
    }
    if (!canAccept(url: url, expectedSizeHint: expectedSizeHint)) {
      throw StateError('NeoNSF cannot accept this URL.');
    }
    final targetDir =
        (saveDir?.trim().isNotEmpty ?? false) ? saveDir!.trim() : _downloadDir;
    await Directory(targetDir).create(recursive: true);
    final resolvedName = await _resolveConflict(
      _sanitizeFileName(filename),
      targetDir,
    );
    final taskId = _generateId();
    final task = DownloadTask(
      id: taskId,
      url: url,
      filename: resolvedName,
      filepath: path.join(targetDir, resolvedName),
      status: startPaused ? DownloadStatus.paused : DownloadStatus.pending,
      totalSize: expectedSizeHint ?? 0,
      threadCount: 1,
      kernelId: DownloadTask.neoNsfKernelId,
      effectiveHttpVersionPolicy: _config.httpVersionPolicy,
      resumeDecisionLabel: 'NeoNSF Native Planner',
      resumeDecisionReason:
          'Native planner will choose direct or parallel range transfer.',
    );
    _tasks[taskId] = task;
    _requestHeaders[taskId] = _buildRequestHeaders(
      referer: referer,
      userAgent: userAgent,
      cookies: cookies,
      headers: headers,
    );
    await _saveTasks();

    if (!startPaused) {
      try {
        await _enqueueTask(task);
      } catch (e) {
        _tasks.remove(taskId);
        _requestHeaders.remove(taskId);
        _resumeValidators.remove(taskId);
        _taskConfigRevision.remove(taskId);
        await _saveTasks();
        rethrow;
      }
    }
    _emitProgress(task);
    return taskId;
  }

  Map<String, String> _buildRequestHeaders({
    String? referer,
    String? userAgent,
    String? cookies,
    Map<String, dynamic>? headers,
  }) {
    final raw = <String, String>{
      for (final entry in (headers ?? const <String, dynamic>{}).entries)
        if (entry.value != null) entry.key: entry.value.toString(),
    };
    final sanitized = sanitizeDownloadHeaders(raw);
    final resolvedReferer = (referer?.trim().isNotEmpty ?? false)
        ? referer!.trim()
        : lookupHeaderValue(headers, 'referer');
    final resolvedCookie = (cookies?.trim().isNotEmpty ?? false)
        ? cookies!.trim()
        : lookupHeaderValue(headers, 'cookie');
    final resolvedUserAgent = (userAgent?.trim().isNotEmpty ?? false)
        ? userAgent!.trim()
        : lookupHeaderValue(headers, 'user-agent') ?? _config.defaultUserAgent;
    return <String, String>{
      ...sanitized,
      if (resolvedReferer != null) 'Referer': resolvedReferer,
      if (resolvedCookie != null) 'Cookie': resolvedCookie,
      'User-Agent': resolvedUserAgent,
    };
  }

  Future<bool> _enqueueTask(DownloadTask task) {
    final requestHeaders = _requestHeaders[task.id]?.isNotEmpty == true
        ? _requestHeaders[task.id]!
        : _buildRequestHeaders();
    final proxy = _config.proxy;
    final proxyType = proxy?.type.trim().toLowerCase() ?? 'direct';
    final proxyHost = proxy?.host.trim() ?? '';
    final proxyPort = proxy?.port ?? 0;
    final proxyEnabled = proxy?.enabled == true &&
        proxyType != 'direct' &&
        (proxyType == 'system' ||
            (proxyHost.isNotEmpty && proxyPort >= 1 && proxyPort <= 65535));
    final includeProxyAuth = proxyEnabled &&
        proxyType != 'system' &&
        (proxy!.requiresAuth ||
            ((proxy.username?.trim().isNotEmpty ?? false) &&
                (proxy.password?.isNotEmpty ?? false)));
    final maxConnections = _config.mode == 'single'
        ? 1
        : min(
            _config.threads.clamp(1, 16),
            _config.globalMaxConnections.clamp(1, 16),
          );
    _taskConfigRevision[task.id] = _configRevision;
    return _bridge.enqueue(<String, dynamic>{
      'taskId': task.id,
      'url': task.url,
      'filePath': task.filepath,
      'expectedSize': task.totalSize > 0 ? task.totalSize : null,
      'headers': requestHeaders,
      'maxRetries': 3,
      'maxSegmentRetries': 5,
      'connectionTimeoutSeconds': _config.connectionTimeout,
      'headerTimeoutSeconds': _config.connectionTimeout.clamp(3, 120),
      'readTimeoutSeconds': _config.readTimeout,
      'maxConnections': maxConnections,
      'httpVersionPolicy': _config.httpVersionPolicy,
      'allowInsecureTls': _config.allowInsecureTls,
      'expectedETag': _resumeValidators[task.id]?['etag'],
      'expectedLastModified': _resumeValidators[task.id]?['lastModified'],
      'proxy': <String, dynamic>{
        'enabled': proxyEnabled,
        'type': proxyEnabled ? proxyType : 'direct',
        if (proxyEnabled && proxyType != 'system') ...{
          'host': proxyHost,
          'port': proxyPort,
          if (includeProxyAuth) ...{
            'username': proxy.username,
            'password': proxy.password,
          },
        },
      },
    });
  }

  @override
  Future<bool> pauseDownload(String taskId) async {
    final task = _tasks[taskId];
    if (task == null) return false;
    if (task.status == DownloadStatus.paused) return true;
    final paused = await _requestAndWaitForEvent(
      taskId: taskId,
      eventType: 'paused',
      request: () => _bridge.pause(taskId),
    );
    if (paused) {
      task.status = DownloadStatus.paused;
      task.speed = 0;
      task.eta = 0;
      await _saveTasks();
      _emitProgress(task);
    }
    return paused;
  }

  @override
  Future<bool> resumeDownload(String taskId) async {
    final task = _tasks[taskId];
    if (task == null ||
        task.status == DownloadStatus.completed ||
        task.status == DownloadStatus.downloading ||
        task.status == DownloadStatus.pending) {
      return false;
    }

    final previousStatus = task.status;
    final previousError = task.errorMessage;
    final configChanged = _taskConfigRevision[taskId] != _configRevision;
    if (configChanged && task.status == DownloadStatus.paused) {
      await _detachPausedNativeTask(task);
    }

    // Transition before awaiting bridge commands so fast live started/completed
    // events arriving during the round trip are not overwritten back to pending.
    task.status = DownloadStatus.pending;
    task.errorMessage = null;
    _emitProgress(task);

    var resumed = false;
    if (!configChanged) {
      try {
        resumed = await _bridge.resume(taskId);
      } catch (error) {
        _logger.warning('NeoNSF', 'Resume command failed for $taskId: $error');
      }
    }

    if (!resumed) {
      // The engine forgets terminal tasks, and it forgets everything across a
      // restart, so re-registering from the persisted record is the normal path
      // rather than an error case.
      try {
        resumed = await _enqueueTask(task);
      } catch (error) {
        _logger.warning('NeoNSF', 'Re-enqueue failed for $taskId: $error');
        task.status = DownloadStatus.failed;
        task.errorMessage = error.toString();
        _emitProgress(task);
        return false;
      }
    }

    if (resumed) {
      _interruptedTasks.remove(taskId);
    } else {
      task.status = previousStatus;
      task.errorMessage = previousError;
      _emitProgress(task);
    }
    return resumed;
  }

  @override
  Future<bool> cancelDownload(String taskId) async {
    final task = _tasks[taskId];
    if (task == null) return false;
    if (task.status == DownloadStatus.downloading ||
        task.status == DownloadStatus.pending ||
        task.status == DownloadStatus.paused) {
      try {
        await _requestAndWaitForEvent(
          taskId: taskId,
          eventType: 'cancelled',
          request: () => _bridge.cancel(taskId),
        );
      } catch (_) {}
    }
    for (final candidate in <File>[
      File(task.filepath),
      File('${task.filepath}.neonsf.partial'),
      File('${task.filepath}.neonsf.state'),
      File('${task.filepath}.neonsf.state.tmp'),
    ]) {
      try {
        if (await candidate.exists()) {
          await candidate.delete();
        }
      } catch (error) {
        _logger.warning(
          'NeoNSF',
          'Failed to delete artifact ${candidate.path}: $error',
        );
      }
    }
    _interruptedTasks.remove(taskId);
    _detachingTasks.remove(taskId);
    _taskConfigRevision.remove(taskId);
    _tasks.remove(taskId);
    _requestHeaders.remove(taskId);
    _resumeValidators.remove(taskId);
    await _saveTasks();
    return true;
  }

  Future<bool> _requestAndWaitForEvent({
    required String taskId,
    required String eventType,
    required Future<bool> Function() request,
  }) async {
    final completer = Completer<void>();
    late final StreamSubscription<Map<String, dynamic>> subscription;
    subscription = _bridge.events.listen((event) {
      if (!completer.isCompleted &&
          event['type'] == eventType &&
          event['taskId'] == taskId) {
        completer.complete();
      }
    });
    try {
      final accepted = await request();
      if (!accepted) return false;
      try {
        await completer.future.timeout(const Duration(seconds: 5));
      } on TimeoutException {
        // The command was accepted but the state change never landed, so the task
        // is very likely still running. Reporting success here made the UI show a
        // paused task that kept downloading.
        _logger.warning(
          'NeoNSF',
          '$eventType acknowledgement timed out: $taskId',
        );
        return false;
      }
      return true;
    } finally {
      await subscription.cancel();
    }
  }

  @override
  Future<List<DownloadTask>> getTasks() async => _tasks.values.toList()
    ..sort((a, b) => b.createdTime.compareTo(a.createdTime));

  @override
  Future<DownloadStatistics?> getStatistics() async => _statistics();

  @override
  Future<bool> renameTask(String taskId, String newFileName) async {
    final task = _tasks[taskId];
    if (task == null ||
        task.status == DownloadStatus.downloading ||
        task.status == DownloadStatus.pending) {
      return false;
    }
    final sanitizedName = _sanitizeFileName(newFileName, fallback: '');
    if (sanitizedName.isEmpty) return false;
    final nextPath = path.join(path.dirname(task.filepath), sanitizedName);
    if (_pathsEqual(task.filepath, nextPath)) {
      return true;
    }
    if (await _hasPathConflict(nextPath, excludeTaskId: taskId)) {
      return false;
    }

    await _detachPausedNativeTask(task);
    if (!await _moveTaskArtifacts(task.filepath, nextPath)) {
      return false;
    }
    _tasks[taskId] =
        _copyTask(task, filename: sanitizedName, filepath: nextPath);
    await _saveTasks();
    _emitProgress(_tasks[taskId]!);
    return true;
  }

  @override
  Future<bool> moveTask(String taskId, String targetDir) async {
    final task = _tasks[taskId];
    if (task == null ||
        task.status == DownloadStatus.downloading ||
        task.status == DownloadStatus.pending) {
      return false;
    }
    final trimmedDir = targetDir.trim();
    if (trimmedDir.isEmpty) return false;
    await Directory(trimmedDir).create(recursive: true);
    final nextPath = path.join(trimmedDir, task.filename);
    if (_pathsEqual(task.filepath, nextPath)) {
      return true;
    }
    if (await _hasPathConflict(nextPath, excludeTaskId: taskId)) {
      return false;
    }

    await _detachPausedNativeTask(task);
    if (!await _moveTaskArtifacts(task.filepath, nextPath)) {
      return false;
    }
    _tasks[taskId] = _copyTask(task, filepath: nextPath);
    await _saveTasks();
    _emitProgress(_tasks[taskId]!);
    return true;
  }

  Future<bool> _moveTaskArtifacts(String fromBasePath, String toBasePath) async {
    const suffixes = <String>[
      '',
      '.neonsf.partial',
      '.neonsf.state',
      '.neonsf.state.tmp',
    ];
    final moved = <(String, String)>[];
    try {
      for (final suffix in suffixes) {
        final srcPath = '$fromBasePath$suffix';
        final dstPath = '$toBasePath$suffix';
        final src = File(srcPath);
        if (!await src.exists()) continue;
        await _moveFileSafe(src, dstPath);
        moved.add((srcPath, dstPath));
      }
      return true;
    } catch (error) {
      _logger.warning(
        'NeoNSF',
        'Failed to move artifacts from $fromBasePath to $toBasePath: $error',
      );
      for (final pair in moved.reversed) {
        try {
          final dst = File(pair.$2);
          if (await dst.exists()) {
            await _moveFileSafe(dst, pair.$1);
          }
        } catch (_) {}
      }
      return false;
    }
  }

  Future<void> _moveFileSafe(File source, String destinationPath) async {
    try {
      await source.rename(destinationPath);
    } on FileSystemException {
      // Cross-volume fallback: copy, verify length, then delete source.
      final expectedLength = await source.length();
      final copied = await source.copy(destinationPath);
      final actualLength = await copied.length();
      if (actualLength != expectedLength) {
        try {
          await copied.delete();
        } catch (_) {}
        throw FileSystemException(
          'Cross-volume copy size mismatch ($actualLength != $expectedLength)',
          destinationPath,
        );
      }
      await source.delete();
    }
  }

  Future<void> _detachPausedNativeTask(DownloadTask task) async {
    if (task.status != DownloadStatus.paused) return;
    _detachingTasks.add(task.id);
    final detached = await _requestAndWaitForEvent(
      taskId: task.id,
      eventType: 'cancelled',
      request: () => _bridge.cancel(task.id, deletePartial: false),
    );
    if (!detached) {
      _detachingTasks.remove(task.id);
    }
    task.status = DownloadStatus.paused;
  }

  @override
  Future<DownloadConfig?> getConfig() async => _config;

  @override
  Future<bool> setConfig(DownloadConfig config) async {
    _config = config;
    _configRevision++;
    await _pushEngineConfig();
    return true;
  }

  /// Mirrors the process-wide knobs into the sidecar. Per-task settings travel with
  /// the enqueue payload instead.
  Future<void> _pushEngineConfig() async {
    if (!_bridge.isRunning) return;
    try {
      await _bridge.configure(
        maxConcurrentTransfers: _config.maxConcurrentTasks.clamp(1, 32),
        maxBytesPerSecond:
            _config.globalSpeedLimit < 0 ? 0 : _config.globalSpeedLimit,
      );
    } catch (error) {
      _logger.warning('NeoNSF', 'Failed to push NeoNSF engine config: $error');
    }
  }

  @override
  Future<String?> getDownloadDir() async => _downloadDir;

  @override
  Future<bool> setDownloadDir(String pathValue) async {
    await Directory(pathValue).create(recursive: true);
    _downloadDir = pathValue;
    return true;
  }

  @override
  Future<bool> clearAllData() async {
    for (final task in _tasks.values) {
      if (task.status == DownloadStatus.downloading ||
          task.status == DownloadStatus.pending ||
          task.status == DownloadStatus.paused) {
        try {
          if (_bridge.isRunning) {
            await _bridge.cancel(task.id);
          }
        } catch (_) {}
      }
    }
    _interruptedTasks.clear();
    _detachingTasks.clear();
    _taskConfigRevision.clear();
    _tasks.clear();
    _requestHeaders.clear();
    _resumeValidators.clear();
    _dirty = false;
    await _storage.clear();
    return true;
  }

  @override
  Future<bool> retryFailedSegments(String taskId) => resumeDownload(taskId);

  @override
  Future<bool> retrySegment(String taskId, int segmentIndex) async => false;

  @override
  Future<Map<String, dynamic>> getAdaptiveHostStrategies() async =>
      <String, dynamic>{};

  @override
  Future<bool> clearAdaptiveHostStrategies() async => true;

  @override
  Future<bool> testProxyConnection({
    required String type,
    required String host,
    required int port,
    String? username,
    String? password,
  }) async =>
      false;

  @override
  Future<bool> updateBrowserBridgePort(
    int port, {
    Iterable<int> compatibilityPorts = const <int>[],
  }) async =>
      true;

  void _handleEvent(Map<String, dynamic> event) {
    final taskId = event['taskId']?.toString();
    final task = taskId == null ? null : _tasks[taskId];
    if (task == null) {
      switch (event['type']) {
        case 'processExited':
          _handleProcessExit(event);
        case 'processRestarted':
          unawaited(_rehydrateAfterRestart());
      }
      return;
    }
    if (event['type'] == 'cancelled' && _detachingTasks.remove(taskId)) {
      return;
    }
    if (event['type'] == 'progress' && task.status == DownloadStatus.paused) {
      // A sample already in flight when the pause landed must not un-pause the UI.
      return;
    }

    switch (event['type']) {
      case 'started':
        task.status = DownloadStatus.downloading;
        task.startTime ??= DateTime.now();
      case 'headers':
        task.totalSize =
            (event['totalBytes'] as num?)?.toInt() ?? task.totalSize;
        task.negotiatedHttpVersion =
            _normalizeHttpVersion(event['httpVersion']);
        task.targetReachable = true;
        task.threadCount =
            (event['connectionCount'] as num?)?.toInt() ?? task.threadCount;
        final transferMode = event['transferMode']?.toString();
        if (transferMode == 'parallel_range') {
          final ceiling = (event['maxConnectionCount'] as num?)?.toInt() ??
              task.threadCount;
          task.resumeDecisionLabel = 'NeoNSF Parallel Range';
          // The engine starts at one lane and escalates only while extra
          // connections measurably help, so this is a ceiling, not a count.
          task.resumeDecisionReason =
              'Native planner will scale up to $ceiling concurrent ranges.';
        } else if (transferMode == 'direct') {
          task.resumeDecisionLabel = 'NeoNSF Direct';
          task.resumeDecisionReason =
              'Native planner selected a single streaming connection.';
        }
        final etag = event['etag']?.toString();
        final lastModified = event['lastModified']?.toString();
        final validators = <String, String>{
          if (etag != null && etag.isNotEmpty) 'etag': etag,
          if (lastModified != null && lastModified.isNotEmpty)
            'lastModified': lastModified,
        };
        if (validators.isEmpty) {
          _resumeValidators.remove(task.id);
        } else {
          _resumeValidators[task.id] = validators;
        }
        _saveInBackground();
      case 'progress':
        task.status = DownloadStatus.downloading;
        task.downloadedSize =
            (event['downloadedBytes'] as num?)?.toInt() ?? task.downloadedSize;
        task.totalSize =
            (event['totalBytes'] as num?)?.toInt() ?? task.totalSize;
        task.speed = (event['instantBps'] as num?)?.toDouble() ?? 0;
        task.averageSpeed =
            (event['averageBps'] as num?)?.toDouble() ?? task.averageSpeed;
        // Lane count is adaptive, so it has to track the live value rather than
        // whatever the planner announced at the start.
        task.threadCount =
            (event['connectionCount'] as num?)?.toInt() ?? task.threadCount;
        task.peakSpeed = max(task.peakSpeed, task.speed);
        task.progress =
            task.totalSize > 0 ? task.downloadedSize * 100 / task.totalSize : 0;
        task.eta = task.speed > 0 && task.totalSize > task.downloadedSize
            ? ((task.totalSize - task.downloadedSize) / task.speed).ceil()
            : 0;
        _dirty = true;
      case 'paused':
        task.status = DownloadStatus.paused;
        task.speed = 0;
        task.eta = 0;
        _saveInBackground();
      case 'cancelled':
        task.status = DownloadStatus.cancelled;
        task.speed = 0;
        task.eta = 0;
        _saveInBackground();
      case 'completed':
        _requestHeaders.remove(task.id);
        _taskConfigRevision.remove(task.id);
        task.status = DownloadStatus.completed;
        task.downloadedSize =
            (event['downloadedBytes'] as num?)?.toInt() ?? task.downloadedSize;
        task.totalSize =
            (event['totalBytes'] as num?)?.toInt() ?? task.totalSize;
        task.averageSpeed =
            (event['averageBps'] as num?)?.toDouble() ?? task.averageSpeed;
        task.progress = 100;
        task.speed = 0;
        task.eta = 0;
        task.endTime = DateTime.now();
        _saveInBackground();
        _emitComplete(task);
      case 'failed':
        task.status = DownloadStatus.failed;
        task.errorMessage = event['error']?.toString();
        task.speed = 0;
        task.eta = 0;
        _saveInBackground();
    }
    _emitProgress(task);
  }

  void _handleProcessExit(Map<String, dynamic> event) {
    final willRestart = event['willRestart'] == true;
    for (final task in _tasks.values) {
      if (task.status == DownloadStatus.downloading ||
          task.status == DownloadStatus.pending) {
        if (willRestart) {
          _interruptedTasks.add(task.id);
        }
        task.status = DownloadStatus.paused;
        task.speed = 0;
        task.eta = 0;
        task.errorMessage = willRestart
            ? null
            : 'NeoNSF process exited (${event['exitCode'] ?? 'unknown'}).';
        _emitProgress(task);
      }
    }
    _saveInBackground();
  }

  /// Replays the tasks that were mid-flight when the sidecar died. Their bytes and
  /// checkpoints are still on disk, so each one picks up where it stopped.
  Future<void> _rehydrateAfterRestart() async {
    if (_interruptedTasks.isEmpty) {
      await _pushEngineConfig();
      return;
    }
    final pending = _interruptedTasks.toList(growable: false);
    _interruptedTasks.clear();
    await _pushEngineConfig();

    for (final taskId in pending) {
      final task = _tasks[taskId];
      if (task == null || task.status == DownloadStatus.completed) continue;
      task.status = DownloadStatus.pending;
      task.errorMessage = null;
      _emitProgress(task);
      try {
        await _enqueueTask(task);
      } catch (error) {
        _logger.warning(
          'NeoNSF',
          'Failed to restore $taskId after a sidecar restart: $error',
        );
        task.status = DownloadStatus.paused;
        task.errorMessage = error.toString();
        _emitProgress(task);
      }
    }
    _saveInBackground();
  }

  DownloadStatistics _statistics() => DownloadStatistics(
        totalTasks: _tasks.length,
        activeDownloads: _tasks.values
            .where((task) => task.status == DownloadStatus.downloading)
            .length,
        totalSpeed:
            _tasks.values.fold<double>(0, (sum, task) => sum + task.speed),
        totalDownloaded: _tasks.values
            .fold<int>(0, (sum, task) => sum + task.downloadedSize),
      );

  bool _hasActiveWork() => _tasks.values.any(
        (task) =>
            task.status == DownloadStatus.downloading ||
            task.status == DownloadStatus.pending,
      );

  void _emitProgress(DownloadTask task) {
    if (!_progressController.isClosed) {
      _progressController.add(task);
    }
  }

  void _emitComplete(DownloadTask task) {
    if (!_completeController.isClosed) {
      _completeController.add(task);
    }
  }

  void _emitStatistics() {
    if (_statisticsController.isClosed || !_statisticsController.hasListener) {
      return;
    }
    _statisticsController.add(_statistics());
  }

  void _saveInBackground() {
    unawaited(_saveTasks().catchError((error) {
      _logger.warning('NeoNSF', 'Failed to persist NeoNSF tasks: $error');
    }));
  }

  Future<void> _saveTasks() {
    _dirty = false;
    return _storage.saveTasks(
      _tasks,
      requestHeaders: _requestHeaders,
      resumeValidators: _resumeValidators,
    );
  }

  bool _pathsEqual(String a, String b) {
    final normA = path.normalize(a);
    final normB = path.normalize(b);
    return Platform.isWindows
        ? normA.toLowerCase() == normB.toLowerCase()
        : normA == normB;
  }

  bool _isOwnedByOtherTask(String targetPath, {String? excludeTaskId}) {
    for (final existing in _tasks.values) {
      if (excludeTaskId != null && existing.id == excludeTaskId) continue;
      if (_pathsEqual(existing.filepath, targetPath)) {
        return true;
      }
    }
    return false;
  }

  Future<bool> _hasPathConflict(
    String targetPath, {
    String? excludeTaskId,
  }) async {
    if (_isOwnedByOtherTask(targetPath, excludeTaskId: excludeTaskId)) {
      return true;
    }
    return await File(targetPath).exists() ||
        await File('$targetPath.neonsf.partial').exists() ||
        await File('$targetPath.neonsf.state').exists() ||
        await File('$targetPath.neonsf.state.tmp').exists();
  }

  String _sanitizeFileName(String raw, {String fallback = 'download.bin'}) {
    final normalized = raw.replaceAll('\\', '/');
    var base = path.basename(normalized).trim();
    base = base
        .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '')
        .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
        .replaceAll(RegExp(r'[\s.]+$'), '')
        .trim();
    if (base.isEmpty || base == '.' || base == '..') {
      return fallback;
    }
    return base;
  }

  Future<String> _resolveConflict(String filename, String directory) async {
    final safeName = _sanitizeFileName(filename);
    final initialPath = path.join(directory, safeName);
    if (_config.conflictStrategy == 'overwrite' &&
        !_isOwnedByOtherTask(initialPath)) {
      for (final candidate in <File>[
        File(initialPath),
        File('$initialPath.neonsf.partial'),
        File('$initialPath.neonsf.state'),
        File('$initialPath.neonsf.state.tmp'),
      ]) {
        try {
          if (await candidate.exists()) {
            await candidate.delete();
          }
        } catch (_) {}
      }
      return safeName;
    }

    final extension = path.extension(safeName);
    final stem = path.basenameWithoutExtension(safeName);
    var candidate = safeName;
    var index = 1;
    while (await _hasPathConflict(path.join(directory, candidate))) {
      candidate = '$stem ($index)$extension';
      index++;
    }
    return candidate;
  }

  String _generateId() {
    final random = Random.secure();
    final suffix = List<int>.generate(6, (_) => random.nextInt(256))
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return 'neo_${DateTime.now().microsecondsSinceEpoch}_$suffix';
  }

  static String? _normalizeHttpVersion(Object? raw) {
    return switch (raw?.toString()) {
      '1.0' => 'http1_0',
      '1.1' => 'http1_1',
      '2.0' => 'http2',
      '3.0' => 'http3',
      _ => null,
    };
  }

  static DownloadTask _copyTask(
    DownloadTask source, {
    String? filename,
    String? filepath,
  }) {
    final json = source.toJson()
      ..['filename'] = filename ?? source.filename
      ..['filepath'] = filepath ?? source.filepath;
    return DownloadTask.fromJson(json);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(
      stop().whenComplete(() async {
        try {
          await _bridge.dispose();
        } catch (_) {}
        if (!_progressController.isClosed) {
          await _progressController.close();
        }
        if (!_completeController.isClosed) {
          await _completeController.close();
        }
        if (!_statisticsController.isClosed) {
          await _statisticsController.close();
        }
      }),
    );
  }
}
