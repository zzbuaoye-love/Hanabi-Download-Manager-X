import 'dart:convert';
import '../../protected_storage.dart';
import 'dart:io';
import 'dart:isolate';
import 'package:path/path.dart' as path;
import '../models/task.dart';
import '../models/segment.dart';
import '../config/download_config.dart';

class TaskStorage {
  TaskStorage({String? homePath}) : _homePath = homePath;

  final String? _homePath;
  late final Directory _storageDir;
  late final Directory _oldStorageDir;
  bool _initialized = false;
  Future<void> _writeQueue = Future.value();

  Future<void>? _initialization;
  Future<void> init() => _initialization ??= _initialize();

  Future<void> _initialize() async {
    if (_initialized) return;

    final home = _homePath ??
        Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;

    // 新的存储目录：.hdmx/kernel
    _storageDir = Directory(path.join(home, '.hdmx', 'kernel'));

    // 旧的存储目录：.nsfx_kernel
    _oldStorageDir = Directory(path.join(home, '.nsfx_kernel'));

    // 检测并迁移老配置
    await _migrateOldConfigIfNeeded();

    // 确保新目录存在
    if (!await _storageDir.exists()) {
      await _storageDir.create(recursive: true);
    }

    for (final target in [_tasksFile, _configFile]) {
      for (final suffix in ['', '.tmp', '.bak', '.corrupt']) {
        await ProtectedStorage.migrate(File('${target.path}$suffix'));
      }
    }
    // 进行崩溃恢复与残留文件清理
    await _recoverJsonFile(_tasksFile, label: 'tasks');
    await _recoverJsonFile(_configFile, label: 'config');
    await _recoverJsonFile(_hostStrategiesFile, label: 'host_strategies');

    await _deleteIfExists(File('${_tasksFile.path}.checkpoint.tmp'));
    _initialized = true;
  }

  /// 检测并迁移老配置
  Future<void> _migrateOldConfigIfNeeded() async {
    // 如果老目录不存在，无需迁移
    if (!await _oldStorageDir.exists()) {
      return;
    }

    print('[TaskStorage] 检测到旧配置目录: ${_oldStorageDir.path}');

    try {
      // 确保新目录存在
      if (!await _storageDir.exists()) {
        await _storageDir.create(recursive: true);
      }

      // 迁移文件列表
      final filesToMigrate = ['tasks.json', 'config.json'];
      int migratedCount = 0;

      for (final fileName in filesToMigrate) {
        final oldFile = File(path.join(_oldStorageDir.path, fileName));
        final newFile = File(path.join(_storageDir.path, fileName));

        // 如果老文件存在且新文件不存在，则迁移
        if (await oldFile.exists() && !await newFile.exists()) {
          await oldFile.copy(newFile.path);
          migratedCount++;
          print('[TaskStorage] 已迁移: $fileName');
        }
      }

      if (migratedCount > 0) {
        print('[TaskStorage] 成功迁移 $migratedCount 个配置文件');

        // 迁移完成后删除老目录
        try {
          await _oldStorageDir.delete(recursive: true);
          print('[TaskStorage] 已删除旧配置目录: ${_oldStorageDir.path}');
        } catch (e) {
          print('[TaskStorage] 删除旧配置目录失败: $e');
        }
      } else {
        print('[TaskStorage] 无需迁移配置文件');

        // 如果老目录为空，也尝试删除
        final oldFiles = await _oldStorageDir.list().toList();
        if (oldFiles.isEmpty) {
          try {
            await _oldStorageDir.delete(recursive: true);
            print('[TaskStorage] 已删除空的旧配置目录');
          } catch (e) {
            print('[TaskStorage] 删除空目录失败: $e');
          }
        }
      }
    } catch (e) {
      print('[TaskStorage] 配置迁移过程出错: $e');
      // 迁移失败不影响继续使用新目录
    }
  }

