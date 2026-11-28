import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart' hide FluentIcons;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../l10n/app_localizations.dart';
import '../../../services/app_logger_service.dart';
import '../../../services/client_config_service.dart';
import '../../../services/developer_mode_service.dart';
import '../../../services/download_failure_stats_service.dart';
import '../../../services/native_render_log_service.dart';
import '../../../theme/app_theme.dart';
import '../../../utils/fluent_icons.dart';
import '../../../widgets/animated_notifications.dart';
import '../../../widgets/fluent_interactions.dart';
import '../../../widgets/safe_command_bar_button.dart';
import '../../../widgets/scroll_edge_fade.dart';
import '../../../widgets/smooth_scroll_wrapper.dart';
import 'log_page/log_detail_panel.dart';
import 'log_page/log_dialogs.dart';
import 'log_page/log_export_service.dart';
import 'log_page/log_failure_banner.dart';
import 'log_page/log_palette.dart';
import 'log_page/log_row_tile.dart';
import 'log_page/log_toolbar.dart';

/// 自定义正则规则
class CustomRegexRule {
  final String name;
  final String pattern;
  final bool enabled;
  final Color? highlightColor;

  const CustomRegexRule({
    required this.name,
    required this.pattern,
    this.enabled = true,
    this.highlightColor,
  });

  CustomRegexRule copyWith({
    String? name,
    String? pattern,
    bool? enabled,
    Color? highlightColor,
  }) {
    return CustomRegexRule(
      name: name ?? this.name,
      pattern: pattern ?? this.pattern,
      enabled: enabled ?? this.enabled,
      highlightColor: highlightColor ?? this.highlightColor,
    );
  }
}

/// 日志统计信息
class LogStats {
  final int total;
  final int debug;
  final int info;
  final int warning;
  final int error;
  final int groupedCount;

  const LogStats({
    this.total = 0,
    this.debug = 0,
    this.info = 0,
    this.warning = 0,
    this.error = 0,
    this.groupedCount = 0,
  });
}

class LogDisplayItem {
  final List<LogEntry> logs;
  final List<List<LogEntry>>? repeatedLogs;
  int count;
  bool isExpanded;
  bool isBookmarked;

  LogDisplayItem(
    this.logs, {
    this.count = 1,
    this.isExpanded = false,
    this.repeatedLogs,
    this.isBookmarked = false,
  });

  LogEntry get primaryLog => logs.first;

  String get id =>
      '${primaryLog.timestamp.millisecondsSinceEpoch}_${primaryLog.message.hashCode}';
}

class _ParsedFullLogLine {
  final LogEntry log;
  final String preciseTimeText;

  const _ParsedFullLogLine({
    required this.log,
    required this.preciseTimeText,
  });
}

class _CurrentLogViewSnapshot {
  final int version;
  final String filterSignature;
  final List<LogEntry> logs;
  final List<LogDisplayItem> groupedLogs;
  final LogStats stats;
  final int totalVisibleBeforeSearch;

  const _CurrentLogViewSnapshot({
    required this.version,
    required this.filterSignature,
    required this.logs,
    required this.groupedLogs,
    required this.stats,
    required this.totalVisibleBeforeSearch,
  });
}

enum _LogViewMode {
  current,
  full,
}

class _FocusSearchIntent extends Intent {
  const _FocusSearchIntent();
}

class _EscapeInspectorIntent extends Intent {
  const _EscapeInspectorIntent();
}

class LogPage extends StatefulWidget {
  const LogPage({super.key});

  @override
  State<LogPage> createState() => _LogPageState();
}

class _LogPageState extends State<LogPage> {
  _LogViewMode _activeLogView = _LogViewMode.current;
  LogLevel? _filterLevel;
  String? _filterSource;
  Set<String> _filterTags = <String>{};
  bool _bookmarksOnly = false;
  String _searchQuery = '';
  bool _autoScroll = true;
  bool _pausedByScroll = false;
  int _pausedBaselineLogCount = 0;
  int _lastScrolledVersion = -1;
  bool _useRegexSearch = false;
  bool _showStats = true;
  bool _showFailureStats = true;
  bool _isFailureStatsExpanded = false;
  bool _showRenderLogs = false;
  LogDisplayDensity _density = LogDisplayDensity.compact;
  bool _wrapLines = true;
  LogInspectTarget? _inspectTarget;

  final ScrollController _scrollController =
      createSmoothScrollController(config: SmoothScrollConfig.fast);
  final ScrollController _fullLogScrollController =
      createSmoothScrollController(config: SmoothScrollConfig.fast);
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _pageFocusNode = FocusNode(debugLabel: 'log_page_root');

  Future<List<String>>? _fullLogLinesFuture;
  int _fullLogVersion = -1;
  Timer? _fullLogRefreshTimer;
  int _scheduledFullLogVersion = -1;

  _CurrentLogViewSnapshot? _currentLogSnapshot;
  List<String>? _lastFullLogSourceLines;
  String _lastFullLogSearchQuery = '';
  bool _lastFullLogRegexMode = false;
  bool _lastFullLogShowRenderLogs = false;
  List<String> _cachedFullLogSearchResult = const [];

  String _highlightCacheSignature = '';
  List<LogCompiledHighlightRule> _compiledBuiltinHighlightRules = const [];
  List<LogCompiledHighlightRule> _compiledCustomHighlightRules = const [];
  RegExp? _compiledSearchHighlightRegex;
  String? _searchRegexError;
  final Map<String, List<LogHighlightMatch>> _highlightMatchCache = {};

  final Map<int, String> _dedupCache = {};
  int _dedupCacheVersion = -1;

  DateTime? _startTime;
  DateTime? _endTime;

  final Set<String> _bookmarkedIds = {};
  final Set<String> _expandedGroupIds = {};
  List<CustomRegexRule> _customRules = [];

  final Map<LogHighlightType, bool> _builtinRuleEnabled = {
    for (final type in LogHighlightType.values)
      if (type != LogHighlightType.custom) type: true,
  };

  // 内置去重与解析正则
  final RegExp _logPrefixRegex = RegExp(
    r'^\d{4}-\d{2}-\d{2}\s\d{2}:\d{2}:\d{2}[.,]\d{3}\s-\s.*?\s-\s[A-Z]+\s-\s',
  );
  final RegExp _fullLogLineRegex = RegExp(
    r'^\[([^\]]+)\]\s*\[(DEBUG|INFO|WARN|WARNING|ERROR)\]\s*\[([^\]]+)\]\s*(.*)$',
  );
  final RegExp _portRegex =
      RegExp(r'(port\s*[:=]?\s*)\d+', caseSensitive: false);
  final RegExp _threadRegex =
      RegExp(r'(线程|Thread\s*)\d+', caseSensitive: false);
  final RegExp _segmentRegex =
      RegExp(r'(分段|[Ss]egment)\s*#?\d+', caseSensitive: false);
  final RegExp _taskIdRegex = RegExp(r'\b[a-f0-9]{16,32}\b');
  final RegExp _progressRegex = RegExp(r'\b\d+(\.\d+)?%');
  final RegExp _speedRegex =
      RegExp(r'\b\d+(\.\d+)?\s*(KB|MB|GB|B)/s\b', caseSensitive: false);
  final RegExp _sizeRegex =
      RegExp(r'\b\d+(\.\d+)?\s*(KB|MB|GB|TB|B)\b', caseSensitive: false);
  final RegExp _timestampRegex = RegExp(r'\b\d{2}:\d{2}:\d{2}([.,]\d{3})?\b');
  final RegExp _pidRegex = RegExp(r'(PID|pid)[:=\s]*\d+');
  final RegExp _attemptRegex =
      RegExp(r'(attempt|尝试)\s*\d+(/\d+)?', caseSensitive: false);
  final RegExp _durationRegex =
      RegExp(r'\b\d+(\.\d+)?\s*(ms|s|秒|毫秒)\b', caseSensitive: false);
  final RegExp _windowSizeRegex = RegExp(r'\b\d+x\d+\b');

