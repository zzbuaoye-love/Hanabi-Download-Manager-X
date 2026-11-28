import 'package:fluent_ui/fluent_ui.dart' hide FluentIcons;

import '../../../../l10n/app_localizations.dart';
import '../../../../services/app_logger_service.dart';
import '../../../../theme/app_theme.dart';
import '../../../../utils/fluent_icons.dart';
import '../../../../widgets/fluent_interactions.dart';
import '../log_page.dart' show LogDisplayItem;
import 'log_palette.dart';
import 'log_row_tile.dart' show HighlightMatchesResolver;

/// 检查器展示目标（支持普通日志条目与 FULL LOG 单行）
class LogInspectTarget {
  const LogInspectTarget.current({
    required this.id,
    required this.item,
    required this.cleanedMessage,
  })  : rawLine = null,
        lineNumber = null,
        parsedFullEntry = null,
        preciseTimeText = null;

  const LogInspectTarget.fullLine({
    required this.id,
    required this.lineNumber,
    required this.rawLine,
    this.parsedFullEntry,
    this.preciseTimeText,
  })  : item = null,
        cleanedMessage = null;

  final String id;
  final LogDisplayItem? item;
  final String? cleanedMessage;

  final int? lineNumber;
  final String? rawLine;
  final LogEntry? parsedFullEntry;
  final String? preciseTimeText;

  LogEntry? get primaryEntry => item?.primaryLog ?? parsedFullEntry;

  String get messageText {
    if (cleanedMessage != null) return cleanedMessage!;
    if (parsedFullEntry != null) return parsedFullEntry!.message;
    return rawLine ?? '';
  }

  String get formattedLineText {
    if (item != null) {
      return item!.logs.map((l) => l.format(fullTimestamp: true)).join('\n');
    }
    return rawLine ?? '';
  }
}

/// 可折叠日志详情检查器面板（宽屏停靠右侧，窄屏停靠底部）
class LogDetailPanel extends StatelessWidget {
  const LogDetailPanel({
    super.key,
    required this.target,
    required this.isSideDocked,
    required this.isBookmarked,
    required this.resolveMatches,
    required this.onClose,
    required this.onCopyText,
    this.onToggleBookmark,
    this.onFilterSource,
    this.onFilterLevel,
  });

  final LogInspectTarget target;
  final bool isSideDocked;
  final bool isBookmarked;
  final HighlightMatchesResolver resolveMatches;
  final VoidCallback onClose;
  final ValueChanged<String> onCopyText;
  final VoidCallback? onToggleBookmark;
  final ValueChanged<String>? onFilterSource;
  final ValueChanged<LogLevel>? onFilterLevel;

  static final RegExp _urlRegex = RegExp(r'https?://[^\s<>"{}|\\^`\[\]]+');
  static final RegExp _winPathRegex = RegExp(r'[A-Za-z]:\\[^\s<>"{}|*?]+');

  List<({IconData icon, String value, bool isUrl})> _extractEntities(
    String text,
  ) {
    final seen = <String>{};
    final out = <({IconData icon, String value, bool isUrl})>[];

    for (final m in _urlRegex.allMatches(text)) {
      final v = m.group(0);
      if (v != null && seen.add(v)) {
        out.add((icon: FluentIcons.link, value: v, isUrl: true));
      }
    }
    for (final m in _winPathRegex.allMatches(text)) {
      final v = m.group(0);
      if (v != null && seen.add(v)) {
        out.add((icon: FluentIcons.folder, value: v, isUrl: false));
      }
    }
    return out;
  }