  File get _tasksFile => File(path.join(_storageDir.path, 'tasks.json'));
  File get _configFile => File(path.join(_storageDir.path, 'config.json'));
  File get _hostStrategiesFile =>
      File(path.join(_storageDir.path, 'host_strategies.json'));

  Future<Map<String, Task>> loadTasks() async {
    await init();

    final json = await _readJsonMapWithRecovery(_tasksFile, label: 'tasks');
    if (json == null) return {};

    final checkpoint = File('${_tasksFile.path}.checkpoint');
    final progress = await _tryReadJsonMap(checkpoint);
    if (progress != null) {
      for (final entry in progress.entries) {
        final previous = json[entry.key];
        final next = entry.value;
        if (previous is Map &&
            next is Map &&
            previous['id'] == next['id'] &&
            previous['url'] == next['url'] &&
            previous['filepath'] == next['filepath'] &&
            const {'pending', 'downloading', 'merging'}
                .contains(previous['status'])) {
          json[entry.key] = next;
        }
      }
    }
    final tasks = <String, Task>{};
    for (final entry in json.entries) {
      try {
        final value = entry.value;
        if (value is! Map) continue;
        tasks[entry.key] = _taskFromJson(Map<String, dynamic>.from(value));
      } catch (error) {
        // One malformed legacy task must not hide every other recoverable
        // download in the file.
        print('[TaskStorage] Skipped invalid task ${entry.key}: $error');
      }
    }
    return tasks;
  }

  int _fullSaveGeneration = 0;
  bool _checkpointInFlight = false;

  /// A periodic progress checkpoint contains only active tasks. Explicit
  /// lifecycle writes still commit the complete task set before acknowledging.
  Future<void> checkpointActiveTasks(Map<String, Task> tasks) async {
    if (_checkpointInFlight) return;
    _checkpointInFlight = true;
    final generation = _fullSaveGeneration;
    try {
      final active = <String, dynamic>{
        for (final task in tasks.values)
          if (task.status == TaskStatus.downloading ||
              task.status == TaskStatus.pending ||
              task.status == TaskStatus.merging)
            task.id: _taskToJson(task),
      };
      await _enqueueWrite(() async {
        if (generation != _fullSaveGeneration) return;
        await init();
        final checkpoint = File('${_tasksFile.path}.checkpoint');
        final temp = File('${checkpoint.path}.tmp');
        await temp.writeAsString(ProtectedStorage.encode(jsonEncode(active)),
            flush: true);
        await temp.rename(checkpoint.path);
      });
    } finally {
      _checkpointInFlight = false;
    }
  }

  Map<String, dynamic>? _pendingSnapshot;
  Future<void>? _pendingWrite;

  Future<void> saveTasks(Map<String, Task> tasks) async {
    // Capture an immutable point-in-time snapshot before the write is queued.
    // Active download tasks keep mutating while an earlier atomic write is in
    // progress; serializing inside the queued callback could otherwise persist
    // a mixture of states from different moments.
    final json = <String, dynamic>{};
    for (final entry in tasks.entries) {
      json[entry.key] = _taskToJson(entry.value);
    }

    _fullSaveGeneration++;
    _pendingSnapshot = json;
    await (_pendingWrite ??= _enqueueWrite(() async {
      final latest = _pendingSnapshot;
      _pendingSnapshot = null;
      _pendingWrite = null;
      if (latest == null) return;
      await init();
      final checkpoint = File('${_tasksFile.path}.checkpoint');
      // If interrupted here recovery falls back to the last complete snapshot.
      if (await checkpoint.exists()) await checkpoint.delete();
      await _writeJsonAtomic(_tasksFile, latest);
    }));
  }

