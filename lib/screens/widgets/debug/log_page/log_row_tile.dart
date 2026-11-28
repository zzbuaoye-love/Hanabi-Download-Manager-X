import 'package:fluent_ui/fluent_ui.dart' hide FluentIcons;

import '../../../../l10n/app_localizations.dart';
import '../../../../services/app_logger_service.dart';
import '../../../../theme/app_theme.dart';
import '../../../../utils/fluent_icons.dart';
import '../../../../widgets/fluent_interactions.dart';
import '../log_page.dart' show LogDisplayItem;
import 'log_palette.dart';

typedef HighlightMatchesResolver = List<LogHighlightMatch> Function(
    String message);

/// 单条普通日志行（或重复日志组）组件。
///
/// 关键改进：
/// - 在 State 内托管并释放 [FlyoutController]，修复旧版每次 build 新建导致的泄漏；
/// - 左侧 3px 严重度色条通过 `Stack + Positioned(top: 0, bottom: 0)` 自动贴合任意行高；
/// - 静置态保持干净紧凑的控制台流式布局，悬停时在右上角平滑浮现快捷操作胶囊。
class LogRowTile extends StatefulWidget {
  const LogRowTile({
    super.key,
    required this.item,
    required this.isSelected,
    required this.isBookmarked,
    required this.density,
    required this.wrapLines,
    required this.resolveMatches,
    required this.stripPrefix,
    required this.onInspect,
    required this.onCopyItem,
    required this.onCopyEntry,
    required this.onToggleBookmark,
    required this.onToggleExpand,
    required this.onFilterLevel,
    required this.onFilterSource,
  });

  final LogDisplayItem item;
  final bool isSelected;
  final bool isBookmarked;
  final LogDisplayDensity density;
  final bool wrapLines;
  final HighlightMatchesResolver resolveMatches;
  final String Function(String message) stripPrefix;
  final VoidCallback onInspect;
  final VoidCallback onCopyItem;
  final ValueChanged<LogEntry> onCopyEntry;
  final VoidCallback onToggleBookmark;
  final VoidCallback onToggleExpand;
  final ValueChanged<LogLevel> onFilterLevel;
  final ValueChanged<String> onFilterSource;

  @override
  State<LogRowTile> createState() => _LogRowTileState();
}

class _LogRowTileState extends State<LogRowTile> {
  final FlyoutController _flyoutController = FlyoutController();
  bool _isHovered = false;

  @override
  void dispose() {
    _flyoutController.dispose();
    super.dispose();
  }

  String _shortLevel(LogLevel level) {
    switch (level) {
      case LogLevel.debug:
        return 'DBG';
      case LogLevel.info:
        return 'INF';
      case LogLevel.warning:
        return 'WRN';
      case LogLevel.error:
        return 'ERR';
    }
  }

