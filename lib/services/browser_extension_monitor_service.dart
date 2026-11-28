import 'dart:collection';
import 'package:flutter/foundation.dart';

enum ExtensionHealthLevel {
  healthy,
  warning,
  degraded,
}

class ExtensionLogEntry {
  final int id;
  final DateTime timestamp;
  final String level; // 'info' | 'warn' | 'error'
  final String category; // 'sw' | 'network' | 'webRequest' | 'download' | 'alarm'
  final String message;
  final int? durationMs;
  final String sessionId;
  final String browserName;
  final String browserKind;

  const ExtensionLogEntry({
    required this.id,
    required this.timestamp,
    required this.level,
    required this.category,
    required this.message,
    required this.sessionId,
    required this.browserName,
    required this.browserKind,
    this.durationMs,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'ts': timestamp.millisecondsSinceEpoch,
        'level': level,
        'category': category,
        'message': message,
        if (durationMs != null) 'durationMs': durationMs,
        'sessionId': sessionId,
        'browserName': browserName,
        'browserKind': browserKind,
      };
}

class ExtensionMetricSample {
  final DateTime timestamp;
  final int latencyMs;
  final int headerCacheSize;
  final int webRequestEventsTotal;
  final bool webRequestAttached;

  const ExtensionMetricSample({
    required this.timestamp,
    required this.latencyMs,
    required this.headerCacheSize,
    required this.webRequestEventsTotal,
    required this.webRequestAttached,
  });
}

class ExtensionPerfTelemetry {
  final int swStartedAtMs;
  final int swUptimeMs;
  final int swWakeCount;
  final int lastHydrateDurationMs;
  final bool webRequestAttached;
  final int webRequestEventsTotal;
  final int webRequestLoopbackSkipped;
  final int webRequestFilteredOut;
  final int headerCacheSize;
  final int headerCacheLimit;
  final int headerCacheEstimatedBytes;
  final int healthChecksTotal;
  final int healthChecksFailed;
  final int lastHealthLatencyMs;
  final int avgHealthLatencyMs;
  final String lastPortScanMode;
  final int lastPortScanDurationMs;
  final int totalPortsProbed;
  final int handoffsSucceeded;
  final int handoffsFailed;
  final int handoffsSkippedSmallFile;
  final int contextMenuDownloads;

  const ExtensionPerfTelemetry({
    this.swStartedAtMs = 0,
    this.swUptimeMs = 0,
    this.swWakeCount = 0,
    this.lastHydrateDurationMs = 0,
    this.webRequestAttached = false,
    this.webRequestEventsTotal = 0,
    this.webRequestLoopbackSkipped = 0,
    this.webRequestFilteredOut = 0,
    this.headerCacheSize = 0,
    this.headerCacheLimit = 80,
    this.headerCacheEstimatedBytes = 0,
    this.healthChecksTotal = 0,
    this.healthChecksFailed = 0,
    this.lastHealthLatencyMs = 0,
    this.avgHealthLatencyMs = 0,
    this.lastPortScanMode = 'primary',
    this.lastPortScanDurationMs = 0,
    this.totalPortsProbed = 0,
    this.handoffsSucceeded = 0,
    this.handoffsFailed = 0,
    this.handoffsSkippedSmallFile = 0,
    this.contextMenuDownloads = 0,
  });