  Future<NsfxConfig> loadConfig() async {
    await init();
    final json = await _readJsonMapWithRecovery(_configFile, label: 'config');
    if (json == null) return NsfxConfig();

    try {
      final config = NsfxConfig.fromJson(json);
      var shouldPersist = false;

      // Clamp extreme legacy values (e.g. forced 200+) to the stability budget.
      final normalizedRetries =
          NsfxRetryPolicy.effectiveMaxRetries(config.maxRetries);
      if (config.maxRetries != normalizedRetries) {
        config.maxRetries = normalizedRetries;
        shouldPersist = true;
      }

      final normalizedConnections =
          NsfxConnectionBudget.normalize(config.globalMaxConnections);
      if (config.globalMaxConnections != normalizedConnections) {
        config.globalMaxConnections = normalizedConnections;
        shouldPersist = true;
      }

      if (config.proxy.looksLikeLegacyImplicitSystemProxyDefault) {
        config.proxy = NsfxProxyConfig();
        shouldPersist = true;
        print(
          '[TaskStorage] Migrated legacy implicit proxy default to disabled',
        );
      }

      if (shouldPersist) {
        await saveConfig(config);
      }

      return config;
    } catch (_) {
      return NsfxConfig();
    }
  }

  Future<void> saveConfig(NsfxConfig config) async {
    await _enqueueWrite(() async {
      await init();
      await _writeJsonAtomic(_configFile, config.toJson());
    });
  }

  Future<Map<String, dynamic>> loadHostStrategies() async {
    await init();
    final json = await _readJsonMapWithRecovery(
      _hostStrategiesFile,
      label: 'host_strategies',
    );
    return json ?? <String, dynamic>{};
  }

  Future<void> saveHostStrategies(Map<String, dynamic> strategies) async {
    await _enqueueWrite(() async {
      await init();
      await _writeJsonAtomic(_hostStrategiesFile, strategies);
    });
  }

  Future<void> clearAll() async {
    _fullSaveGeneration++;
    _pendingSnapshot = null;
    _pendingWrite = null;
    await _enqueueWrite(() async {
      await init();
      await _deleteIfExists(_tasksFile);
      await _deleteIfExists(File('${_tasksFile.path}.tmp'));
      await _deleteIfExists(File('${_tasksFile.path}.bak'));
      await _deleteIfExists(File('${_tasksFile.path}.checkpoint'));
      await _deleteIfExists(File('${_tasksFile.path}.checkpoint.tmp'));
      await _deleteIfExists(_hostStrategiesFile);
      await _deleteIfExists(File('${_hostStrategiesFile.path}.tmp'));
      await _deleteIfExists(File('${_hostStrategiesFile.path}.bak'));
    });
  }

  Future<void> _enqueueWrite(Future<void> Function() action) {
    final operation = _writeQueue.then((_) => action());
    // Keep the serialization tail alive after an error, but return the real
    // operation so callers can log or react to persistence failures.
    _writeQueue = operation.catchError((_) {});
    return operation;
  }

  Future<void> _writeJsonAtomic(File target, Map<String, dynamic> json) async {
    final protected = target.path != _hostStrategiesFile.path;
    String serialize() {
      final plain = jsonEncode(json);
      return protected ? ProtectedStorage.encode(plain) : plain;
    }

    final content =
        json.length >= 128 ? await Isolate.run(serialize) : serialize();
    await _writeFileAtomically(target, content);
  }

  Future<Map<String, dynamic>?> _readJsonMapWithRecovery(File target,
      {required String label}) async {
    final direct = await _tryReadJsonMap(target);
    if (direct != null) return direct;

    await _recoverJsonFile(target, label: label);
    return _tryReadJsonMap(target);
  }

