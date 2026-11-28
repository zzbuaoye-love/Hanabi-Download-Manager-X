import 'package:flutter_test/flutter_test.dart';
import 'package:hanabi_download_manager_x/services/browser_extension_monitor_service.dart';

void main() {
  group('BrowserExtensionMonitorService', () {
    late BrowserExtensionMonitorService service;

    setUp(() {
      service = BrowserExtensionMonitorService();
      service.resetAll();
    });

    test('ingests heartbeat telemetry, deduplicates logs, and tracks health', () {
      service.ingestPayload(
        sessionId: 'chromium-ext-1',
        fingerprint: 'chromium:ext1',
        deviceInfo: {
          'browser': 'Chromium',
          'browserKind': 'chromium',
          'extensionId': 'ext1',
          'extensionVersion': '1.1.1',
          'os': 'Win32',
          'deviceType': 'browser_extension',
        },
        telemetryMap: {
          'swStartedAt': 1000,
          'swUptimeMs': 12000,
          'swWakeCount': 2,
          'lastHydrateDurationMs': 4,
          'webRequestAttached': true,
          'webRequestEventsTotal': 12,
          'webRequestLoopbackSkipped': 3,
          'webRequestFilteredOut': 1,
          'headerCacheSize': 5,
          'headerCacheLimit': 80,
          'headerCacheEstimatedBytes': 2048,
          'healthChecksTotal': 4,
          'healthChecksFailed': 0,
          'lastHealthLatencyMs': 18,
          'avgHealthLatencyMs': 15,
          'lastPortScanMode': 'primary',
          'lastPortScanDurationMs': 18,
          'totalPortsProbed': 4,
          'handoffsSucceeded': 3,
          'handoffsFailed': 0,
          'handoffsSkippedSmallFile': 1,
          'contextMenuDownloads': 1,
        },
        rawLogs: [
          {
            'id': 1,
            'ts': 1700000000000,
            'level': 'info',
            'category': 'sw',
            'message': 'Hydrated service worker',
            'durationMs': 4,
          },
          {
            'id': 1,
            'ts': 1700000000000,
            'level': 'info',
            'category': 'sw',
            'message': 'Hydrated service worker',
            'durationMs': 4,
          },
        ],
      );

      expect(service.sessions.length, 1);
      expect(service.onlineSessions.length, 1);
      expect(service.overallHealth, ExtensionHealthLevel.healthy);
      expect(service.logs.length, 1);
      expect(service.sessions.first.telemetry.handoffsSucceeded, 3);
      expect(service.sessions.first.history.length, 1);
    });

    test('flags degraded health and warnings when latency or cache is saturated', () {
      service.ingestPayload(
        sessionId: 'firefox-ext-1',
        fingerprint: 'firefox:ext1',
        deviceInfo: {
          'browser': 'Firefox',
          'browserKind': 'firefox',
          'extensionVersion': '1.1.1',
          'deviceType': 'browser_extension',
        },
        telemetryMap: {
          'headerCacheSize': 80,
          'headerCacheLimit': 80,
          'lastHealthLatencyMs': 780,
          'avgHealthLatencyMs': 420,
          'lastPortScanDurationMs': 3500,
          'healthChecksTotal': 10,
          'healthChecksFailed': 6,
        },
      );

      final session = service.sessions.single;
      expect(session.healthLevel, ExtensionHealthLevel.degraded);
      expect(service.overallHealth, ExtensionHealthLevel.degraded);
      expect(session.diagnosticWarnings(zh: true).length, greaterThanOrEqualTo(3));
    });
  });
}