  factory ExtensionPerfTelemetry.fromMap(Map<String, dynamic> map) {
    int readInt(String key, [int fallback = 0]) {
      final raw = map[key];
      if (raw is int) return raw;
      if (raw is num) return raw.round();
      return int.tryParse(raw?.toString() ?? '') ?? fallback;
    }

    return ExtensionPerfTelemetry(
      swStartedAtMs: readInt('swStartedAt'),
      swUptimeMs: readInt('swUptimeMs'),
      swWakeCount: readInt('swWakeCount'),
      lastHydrateDurationMs: readInt('lastHydrateDurationMs'),
      webRequestAttached: map['webRequestAttached'] == true,
      webRequestEventsTotal: readInt('webRequestEventsTotal'),
      webRequestLoopbackSkipped: readInt('webRequestLoopbackSkipped'),
      webRequestFilteredOut: readInt('webRequestFilteredOut'),
      headerCacheSize: readInt('headerCacheSize'),
      headerCacheLimit: readInt('headerCacheLimit', 80).clamp(1, 10000),
      headerCacheEstimatedBytes: readInt('headerCacheEstimatedBytes'),
      healthChecksTotal: readInt('healthChecksTotal'),
      healthChecksFailed: readInt('healthChecksFailed'),
      lastHealthLatencyMs: readInt('lastHealthLatencyMs'),
      avgHealthLatencyMs: readInt('avgHealthLatencyMs'),
      lastPortScanMode:
          (map['lastPortScanMode']?.toString().trim().isNotEmpty == true)
              ? map['lastPortScanMode'].toString().trim()
              : 'primary',
      lastPortScanDurationMs: readInt('lastPortScanDurationMs'),
      totalPortsProbed: readInt('totalPortsProbed'),
      handoffsSucceeded: readInt('handoffsSucceeded'),
      handoffsFailed: readInt('handoffsFailed'),
      handoffsSkippedSmallFile: readInt('handoffsSkippedSmallFile'),
      contextMenuDownloads: readInt('contextMenuDownloads'),
    );
  }

  Map<String, dynamic> toJson() => {
        'swStartedAt': swStartedAtMs,
        'swUptimeMs': swUptimeMs,
        'swWakeCount': swWakeCount,
        'lastHydrateDurationMs': lastHydrateDurationMs,
        'webRequestAttached': webRequestAttached,
        'webRequestEventsTotal': webRequestEventsTotal,
        'webRequestLoopbackSkipped': webRequestLoopbackSkipped,
        'webRequestFilteredOut': webRequestFilteredOut,
        'headerCacheSize': headerCacheSize,
        'headerCacheLimit': headerCacheLimit,
        'headerCacheEstimatedBytes': headerCacheEstimatedBytes,
        'healthChecksTotal': healthChecksTotal,
        'healthChecksFailed': healthChecksFailed,
        'lastHealthLatencyMs': lastHealthLatencyMs,
        'avgHealthLatencyMs': avgHealthLatencyMs,
        'lastPortScanMode': lastPortScanMode,
        'lastPortScanDurationMs': lastPortScanDurationMs,
        'totalPortsProbed': totalPortsProbed,
        'handoffsSucceeded': handoffsSucceeded,
        'handoffsFailed': handoffsFailed,
        'handoffsSkippedSmallFile': handoffsSkippedSmallFile,
        'contextMenuDownloads': contextMenuDownloads,
      };
}

class BrowserExtensionSessionMetrics {
  final String key;
  final String sessionId;
  final String browserName;
  final String browserKind;
  final String extensionId;
  final String extensionVersion;
  final String os;
  final DateTime firstSeen;
  DateTime lastSeen;
  ExtensionPerfTelemetry telemetry;
  final ListQueue<ExtensionMetricSample> history;

  BrowserExtensionSessionMetrics({
    required this.key,
    required this.sessionId,
    required this.browserName,
    required this.browserKind,
    required this.extensionId,
    required this.extensionVersion,
    required this.os,
    required this.firstSeen,
    required this.lastSeen,
    required this.telemetry,
    ListQueue<ExtensionMetricSample>? history,
  }) : history = history ?? ListQueue<ExtensionMetricSample>();

  bool get isOnline =>
      DateTime.now().difference(lastSeen) <= const Duration(minutes: 6);

  ExtensionHealthLevel get healthLevel {
    final t = telemetry;
    if (t.lastHealthLatencyMs > 500 ||
        t.lastPortScanDurationMs > 3000 ||
        t.headerCacheSize >= t.headerCacheLimit ||
        (t.healthChecksTotal >= 4 &&
            t.healthChecksFailed / t.healthChecksTotal > 0.5)) {
      return ExtensionHealthLevel.degraded;
    }
    if (t.avgHealthLatencyMs > 200 ||
        t.lastHydrateDurationMs > 250 ||
        t.headerCacheSize >= (t.headerCacheLimit * 0.75).round() ||
        t.swWakeCount > 60) {
      return ExtensionHealthLevel.warning;
    }
    return ExtensionHealthLevel.healthy;
  }