  Future<Map<String, dynamic>?> _tryReadJsonMap(File file) async {
    try {
      if (!await file.exists()) return null;
      final content = await file.readAsString();
      final json = jsonDecode(ProtectedStorage.decode(content));
      if (json is Map<String, dynamic>) return json;
      return null;
    } on StateError {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  Future<void> _recoverJsonFile(File target, {required String label}) async {
    final tmp = File('${target.path}.tmp');
    final bak = File('${target.path}.bak');

    final targetJson = await _tryReadJsonMap(target);
    if (targetJson != null) {
      // 如果主文件有效，清理残留 tmp
      await _deleteIfExists(tmp);
      return;
    }

    // 主文件无效或不存在，尝试使用 tmp
    final tmpJson = await _tryReadJsonMap(tmp);
    if (tmpJson != null) {
      await _replaceFile(tmp, target);
      print('[TaskStorage] Recovered $label from tmp');
      return;
    }

    // 尝试使用 bak
    final bakJson = await _tryReadJsonMap(bak);
    if (bakJson != null) {
      await _replaceFile(bak, target);
      print('[TaskStorage] Recovered $label from backup');
      return;
    }

    // 如果主文件存在但不可读，保留为 .corrupt
    if (await target.exists()) {
      final corruptPath = '${target.path}.corrupt';
      try {
        await target.rename(corruptPath);
        print('[TaskStorage] Moved corrupt $label to $corruptPath');
      } catch (_) {}
    }

    // 清理无效的 tmp
    await _deleteIfExists(tmp);
  }

  Future<void> _writeFileAtomically(File target, String content) async {
    final tmp = File('${target.path}.tmp');
    final bak = File('${target.path}.bak');

    if (!await target.parent.exists()) {
      await target.parent.create(recursive: true);
    }

    await tmp.writeAsString(content, flush: true);

    // 尝试备份现有文件
    if (await target.exists()) {
      try {
        await _deleteIfExists(bak);
        await target.rename(bak.path);
      } catch (_) {
        try {
          await target.copy(bak.path);
        } catch (_) {}
      }
    }

    // 用临时文件替换
    try {
      await tmp.rename(target.path);
      return;
    } catch (_) {
      try {
        await tmp.copy(target.path);
        await _deleteIfExists(tmp);
        return;
      } catch (e) {
        // 如果写入失败且主文件不存在，尝试恢复备份
        if (!await target.exists() && await bak.exists()) {
          try {
            await bak.rename(target.path);
          } catch (_) {}
        }
        print('[TaskStorage] Failed to write file: $e');
        rethrow;
      }
    }
  }

  Future<void> _replaceFile(File source, File target) async {
    try {
      await _deleteIfExists(target);
      await source.rename(target.path);
    } catch (_) {
      try {
        await source.copy(target.path);
      } finally {
        await _deleteIfExists(source);
      }
    }
  }

  Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  Map<String, dynamic> _taskToJson(Task task) => {
        'id': task.id,
        'url': task.url,
        'filename': task.filename,
        'filepath': task.filepath,
        'status': task.status.name,
        'totalSize': task.totalSize,
        'downloadedSize': task.downloadedSize,
        'speed': task.speed,
        'progress': task.progress,
        'eta': task.eta,
        'errorMessage': task.errorMessage,
        'threadCount': task.threadCount,
        'peakSpeed': task.peakSpeed,
        'averageSpeed': task.averageSpeed,
        'measuredTransferBytes': task.measuredTransferBytes,
        'activeTransferMicros': task.activeTransferMicros,
        'startTime': task.startTime?.toIso8601String(),
        'endTime': task.endTime?.toIso8601String(),
        'createdTime': task.createdTime.toIso8601String(),
        'userAgent': task.userAgent,
        'referer': task.referer,
        if (task.status != TaskStatus.completed &&
            task.status != TaskStatus.cancelled) ...{
          'cookies': task.cookies,
          'headers': task.headers == null ? null : Map.of(task.headers!),
        },
        'effectiveHttpVersionPolicy': task.effectiveHttpVersionPolicy,
        'negotiatedHttpVersion': task.negotiatedHttpVersion,
        'targetReachable': task.targetReachable,
        'httpPolicyDecisionReason': task.httpPolicyDecisionReason,
        'startupStatusKey': task.startupStatusKey,
        'ifRangeValidator': task.ifRangeValidator,
        'httpConnectionType': task.httpConnectionType,
        'resumeSafetyLevel':
            NsfxResumeSafetyLevel.normalize(task.resumeSafetyLevel),
        'resumeDecisionLabel': task.resumeDecisionLabel,
        'resumeDecisionReason': task.resumeDecisionReason,
        'hostConcurrencyCap': task.hostConcurrencyCap,
        'hostConcurrencyReason': task.hostConcurrencyReason,
        'expectedSizeHint': task.expectedSizeHint,
        'segments': task.segments
            .map((s) => {
                  'index': s.index,
                  'startByte': s.startByte,
                  'endByte': s.endByte,
                  'downloadedBytes': s.downloadedBytes,
                  'status': s.status.name,
                  'retryCount': s.retryCount,
                  'lastError': s.lastError,
                })
            .toList(),
      };

  Task _taskFromJson(Map<String, dynamic> json) {
    final task = Task(
      id: json['id'],
      url: json['url'],
      filename: json['filename'],
      filepath: json['filepath'],
      status: TaskStatus.values.firstWhere(
        (e) => e.name == json['status'],
        orElse: () => TaskStatus.pending,
      ),
      totalSize: json['totalSize'] ?? 0,
      downloadedSize: json['downloadedSize'] ?? 0,
      speed: (json['speed'] ?? 0).toDouble(),
      progress: (json['progress'] ?? 0).toDouble(),
      eta: json['eta'] ?? 0,
      errorMessage: json['errorMessage'],
      threadCount: json['threadCount'] ?? 1,
      peakSpeed: (json['peakSpeed'] ?? 0).toDouble(),
      averageSpeed: (json['averageSpeed'] ?? 0).toDouble(),
      measuredTransferBytes:
          (json['measuredTransferBytes'] as num?)?.toInt() ?? 0,
      activeTransferMicros:
          (json['activeTransferMicros'] as num?)?.toInt() ?? 0,
      startTime:
          json['startTime'] != null ? DateTime.parse(json['startTime']) : null,
      endTime: json['endTime'] != null ? DateTime.parse(json['endTime']) : null,
      createdTime: json['createdTime'] != null
          ? DateTime.parse(json['createdTime'])
          : DateTime.now(),
      userAgent: json['userAgent'],
      referer: json['referer'],
      cookies: json['cookies'],
      headers: json['headers'] != null
          ? Map<String, String>.from(json['headers'])
          : null,
      effectiveHttpVersionPolicy:
          json['effectiveHttpVersionPolicy']?.toString(),
      negotiatedHttpVersion: json['negotiatedHttpVersion']?.toString(),
      targetReachable: json['targetReachable'] as bool?,
      httpPolicyDecisionReason: json['httpPolicyDecisionReason']?.toString(),
      startupStatusKey: json['startupStatusKey']?.toString(),
      ifRangeValidator: json['ifRangeValidator']?.toString(),
      httpConnectionType: json['httpConnectionType']?.toString(),
      resumeSafetyLevel: NsfxResumeSafetyLevel.normalize(
          json['resumeSafetyLevel']?.toString()),
      resumeDataOrigin: NsfxResumeDataOrigin.persisted,
      resumeDecisionLabel: json['resumeDecisionLabel']?.toString(),
      resumeDecisionReason: json['resumeDecisionReason']?.toString(),
      hostConcurrencyCap: (json['hostConcurrencyCap'] as num?)?.toInt(),
      hostConcurrencyReason: json['hostConcurrencyReason']?.toString(),
      expectedSizeHint: (json['expectedSizeHint'] as num?)?.toInt(),
    );

    if (json['segments'] != null) {
      for (final s in json['segments']) {
        task.segments.add(Segment(
          index: s['index'],
          startByte: s['startByte'],
          endByte: s['endByte'],
          downloadedBytes: s['downloadedBytes'] ?? 0,
          status: SegmentStatus.values.firstWhere(
            (e) => e.name == s['status'],
            orElse: () => SegmentStatus.pending,
          ),
          retryCount: s['retryCount'] ?? 0,
          lastError: s['lastError']?.toString(),
        ));
      }
    }

    return task;
  }
}