  String _formatFullTimestamp(DateTime dt) {
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-'
        '${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}:'
        '${dt.second.toString().padLeft(2, '0')}.'
        '${dt.millisecond.toString().padLeft(3, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final palette = LogPalette.of(context);
    final s = LogConsoleStrings.of(context);
    final entry = target.primaryEntry;
    final entities = _extractEntities(target.messageText);
    final repeatedGroups = target.item?.repeatedLogs;
    final hasRepeats =
        target.item != null && target.item!.count > 1 && repeatedGroups != null;

    return RepaintBoundary(
      child: Container(
        width: isSideDocked ? 360 : null,
        height: isSideDocked ? null : 250,
        decoration: BoxDecoration(
          color: palette.inspectorBackground,
          borderRadius: BorderRadius.circular(AppTheme.radiusLg),
          border: Border.all(color: palette.consoleSurfaceBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 顶部标题栏
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: palette.rowDivider),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    FluentIcons.preview,
                    size: 14,
                    color: palette.accentForeground,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    s.inspectorTitle,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  if (target.lineNumber != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.bgLayer2.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                      ),
                      child: Text(
                        'L${target.lineNumber}',
                        style: LogPalette.monoStyle(
                          fontSize: 10.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (onToggleBookmark != null)
                    FluentIconButton(
                      icon: isBookmarked
                          ? FluentIcons.single_bookmark_solid
                          : FluentIcons.single_bookmark,
                      onPressed: onToggleBookmark,
                      size: 26,
                      iconSize: 13,
                      restColor: isBookmarked ? palette.bookmarkColor : null,
                      accentColor: palette.bookmarkColor,
                      tooltip: isBookmarked
                          ? t.logContextRemoveBookmark
                          : t.logContextAddBookmark,
                    ),
                  FluentIconButton(
                    icon: FluentIcons.dismiss_20,
                    onPressed: onClose,
                    size: 26,
                    iconSize: 13,
                    tooltip: '${t.logDialogClose} (Esc)',
                  ),
                ],
              ),
            ),

            // 可滚动内容区
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 元数据标签条
                    if (entry != null) ...[
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _MetaBadge(
                            label: entry.levelString,
                            color: palette.levelColor(entry.level),
                            onTap: onFilterLevel != null
                                ? () => onFilterLevel!(entry.level)
                                : null,
                          ),
                          _MetaBadge(
                            label: entry.source,
                            color: palette.sourceColor(entry.source),
                            onTap: onFilterSource != null
                                ? () => onFilterSource!(entry.source)
                                : null,
                          ),
                          if (hasRepeats)
                            _MetaBadge(
                              label: t.logRepeatedCount(target.item!.count),
                              color: palette.accentForeground,
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _MetaRow(
                        label: s.timestampLabel,
                        value: target.preciseTimeText ??
                            _formatFullTimestamp(entry.timestamp),
                      ),
                      const SizedBox(height: 10),
                    ],

                    // 快捷操作按钮行
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        FluentSubtleButton(
                          icon: FluentIcons.copy,
                          label: s.copyFormattedLine,
                          filled: true,
                          iconSize: 12.5,
                          onPressed: () => onCopyText(target.formattedLineText),
                        ),
                        FluentSubtleButton(
                          icon: FluentIcons.document,
                          label: s.copyMessageOnly,
                          filled: true,
                          iconSize: 12.5,
                          onPressed: () => onCopyText(target.messageText),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // 消息正文（可选择复制 + 语法高亮）
                    Text(
                      s.messageLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: palette.codeWellBackground,
                        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                        border: Border.all(color: palette.rowDivider),
                      ),
                      child: SelectableText.rich(
                        TextSpan(
                          style: LogPalette.monoStyle(
                            fontSize: 11.8,
                            color: AppTheme.textPrimary,
                            height: 1.5,
                          ),
                          children: palette.buildHighlightedSpans(
                            message: target.messageText,
                            matches: resolveMatches(target.messageText),
                            textAlpha: 0.96,
                            fontSize: 11.8,
                          ),
                        ),
                      ),
                    ),

                    // 自动提取的 URL / 本地路径一键复制卡片
                    if (entities.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        s.extractedEntities,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final entity in entities)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: FluentInteractiveSurface(
                            onPressed: () => onCopyText(entity.value),
                            tooltip: t.logContextCopy,
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusSm),
                            colors: FluentInteractionColors.card(),
                            border: Border.all(color: palette.rowDivider),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 6,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  entity.icon,
                                  size: 12.5,
                                  color: palette.highlightColor(
                                    entity.isUrl
                                        ? LogHighlightType.url
                                        : LogHighlightType.path,
                                  ),
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    entity.value,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: LogPalette.monoStyle(
                                      fontSize: 11,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Icon(
                                  FluentIcons.copy,
                                  size: 11.5,
                                  color: AppTheme.textTertiary,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],

                    // 重复日志明细时间线
                    if (hasRepeats) ...[
                      const SizedBox(height: 14),
                      Text(
                        '${s.occurrencesTitle} (${repeatedGroups.length})',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        decoration: BoxDecoration(
                          color: palette.codeWellBackground,
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusMd),
                          border: Border.all(color: palette.rowDivider),
                        ),
                        child: Column(
                          children: [
                            for (var i = 0;
                                i <
                                    (repeatedGroups.length > 25
                                        ? 25
                                        : repeatedGroups.length);
                                i++)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  border: i > 0
                                      ? Border(
                                          top: BorderSide(
                                            color: palette.rowDivider,
                                          ),
                                        )
                                      : null,
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      '#${i + 1}',
                                      style: LogPalette.monoStyle(
                                        fontSize: 10,
                                        color: AppTheme.textTertiary,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _formatFullTimestamp(
                                          repeatedGroups[i].first.timestamp,
                                        ),
                                        style: LogPalette.monoStyle(
                                          fontSize: 10.5,
                                          color: AppTheme.textSecondary,
                                        ),
                                      ),
                                    ),
                                    FluentIconButton(
                                      icon: FluentIcons.copy,
                                      onPressed: () => onCopyText(
                                        repeatedGroups[i]
                                            .map(
                                              (e) =>
                                                  e.format(fullTimestamp: true),
                                            )
                                            .join('\n'),
                                      ),
                                      size: 20,
                                      iconSize: 10.5,
                                      tooltip: t.logContextCopySingle,
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetaBadge extends StatelessWidget {
  const _MetaBadge({
    required this.label,
    required this.color,
    this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = LogPalette.of(context);

    return FluentInteractiveSurface(
      onPressed: onTap,
      enableHover: onTap != null,
      borderRadius: BorderRadius.circular(AppTheme.radiusSm),
      colors: FluentInteractionColors(
        rest: color.withValues(alpha: palette.isDark ? 0.16 : 0.11),
        hovered: color.withValues(alpha: palette.isDark ? 0.24 : 0.17),
        pressed: color.withValues(alpha: palette.isDark ? 0.12 : 0.09),
      ),
      border: Border.all(color: color.withValues(alpha: 0.30)),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      child: Text(
        label,
        style: LogPalette.monoStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: AppTheme.textTertiary,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: SelectableText(
            value,
            style: LogPalette.monoStyle(
              fontSize: 11,
              color: AppTheme.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