  List<String> diagnosticWarnings({required bool zh}) {
    final warnings = <String>[];
    final t = telemetry;
    if (t.lastHealthLatencyMs > 500 || t.avgHealthLatencyMs > 200) {
      warnings.add(
        zh
            ? '$browserName 桥接延迟偏高（最近 ${t.lastHealthLatencyMs}ms / 平均 ${t.avgHealthLatencyMs}ms）'
            : '$browserName bridge latency is elevated (${t.lastHealthLatencyMs}ms last / ${t.avgHealthLatencyMs}ms avg)',
      );
    }
    if (t.headerCacheSize >= (t.headerCacheLimit * 0.75).round()) {
      warnings.add(
        zh
            ? '$browserName 请求头缓存占用偏高（${t.headerCacheSize}/${t.headerCacheLimit}）'
            : '$browserName header cache is near capacity (${t.headerCacheSize}/${t.headerCacheLimit})',
      );
    }
    if (t.lastPortScanDurationMs > 2500) {
      warnings.add(
        zh
            ? '$browserName 最近一次端口探测耗时较长（${t.lastPortScanDurationMs}ms, ${t.lastPortScanMode}）'
            : '$browserName last port scan was slow (${t.lastPortScanDurationMs}ms, ${t.lastPortScanMode})',
      );
    }
    if (t.healthChecksTotal >= 4 &&
        t.healthChecksFailed / t.healthChecksTotal > 0.35) {
      warnings.add(
        zh
            ? '$browserName 健康检查失败率偏高（${t.healthChecksFailed}/${t.healthChecksTotal}）'
            : '$browserName health check failure rate is elevated (${t.healthChecksFailed}/${t.healthChecksTotal})',
      );
    }
    if (t.lastHydrateDurationMs > 250) {
      warnings.add(
        zh
            ? '$browserName Service Worker 唤醒恢复耗时 ${t.lastHydrateDurationMs}ms'
            : '$browserName Service Worker hydration took ${t.lastHydrateDurationMs}ms',
      );
    }
    return warnings;
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'sessionId': sessionId,
        'browserName': browserName,
        'browserKind': browserKind,
        'extensionId': extensionId,
        'extensionVersion': extensionVersion,
        'os': os,
        'online': isOnline,
        'health': healthLevel.name,
        'firstSeen': firstSeen.toIso8601String(),
        'lastSeen': lastSeen.toIso8601String(),
        'telemetry': telemetry.toJson(),
      };
}

class BrowserExtensionMonitorService extends ChangeNotifier {
  static final BrowserExtensionMonitorService _instance =
      BrowserExtensionMonitorService._internal();
  factory BrowserExtensionMonitorService() => _instance;
  BrowserExtensionMonitorService._internal();

  static const int maxHistorySamples = 60;
  static const int maxLogs = 500;

  final Map<String, BrowserExtensionSessionMetrics> _sessions = {};
  final ListQueue<ExtensionLogEntry> _logs = ListQueue<ExtensionLogEntry>();
  final Set<String> _seenLogKeys = <String>{};

  List<BrowserExtensionSessionMetrics> get sessions {
    final list = _sessions.values.toList()
      ..sort((a, b) {
        if (a.isOnline != b.isOnline) return a.isOnline ? -1 : 1;
        return b.lastSeen.compareTo(a.lastSeen);
      });
    return List.unmodifiable(list);
  }

  List<BrowserExtensionSessionMetrics> get onlineSessions =>
      sessions.where((s) => s.isOnline).toList(growable: false);

  List<ExtensionLogEntry> get logs =>
      List.unmodifiable(_logs.toList().reversed);

  ExtensionHealthLevel get overallHealth {
    final active = onlineSessions;
    if (active.isEmpty) return ExtensionHealthLevel.healthy;
    var worst = ExtensionHealthLevel.healthy;
    for (final session in active) {
      if (session.healthLevel == ExtensionHealthLevel.degraded) {
        return ExtensionHealthLevel.degraded;
      }
      if (session.healthLevel == ExtensionHealthLevel.warning) {
        worst = ExtensionHealthLevel.warning;
      }
    }
    return worst;
  }

