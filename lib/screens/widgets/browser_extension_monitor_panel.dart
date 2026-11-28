import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../services/browser_extension_monitor_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/fluent_icons.dart' as CustomIcons;
import '../../widgets/animated_notifications.dart';
import '../../widgets/fluent_interactions.dart';
import '../../widgets/smooth_scroll_wrapper.dart';

class BrowserExtensionMonitorPanel extends StatefulWidget {
  final bool embedded;

  const BrowserExtensionMonitorPanel({
    super.key,
    this.embedded = false,
  });

  @override
  State<BrowserExtensionMonitorPanel> createState() =>
      _BrowserExtensionMonitorPanelState();
}

class _BrowserExtensionMonitorPanelState
    extends State<BrowserExtensionMonitorPanel> {
  String _selectedLevel = 'all';
  String _selectedCategory = 'all';
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  bool get _isZh =>
      Localizations.maybeLocaleOf(context)
          ?.languageCode
          .toLowerCase()
          .startsWith('zh') ??
      true;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final monitor = context.watch<BrowserExtensionMonitorService>();
    final sessions = monitor.sessions;
    final onlineSessions = monitor.onlineSessions;
    final allLogs = monitor.logs;

    final filteredLogs = allLogs.where((entry) {
      if (_selectedLevel != 'all' && entry.level != _selectedLevel) {
        return false;
      }
      if (_selectedCategory != 'all' && entry.category != _selectedCategory) {
        return false;
      }
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        if (!entry.message.toLowerCase().contains(q) &&
            !entry.browserName.toLowerCase().contains(q) &&
            !entry.category.toLowerCase().contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();

    final warnings = <String>[];
    for (final session in onlineSessions) {
      warnings.addAll(session.diagnosticWarnings(zh: _isZh));
    }

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeader(context, monitor, onlineSessions.length),
        const SizedBox(height: 16),
        _buildSummaryGrid(context, monitor, onlineSessions),
        const SizedBox(height: 16),
        _buildDiagnosticsBanner(context, onlineSessions, warnings),
        const SizedBox(height: 16),
        _buildSessionsSection(context, sessions),
        const SizedBox(height: 16),
        _buildLogsSection(context, monitor, filteredLogs, allLogs.length),
      ],
    );

    if (widget.embedded) {
      return content;
    }

    return SmoothSingleChildScrollView(
      config: SmoothScrollConfig.fast,
      padding: const EdgeInsets.all(16),
      child: content,
    );
  }

  Widget _buildHeader(
    BuildContext context,
    BrowserExtensionMonitorService monitor,
    int onlineCount,
  ) {
    final health = monitor.overallHealth;
    final healthColor = _healthColor(health);
    final healthLabel = _healthLabel(health);

    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppTheme.accentPrimary.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(AppTheme.radiusLg),
          ),
          child: Icon(
            CustomIcons.FluentIcons.globe,
            size: 18,
            color: AppTheme.accentPrimary,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _isZh ? '浏览器插件性能监视与日志' : 'Browser Extension Monitor & Logs',
                style: FluentTheme.of(context).typography.subtitle?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
              ),
              Text(
                onlineCount > 0
                    ? (_isZh
                        ? '$onlineCount 个浏览器扩展在线上报遥测与日志'
                        : '$onlineCount browser extension(s) reporting telemetry & logs')
                    : (_isZh
                        ? '等待浏览器扩展心跳或点击扩展内「同步到桌面端」'
                        : 'Waiting for extension heartbeat or manual sync from popup'),
                style: FluentTheme.of(context).typography.caption?.copyWith(
                      color: AppTheme.textSecondary,
                    ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: healthColor.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(AppTheme.radiusRound),
            border: Border.all(color: healthColor.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: healthColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                healthLabel,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: healthColor,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Button(
          onPressed: () {
            monitor.resetAll();
            NotificationManager.of(context)?.showInfo(
              _isZh ? '已重置监视数据' : 'Monitor data cleared',
              message: _isZh
                  ? '等待下一次浏览器扩展心跳自动恢复指标'
                  : 'Metrics will repopulate on the next extension heartbeat',
            );
          },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(CustomIcons.FluentIcons.refresh, size: 13),
              const SizedBox(width: 6),
              Text(
                _isZh ? '重置' : 'Reset',
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryGrid(
    BuildContext context,
    BrowserExtensionMonitorService monitor,
    List<BrowserExtensionSessionMetrics> onlineSessions,
  ) {
    final avgLatency = onlineSessions.isEmpty
        ? 0
        : (onlineSessions.fold<int>(
                    0, (sum, s) => sum + s.telemetry.avgHealthLatencyMs) /
                onlineSessions.length)
            .round();
    final activeHooks =
        onlineSessions.where((s) => s.telemetry.webRequestAttached).length;
    final totalCacheEntries = onlineSessions.fold<int>(
        0, (sum, s) => sum + s.telemetry.headerCacheSize);
    final totalCacheBytes = onlineSessions.fold<int>(
        0, (sum, s) => sum + s.telemetry.headerCacheEstimatedBytes);
    final totalHandoffs = onlineSessions.fold<int>(
        0, (sum, s) => sum + s.telemetry.handoffsSucceeded);
    final totalWakes = onlineSessions.fold<int>(
        0, (sum, s) => sum + s.telemetry.swWakeCount);

    final tiles = [
      _MetricTileData(
        label: _isZh ? '在线扩展' : 'Online Extensions',
        value: '${onlineSessions.length}',
        sub: _isZh
            ? '历史会话 ${monitor.sessions.length}'
            : '${monitor.sessions.length} total sessions',
        color: onlineSessions.isNotEmpty
            ? AppTheme.statusSuccess
            : AppTheme.textSecondary,
      ),
      _MetricTileData(
        label: _isZh ? '平均桥接延迟' : 'Avg Bridge Latency',
        value: onlineSessions.isEmpty ? '--' : '${avgLatency}ms',
        sub: avgLatency > 200
            ? (_isZh ? '偏高，建议排查端口' : 'Elevated latency')
            : (_isZh ? '响应迅速' : 'Fast loopback'),
        color: avgLatency > 200
            ? AppTheme.statusWarning
            : AppTheme.accentPrimary,
      ),
      _MetricTileData(
        label: _isZh ? 'webRequest 钩子' : 'webRequest Hooks',
        value: '$activeHooks / ${onlineSessions.length}',
        sub: activeHooks == 0
            ? (_isZh ? '已休眠 (零后台IPC)' : 'Idle (0 IPC)')
            : (_isZh ? '按需挂载中' : 'Active on demand'),
        color: AppTheme.accentPrimary,
      ),
      _MetricTileData(
        label: _isZh ? '请求头缓存占用' : 'Header Cache',
        value: '$totalCacheEntries',
        sub: _formatBytes(totalCacheBytes),
        color: totalCacheEntries > 60
            ? AppTheme.statusWarning
            : AppTheme.statusSuccess,
      ),
      _MetricTileData(
        label: _isZh ? 'SW 累计唤醒' : 'SW Wakes',
        value: '$totalWakes',
        sub: _isZh ? '轻量恢复模式' : 'Lightweight hydrate',
        color: AppTheme.textPrimary,
      ),
      _MetricTileData(
        label: _isZh ? '成功接管下载' : 'Handoffs OK',
        value: '$totalHandoffs',
        sub: _isZh
            ? '日志 ${monitor.logs.length} 条'
            : '${monitor.logs.length} log entries',
        color: AppTheme.statusSuccess,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 780
            ? 6
            : constraints.maxWidth >= 520
                ? 3
                : 2;
        final itemWidth =
            (constraints.maxWidth - (columns - 1) * 10) / columns;

        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: tiles.map((tile) {
            return Container(
              width: itemWidth,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.surfaceCard,
                borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                border: Border.all(color: AppTheme.borderDefault),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tile.label,
                    style: TextStyle(
                      fontSize: 11,
                      color: AppTheme.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tile.value,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: tile.color,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    tile.sub,
                    style: TextStyle(
                      fontSize: 11,
                      color: AppTheme.textTertiary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            );
          }).toList(),
        );
      },
    );
  }

  Widget _buildDiagnosticsBanner(
    BuildContext context,
    List<BrowserExtensionSessionMetrics> onlineSessions,
    List<String> warnings,
  ) {
    final hasWarnings = warnings.isNotEmpty;
    final tint = hasWarnings
        ? AppTheme.statusWarning
        : onlineSessions.isEmpty
            ? AppTheme.accentPrimary
            : AppTheme.statusSuccess;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
        border: Border.all(color: tint.withValues(alpha: 0.32)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              hasWarnings
                  ? CustomIcons.FluentIcons.warning
                  : CustomIcons.FluentIcons.checkmark_circle_20,
              size: 16,
              color: tint,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hasWarnings
                      ? (_isZh ? '检测到潜在性能风险' : 'Performance Warnings Detected')
                      : onlineSessions.isEmpty
                          ? (_isZh
                              ? '暂未收到浏览器插件遥测数据'
                              : 'No active extension telemetry yet')
                          : (_isZh
                              ? '未检测到性能异常 — 后台休眠与分层探测运行正常'
                              : 'No anomalies detected — idle webRequest sleep & tiered probing healthy'),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
                if (hasWarnings) ...[
                  const SizedBox(height: 6),
                  ...warnings.map(
                    (w) => Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(
                        '• $w',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ] else if (onlineSessions.isEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    _isZh
                        ? '请确保已重新加载新版浏览器插件。扩展在启动、心跳或点击「监控 → 同步到桌面端」后会自动在此展示实时性能指标与日志。'
                        : 'Reload the updated browser extension. Metrics and logs stream here automatically on startup, heartbeat, download handoff, or manual sync.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSessionsSection(
    BuildContext context,
    List<BrowserExtensionSessionMetrics> sessions,
  ) {
    if (sessions.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _isZh ? '已连接浏览器扩展实例' : 'Browser Extension Instances',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        ...sessions.map((session) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _buildSessionCard(context, session),
            )),
      ],
    );
  }

  Widget _buildSessionCard(
    BuildContext context,
    BrowserExtensionSessionMetrics session,
  ) {
    final tel = session.telemetry;
    final cacheRatio =
        (tel.headerCacheSize / tel.headerCacheLimit).clamp(0.0, 1.0);
    final statusColor =
        session.isOnline ? AppTheme.statusSuccess : AppTheme.textTertiary;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
        border: Border.all(color: AppTheme.borderDefault),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                CustomIcons.FluentIcons.globe,
                size: 16,
                color: AppTheme.accentPrimary,
              ),
              const SizedBox(width: 8),
              Text(
                '${session.browserName} ${session.extensionVersion.isNotEmpty ? 'v${session.extensionVersion}' : ''}',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppTheme.radiusRound),
                ),
                child: Text(
                  session.isOnline
                      ? (_isZh ? '在线' : 'Online')
                      : (_isZh ? '离线' : 'Offline'),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: statusColor,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              FluentChip(
                label: tel.webRequestAttached
                    ? (_isZh ? 'webRequest 已挂载' : 'webRequest Active')
                    : (_isZh ? 'webRequest 已休眠' : 'webRequest Idle'),
                fontSize: 11,
              ),
              const Spacer(),
              Text(
                _isZh
                    ? '最近上报 ${_formatTime(session.lastSeen)}'
                    : 'Last seen ${_formatTime(session.lastSeen)}',
                style: TextStyle(fontSize: 11, color: AppTheme.textTertiary),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 14,
            runSpacing: 8,
            children: [
              _miniMetric(
                _isZh ? 'SW 运行/唤醒' : 'SW Uptime/Wakes',
                '${_formatDuration(tel.swUptimeMs)} / #${tel.swWakeCount} (${tel.lastHydrateDurationMs}ms)',
              ),
              _miniMetric(
                _isZh ? '健康探测延迟' : 'Health Latency',
                '${tel.lastHealthLatencyMs}ms (avg ${tel.avgHealthLatencyMs}ms)',
              ),
              _miniMetric(
                _isZh ? '端口探测' : 'Port Probes',
                '${tel.totalPortsProbed} (${tel.lastPortScanMode}, ${tel.lastPortScanDurationMs}ms)',
              ),
              _miniMetric(
                _isZh ? 'webRequest 事件' : 'webRequest Events',
                '${tel.webRequestEventsTotal} (skip ${tel.webRequestLoopbackSkipped})',
              ),
              _miniMetric(
                _isZh ? '下载接管' : 'Handoffs',
                '${tel.handoffsSucceeded} ok / ${tel.handoffsFailed} err / ${tel.handoffsSkippedSmallFile} skip',
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                _isZh
                    ? '请求头缓存: ${tel.headerCacheSize} / ${tel.headerCacheLimit} (${_formatBytes(tel.headerCacheEstimatedBytes)})'
                    : 'Header cache: ${tel.headerCacheSize} / ${tel.headerCacheLimit} (${_formatBytes(tel.headerCacheEstimatedBytes)})',
                style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    height: 6,
                    color: AppTheme.borderSubtle,
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: cacheRatio,
                      child: Container(
                        decoration: BoxDecoration(
                          color: cacheRatio > 0.75
                              ? AppTheme.statusWarning
                              : AppTheme.accentPrimary,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (session.history.length >= 2) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 44,
              width: double.infinity,
              child: CustomPaint(
                painter: _LatencySparklinePainter(
                  samples: session.history.toList(growable: false),
                  lineColor: AppTheme.accentPrimary,
                  gridColor: AppTheme.borderSubtle,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _miniMetric(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 11, color: AppTheme.textTertiary),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppTheme.textPrimary,
          ),
        ),
      ],
    );
  }

  Widget _buildLogsSection(
    BuildContext context,
    BrowserExtensionMonitorService monitor,
    List<ExtensionLogEntry> filteredLogs,
    int totalLogCount,
  ) {
    final levels = ['all', 'info', 'warn', 'error'];
    final categories = ['all', 'sw', 'network', 'webRequest', 'download', 'alarm'];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
        border: Border.all(color: AppTheme.borderDefault),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                CustomIcons.FluentIcons.document,
                size: 15,
                color: AppTheme.accentPrimary,
              ),
              const SizedBox(width: 8),
              Text(
                _isZh
                    ? '扩展运行日志 (${filteredLogs.length}/$totalLogCount)'
                    : 'Extension Logs (${filteredLogs.length}/$totalLogCount)',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
              const Spacer(),
              Button(
                onPressed: filteredLogs.isEmpty
                    ? null
                    : () async {
                        final text = filteredLogs
                            .map((e) =>
                                '[${_formatTime(e.timestamp)}] [${e.level.toUpperCase()}] [${e.browserName}/${e.category}] ${e.message}${e.durationMs != null ? ' (${e.durationMs}ms)' : ''}')
                            .join('\n');
                        await Clipboard.setData(ClipboardData(text: text));
                        if (!context.mounted) return;
                        NotificationManager.of(context)?.showSuccess(
                          _isZh ? '日志已复制' : 'Logs copied',
                          message: _isZh
                              ? '已复制 ${filteredLogs.length} 条扩展日志到剪贴板'
                              : 'Copied ${filteredLogs.length} log entries',
                        );
                      },
                child: Text(
                  _isZh ? '复制日志' : 'Copy',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(width: 6),
              Button(
                onPressed: totalLogCount == 0 ? null : monitor.clearLogs,
                child: Text(
                  _isZh ? '清空' : 'Clear',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ...levels.map((level) => _filterChip(
                    label: level == 'all'
                        ? (_isZh ? '全部级别' : 'All')
                        : level.toUpperCase(),
                    selected: _selectedLevel == level,
                    onTap: () => setState(() => _selectedLevel = level),
                  )),
              Container(
                width: 1,
                height: 16,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                color: AppTheme.borderSubtle,
              ),
              ...categories.map((cat) => _filterChip(
                    label: cat == 'all' ? (_isZh ? '全部分类' : 'All') : cat,
                    selected: _selectedCategory == cat,
                    onTap: () => setState(() => _selectedCategory = cat),
                  )),
              SizedBox(
                width: 180,
                child: TextBox(
                  controller: _searchController,
                  placeholder: _isZh ? '搜索日志关键字...' : 'Filter logs...',
                  onChanged: (v) => setState(() => _searchQuery = v.trim()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            height: 240,
            decoration: BoxDecoration(
              color: AppTheme.bgLayer2.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(AppTheme.radiusSm),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: filteredLogs.isEmpty
                ? Center(
                    child: Text(
                      _isZh ? '暂无符合条件的扩展日志' : 'No matching extension logs',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textTertiary,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(8),
                    itemCount: filteredLogs.length,
                    separatorBuilder: (_, __) => Divider(
                      style: DividerThemeData(
                        decoration: BoxDecoration(color: AppTheme.borderSubtle),
                        horizontalMargin: EdgeInsets.zero,
                      ),
                    ),
                    itemBuilder: (context, index) {
                      final entry = filteredLogs[index];
                      final levelColor = entry.level == 'error'
                          ? AppTheme.statusError
                          : entry.level == 'warn'
                              ? AppTheme.statusWarning
                              : AppTheme.accentPrimary;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _formatTime(entry.timestamp),
                              style: TextStyle(
                                fontSize: 11,
                                fontFamily: 'Consolas',
                                color: AppTheme.textTertiary,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: levelColor.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                entry.level.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: levelColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '[${entry.browserName}/${entry.category}]',
                              style: TextStyle(
                                fontSize: 11,
                                fontFamily: 'Consolas',
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                entry.message,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ),
                            if (entry.durationMs != null) ...[
                              const SizedBox(width: 8),
                              Text(
                                '${entry.durationMs}ms',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'Consolas',
                                  color: entry.durationMs! > 250
                                      ? AppTheme.statusWarning
                                      : AppTheme.textTertiary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _filterChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.accentPrimary.withValues(alpha: 0.16)
              : AppTheme.bgLayer2.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(AppTheme.radiusRound),
          border: Border.all(
            color: selected
                ? AppTheme.accentPrimary.withValues(alpha: 0.5)
                : AppTheme.borderDefault,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? AppTheme.accentPrimary : AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }

  Color _healthColor(ExtensionHealthLevel health) {
    switch (health) {
      case ExtensionHealthLevel.healthy:
        return AppTheme.statusSuccess;
      case ExtensionHealthLevel.warning:
        return AppTheme.statusWarning;
      case ExtensionHealthLevel.degraded:
        return AppTheme.statusError;
    }
  }

  String _healthLabel(ExtensionHealthLevel health) {
    switch (health) {
      case ExtensionHealthLevel.healthy:
        return _isZh ? '健康流畅' : 'Healthy';
      case ExtensionHealthLevel.warning:
        return _isZh ? '负载偏高' : 'Warning';
      case ExtensionHealthLevel.degraded:
        return _isZh ? '存在异常' : 'Degraded';
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String _formatDuration(int ms) {
    final seconds = (ms / 1000).floor();
    if (seconds < 60) return '${seconds}s';
    final minutes = seconds ~/ 60;
    if (minutes < 60) return '${minutes}m ${seconds % 60}s';
    final hours = minutes ~/ 60;
    return '${hours}h ${minutes % 60}m';
  }

  String _formatTime(DateTime dt) {
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${pad(dt.hour)}:${pad(dt.minute)}:${pad(dt.second)}';
  }
}

class _MetricTileData {
  final String label;
  final String value;
  final String sub;
  final Color color;

  const _MetricTileData({
    required this.label,
    required this.value,
    required this.sub,
    required this.color,
  });
}

class _LatencySparklinePainter extends CustomPainter {
  final List<ExtensionMetricSample> samples;
  final Color lineColor;
  final Color gridColor;

  _LatencySparklinePainter({
    required this.samples,
    required this.lineColor,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.length < 2) return;

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, size.height - 1),
      Offset(size.width, size.height - 1),
      gridPaint,
    );

    final maxVal = samples
        .map((s) => s.latencyMs)
        .reduce((a, b) => a > b ? a : b)
        .clamp(50, 5000);

    final path = Path();
    final fillPath = Path();
    final stepX = size.width / (samples.length - 1);

    for (var i = 0; i < samples.length; i++) {
      final x = i * stepX;
      final normalized = (samples[i].latencyMs / maxVal).clamp(0.0, 1.0);
      final y = size.height - 4 - normalized * (size.height - 8);
      if (i == 0) {
        path.moveTo(x, y);
        fillPath.moveTo(x, size.height);
        fillPath.lineTo(x, y);
      } else {
        path.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }
    fillPath.lineTo(size.width, size.height);
    fillPath.close();

    final fillPaint = Paint()
      ..color = lineColor.withValues(alpha: 0.14)
      ..style = PaintingStyle.fill;
    canvas.drawPath(fillPath, fillPaint);

    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(covariant _LatencySparklinePainter oldDelegate) {
    return oldDelegate.samples != samples ||
        oldDelegate.lineColor != lineColor;
  }
}
