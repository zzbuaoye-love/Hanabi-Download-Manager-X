import 'package:fluent_ui/fluent_ui.dart' hide FluentIcons;

import '../../../../l10n/app_localizations.dart';
import '../../../../services/app_logger_service.dart';
import '../../../../services/download_failure_stats_service.dart';
import '../../../../theme/app_theme.dart';
import '../../../../utils/failure_reason_localizer.dart';
import '../../../../utils/fluent_icons.dart';
import '../../../../widgets/fluent_interactions.dart';
import 'log_palette.dart';

/// 智能下载失败统计横幅：
/// - 0 次失败时自动收拢为单行轻量状态条，不浪费垂直空间；
/// - 存在失败时支持展开查看原因分布胶囊（点击即可定位检索日志）及最近失败明细与一键复制错误。
class LogFailureBanner extends StatelessWidget {
  const LogFailureBanner({
    super.key,
    required this.stats,
    required this.isExpanded,
    required this.onToggleExpanded,
    required this.onSelectReason,
    required this.onCopyError,
  });

  final DownloadFailureStatsService stats;
  final bool isExpanded;
  final VoidCallback onToggleExpanded;
  final void Function(String reasonKey, String localizedLabel) onSelectReason;
  final ValueChanged<String> onCopyError;

  @override
  Widget build(BuildContext context) {
    // 0 次失败时完全隐藏，避免占用宝贵的日志流垂直空间
    if (stats.totalFailures <= 0) {
      return const SizedBox.shrink();
    }

    final t = AppLocalizations.of(context)!;
    final palette = LogPalette.of(context);
    final s = LogConsoleStrings.of(context);
    final statusColor = palette.levelColor(LogLevel.error);

    final sortedReasons = stats.reasonCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: palette.isDark ? 0.10 : 0.06),
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(
          color: statusColor.withValues(alpha: palette.isDark ? 0.30 : 0.24),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          FluentInteractiveSurface(
            onPressed: onToggleExpanded,
            borderRadius: BorderRadius.circular(AppTheme.radiusLg),
            colors: FluentInteractionColors.subtle(),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              children: [
                Icon(
                  FluentIcons.warning,
                  size: 14,
                  color: statusColor,
                ),
                const SizedBox(width: 8),
                Text(
                  t.logFailureStatsTitle,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(width: 8),
                FluentChip(
                  label: t.logFailureStatsTotal(stats.totalFailures),
                  color: statusColor,
                  fontSize: 10.5,
                ),
                const SizedBox(width: 8),
                if (!isExpanded && sortedReasons.isNotEmpty)
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: sortedReasons.take(4).map((entry) {
                          final label =
                              FailureReasonLocalizer.localized(t, entry.key);
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Text(
                              '$label ×${entry.value}',
                              style: TextStyle(
                                fontSize: 11,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  )
                else
                  const Spacer(),
                FluentExpanderChevron(
                  expanded: isExpanded,
                  size: 24,
                ),
              ],
            ),
          ),

          AnimatedCrossFade(
            duration: AppTheme.motionFast,
            sizeCurve: AppTheme.motionStandard,
            crossFadeState: isExpanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox.shrink(),
            secondChild: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 1,
                          margin: const EdgeInsets.only(bottom: 8),
                          color: statusColor.withValues(alpha: 0.16),
                        ),
                        // 失败原因统计胶囊（点击即可按关键词筛选日志）
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: sortedReasons.map((entry) {
                            final label =
                                FailureReasonLocalizer.localized(t, entry.key);
                            return FluentInteractiveSurface(
                              onPressed: () => onSelectReason(entry.key, label),
                              tooltip: s.filterByFailureReasonTip,
                              borderRadius:
                                  BorderRadius.circular(AppTheme.radiusSm),
                              colors: FluentInteractionColors(
                                rest: statusColor.withValues(
                                  alpha: palette.isDark ? 0.15 : 0.10,
                                ),
                                hovered: statusColor.withValues(
                                  alpha: palette.isDark ? 0.24 : 0.16,
                                ),
                                pressed: statusColor.withValues(
                                  alpha: palette.isDark ? 0.11 : 0.08,
                                ),
                              ),
                              border: Border.all(
                                color: statusColor.withValues(alpha: 0.30),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    label,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                      color: statusColor,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    '×${entry.value}',
                                    style: LogPalette.monoStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: statusColor,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                        if (stats.recentFailures.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 120),
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: stats.recentFailures.length.clamp(0, 6),
                              separatorBuilder: (_, __) => Container(
                                height: 1,
                                color: palette.rowDivider,
                              ),
                              itemBuilder: (context, index) {
                                final record = stats.recentFailures[index];
                                final reasonLabel =
                                    FailureReasonLocalizer.localized(
                                  t,
                                  record.reason,
                                );
                                final time =
                                    '${record.timestamp.hour.toString().padLeft(2, '0')}:'
                                    '${record.timestamp.minute.toString().padLeft(2, '0')}:'
                                    '${record.timestamp.second.toString().padLeft(2, '0')}';
                                final copyPayload =
                                    '[${record.timestamp.toIso8601String()}] '
                                    '${record.filename} (${record.downloadCore ?? 'unknown'}): '
                                    '${record.rawError ?? reasonLabel}';

                                return Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 4),
                                  child: Row(
                                    children: [
                                      Text(
                                        time,
                                        style: LogPalette.monoStyle(
                                          fontSize: 10.5,
                                          color: AppTheme.textTertiary,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      if (record.downloadCore != null &&
                                          record.downloadCore!.isNotEmpty) ...[
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: palette
                                                .sourceColor(
                                                    record.downloadCore!)
                                                .withValues(alpha: 0.14),
                                            borderRadius: BorderRadius.circular(
                                              AppTheme.radiusSm,
                                            ),
                                          ),
                                          child: Text(
                                            record.downloadCore!,
                                            style: LogPalette.monoStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w600,
                                              color: palette.sourceColor(
                                                record.downloadCore!,
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      Expanded(
                                        child: Text(
                                          record.filename,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: AppTheme.textPrimary,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        reasonLabel,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: statusColor,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      FluentIconButton(
                                        icon: FluentIcons.copy,
                                        onPressed: () =>
                                            onCopyError(copyPayload),
                                        size: 22,
                                        iconSize: 11,
                                        tooltip: s.copyErrorDetail,
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