  void _showContextMenu(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final s = LogConsoleStrings.of(context);
    final primaryLog = widget.item.primaryLog;

    _flyoutController.showFlyout(
      autoModeConfiguration: FlyoutAutoConfiguration(
        preferredMode: FlyoutPlacementMode.bottomLeft,
      ),
      builder: (ctx) => MenuFlyout(
        items: [
          MenuFlyoutItem(
            leading: Icon(FluentIcons.preview, size: 14),
            text: Text(s.inspectAction),
            onPressed: () {
              Flyout.of(ctx).close();
              widget.onInspect();
            },
          ),
          MenuFlyoutItem(
            leading: Icon(FluentIcons.copy, size: 14),
            text: Text(t.logContextCopy),
            onPressed: () {
              Flyout.of(ctx).close();
              widget.onCopyItem();
            },
          ),
          MenuFlyoutItem(
            leading: Icon(
              widget.isBookmarked
                  ? FluentIcons.single_bookmark_solid
                  : FluentIcons.single_bookmark,
              size: 14,
              color: widget.isBookmarked
                  ? LogPalette.of(context).bookmarkColor
                  : null,
            ),
            text: Text(
              widget.isBookmarked
                  ? t.logContextRemoveBookmark
                  : t.logContextAddBookmark,
            ),
            onPressed: () {
              Flyout.of(ctx).close();
              widget.onToggleBookmark();
            },
          ),
          const MenuFlyoutSeparator(),
          MenuFlyoutItem(
            leading: Icon(FluentIcons.filter, size: 14),
            text: Text(t.logContextFilterLevel(primaryLog.levelString)),
            onPressed: () {
              Flyout.of(ctx).close();
              widget.onFilterLevel(primaryLog.level);
            },
          ),
          MenuFlyoutItem(
            leading: Icon(FluentIcons.source, size: 14),
            text: Text(t.logContextFilterSource(primaryLog.source)),
            onPressed: () {
              Flyout.of(ctx).close();
              widget.onFilterSource(primaryLog.source);
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final palette = LogPalette.of(context);
    final s = LogConsoleStrings.of(context);
    final isCompact = widget.density == LogDisplayDensity.compact;

    final primaryLog = widget.item.primaryLog;
    final levelColor = palette.levelColor(primaryLog.level);
    final sourceColor = palette.sourceColor(primaryLog.source);
    final hasRepeats =
        widget.item.count > 1 && widget.item.repeatedLogs != null;

    final Color backgroundColor;
    if (widget.isSelected) {
      backgroundColor = palette.rowSelected;
    } else if (_isHovered) {
      backgroundColor = palette.rowHover;
    } else if (widget.isBookmarked) {
      backgroundColor = palette.bookmarkRowTint;
    } else {
      backgroundColor = palette.levelRowTint(primaryLog.level);
    }

    final verticalPad = isCompact ? 5.0 : 8.5;
    final fontSize = isCompact ? 11.5 : 12.2;
    final railColor = widget.isSelected
        ? AppTheme.accentPrimary
        : widget.isBookmarked
            ? palette.bookmarkColor
            : levelColor.withValues(
                alpha: primaryLog.level == LogLevel.error ||
                        primaryLog.level == LogLevel.warning
                    ? 0.92
                    : 0.55,
              );

    return RepaintBoundary(
      child: FlyoutTarget(
        controller: _flyoutController,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _isHovered = true),
          onExit: (_) => setState(() => _isHovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onInspect,
            onSecondaryTap: () => _showContextMenu(context),
            child: AnimatedContainer(
              duration: AppTheme.motionFast,
              curve: AppTheme.motionStandard,
              decoration: BoxDecoration(
                color: backgroundColor,
                border: Border(
                  bottom: BorderSide(color: palette.rowDivider, width: 0.75),
                ),
              ),
              child: Stack(
                children: [
                  // 左侧全高状态色条
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: widget.isSelected ? 3.5 : 3.0,
                    child: ColoredBox(color: railColor),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      verticalPad,
                      12,
                      verticalPad,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 书签小图标
                            if (widget.isBookmarked)
                              Padding(
                                padding:
                                    const EdgeInsets.only(right: 6, top: 2),
                                child: Icon(
                                  FluentIcons.single_bookmark_solid,
                                  size: 11.5,
                                  color: palette.bookmarkColor,
                                ),
                              ),

                            // 等宽时间戳
                            Padding(
                              padding: const EdgeInsets.only(top: 1.5),
                              child: SizedBox(
                                width: 58,
                                child: Text(
                                  primaryLog.formattedTime,
                                  style: LogPalette.monoStyle(
                                    fontSize: isCompact ? 10.5 : 11,
                                    color: AppTheme.textTertiary,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),

                            // 固定宽度级别徽标
                            Container(
                              width: isCompact ? 38 : 50,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 1.5,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: palette
                                    .levelBadgeBackground(primaryLog.level),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Text(
                                isCompact
                                    ? _shortLevel(primaryLog.level)
                                    : primaryLog.levelString,
                                style: LogPalette.monoStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: levelColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),

                            // 可点击来源模块胶囊
                            Tooltip(
                              message:
                                  t.logContextFilterSource(primaryLog.source),
                              child: GestureDetector(
                                onTap: () =>
                                    widget.onFilterSource(primaryLog.source),
                                child: Container(
                                  constraints:
                                      const BoxConstraints(maxWidth: 112),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: sourceColor.withValues(
                                      alpha: palette.isDark ? 0.14 : 0.10,
                                    ),
                                    borderRadius: BorderRadius.circular(3),
                                    border: Border.all(
                                      color:
                                          sourceColor.withValues(alpha: 0.25),
                                      width: 0.75,
                                    ),
                                  ),
                                  child: Text(
                                    primaryLog.source,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: LogPalette.monoStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      color: sourceColor,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),

                            // 语法高亮消息正文（多条模式逐行显示）
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (var i = 0;
                                      i < widget.item.logs.length;
                                      i++)
                                    Padding(
                                      padding: EdgeInsets.only(
                                        top: i == 0 ? 0.5 : 3.5,
                                      ),
                                      child: _buildMessageText(
                                        palette: palette,
                                        rawMessage: widget.item.logs[i].message,
                                        fontSize: fontSize,
                                        alpha: i == 0 ? 0.94 : 0.76,
                                      ),
                                    ),
                                ],
                              ),
                            ),

                            // 重复次数可展开胶囊
                            if (hasRepeats) ...[
                              const SizedBox(width: 8),
                              FluentInteractiveSurface(
                                onPressed: widget.onToggleExpand,
                                tooltip: t.logRepeatedCount(widget.item.count),
                                borderRadius:
                                    BorderRadius.circular(AppTheme.radiusRound),
                                colors: FluentInteractionColors.accent(),
                                border: Border.all(
                                  color: AppTheme.accentPrimary
                                      .withValues(alpha: 0.35),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '×${widget.item.count}',
                                      style: LogPalette.monoStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: palette.accentForeground,
                                      ),
                                    ),
                                    const SizedBox(width: 3),
                                    Icon(
                                      widget.item.isExpanded
                                          ? FluentIcons.chevron_up_small
                                          : FluentIcons.chevron_down_small,
                                      size: 10,
                                      color: palette.accentForeground,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),

                        // 展开后的重复记录时间线
                        if (hasRepeats && widget.item.isExpanded)
                          _buildExpandedRepeats(context, t, palette),
                      ],
                    ),
                  ),

                  // 悬停快捷操作浮层（右对齐，不挤压正文布局）
                  Positioned(
                    right: 8,
                    top: isCompact ? 2 : 5,
                    child: IgnorePointer(
                      ignoring: !_isHovered && !widget.isSelected,
                      child: AnimatedOpacity(
                        duration: AppTheme.motionFast,
                        opacity: (_isHovered || widget.isSelected) ? 1.0 : 0.0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 3,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: palette.isDark
                                ? AppTheme.bgLayer2.withValues(alpha: 0.94)
                                : const Color(0xFFFFFFFF)
                                    .withValues(alpha: 0.96),
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusSm),
                            border: Border.all(
                              color: palette.consoleSurfaceBorder,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(
                                  alpha: palette.isDark ? 0.28 : 0.08,
                                ),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FluentIconButton(
                                icon: FluentIcons.copy,
                                onPressed: widget.onCopyItem,
                                size: 22,
                                iconSize: 11.5,
                                tooltip: t.logContextCopy,
                              ),
                              FluentIconButton(
                                icon: widget.isBookmarked
                                    ? FluentIcons.single_bookmark_solid
                                    : FluentIcons.single_bookmark,
                                onPressed: widget.onToggleBookmark,
                                size: 22,
                                iconSize: 11.5,
                                restColor: widget.isBookmarked
                                    ? palette.bookmarkColor
                                    : null,
                                accentColor: palette.bookmarkColor,
                                tooltip: widget.isBookmarked
                                    ? t.logContextRemoveBookmark
                                    : t.logContextAddBookmark,
                              ),
                              FluentIconButton(
                                icon: FluentIcons.preview,
                                onPressed: widget.onInspect,
                                size: 22,
                                iconSize: 11.5,
                                selected: widget.isSelected,
                                tooltip: s.inspectAction,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMessageText({
    required LogPalette palette,
    required String rawMessage,
    required double fontSize,
    required double alpha,
  }) {
    final cleaned = widget.stripPrefix(rawMessage);
    final matches = widget.resolveMatches(cleaned);
    final baseStyle = DefaultTextStyle.of(context).style.copyWith(
          fontSize: fontSize,
          height: 1.42,
          color: AppTheme.textPrimary.withValues(alpha: alpha),
        );

    final spans = palette.buildHighlightedSpans(
      message: cleaned,
      matches: matches,
      textAlpha: alpha,
      fontSize: fontSize,
    );

    return Text.rich(
      TextSpan(style: baseStyle, children: spans),
      maxLines: widget.wrapLines ? null : 1,
      overflow:
          widget.wrapLines ? TextOverflow.visible : TextOverflow.ellipsis,
    );
  }

  Widget _buildExpandedRepeats(
    BuildContext context,
    AppLocalizations t,
    LogPalette palette,
  ) {
    final repeatedGroups = widget.item.repeatedLogs!;
    final displayCount = repeatedGroups.length > 20 ? 20 : repeatedGroups.length;

    return Container(
      margin: const EdgeInsets.only(top: 7, left: 62),
      padding: const EdgeInsets.only(left: 10),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: AppTheme.accentPrimary.withValues(alpha: 0.35),
            width: 1.5,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var g = 0; g < displayCount; g++)
            for (final log in repeatedGroups[g])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '#${g + 1}',
                      style: LogPalette.monoStyle(
                        fontSize: 10,
                        color: AppTheme.textTertiary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      log.formattedTime,
                      style: LogPalette.monoStyle(
                        fontSize: 10,
                        color: AppTheme.textTertiary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _buildMessageText(
                        palette: palette,
                        rawMessage: log.message,
                        fontSize: 11,
                        alpha: 0.78,
                      ),
                    ),
                    const SizedBox(width: 4),
                    FluentIconButton(
                      icon: FluentIcons.copy,
                      onPressed: () => widget.onCopyEntry(log),
                      size: 20,
                      iconSize: 10.5,
                      tooltip: t.logContextCopySingle,
                    ),
                  ],
                ),
              ),
          if (repeatedGroups.length > 20)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                t.logRepeatedMore(repeatedGroups.length - 20),
                style: TextStyle(
                  fontSize: 10.5,
                  fontStyle: FontStyle.italic,
                  color: AppTheme.textTertiary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 完整日志文件（FULL LOG）单行组件：带等宽行号槽、结构化解析高亮、悬停复制与点击检查。
class FullLogRowTile extends StatefulWidget {
  const FullLogRowTile({
    super.key,
    required this.lineNumber,
    required this.rawLine,
    required this.parsedEntry,
    required this.preciseTimeText,
    required this.isSelected,
    required this.density,
    required this.wrapLines,
    required this.resolveMatches,
    required this.onInspect,
    required this.onCopy,
  });

  final int lineNumber;
  final String rawLine;
  final LogEntry? parsedEntry;
  final String? preciseTimeText;
  final bool isSelected;
  final LogDisplayDensity density;
  final bool wrapLines;
  final HighlightMatchesResolver resolveMatches;
  final VoidCallback onInspect;
  final VoidCallback onCopy;

  @override
  State<FullLogRowTile> createState() => _FullLogRowTileState();
}

class _FullLogRowTileState extends State<FullLogRowTile> {
  bool _isHovered = false;

  Color _fallbackAccent(LogPalette palette, String line) {
    final upper = line.toUpperCase();
    if (upper.contains('[ERROR]') ||
        upper.contains(' ERROR ') ||
        upper.contains('EXCEPTION')) {
      return palette.levelColor(LogLevel.error);
    }
    if (upper.contains('[WARN]') ||
        upper.contains('[WARNING]') ||
        upper.contains(' WARN ')) {
      return palette.levelColor(LogLevel.warning);
    }
    if (upper.contains('[DEBUG]') || upper.contains(' DEBUG ')) {
      return palette.levelColor(LogLevel.debug);
    }
    return palette.levelColor(LogLevel.info);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final palette = LogPalette.of(context);
    final s = LogConsoleStrings.of(context);
    final isCompact = widget.density == LogDisplayDensity.compact;
    final parsed = widget.parsedEntry;

    final accentColor = parsed != null
        ? palette.levelColor(parsed.level)
        : _fallbackAccent(palette, widget.rawLine);
    final backgroundColor = widget.isSelected
        ? palette.rowSelected
        : _isHovered
            ? palette.rowHover
            : parsed != null
                ? palette.levelRowTint(parsed.level)
                : Colors.transparent;

    final fontSize = isCompact ? 11.5 : 12.0;
    final verticalPad = isCompact ? 4.5 : 7.5;
    final displayMessage = parsed != null ? parsed.message : widget.rawLine;
    final matches = widget.resolveMatches(displayMessage);
    final baseStyle = DefaultTextStyle.of(context).style.copyWith(
          fontSize: fontSize,
          height: 1.4,
          color: AppTheme.textPrimary.withValues(alpha: 0.92),
        );

    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onInspect,
          child: Container(
            decoration: BoxDecoration(
              color: backgroundColor,
              border: Border(
                bottom: BorderSide(color: palette.rowDivider, width: 0.65),
              ),
            ),
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: widget.isSelected ? 3.5 : 2.5,
                  child: ColoredBox(
                    color: widget.isSelected
                        ? AppTheme.accentPrimary
                        : accentColor.withValues(alpha: 0.65),
                  ),
                ),
                Padding(
                  padding:
                      EdgeInsets.fromLTRB(10, verticalPad, 12, verticalPad),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 行号槽
                      SizedBox(
                        width: 44,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 1.5),
                          child: Text(
                            '${widget.lineNumber}',
                            textAlign: TextAlign.right,
                            style: LogPalette.monoStyle(
                              fontSize: 10.5,
                              color: AppTheme.textTertiary.withValues(
                                alpha: 0.72,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      if (parsed != null) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 1.5),
                          child: Text(
                            widget.preciseTimeText ?? parsed.formattedTime,
                            style: LogPalette.monoStyle(
                              fontSize: 10.5,
                              color: AppTheme.textTertiary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: palette.levelBadgeBackground(parsed.level),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            parsed.levelString,
                            style: LogPalette.monoStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: accentColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          constraints: const BoxConstraints(maxWidth: 104),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: palette
                                .sourceColor(parsed.source)
                                .withValues(alpha: 0.13),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            parsed.source,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: LogPalette.monoStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: palette.sourceColor(parsed.source),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            style: parsed != null
                                ? baseStyle
                                : LogPalette.monoStyle(
                                    fontSize: fontSize,
                                    color: AppTheme.textPrimary
                                        .withValues(alpha: 0.9),
                                    height: 1.4,
                                  ),
                            children: palette.buildHighlightedSpans(
                              message: displayMessage,
                              matches: matches,
                              textAlpha: 0.92,
                              fontSize: fontSize,
                            ),
                          ),
                          maxLines: widget.wrapLines ? null : 1,
                          overflow: widget.wrapLines
                              ? TextOverflow.visible
                              : TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  right: 8,
                  top: isCompact ? 1.5 : 4,
                  child: IgnorePointer(
                    ignoring: !_isHovered && !widget.isSelected,
                    child: AnimatedOpacity(
                      duration: AppTheme.motionFast,
                      opacity: (_isHovered || widget.isSelected) ? 1.0 : 0.0,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 3,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: palette.isDark
                              ? AppTheme.bgLayer2.withValues(alpha: 0.94)
                              : const Color(0xFFFFFFFF).withValues(alpha: 0.96),
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusSm),
                          border: Border.all(
                            color: palette.consoleSurfaceBorder,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FluentIconButton(
                              icon: FluentIcons.copy,
                              onPressed: widget.onCopy,
                              size: 22,
                              iconSize: 11.5,
                              tooltip: t.logContextCopy,
                            ),
                            FluentIconButton(
                              icon: FluentIcons.preview,
                              onPressed: widget.onInspect,
                              size: 22,
                              iconSize: 11.5,
                              selected: widget.isSelected,
                              tooltip: s.inspectAction,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
