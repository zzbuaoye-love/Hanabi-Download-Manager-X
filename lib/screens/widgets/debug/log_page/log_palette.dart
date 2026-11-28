import 'package:fluent_ui/fluent_ui.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../services/app_logger_service.dart';
import '../../../../theme/app_theme.dart';

/// 日志密度模式
enum LogDisplayDensity {
  compact,
  comfortable,
}

/// 高亮类型枚举
enum LogHighlightType {
  url,
  path,
  ip,
  number,
  id,
  error,
  success,
  warning,
  httpMethod,
  httpStatus,
  time,
  step,
  pid,
  keyValue,
  custom,
}

/// 内置高亮规则定义
class LogBuiltinHighlightRule {
  final String name;
  final String pattern;
  final LogHighlightType type;

  const LogBuiltinHighlightRule({
    required this.name,
    required this.pattern,
    required this.type,
  });
}

/// 已编译的高亮规则
class LogCompiledHighlightRule {
  final RegExp regex;
  final Color? overrideColor;
  final LogHighlightType type;

  const LogCompiledHighlightRule({
    required this.regex,
    required this.type,
    this.overrideColor,
  });
}

/// 单条高亮匹配片段
class LogHighlightMatch {
  final int start;
  final int end;
  final Color? overrideColor;
  final bool isSearch;
  final LogHighlightType? type;

  const LogHighlightMatch({
    required this.start,
    required this.end,
    this.overrideColor,
    this.isSearch = false,
    this.type,
  });
}

/// 明/暗自适应日志控制台调色板与排版工具
class LogPalette {
  final bool isDark;

  const LogPalette._({required this.isDark});

  factory LogPalette.of(BuildContext context) {
    return LogPalette._(isDark: AppTheme.isDarkContext(context));
  }

  /// Windows 现代等宽字体栈 + 等宽数字特性
  static const String monoFontFamily = 'Cascadia Mono';
  static const List<String> monoFontFallback = <String>[
    'Consolas',
    'JetBrains Mono',
    'Courier New',
    'monospace',
  ];

  static TextStyle monoStyle({
    required double fontSize,
    required Color color,
    FontWeight fontWeight = FontWeight.w400,
    double? height,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: monoFontFamily,
      fontFamilyFallback: monoFontFallback,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
  }

  // ---- 日志表面层（严格保留 AppTheme 内置透明度，绝不覆盖 surfaceCard/border 的 alpha） ----
  Color get consoleBackground => isDark
      ? const Color(0xFF141418).withValues(alpha: 0.62)
      : AppTheme.surfaceCard;

  Color get consoleSurfaceBorder => AppTheme.borderDefault;

  Color get toolbarBackground => AppTheme.surfaceCard;

  Color get controlTrackBackground => isDark
      ? const Color(0xFF000000).withValues(alpha: 0.24)
      : AppTheme.bgLayer2;

  Color get inputBackground => isDark
      ? const Color(0xFF000000).withValues(alpha: 0.22)
      : const Color(0xFFFFFFFF);

  Color get subtleChipBackground => AppTheme.subtleFillHover;

  Color get rowDivider => AppTheme.borderSubtle;

  Color get rowHover => AppTheme.subtleFillHover;

  Color get rowSelected => isDark
      ? AppTheme.accentPrimary.withValues(alpha: 0.18)
      : AppTheme.accentPrimary.withValues(alpha: 0.10);

  Color get inspectorBackground => isDark
      ? const Color(0xFF1D1D22).withValues(alpha: 0.94)
      : const Color(0xFFFBFCFE);

  Color get codeWellBackground => isDark
      ? const Color(0xFF0E1015).withValues(alpha: 0.82)
      : const Color(0xFFF3F6FA);

  Color get accentForeground =>
      isDark ? AppTheme.accentLight : AppTheme.accentPrimary;

  // ---- 日志级别语义色（针对浅/深色模式校准对比度） ----
  Color levelColor(LogLevel level) {
    switch (level) {
      case LogLevel.debug:
        return isDark ? const Color(0xFFC4A7FF) : const Color(0xFF7C3AED);
      case LogLevel.info:
        return isDark ? const Color(0xFF60CDFF) : const Color(0xFF0067C0);
      case LogLevel.warning:
        return isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309);
      case LogLevel.error:
        return isDark ? const Color(0xFFF87171) : const Color(0xFFC42B1C);
    }
  }