  AppLocalizations get t => AppLocalizations.of(context)!;

  bool get _isLiveFollowing => _autoScroll && !_pausedByScroll;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleCurrentScroll);
    _fullLogScrollController.addListener(_handleFullLogScroll);
    _loadConfig();
  }

  @override
  void dispose() {
    _fullLogRefreshTimer?.cancel();
    _scrollController.removeListener(_handleCurrentScroll);
    _fullLogScrollController.removeListener(_handleFullLogScroll);
    _scrollController.dispose();
    _fullLogScrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _pageFocusNode.dispose();
    super.dispose();
  }

  void _handleCurrentScroll() {
    if (_activeLogView != _LogViewMode.current) return;
    _updateScrollFollowState(_scrollController);
  }

  void _handleFullLogScroll() {
    if (_activeLogView != _LogViewMode.full) return;
    _updateScrollFollowState(_fullLogScrollController);
  }

  void _updateScrollFollowState(ScrollController controller) {
    if (!controller.hasClients || !mounted) return;
    final pos = controller.position;
    if (!pos.hasContentDimensions) return;
    final distanceToBottom = pos.maxScrollExtent - pos.pixels;
    final nearBottom = distanceToBottom <= 48;

    if (!nearBottom && !_pausedByScroll) {
      final baseline = context.read<AppLoggerService>().logCount;
      setState(() {
        _pausedByScroll = true;
        _pausedBaselineLogCount = baseline;
      });
    } else if (nearBottom && _pausedByScroll) {
      setState(() {
        _pausedByScroll = false;
        _pausedBaselineLogCount = 0;
      });
    }
  }

  Future<void> _loadConfig() async {
    final config = context.read<ClientConfigService>();
    final rules = config.getLogRegexRules();
    final builtinStates = config.getLogBuiltinRuleStates();

    if (!mounted) return;
    setState(() {
      _customRules = rules
          .map((r) => CustomRegexRule(
                name: r['name'] as String,
                pattern: r['pattern'] as String,
                enabled: r['enabled'] as bool? ?? true,
                highlightColor: Color(r['color'] as int? ?? 0xFF60CDFF),
              ))
          .toList();

      _showStats = config.getLogShowStats();
      _showFailureStats = config.getLogShowFailureStats();
      _autoScroll = config.getLogAutoScroll();
      _showRenderLogs = config.getLogShowRenderLogs();
      if (_showRenderLogs) {
        unawaited(NativeRenderLogService().start(force: true));
      }

      for (final entry in builtinStates.entries) {
        final matched = LogHighlightType.values.where(
          (type) => type.name == entry.key && type != LogHighlightType.custom,
        );
        if (matched.isNotEmpty) {
          _builtinRuleEnabled[matched.first] = entry.value;
        }
      }
    });
  }

  Future<void> _saveRegexRules() async {
    final config = context.read<ClientConfigService>();
    final rules = _customRules
        .map((r) => {
              'name': r.name,
              'pattern': r.pattern,
              'enabled': r.enabled,
              'color': r.highlightColor?.toARGB32() ?? 0xFF60CDFF,
            })
        .toList();
    await config.saveLogRegexRules(rules);
  }

  Future<void> _saveBuiltinRuleStates() async {
    final config = context.read<ClientConfigService>();
    final states = <String, bool>{};
    for (final entry in _builtinRuleEnabled.entries) {
      states[entry.key.name] = entry.value;
    }
    await config.saveLogBuiltinRuleStates(states);
  }

  Future<void> _setRenderLogVisibility(bool value) async {
    setState(() {
      _showRenderLogs = value;
      _lastFullLogSourceLines = null;
      _cachedFullLogSearchResult = const [];
      if (!value) {
        if (_filterSource == 'Render') _filterSource = null;
        _filterTags.remove('Render');
      }
    });

    await context.read<ClientConfigService>().setLogShowRenderLogs(value);
    if (value) {
      await NativeRenderLogService().start(force: true);
    } else {
      await NativeRenderLogService().stop();
    }
  }

  void _toggleLiveFollow() {
    final controller = _activeLogView == _LogViewMode.current
        ? _scrollController
        : _fullLogScrollController;

    if (_pausedByScroll) {
      setState(() {
        _autoScroll = true;
        _pausedByScroll = false;
        _pausedBaselineLogCount = 0;
      });
      context.read<ClientConfigService>().setLogAutoScroll(true);
      _scrollToBottom(controller, force: true);
      return;
    }

    final next = !_autoScroll;
    setState(() {
      _autoScroll = next;
      if (next) {
        _pausedByScroll = false;
        _pausedBaselineLogCount = 0;
      }
    });
    context.read<ClientConfigService>().setLogAutoScroll(next);
    if (next) {
      _scrollToBottom(controller, force: true);
    }
  }

  void _scrollToBottom(ScrollController target, {bool force = false}) {
    if ((!force && !_isLiveFollowing) || !target.hasClients) return;
    final pos = target.position;
    if (!pos.hasContentDimensions) return;
    if (pos.maxScrollExtent <= 0) return;

    target.animateTo(
      pos.maxScrollExtent,
      duration: const Duration(milliseconds: 240),
      curve: AppTheme.motionStandard,
    );
  }

  bool _shouldShowLogEntry(LogEntry entry) =>
      _showRenderLogs || entry.source != 'Render';

  bool _shouldShowFullLogLine(String line) {
    if (_showRenderLogs) return true;
    final match = _fullLogLineRegex.firstMatch(line);
    if (match != null) {
      return (match.group(3)?.trim() ?? '') != 'Render';
    }
    return !line.contains('[Render]');
  }

  String _entryBookmarkId(LogEntry entry) =>
      '${entry.timestamp.millisecondsSinceEpoch}_${entry.message.hashCode}';

  String _stripLogPrefix(String message) =>
      message.replaceFirst(_logPrefixRegex, '').trim();

  String _cachedNormalizeForDedup(LogEntry entry, int logVersion) {
    if (_dedupCacheVersion != logVersion) {
      _dedupCache.clear();
      _dedupCacheVersion = logVersion;
    }
    final key = entry.message.hashCode ^ entry.source.hashCode;
    return _dedupCache.putIfAbsent(
      key,
      () => _normalizeForDedup(entry.message),
    );
  }

  String _normalizeForDedup(String message) {
    var msg = _stripLogPrefix(message);
    msg = msg.replaceAll(_portRegex, r'\1<PORT>');
    msg = msg.replaceAll(_threadRegex, r'\1<N>');
    msg = msg.replaceAll(_segmentRegex, r'\1<N>');
    msg = msg.replaceAll(_taskIdRegex, '<TASK_ID>');
    msg = msg.replaceAll(_progressRegex, '<PROGRESS>');
    msg = msg.replaceAll(_speedRegex, '<SPEED>');
    msg = msg.replaceAll(_durationRegex, '<DURATION>');
    msg = msg.replaceAll(_sizeRegex, '<SIZE>');
    msg = msg.replaceAll(_timestampRegex, '<TIME>');
    msg = msg.replaceAll(_pidRegex, 'PID:<N>');
    msg = msg.replaceAll(_attemptRegex, r'\1 <N>');
    msg = msg.replaceAll(_windowSizeRegex, '<WxH>');
    return msg;
  }

  List<LogDisplayItem> _groupLogs(List<LogEntry> logs, int logVersion) {
    if (logs.isEmpty) return const [];

    final grouped = <LogDisplayItem>[];
    var i = 0;

    while (i < logs.length) {
      var bestPatternLength = 0;
      var bestRepeatCount = 1;

      for (var len = 1; len <= 5 && i + len <= logs.length; len++) {
        var currentCount = 1;
        var checkIndex = i + len;

        while (checkIndex + len <= logs.length) {
          var matches = true;
          for (var k = 0; k < len; k++) {
            final original = logs[i + k];
            final candidate = logs[checkIndex + k];
            if (_cachedNormalizeForDedup(original, logVersion) !=
                    _cachedNormalizeForDedup(candidate, logVersion) ||
                original.level != candidate.level ||
                original.source != candidate.source) {
              matches = false;
              break;
            }
          }

          if (matches) {
            currentCount++;
            checkIndex += len;
          } else {
            break;
          }
        }

        if (currentCount > 1 &&
            len * currentCount > bestPatternLength * bestRepeatCount) {
          bestPatternLength = len;
          bestRepeatCount = currentCount;
        }
      }

      if (bestPatternLength > 0) {
        final patternLogs = logs.sublist(i, i + bestPatternLength);
        final allRepeatedGroups = <List<LogEntry>>[
          for (var k = 0; k < bestRepeatCount; k++)
            logs.sublist(
              i + k * bestPatternLength,
              i + (k + 1) * bestPatternLength,
            ),
        ];

        final item = LogDisplayItem(
          patternLogs,
          count: bestRepeatCount,
          repeatedLogs: allRepeatedGroups,
        );
        item.isExpanded = _expandedGroupIds.contains(item.id);
        grouped.add(item);
        i += bestPatternLength * bestRepeatCount;
      } else {
        grouped.add(LogDisplayItem([logs[i]], count: 1));
        i++;
      }
    }

    return grouped;
  }

  /// 应用除级别外的基础筛选，供级别胶囊显示准确的跨级别计数
  List<LogEntry> _applyNonLevelFilters(
    List<LogEntry> sourceLogs, {
    bool includeSearch = true,
  }) {
    var logs = sourceLogs.where(_shouldShowLogEntry).toList();

    if (_startTime != null) {
      logs = logs.where((l) => l.timestamp.isAfter(_startTime!)).toList();
    }
    if (_endTime != null) {
      logs = logs.where((l) => l.timestamp.isBefore(_endTime!)).toList();
    }

    if (_filterTags.isNotEmpty) {
      logs = logs.where((l) => _filterTags.contains(l.source)).toList();
    } else if (_filterSource != null) {
      const appTagNames = {'App', 'Update', 'PopupTest'};
      const systemTagNames = {'Console', 'Zone'};
      if (_filterSource == 'Kernel') {
        logs = logs
            .where((l) =>
                !appTagNames.contains(l.source) &&
                !systemTagNames.contains(l.source))
            .toList();
      } else if (_filterSource == 'App') {
        logs = logs.where((l) => appTagNames.contains(l.source)).toList();
      } else if (_filterSource == 'System') {
        logs = logs.where((l) => systemTagNames.contains(l.source)).toList();
      } else {
        logs = logs.where((l) => l.source == _filterSource).toList();
      }
    }

    if (_bookmarksOnly) {
      logs = logs
          .where((l) => _bookmarkedIds.contains(_entryBookmarkId(l)))
          .toList();
    }

    if (includeSearch && _searchQuery.isNotEmpty) {
      if (_useRegexSearch) {
        try {
          final regex = RegExp(_searchQuery, caseSensitive: false);
          logs = logs
              .where(
                (l) => regex.hasMatch(l.message) || regex.hasMatch(l.source),
              )
              .toList();
        } catch (_) {
          final q = _searchQuery.toLowerCase();
          logs = logs
              .where(
                (l) =>
                    l.message.toLowerCase().contains(q) ||
                    l.source.toLowerCase().contains(q),
              )
              .toList();
        }
      } else {
        final q = _searchQuery.toLowerCase();
        logs = logs
            .where(
              (l) =>
                  l.message.toLowerCase().contains(q) ||
                  l.source.toLowerCase().contains(q),
            )
            .toList();
      }
    }

    return logs;
  }

  List<LogEntry> _applyActiveFilters(List<LogEntry> sourceLogs) {
    final base = _applyNonLevelFilters(sourceLogs);
    if (_filterLevel == null) return base;
    return base.where((l) => l.level == _filterLevel).toList();
  }

  LogStats _calculateStats(
    List<LogEntry> baseLogs,
    List<LogDisplayItem> grouped,
  ) {
    var debug = 0;
    var info = 0;
    var warning = 0;
    var error = 0;
    for (final log in baseLogs) {
      switch (log.level) {
        case LogLevel.debug:
          debug++;
          break;
        case LogLevel.info:
          info++;
          break;
        case LogLevel.warning:
          warning++;
          break;
        case LogLevel.error:
          error++;
          break;
      }
    }
    return LogStats(
      total: baseLogs.length,
      debug: debug,
      info: info,
      warning: warning,
      error: error,
      groupedCount: grouped.length,
    );
  }

  String _buildFilterSignature() {
    final tags = _filterTags.toList()..sort();
    final expanded = _expandedGroupIds.toList()..sort();
    final bookmarksSig = _bookmarksOnly ? '${_bookmarkedIds.length}' : 'all';
    return [
      _filterLevel?.name ?? '',
      _filterSource ?? '',
      tags.join('|'),
      bookmarksSig,
      _searchQuery,
      _useRegexSearch ? 'regex' : 'plain',
      _showRenderLogs ? 'render-on' : 'render-off',
      _startTime?.millisecondsSinceEpoch.toString() ?? '',
      _endTime?.millisecondsSinceEpoch.toString() ?? '',
      expanded.join(','),
    ].join('::');
  }

  String _buildHighlightCacheSignature() {
    final enabledBuiltinTypes = _builtinRuleEnabled.entries
        .where((e) => e.value)
        .map((e) => e.key.name)
        .toList()
      ..sort();
    final enabledCustomRules = _customRules
        .where((r) => r.enabled)
        .map((r) => '${r.name}|${r.pattern}|${r.highlightColor?.toARGB32() ?? 0}')
        .join('||');
    return [
      enabledBuiltinTypes.join(','),
      _useRegexSearch ? 'regex' : 'plain',
      _searchQuery,
      enabledCustomRules,
    ].join('::');
  }

  void _ensureHighlightCache() {
    final signature = _buildHighlightCacheSignature();
    if (_highlightCacheSignature == signature) return;

    _highlightCacheSignature = signature;
    _highlightMatchCache.clear();

    final builtinRules = <LogCompiledHighlightRule>[];
    for (final rule in LogPalette.builtinRules(t)) {
      if (_builtinRuleEnabled[rule.type] != true) continue;
      try {
        builtinRules.add(LogCompiledHighlightRule(
          regex: RegExp(rule.pattern, caseSensitive: false),
          type: rule.type,
        ));
      } catch (_) {}
    }
    _compiledBuiltinHighlightRules = List.unmodifiable(builtinRules);

    final customRules = <LogCompiledHighlightRule>[];
    for (final rule in _customRules.where((r) => r.enabled)) {
      try {
        customRules.add(LogCompiledHighlightRule(
          regex: RegExp(rule.pattern, caseSensitive: false),
          overrideColor: rule.highlightColor,
          type: LogHighlightType.custom,
        ));
      } catch (_) {}
    }
    _compiledCustomHighlightRules = List.unmodifiable(customRules);

    _searchRegexError = null;
    if (_searchQuery.isEmpty) {
      _compiledSearchHighlightRegex = null;
      return;
    }

    if (_useRegexSearch) {
      try {
        _compiledSearchHighlightRegex =
            RegExp(_searchQuery, caseSensitive: false);
      } catch (e) {
        _searchRegexError = e is FormatException ? e.message : e.toString();
        _compiledSearchHighlightRegex =
            RegExp(RegExp.escape(_searchQuery), caseSensitive: false);
      }
    } else {
      _compiledSearchHighlightRegex =
          RegExp(RegExp.escape(_searchQuery), caseSensitive: false);
    }
  }

  /// 缓存已排序、去重且上限受控的高亮匹配列表（彻底根除 fixed-length list 变异崩溃）
  List<LogHighlightMatch> _resolveHighlightMatches(String message) {
    _ensureHighlightCache();
    final cached = _highlightMatchCache[message];
    if (cached != null) return cached;

    if (_highlightMatchCache.length >= 2048) {
      _highlightMatchCache.clear();
    }

    final rawMatches = <LogHighlightMatch>[];

    for (final rule in _compiledBuiltinHighlightRules) {
      for (final m in rule.regex.allMatches(message)) {
        if (m.start < m.end) {
          rawMatches.add(LogHighlightMatch(
            start: m.start,
            end: m.end,
            type: rule.type,
          ));
        }
      }
    }

    for (final rule in _compiledCustomHighlightRules) {
      for (final m in rule.regex.allMatches(message)) {
        if (m.start < m.end) {
          rawMatches.add(LogHighlightMatch(
            start: m.start,
            end: m.end,
            overrideColor: rule.overrideColor,
            type: rule.type,
          ));
        }
      }
    }

    final searchRegex = _compiledSearchHighlightRegex;
    if (searchRegex != null) {
      for (final m in searchRegex.allMatches(message)) {
        if (m.start < m.end) {
          rawMatches.add(LogHighlightMatch(
            start: m.start,
            end: m.end,
            isSearch: true,
          ));
        }
      }
    }

    if (rawMatches.isEmpty) {
      _highlightMatchCache[message] = const <LogHighlightMatch>[];
      return const <LogHighlightMatch>[];
    }

    // 搜索高亮优先，其次按起点升序
    rawMatches.sort((a, b) {
      if (a.start != b.start) return a.start.compareTo(b.start);
      if (a.isSearch && !b.isSearch) return -1;
      if (!a.isSearch && b.isSearch) return 1;
      return (b.end - b.start).compareTo(a.end - a.start);
    });

    final deduped = <LogHighlightMatch>[];
    var lastEnd = 0;
    for (final match in rawMatches) {
      if (deduped.length >= 60) break;
      if (match.start < lastEnd) continue;
      deduped.add(match);
      lastEnd = match.end;
    }

    final frozen = List<LogHighlightMatch>.unmodifiable(deduped);
    _highlightMatchCache[message] = frozen;
    return frozen;
  }

  _CurrentLogViewSnapshot _resolveCurrentLogSnapshot(AppLoggerService logger) {
    final filterSignature = _buildFilterSignature();
    final cached = _currentLogSnapshot;
    if (cached != null &&
        cached.version == logger.version &&
        cached.filterSignature == filterSignature) {
      return cached;
    }

    final totalBeforeSearch = _searchQuery.isEmpty
        ? logger.logs.where(_shouldShowLogEntry).length
        : _applyNonLevelFilters(logger.logs, includeSearch: false).length;
    final baseLogs = _applyNonLevelFilters(logger.logs);
    final levelFiltered = _filterLevel == null
        ? baseLogs
        : baseLogs.where((l) => l.level == _filterLevel).toList();
    final groupedLogs = _groupLogs(levelFiltered, logger.version);
    final stats = _calculateStats(baseLogs, groupedLogs);

    final snapshot = _CurrentLogViewSnapshot(
      version: logger.version,
      filterSignature: filterSignature,
      logs: levelFiltered,
      groupedLogs: groupedLogs,
      stats: stats,
      totalVisibleBeforeSearch: totalBeforeSearch,
    );
    _currentLogSnapshot = snapshot;
    return snapshot;
  }

  void _ensureFullLogLinesFuture(AppLoggerService logger) {
    if (_fullLogLinesFuture != null && _fullLogVersion == logger.version) {
      return;
    }
    _fullLogVersion = logger.version;
    _fullLogLinesFuture = logger.readFullLogLines();
  }

  void _scheduleFullLogRefresh(AppLoggerService logger) {
    if (_fullLogVersion == logger.version) return;
    _scheduledFullLogVersion = logger.version;
    _fullLogRefreshTimer?.cancel();
    _fullLogRefreshTimer = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      setState(() {
        _fullLogVersion = _scheduledFullLogVersion;
        _fullLogLinesFuture = logger.readFullLogLines();
        _lastFullLogSourceLines = null;
        _cachedFullLogSearchResult = const [];
      });
    });
  }

  void _refreshFullLogNow(AppLoggerService logger) {
    _fullLogRefreshTimer?.cancel();
    setState(() {
      _fullLogVersion = logger.version;
      _fullLogLinesFuture = logger.readFullLogLines();
      _lastFullLogSourceLines = null;
      _cachedFullLogSearchResult = const [];
    });
  }

  List<String> _applyFullLogSearch(List<String> lines) {
    if (identical(_lastFullLogSourceLines, lines) &&
        _lastFullLogSearchQuery == _searchQuery &&
        _lastFullLogRegexMode == _useRegexSearch &&
        _lastFullLogShowRenderLogs == _showRenderLogs) {
      return _cachedFullLogSearchResult;
    }

    var filteredLines =
        lines.where(_shouldShowFullLogLine).toList(growable: false);
    if (_searchQuery.isNotEmpty) {
      if (_useRegexSearch) {
        try {
          final regex = RegExp(_searchQuery, caseSensitive: false);
          filteredLines =
              filteredLines.where(regex.hasMatch).toList(growable: false);
        } catch (_) {
          final q = _searchQuery.toLowerCase();
          filteredLines = filteredLines
              .where((line) => line.toLowerCase().contains(q))
              .toList(growable: false);
        }
      } else {
        final q = _searchQuery.toLowerCase();
        filteredLines = filteredLines
            .where((line) => line.toLowerCase().contains(q))
            .toList(growable: false);
      }
    }

    _lastFullLogSourceLines = lines;
    _lastFullLogSearchQuery = _searchQuery;
    _lastFullLogRegexMode = _useRegexSearch;
    _lastFullLogShowRenderLogs = _showRenderLogs;
    _cachedFullLogSearchResult = filteredLines;
    return filteredLines;
  }

  _ParsedFullLogLine? _tryParseFullLogLine(String line) {
    final match = _fullLogLineRegex.firstMatch(line);
    if (match == null) return null;
    final timestamp = DateTime.tryParse(match.group(1)!);
    if (timestamp == null) return null;

    final levelText = match.group(2)!.toUpperCase();
    final level = switch (levelText) {
      'DEBUG' => LogLevel.debug,
      'WARNING' || 'WARN' => LogLevel.warning,
      'ERROR' => LogLevel.error,
      _ => LogLevel.info,
    };

    return _ParsedFullLogLine(
      log: LogEntry(
        timestamp: timestamp,
        level: level,
        source: match.group(3) ?? 'Unknown',
        message: match.group(4) ?? '',
      ),
      preciseTimeText: '${timestamp.hour.toString().padLeft(2, '0')}:'
          '${timestamp.minute.toString().padLeft(2, '0')}:'
          '${timestamp.second.toString().padLeft(2, '0')}.'
          '${timestamp.millisecond.toString().padLeft(3, '0')}',
    );
  }

  String? _buildTimeRangeLabel() {
    if (_startTime == null && _endTime == null) return null;
    if (_startTime != null && _endTime == null) {
      final diff = DateTime.now().difference(_startTime!);
      if (diff.inMinutes <= 60) {
        return t.logTimeRangeRecentMinutes(diff.inMinutes.clamp(1, 60));
      }
      if (diff.inHours <= 24) {
        return t.logTimeRangeRecentHours(diff.inHours.clamp(1, 24));
      }
    }
    return t.logTimeRangeLabel;
  }

  void _setActiveLogView(_LogViewMode mode) {
    if (_activeLogView == mode) return;
    setState(() {
      _activeLogView = mode;
      _pausedByScroll = false;
      _pausedBaselineLogCount = 0;
      _inspectTarget = null;
      if (mode == _LogViewMode.full) {
        _lastFullLogSourceLines = null;
        _cachedFullLogSearchResult = const [];
      } else {
        _fullLogRefreshTimer?.cancel();
        _fullLogRefreshTimer = null;
      }
    });
  }

  void _resetAllFilters() {
    _searchController.clear();
    setState(() {
      _filterLevel = null;
      _filterSource = null;
      _filterTags.clear();
      _bookmarksOnly = false;
      _startTime = null;
      _endTime = null;
      _searchQuery = '';
    });
  }

  void _copyTextWithFeedback(String text) {
    Clipboard.setData(ClipboardData(text: text));
    final s = LogConsoleStrings.of(context);
    NotificationManager.of(context)?.showSuccess(s.copiedToClipboard);
  }

  void _copyDisplayItem(LogDisplayItem item) {
    final buffer = StringBuffer();
    for (final log in item.logs) {
      buffer.writeln(log.format(fullTimestamp: true));
    }
    if (item.count > 1) {
      buffer.writeln(t.logContextRepeated(item.count));
    }
    _copyTextWithFeedback(buffer.toString().trimRight());
  }

  void _toggleBookmark(String id) {
    setState(() {
      if (_bookmarkedIds.contains(id)) {
        _bookmarkedIds.remove(id);
      } else {
        _bookmarkedIds.add(id);
      }
    });
  }

  void _toggleGroupExpanded(String id) {
    setState(() {
      if (_expandedGroupIds.contains(id)) {
        _expandedGroupIds.remove(id);
      } else {
        _expandedGroupIds.add(id);
      }
    });
  }

  Future<void> _openSourceFilter() async {
    final logger = context.read<AppLoggerService>();
    final sourceCounts = <String, int>{};
    for (final log in logger.logs) {
      if (!_shouldShowLogEntry(log)) continue;
      sourceCounts[log.source] = (sourceCounts[log.source] ?? 0) + 1;
    }

    final result = await showLogSourceFilterDialog(
      context: context,
      sourceCounts: sourceCounts,
      initialFilterSource: _filterSource,
      initialFilterTags: _filterTags,
    );
    if (result == null || !mounted) return;
    setState(() {
      _filterSource = result.filterSource;
      _filterTags = result.filterTags;
    });
  }

  Future<void> _openTimeRangeFilter() async {
    final result = await showLogTimeRangeDialog(
      context: context,
      initialStartTime: _startTime,
      initialEndTime: _endTime,
    );
    if (result == null || !mounted) return;
    setState(() {
      _startTime = result.startTime;
      _endTime = result.endTime;
    });
  }

  void _openRegexRules() {
    showLogRegexRulesDialog(
      context: context,
      builtinRuleEnabled: _builtinRuleEnabled,
      customRules: _customRules,
      onToggleBuiltinRule: (type, enabled) {
        setState(() => _builtinRuleEnabled[type] = enabled);
        _saveBuiltinRuleStates();
      },
      onToggleCustomRule: (index, enabled) {
        setState(() {
          _customRules[index] = _customRules[index].copyWith(enabled: enabled);
        });
        _saveRegexRules();
      },
      onDeleteCustomRule: (index) {
        setState(() => _customRules.removeAt(index));
        _saveRegexRules();
      },
      onAddCustomRule: (rule) {
        setState(() => _customRules.add(rule));
        _saveRegexRules();
      },
    );
  }

  void _openArchiveDialog(bool showFullLogView) {
    showLogArchiveDialog(
      context: context,
      showFullLogView: showFullLogView,
      bookmarkCount: _bookmarkedIds.length,
      onExportAll: () => LogExportHelper.exportLogEntries(
        context,
        context.read<AppLoggerService>().logs,
        fileStem: 'log_export',
        includeSummaryHeader: false,
      ),
      onExportFiltered: () => LogExportHelper.exportLogEntries(
        context,
        _applyActiveFilters(context.read<AppLoggerService>().logs),
        fileStem: 'log_filtered',
      ),
      onExportFull: _exportFullLog,
      onExportBookmarked: _exportBookmarkedLogs,
    );
  }

  Future<void> _exportCurrentViewLogs() async {
    if (_activeLogView == _LogViewMode.full) {
      await _exportFullLog();
      return;
    }
    await LogExportHelper.exportLogEntries(
      context,
      _applyActiveFilters(context.read<AppLoggerService>().logs),
      fileStem: 'log_filtered',
    );
  }

  Future<void> _exportFullLog() async {
    final logger = context.read<AppLoggerService>();
    final fullLogLines = await logger.readFullLogLines();
    if (!mounted) return;
    await LogExportHelper.exportTextLines(
      context,
      _applyFullLogSearch(fullLogLines),
      fileStem: 'log_full',
    );
  }

  Future<void> _exportBookmarkedLogs() async {
    final logger = context.read<AppLoggerService>();
    final bookmarked = logger.logs
        .where((l) => _bookmarkedIds.contains(_entryBookmarkId(l)))
        .toList();
    await LogExportHelper.exportLogEntries(
      context,
      bookmarked,
      fileStem: 'log_bookmarked',
    );
  }

  Future<void> _confirmAndClearLogs() async {
    final confirmed = await showLogClearConfirmDialog(context);
    if (!confirmed || !mounted) return;
    context.read<AppLoggerService>().clear();
    setState(() {
      _bookmarkedIds.clear();
      _expandedGroupIds.clear();
      _inspectTarget = null;
      _pausedByScroll = false;
      _pausedBaselineLogCount = 0;
    });
  }

  void _searchByFailureReason(String reasonKey, String localizedLabel) {
    final keyword = reasonKey.contains(':')
        ? reasonKey.split(':').last
        : switch (reasonKey) {
            'timeout' => 'timeout|超时',
            'connection' => 'connection|reset|refused|连接',
            'dns' => 'dns|host lookup|解析',
            'ssl' => 'ssl|certificate|handshake|证书',
            'checksum' => 'checksum|corrupt|mismatch|校验',
            'disk' => 'disk|space|permission|access denied|磁盘|权限',
            'range' => 'range|416',
            _ => localizedLabel,
          };

    final useRegex = keyword.contains('|');
    _searchController.text = keyword;
    setState(() {
      _filterLevel = LogLevel.error;
      _useRegexSearch = useRegex;
      _searchQuery = keyword;
    });
  }

  @override
  Widget build(BuildContext context) {
    final showFullLogView =
        context.select<DeveloperModeService, bool>((s) => s.showFullLogView);
    final activeLogView =
        showFullLogView ? _activeLogView : _LogViewMode.current;

    if (!showFullLogView && _activeLogView != _LogViewMode.current) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _fullLogRefreshTimer?.cancel();
          _fullLogRefreshTimer = null;
          _activeLogView = _LogViewMode.current;
        });
      });
    }

    final isCurrentView = activeLogView == _LogViewMode.current;
    final palette = LogPalette.of(context);
    final s = LogConsoleStrings.of(context);
    _ensureHighlightCache();

    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _FocusSearchIntent(),
        SingleActivator(LogicalKeyboardKey.escape): _EscapeInspectorIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _FocusSearchIntent: CallbackAction<_FocusSearchIntent>(
            onInvoke: (_) {
              _searchFocusNode.requestFocus();
              _searchController.selection = TextSelection(
                baseOffset: 0,
                extentOffset: _searchController.text.length,
              );
              return null;
            },
          ),
          _EscapeInspectorIntent: CallbackAction<_EscapeInspectorIntent>(
            onInvoke: (_) {
              if (_inspectTarget != null) {
                setState(() => _inspectTarget = null);
              } else if (_searchFocusNode.hasFocus) {
                _searchFocusNode.unfocus();
              }
              return null;
            },
          ),
        },
        child: Focus(
          focusNode: _pageFocusNode,
          autofocus: true,
          child: ScaffoldPage(
            header: _buildPageHeader(
              palette: palette,
              s: s,
              showFullLogView: showFullLogView,
              activeLogView: activeLogView,
              isCurrentView: isCurrentView,
            ),
            content: Consumer<AppLoggerService>(
              builder: (context, logger, _) {
                final currentSnapshot =
                    isCurrentView ? _resolveCurrentLogSnapshot(logger) : null;

                if (!isCurrentView) {
                  if (_fullLogLinesFuture == null) {
                    _ensureFullLogLinesFuture(logger);
                  } else {
                    _scheduleFullLogRefresh(logger);
                  }
                }

                // 仅在日志版本变化且处于实时跟随时才自动滚动到底部
                if (_isLiveFollowing && _lastScrolledVersion != logger.version) {
                  _lastScrolledVersion = logger.version;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted) return;
                    _scrollToBottom(
                      isCurrentView
                          ? _scrollController
                          : _fullLogScrollController,
                    );
                  });
                }

                final pendingNewLogs = _pausedByScroll
                    ? (logger.logCount - _pausedBaselineLogCount).clamp(0, 9999)
                    : 0;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LogControlToolbar(
                      showFullLogView: showFullLogView,
                      isCurrentView: isCurrentView,
                      onSelectCurrentView: () =>
                          _setActiveLogView(_LogViewMode.current),
                      onSelectFullView: () =>
                          _setActiveLogView(_LogViewMode.full),
                      showStats: _showStats,
                      stats: currentSnapshot?.stats,
                      visibleCount: currentSnapshot?.logs.length ?? 0,
                      totalUnfilteredCount:
                          currentSnapshot?.totalVisibleBeforeSearch ??
                              logger.logCount,
                      filterLevel: _filterLevel,
                      onLevelChanged: (lvl) =>
                          setState(() => _filterLevel = lvl),
                      filterSource: _filterSource,
                      filterTags: _filterTags,
                      onOpenSourceFilter: _openSourceFilter,
                      onClearSourceFilter: () => setState(() {
                        _filterSource = null;
                        _filterTags.clear();
                      }),
                      startTime: _startTime,
                      endTime: _endTime,
                      timeRangeLabel: _buildTimeRangeLabel(),
                      onOpenTimeRange: _openTimeRangeFilter,
                      onClearTimeRange: () => setState(() {
                        _startTime = null;
                        _endTime = null;
                      }),
                      bookmarksOnly: _bookmarksOnly,
                      bookmarkCount: _bookmarkedIds.length,
                      onToggleBookmarksOnly: () =>
                          setState(() => _bookmarksOnly = !_bookmarksOnly),
                      showRenderLogs: _showRenderLogs,
                      onToggleRenderLogs: () =>
                          _setRenderLogVisibility(!_showRenderLogs),
                      searchController: _searchController,
                      searchFocusNode: _searchFocusNode,
                      searchQuery: _searchQuery,
                      useRegexSearch: _useRegexSearch,
                      regexError: _searchRegexError,
                      onSearchChanged: (value) =>
                          setState(() => _searchQuery = value),
                      onClearSearch: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                      onToggleRegex: () =>
                          setState(() => _useRegexSearch = !_useRegexSearch),
                      density: _density,
                      onToggleDensity: () => setState(() {
                        _density = _density == LogDisplayDensity.compact
                            ? LogDisplayDensity.comfortable
                            : LogDisplayDensity.compact;
                      }),
                      wrapLines: _wrapLines,
                      onToggleWrapLines: () =>
                          setState(() => _wrapLines = !_wrapLines),
                      isLiveFollowing: _isLiveFollowing,
                      onToggleLiveFollow: _toggleLiveFollow,
                      onResetAllFilters: _resetAllFilters,
                    ),

                    // 独立监听下载失败统计，不受“隐藏统计数字”影响，也不被普通日志高频刷新牵连
                    if (isCurrentView && _showFailureStats)
                      Consumer<DownloadFailureStatsService>(
                        builder: (context, failureStats, _) => LogFailureBanner(
                          stats: failureStats,
                          isExpanded: _isFailureStatsExpanded,
                          onToggleExpanded: () => setState(
                            () => _isFailureStatsExpanded =
                                !_isFailureStatsExpanded,
                          ),
                          onSelectReason: _searchByFailureReason,
                          onCopyError: _copyTextWithFeedback,
                        ),
                      ),

                    // 主工作区：日志流容器 + 自适应详情检查器分栏
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final isWide = constraints.maxWidth >= 960;
                            final consolePane = _buildConsoleSurface(
                              palette: palette,
                              s: s,
                              logger: logger,
                              isCurrentView: isCurrentView,
                              snapshot: currentSnapshot,
                              pendingNewLogs: pendingNewLogs,
                            );

                            if (_inspectTarget == null) {
                              return consolePane;
                            }

                            final detailPanel = LogDetailPanel(
                              target: _inspectTarget!,
                              isSideDocked: isWide,
                              isBookmarked:
                                  _bookmarkedIds.contains(_inspectTarget!.id),
                              resolveMatches: _resolveHighlightMatches,
                              onClose: () =>
                                  setState(() => _inspectTarget = null),
                              onCopyText: _copyTextWithFeedback,
                              onToggleBookmark: _inspectTarget!.item != null
                                  ? () => _toggleBookmark(_inspectTarget!.id)
                                  : null,
                              onFilterSource: isCurrentView
                                  ? (source) => setState(() {
                                        _filterTags.clear();
                                        _filterSource = source;
                                      })
                                  : null,
                              onFilterLevel: isCurrentView
                                  ? (level) =>
                                      setState(() => _filterLevel = level)
                                  : null,
                            );

                            if (isWide) {
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(child: consolePane),
                                  const SizedBox(width: 10),
                                  detailPanel,
                                ],
                              );
                            }

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(child: consolePane),
                                const SizedBox(height: 10),
                                detailPanel,
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPageHeader({
    required LogPalette palette,
    required LogConsoleStrings s,
    required bool showFullLogView,
    required _LogViewMode activeLogView,
    required bool isCurrentView,
  }) {
    return PageHeader(
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  AppTheme.accentPrimary.withValues(alpha: 0.22),
                  AppTheme.accentPrimary.withValues(alpha: 0.08),
                ],
              ),
              borderRadius: BorderRadius.circular(AppTheme.radiusLg),
              border: Border.all(
                color: AppTheme.accentPrimary.withValues(alpha: 0.30),
              ),
            ),
            child: Icon(
              FluentIcons.text_document,
              size: 17,
              color: palette.accentForeground,
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              t.logPageTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      commandBar: CommandBar(
        key: ValueKey(activeLogView),
        mainAxisAlignment: MainAxisAlignment.end,
        primaryItems: [
          SafeCommandBarButton(
            icon: Icon(FluentIcons.code),
            label: Text(t.logRegexRulesButton),
            onPressed: _openRegexRules,
          ),
          SafeCommandBarButton(
            icon: Icon(FluentIcons.save),
            label: Text(t.logExportLogsButton),
            onPressed: _exportCurrentViewLogs,
          ),
          SafeCommandBarButton(
            icon: Icon(FluentIcons.clear),
            label: Text(t.logClearButton),
            onPressed: _confirmAndClearLogs,
          ),
        ],
        secondaryItems: [
          SafeCommandBarButton(
            icon: Icon(
              _autoScroll ? FluentIcons.chevron_down : FluentIcons.pause,
            ),
            label: Text(_autoScroll ? t.logAutoScrollOn : t.logAutoScrollOff),
            onPressed: _toggleLiveFollow,
          ),
          if (isCurrentView) ...[
            SafeCommandBarButton(
              icon: Icon(_showStats ? FluentIcons.chart : FluentIcons.hide3),
              label: Text(_showStats ? t.logStatsShow : t.logStatsHide),
              onPressed: () {
                setState(() => _showStats = !_showStats);
                context.read<ClientConfigService>().setLogShowStats(_showStats);
              },
            ),
            SafeCommandBarButton(
              icon: Icon(
                _showFailureStats ? FluentIcons.warning : FluentIcons.hide3,
              ),
              label: Text(
                _showFailureStats
                    ? t.logFailureStatsShow
                    : t.logFailureStatsHide,
              ),
              onPressed: () {
                setState(() => _showFailureStats = !_showFailureStats);
                context
                    .read<ClientConfigService>()
                    .setLogShowFailureStats(_showFailureStats);
              },
            ),
          ],
          SafeCommandBarButton(
            icon: Icon(_showRenderLogs ? FluentIcons.code : FluentIcons.hide3),
            label: Text(
              _showRenderLogs ? s.renderLogsShow : s.renderLogsHide,
            ),
            onPressed: () => _setRenderLogVisibility(!_showRenderLogs),
          ),
          const CommandBarSeparator(),
          SafeCommandBarButton(
            icon: Icon(FluentIcons.folder_open),
            label: Text(t.logExportDiagnosticsButton),
            onPressed: () => LogExportHelper.exportDiagnostics(context),
          ),
          SafeCommandBarButton(
            icon: Icon(FluentIcons.archive),
            label: Text(t.logArchiveButton),
            onPressed: () => _openArchiveDialog(showFullLogView),
          ),
        ],
      ),
    );
  }

  Widget _buildConsoleSurface({
    required LogPalette palette,
    required LogConsoleStrings s,
    required AppLoggerService logger,
    required bool isCurrentView,
    required _CurrentLogViewSnapshot? snapshot,
    required int pendingNewLogs,
  }) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.consoleBackground,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(color: palette.consoleSurfaceBorder),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: isCurrentView
                ? _buildCurrentLogList(
                    palette: palette,
                    s: s,
                    snapshot: snapshot!,
                    totalInLogger: logger.logCount,
                  )
                : _buildFullLogPane(
                    palette: palette,
                    s: s,
                    logger: logger,
                  ),
          ),

          // 向上滚动查看历史日志时浮现的“回到底部”胶囊按钮
          Positioned(
            right: 16,
            bottom: 14,
            child: IgnorePointer(
              ignoring: !_pausedByScroll,
              child: AnimatedSlide(
                duration: AppTheme.motionFast,
                curve: AppTheme.motionStandard,
                offset: _pausedByScroll ? Offset.zero : const Offset(0, 0.35),
                child: AnimatedOpacity(
                  duration: AppTheme.motionFast,
                  opacity: _pausedByScroll ? 1.0 : 0.0,
                  child: FluentInteractiveSurface(
                    onPressed: _toggleLiveFollow,
                    borderRadius: BorderRadius.circular(AppTheme.radiusRound),
                    colors: FluentInteractionColors(
                      rest: AppTheme.accentPrimary,
                      hovered: AppTheme.accentPrimary.withValues(alpha: 0.9),
                      pressed: AppTheme.accentPrimary.withValues(alpha: 0.78),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    pressedScale: 0.97,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          FluentIcons.chevron_down_20,
                          size: 13,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          pendingNewLogs > 0
                              ? s.jumpToLatestWithCount(pendingNewLogs)
                              : s.jumpToLatest,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCurrentLogList({
    required LogPalette palette,
    required LogConsoleStrings s,
    required _CurrentLogViewSnapshot snapshot,
    required int totalInLogger,
  }) {
    if (snapshot.logs.isEmpty) {
      final hasFilters = totalInLogger > 0;
      return _buildEmptyState(
        palette: palette,
        icon: hasFilters ? FluentIcons.filter : FluentIcons.document,
        title: hasFilters ? s.noMatchingLogsTitle : t.logEmptyTitle,
        subtitle: hasFilters ? s.noMatchingLogsSubtitle : t.logEmptySubtitle,
        actionLabel: hasFilters ? s.resetAllFilters : null,
        onAction: hasFilters ? _resetAllFilters : null,
      );
    }

    final items = snapshot.groupedLogs;
    return ScrollEdgeFade(
      topExtent: 16,
      bottomExtent: 16,
      child: SmoothListView.builder(
        config: SmoothScrollConfig.fast,
        controller: _scrollController,
        cacheExtent: 640,
        padding: EdgeInsets.zero,
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          final id = item.id;
          return LogRowTile(
            key: ValueKey(id),
            item: item,
            isSelected: _inspectTarget?.id == id,
            isBookmarked: _bookmarkedIds.contains(id),
            density: _density,
            wrapLines: _wrapLines,
            resolveMatches: _resolveHighlightMatches,
            stripPrefix: _stripLogPrefix,
            onInspect: () {
              if (!_searchFocusNode.hasFocus) {
                _pageFocusNode.requestFocus();
              }
              setState(() {
                if (_inspectTarget?.id == id) {
                  _inspectTarget = null;
                } else {
                  _inspectTarget = LogInspectTarget.current(
                    id: id,
                    item: item,
                    cleanedMessage: item.logs
                        .map((e) => _stripLogPrefix(e.message))
                        .join('\n'),
                  );
                }
              });
            },
            onCopyItem: () => _copyDisplayItem(item),
            onCopyEntry: (entry) =>
                _copyTextWithFeedback(entry.format(fullTimestamp: true)),
            onToggleBookmark: () => _toggleBookmark(id),
            onToggleExpand: () => _toggleGroupExpanded(id),
            onFilterLevel: (level) => setState(() => _filterLevel = level),
            onFilterSource: (source) => setState(() {
              _filterTags.clear();
              _filterSource = source;
            }),
          );
        },
      ),
    );
  }

  Widget _buildFullLogPane({
    required LogPalette palette,
    required LogConsoleStrings s,
    required AppLoggerService logger,
  }) {
    return FutureBuilder<List<String>>(
      future: _fullLogLinesFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: ProgressRing());
        }

        if (snapshot.hasError) {
          return _buildEmptyState(
            palette: palette,
            icon: FluentIcons.text_document,
            title: t.logEmptyTitle,
            subtitle: snapshot.error.toString(),
          );
        }

        final allLines = snapshot.data ?? const <String>[];
        final visibleLines = _applyFullLogSearch(allLines);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // FULL LOG 顶部轻量状态与文件操作条
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: palette.toolbarBackground,
                border: Border(
                  bottom: BorderSide(color: palette.rowDivider),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    FluentIcons.text_document,
                    size: 13,
                    color: palette.accentForeground,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    s.fullLogLineCount(visibleLines.length, allLines.length),
                    style: LogPalette.monoStyle(
                      fontSize: 11,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const Spacer(),
                  FluentSubtleButton(
                    icon: FluentIcons.copy,
                    label: s.copyLogPath,
                    iconSize: 12,
                    onPressed: () async {
                      final file = await logger.getFullLogFile();
                      if (!mounted) return;
                      _copyTextWithFeedback(file.path);
                    },
                  ),
                  const SizedBox(width: 4),
                  FluentSubtleButton(
                    icon: FluentIcons.folder_open,
                    label: s.openLogFolder,
                    iconSize: 12,
                    onPressed: () => LogExportHelper.openLogDirectory(logger),
                  ),
                  const SizedBox(width: 4),
                  FluentIconButton(
                    icon: FluentIcons.refresh,
                    onPressed: () => _refreshFullLogNow(logger),
                    size: 28,
                    iconSize: 13,
                    tooltip: s.refreshFullLog,
                  ),
                ],
              ),
            ),

            Expanded(
              child: visibleLines.isEmpty
                  ? _buildEmptyState(
                      palette: palette,
                      icon: FluentIcons.text_document,
                      title: _searchQuery.isNotEmpty
                          ? s.noMatchingLogsTitle
                          : t.logEmptyTitle,
                      subtitle: _searchQuery.isNotEmpty
                          ? s.noMatchingLogsSubtitle
                          : t.logEmptySubtitle,
                      actionLabel:
                          _searchQuery.isNotEmpty ? s.resetAllFilters : null,
                      onAction:
                          _searchQuery.isNotEmpty ? _resetAllFilters : null,
                    )
                  : ScrollEdgeFade(
                      topExtent: 16,
                      bottomExtent: 16,
                      child: SmoothListView.builder(
                        config: SmoothScrollConfig.fast,
                        controller: _fullLogScrollController,
                        cacheExtent: 640,
                        padding: EdgeInsets.zero,
                        itemCount: visibleLines.length,
                        itemBuilder: (context, index) {
                          final line = visibleLines[index];
                          final lineNumber = index + 1;
                          final parsed = _tryParseFullLogLine(line);
                          final lineId = 'full_${lineNumber}_${line.hashCode}';

                          return FullLogRowTile(
                            key: ValueKey(lineId),
                            lineNumber: lineNumber,
                            rawLine: line,
                            parsedEntry: parsed?.log,
                            preciseTimeText: parsed?.preciseTimeText,
                            isSelected: _inspectTarget?.id == lineId,
                            density: _density,
                            wrapLines: _wrapLines,
                            resolveMatches: _resolveHighlightMatches,
                            onCopy: () => _copyTextWithFeedback(line),
                            onInspect: () {
                              if (!_searchFocusNode.hasFocus) {
                                _pageFocusNode.requestFocus();
                              }
                              setState(() {
                                if (_inspectTarget?.id == lineId) {
                                  _inspectTarget = null;
                                } else {
                                  _inspectTarget = LogInspectTarget.fullLine(
                                    id: lineId,
                                    lineNumber: lineNumber,
                                    rawLine: line,
                                    parsedFullEntry: parsed?.log,
                                    preciseTimeText: parsed?.preciseTimeText,
                                  );
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildEmptyState({
    required LogPalette palette,
    required IconData icon,
    required String title,
    required String subtitle,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: AppTheme.bgLayer2.withValues(
                  alpha: palette.isDark ? 0.55 : 0.75,
                ),
                borderRadius: BorderRadius.circular(AppTheme.radiusXl),
                border: Border.all(color: palette.consoleSurfaceBorder),
              ),
              child: Icon(icon, size: 24, color: AppTheme.textTertiary),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                color: AppTheme.textTertiary,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 14),
              FilledButton(
                onPressed: onAction,
                child: Text(actionLabel),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