  void ingestPayload({
    required String sessionId,
    String? fingerprint,
    Map<String, dynamic>? deviceInfo,
    Map<String, dynamic>? telemetryMap,
    List<dynamic>? rawLogs,
  }) {
    final now = DateTime.now();
    final key = (fingerprint != null && fingerprint.trim().isNotEmpty)
        ? fingerprint.trim()
        : sessionId;
    final browserKind =
        (deviceInfo?['browserKind']?.toString().trim().toLowerCase() ??
            'chromium');
    final browserName = (deviceInfo?['browser']?.toString().trim().isNotEmpty ==
            true)
        ? deviceInfo!['browser'].toString().trim()
        : (browserKind == 'firefox' ? 'Firefox' : 'Chromium');
    final extensionId = deviceInfo?['extensionId']?.toString().trim() ?? '';
    final extensionVersion =
        deviceInfo?['extensionVersion']?.toString().trim() ?? '';
    final os = deviceInfo?['os']?.toString().trim() ?? 'unknown';

    final parsedTelemetry = telemetryMap != null
        ? ExtensionPerfTelemetry.fromMap(telemetryMap)
        : (_sessions[key]?.telemetry ?? const ExtensionPerfTelemetry());

    final existing = _sessions[key];
    if (existing == null) {
      final created = BrowserExtensionSessionMetrics(
        key: key,
        sessionId: sessionId,
        browserName: browserName,
        browserKind: browserKind,
        extensionId: extensionId,
        extensionVersion: extensionVersion,
        os: os,
        firstSeen: now,
        lastSeen: now,
        telemetry: parsedTelemetry,
      );
      if (telemetryMap != null) {
        _appendSample(created, now, parsedTelemetry);
      }
      _sessions[key] = created;
    } else {
      existing.lastSeen = now;
      if (telemetryMap != null) {
        existing.telemetry = parsedTelemetry;
        _appendSample(existing, now, parsedTelemetry);
      }
    }

    if (rawLogs != null && rawLogs.isNotEmpty) {
      for (final item in rawLogs) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final id = (map['id'] is num) ? (map['id'] as num).toInt() : 0;
        final tsMs = (map['ts'] is num)
            ? (map['ts'] as num).toInt()
            : now.millisecondsSinceEpoch;
        final dedupKey = '$sessionId:$id:$tsMs';
        if (_seenLogKeys.contains(dedupKey)) continue;
        _seenLogKeys.add(dedupKey);

        final levelRaw = (map['level']?.toString().toLowerCase() ?? 'info');
        final level =
            (levelRaw == 'warn' || levelRaw == 'error') ? levelRaw : 'info';
        final category = (map['category']?.toString().trim().isNotEmpty == true)
            ? map['category'].toString().trim()
            : 'sw';
        final message = map['message']?.toString().trim() ?? '';
        if (message.isEmpty) continue;
        final durationRaw = map['durationMs'];
        final durationMs = durationRaw is num ? durationRaw.round() : null;

        _logs.addLast(ExtensionLogEntry(
          id: id,
          timestamp: DateTime.fromMillisecondsSinceEpoch(tsMs),
          level: level,
          category: category,
          message: message,
          durationMs: durationMs,
          sessionId: sessionId,
          browserName: browserName,
          browserKind: browserKind,
        ));
      }

      while (_logs.length > maxLogs) {
        final removed = _logs.removeFirst();
        _seenLogKeys.remove(
          '${removed.sessionId}:${removed.id}:${removed.timestamp.millisecondsSinceEpoch}',
        );
      }
    }

    notifyListeners();
  }

  void _appendSample(
    BrowserExtensionSessionMetrics session,
    DateTime now,
    ExtensionPerfTelemetry telemetry,
  ) {
    session.history.addLast(ExtensionMetricSample(
      timestamp: now,
      latencyMs: telemetry.lastHealthLatencyMs,
      headerCacheSize: telemetry.headerCacheSize,
      webRequestEventsTotal: telemetry.webRequestEventsTotal,
      webRequestAttached: telemetry.webRequestAttached,
    ));
    while (session.history.length > maxHistorySamples) {
      session.history.removeFirst();
    }
  }

  void clearLogs() {
    _logs.clear();
    _seenLogKeys.clear();
    notifyListeners();
  }

  void resetAll() {
    _sessions.clear();
    _logs.clear();
    _seenLogKeys.clear();
    notifyListeners();
  }

  Map<String, dynamic> toSummaryJson() => {
        'overall_health': overallHealth.name,
        'online_count': onlineSessions.length,
        'sessions': sessions.map((s) => s.toJson()).toList(),
        'log_count': _logs.length,
        'logs': logs.take(100).map((e) => e.toJson()).toList(),
      };
}