  Color levelBadgeBackground(LogLevel level) {
    final c = levelColor(level);
    return c.withValues(alpha: isDark ? 0.16 : 0.11);
  }

  Color levelRowTint(LogLevel level) {
    switch (level) {
      case LogLevel.error:
        return levelColor(level).withValues(alpha: isDark ? 0.075 : 0.055);
      case LogLevel.warning:
        return levelColor(level).withValues(alpha: isDark ? 0.05 : 0.04);
      case LogLevel.debug:
      case LogLevel.info:
        return Colors.transparent;
    }
  }

  Color get bookmarkColor =>
      isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);

  Color get bookmarkRowTint =>
      bookmarkColor.withValues(alpha: isDark ? 0.07 : 0.055);

  Color get liveDotColor =>
      isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);

  Color get pausedDotColor =>
      isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);

  // ---- 语法高亮色（明/暗模式均保证 AA 以上对比度） ----
  Color highlightColor(LogHighlightType type) {
    switch (type) {
      case LogHighlightType.url:
        return isDark ? const Color(0xFF60CDFF) : const Color(0xFF0369A1);
      case LogHighlightType.path:
        return isDark ? const Color(0xFFCE9178) : const Color(0xFF9A3412);
      case LogHighlightType.ip:
        return isDark ? const Color(0xFF4EC9B0) : const Color(0xFF0F766E);
      case LogHighlightType.number:
        return isDark ? const Color(0xFFB5CEA8) : const Color(0xFF15803D);
      case LogHighlightType.id:
        return isDark ? const Color(0xFFDCDCAA) : const Color(0xFFA16207);
      case LogHighlightType.error:
        return isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626);
      case LogHighlightType.success:
        return isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);
      case LogHighlightType.warning:
        return isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
      case LogHighlightType.httpMethod:
        return isDark ? const Color(0xFFC586C0) : const Color(0xFF9333EA);
      case LogHighlightType.httpStatus:
        return isDark ? const Color(0xFF4FC1FF) : const Color(0xFF0284C7);
      case LogHighlightType.time:
        return isDark ? const Color(0xFF9CDCFE) : const Color(0xFF1D4ED8);
      case LogHighlightType.step:
        return isDark ? const Color(0xFF67E8F9) : const Color(0xFF0E7490);
      case LogHighlightType.pid:
        return isDark ? const Color(0xFFC4B5FD) : const Color(0xFF6D28D9);
      case LogHighlightType.keyValue:
        return isDark ? const Color(0xFF93C5FD) : const Color(0xFF2563EB);
      case LogHighlightType.custom:
        return accentForeground;
    }
  }

  Color get searchMatchBackground =>
      isDark ? const Color(0xFFFACC15) : const Color(0xFFFDE047);

  Color get searchMatchForeground => const Color(0xFF111827);

  /// 为日志来源标签生成稳定的、低饱和度且可读性高的模块色
  Color sourceColor(String source) {
    final normalized = source.trim().toLowerCase();
    if (normalized.contains('neonsf')) {
      return isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
    }
    if (normalized.contains('nsfx') || normalized.contains('kernel')) {
      return isDark ? const Color(0xFF818CF8) : const Color(0xFF4F46E5);
    }
    if (normalized == 'app' || normalized == 'update') {
      return isDark ? const Color(0xFF34D399) : const Color(0xFF059669);
    }
    if (normalized.contains('render')) {
      return isDark ? const Color(0xFFF472B6) : const Color(0xFFBE185D);
    }
    if (normalized == 'console' || normalized == 'zone') {
      return isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);
    }

    final palette = isDark
        ? const <Color>[
            Color(0xFF60A5FA),
            Color(0xFF2DD4BF),
            Color(0xFFA78BFA),
            Color(0xFFF472B6),
            Color(0xFF34D399),
            Color(0xFFFB923C),
          ]
        : const <Color>[
            Color(0xFF2563EB),
            Color(0xFF0D9488),
            Color(0xFF7C3AED),
            Color(0xFFDB2777),
            Color(0xFF059669),
            Color(0xFFEA580C),
          ];
    var hash = 0;
    for (final code in normalized.codeUnits) {
      hash = (hash * 31 + code) & 0x7fffffff;
    }
    return palette[hash % palette.length];
  }

  /// 构建内置高亮规则列表（模式与旧版完全兼容）
  static List<LogBuiltinHighlightRule> builtinRules(AppLocalizations t) => [
        LogBuiltinHighlightRule(
          name: t.logRuleUrl,
          pattern: r'https?://[^\s<>"{}|\\^`\[\]]+',
          type: LogHighlightType.url,
        ),
        LogBuiltinHighlightRule(
          name: t.logRuleFilePath,
          pattern: r'[A-Za-z]:\\[^\s<>"{}|*?]+',
          type: LogHighlightType.path,
        ),
        LogBuiltinHighlightRule(
          name: t.logRuleIpAddress,
          pattern: r'\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}(:\d+)?\b',
          type: LogHighlightType.ip,
        ),
        LogBuiltinHighlightRule(
          name: t.logRuleNumber,
          pattern:
              r'\b\d+(\.\d+)?\s*(KB/s|MB/s|GB/s|B/s|KB|MB|GB|TB|B|%|ms|s|px|fps)\b',
          type: LogHighlightType.number,
        ),
        LogBuiltinHighlightRule(
          name: t.logRuleIdHash,
          pattern: r'\b[a-f0-9]{8,32}\b',
          type: LogHighlightType.id,
        ),
        LogBuiltinHighlightRule(
          name: t.logRuleError,
          pattern:
              r'\b(error|failed|failure|exception|timeout|refused|denied|crash|fatal|错误|失败|异常|超时|崩溃)\b',
          type: LogHighlightType.error,
        ),
        LogBuiltinHighlightRule(
          name: t.logRuleSuccess,
          pattern:
              r'\b(success|succeeded|completed|done|ready|connected|started|ok|成功|完成|就绪|已连接|已启动)\b',
          type: LogHighlightType.success,
        ),
        LogBuiltinHighlightRule(
          name: t.logRuleWarning,
          pattern: r'\b(warn|warning|retry|retrying|fallback|警告|重试|降级)\b',
          type: LogHighlightType.warning,
        ),
        LogBuiltinHighlightRule(
          name: t.logRuleHttpMethod,
          pattern: r'\b(GET|POST|PUT|DELETE|PATCH|HEAD|OPTIONS)\b',
          type: LogHighlightType.httpMethod,
        ),
        LogBuiltinHighlightRule(
          name: t.logRuleHttpStatus,
          pattern: r'\b(HTTP[/\s]?\d\.\d|[1-5]\d{2})\b',
          type: LogHighlightType.httpStatus,
        ),
        LogBuiltinHighlightRule(
          name: t.logRuleTime,
          pattern: r'\b\d{2}:\d{2}:\d{2}(\.\d{3})?\b',
          type: LogHighlightType.time,
        ),
        LogBuiltinHighlightRule(
          name: t.logRuleStep,
          pattern: r'\[\d+/\d+\]',
          type: LogHighlightType.step,
        ),
        LogBuiltinHighlightRule(
          name: t.logRulePid,
          pattern: r'\b(PID|pid)[:=\s]*\d+\b',
          type: LogHighlightType.pid,
        ),
        LogBuiltinHighlightRule(
          name: t.logRuleKeyValue,
          pattern: r'\b[a-zA-Z_][a-zA-Z0-9_]*=[^\s,;)]+',
          type: LogHighlightType.keyValue,
        ),
      ];

  /// 将日志消息与预计算的高亮匹配转为 `TextSpan` 列表
  /// 注意：排序和截断应在缓存阶段完成（避免对固定长度列表做就地修改）
  List<InlineSpan> buildHighlightedSpans({
    required String message,
    required List<LogHighlightMatch> matches,
    required double textAlpha,
    double fontSize = 12,
  }) {
    final baseColor = AppTheme.textPrimary.withValues(alpha: textAlpha);
    if (matches.isEmpty) {
      return <InlineSpan>[
        TextSpan(text: message, style: TextStyle(color: baseColor)),
      ];
    }

    final spans = <InlineSpan>[];
    var lastEnd = 0;

    for (final match in matches) {
      if (match.start < lastEnd || match.end > message.length) {
        continue;
      }

      if (match.start > lastEnd) {
        spans.add(TextSpan(
          text: message.substring(lastEnd, match.start),
          style: TextStyle(color: baseColor),
        ));
      }

      final resolvedColor = match.overrideColor ??
          (match.type != null
              ? highlightColor(match.type!)
              : accentForeground);

      final TextStyle highlightStyle;
      if (match.isSearch) {
        highlightStyle = TextStyle(
          color: searchMatchForeground,
          backgroundColor: searchMatchBackground,
          fontWeight: FontWeight.w700,
        );
      } else if (match.type == LogHighlightType.error ||
          match.type == LogHighlightType.success ||
          match.type == LogHighlightType.warning) {
        highlightStyle = TextStyle(
          color: resolvedColor,
          backgroundColor:
              resolvedColor.withValues(alpha: isDark ? 0.16 : 0.11),
          fontWeight: FontWeight.w600,
        );
      } else if (match.type == LogHighlightType.url) {
        highlightStyle = TextStyle(
          color: resolvedColor,
          decoration: TextDecoration.underline,
          decorationColor: resolvedColor.withValues(alpha: 0.45),
        );
      } else if (match.type == LogHighlightType.path) {
        highlightStyle = TextStyle(
          color: resolvedColor,
          fontStyle: FontStyle.italic,
        );
      } else if (match.type == LogHighlightType.step) {
        highlightStyle = monoStyle(
          fontSize: fontSize,
          color: resolvedColor,
          fontWeight: FontWeight.w700,
        ).copyWith(
          backgroundColor:
              resolvedColor.withValues(alpha: isDark ? 0.14 : 0.10),
        );
      } else if (match.type == LogHighlightType.keyValue ||
          match.type == LogHighlightType.ip ||
          match.type == LogHighlightType.pid ||
          match.type == LogHighlightType.id) {
        highlightStyle = monoStyle(
          fontSize: fontSize,
          color: resolvedColor,
        );
      } else {
        highlightStyle = TextStyle(color: resolvedColor);
      }

      spans.add(TextSpan(
        text: message.substring(match.start, match.end),
        style: highlightStyle,
      ));
      lastEnd = match.end;
    }

    if (lastEnd < message.length) {
      spans.add(TextSpan(
        text: message.substring(lastEnd),
        style: TextStyle(color: baseColor),
      ));
    }

    return spans;
  }
}

/// 针对新增控制台交互文案的双语文案助手（现有文案统一复用 AppLocalizations）
class LogConsoleStrings {
  final bool isZh;

  const LogConsoleStrings._(this.isZh);

  factory LogConsoleStrings.of(BuildContext context) {
    final locale = Localizations.maybeLocaleOf(context);
    final isZh = locale == null ||
        locale.languageCode.toLowerCase().startsWith('zh');
    return LogConsoleStrings._(isZh);
  }

  String get liveFollowing => isZh ? '实时跟随' : 'Live';
  String get pausedFollowing => isZh ? '已暂停跟随' : 'Paused';
  String get toggleAutoScrollTip => isZh
      ? '点击切换自动滚动（向上滚动时会自动暂停）'
      : 'Click to toggle auto-scroll (auto-pauses when scrolling up)';
  String get bookmarksOnly => isZh ? '仅书签' : 'Bookmarks';
  String get compactDensity => isZh ? '紧凑视图' : 'Compact';
  String get comfortableDensity => isZh ? '舒适视图' : 'Comfortable';
  String get wrapLinesOn => isZh ? '自动换行：开' : 'Wrap lines: On';
  String get wrapLinesOff => isZh ? '自动换行：关（单行速览）' : 'Wrap lines: Off (single line)';
  String get regexToggleTip => isZh ? '正则表达式搜索 (.*)' : 'Regular expression search (.*)';
  String invalidRegexTip(String error) =>
      isZh ? '正则表达式无效：$error' : 'Invalid regex: $error';
  String get invalidRegexBadge => isZh ? '正则错误' : 'Invalid';
  String get searchShortcutHint => isZh ? 'Ctrl+F' : 'Ctrl+F';
  String get renderLogsShow => isZh ? 'Render 日志: 显示' : 'Render logs: Show';
  String get renderLogsHide => isZh ? 'Render 日志: 隐藏' : 'Render logs: Hide';
  String get renderChipLabel => isZh ? '含 Render' : 'With Render';
  String get jumpToLatest => isZh ? '回到底部' : 'Jump to latest';
  String jumpToLatestWithCount(int count) =>
      isZh ? '回到底部 · +$count 条新日志' : 'Jump to latest · +$count new';
  String get inspectorTitle => isZh ? '日志详情' : 'Log Inspector';
  String get copyFormattedLine => isZh ? '复制整行' : 'Copy line';
  String get copyMessageOnly => isZh ? '仅复制消息' : 'Copy message';
  String get copiedToClipboard => isZh ? '已复制到剪贴板' : 'Copied to clipboard';
  String get extractedEntities => isZh ? '提取的链接与路径' : 'Detected URLs & Paths';
  String get occurrencesTitle => isZh ? '重复记录明细' : 'Repeated Occurrences';
  String get messageLabel => isZh ? '消息正文' : 'Message';
  String get timestampLabel => isZh ? '精确时间' : 'Timestamp';
  String get sourceLabel => isZh ? '来源模块' : 'Source';
  String get levelLabel => isZh ? '日志级别' : 'Level';
  String get inspectAction => isZh ? '查看详情' : 'Inspect';
  String get openLogFolder => isZh ? '打开日志目录' : 'Open folder';
  String get copyLogPath => isZh ? '复制路径' : 'Copy path';
  String get refreshFullLog => isZh ? '刷新' : 'Refresh';
  String fullLogLineCount(int visible, int total) => visible == total
      ? (isZh ? '共 $total 行' : '$total lines')
      : (isZh ? '匹配 $visible / $total 行' : '$visible / $total lines');
  String get noMatchingLogsTitle => isZh ? '没有匹配的日志' : 'No matching logs';
  String get noMatchingLogsSubtitle => isZh
      ? '尝试调整筛选条件、切换日志级别或清空搜索关键词'
      : 'Try adjusting active filters, switching level, or clearing search';
  String get resetAllFilters => isZh ? '重置筛选' : 'Reset filters';
  String get filterByFailureReasonTip =>
      isZh ? '点击按该失败原因检索日志' : 'Click to search logs for this failure reason';
  String get copyErrorDetail => isZh ? '复制错误详情' : 'Copy error';
  String get regexPreviewLabel => isZh ? '匹配预览' : 'Live preview';
  String get regexPreviewPlaceholder =>
      isZh ? '输入测试文本验证正则...' : 'Enter sample text to test regex...';
  String regexPreviewMatches(int count) =>
      isZh ? '命中 $count 处' : '$count match(es)';
  String get regexPreviewNoMatch => isZh ? '未命中' : 'No match';
  String get sourceSearchPlaceholder =>
      isZh ? '筛选来源标签...' : 'Filter source tags...';
  String get densityLabel => isZh ? '列表密度' : 'Density';
  String get quickInspectHint => isZh ? '点击任意日志行可查看完整详情' : 'Click any row to inspect details';
}
