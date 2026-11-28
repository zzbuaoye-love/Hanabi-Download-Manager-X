import 'package:fluent_ui/fluent_ui.dart' hide FluentIcons;

import '../../../../l10n/app_localizations.dart';
import '../../../../services/app_logger_service.dart';
import '../../../../theme/app_theme.dart';
import '../../../../utils/fluent_icons.dart';
import '../../../../widgets/fluent_interactions.dart';
import '../log_page.dart' show LogStats;
import 'log_palette.dart';

/// 统一日志控制台顶部工具栏：视图切换、内联级别筛选+计数、搜索+正则校验、来源/时间/书签/密度/换行控制
class LogControlToolbar extends StatelessWidget {
  const LogControlToolbar({
    super.key,
    required this.showFullLogView,
    required this.isCurrentView,
    required this.onSelectCurrentView,
    required this.onSelectFullView,
    required this.showStats,
    required this.stats,
    required this.visibleCount,
    required this.totalUnfilteredCount,
    required this.filterLevel,
    required this.onLevelChanged,
    required this.filterSource,
    required this.filterTags,
    required this.onOpenSourceFilter,
    required this.onClearSourceFilter,
    required this.startTime,
    required this.endTime,
    required this.timeRangeLabel,
    required this.onOpenTimeRange,
    required this.onClearTimeRange,
    required this.bookmarksOnly,
    required this.bookmarkCount,
    required this.onToggleBookmarksOnly,
    required this.showRenderLogs,
    required this.onToggleRenderLogs,
    required this.searchController,
    required this.searchFocusNode,
    required this.searchQuery,
    required this.useRegexSearch,
    required this.regexError,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.onToggleRegex,
    required this.density,
    required this.onToggleDensity,
    required this.wrapLines,
    required this.onToggleWrapLines,
    required this.isLiveFollowing,
    required this.onToggleLiveFollow,
    required this.onResetAllFilters,
  });

  final bool showFullLogView;
  final bool isCurrentView;
  final VoidCallback onSelectCurrentView;
  final VoidCallback onSelectFullView;

  final bool showStats;
  final LogStats? stats;
  final int visibleCount;
  final int totalUnfilteredCount;

  final LogLevel? filterLevel;
  final ValueChanged<LogLevel?> onLevelChanged;

  final String? filterSource;
  final Set<String> filterTags;
  final VoidCallback onOpenSourceFilter;
  final VoidCallback onClearSourceFilter;

  final DateTime? startTime;
  final DateTime? endTime;
  final String? timeRangeLabel;
  final VoidCallback onOpenTimeRange;
  final VoidCallback onClearTimeRange;

  final bool bookmarksOnly;
  final int bookmarkCount;
  final VoidCallback onToggleBookmarksOnly;

  final bool showRenderLogs;
  final VoidCallback onToggleRenderLogs;

  final TextEditingController searchController;
  final FocusNode searchFocusNode;
  final String searchQuery;
  final bool useRegexSearch;
  final String? regexError;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;
  final VoidCallback onToggleRegex;

  final LogDisplayDensity density;
  final VoidCallback onToggleDensity;
  final bool wrapLines;
  final VoidCallback onToggleWrapLines;
  final bool isLiveFollowing;
  final VoidCallback onToggleLiveFollow;
  final VoidCallback onResetAllFilters;

  bool get _hasSourceFilter => filterSource != null || filterTags.isNotEmpty;
  bool get _hasTimeFilter => startTime != null || endTime != null;
  bool get _hasAnyFilter =>
      (isCurrentView &&
          (filterLevel != null ||
              _hasSourceFilter ||
              _hasTimeFilter ||
              bookmarksOnly)) ||
      searchQuery.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final palette = LogPalette.of(context);
    final s = LogConsoleStrings.of(context);

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: palette.toolbarBackground,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(color: palette.consoleSurfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 第一行：视图切换 + 搜索框 + 快捷筛选与排版开关（常规窗口宽度下保持单行紧凑）
          LayoutBuilder(
            builder: (context, constraints) {
              final isCompactWidth = constraints.maxWidth < 580;
              final searchWidget = _buildSearchField(context, t, palette, s);
              final trailingTools =
                  _buildRightToolButtons(context, t, palette, s);

              if (isCompactWidth) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        if (showFullLogView) ...[
                          _buildViewSwitcher(t, palette),
                          const SizedBox(width: 6),
                        ],
                        Expanded(child: searchWidget),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: trailingTools,
                    ),
                  ],
                );
              }

              return Row(
                children: [
                  if (showFullLogView) ...[
                    _buildViewSwitcher(t, palette),
                    const SizedBox(width: 8),
                  ],
                  Expanded(child: searchWidget),
                  const SizedBox(width: 8),
                  ..._spaced(trailingTools, 5),
                ],
              );
            },
          ),

          // 第二行（仅普通日志视图）：内联级别筛选胶囊（showStats 控制是否显示实时计数）+ 书签筛选 + 活动筛选标签
          if (isCurrentView) ...[
            const SizedBox(height: 6),
            Container(
              height: 1,
              color: palette.rowDivider,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _LevelFilterPill(
                  label: t.logFilterAllLabel,
                  count: showStats ? stats?.total : null,
                  isSelected: filterLevel == null,
                  accentColor: palette.accentForeground,
                  onTap: () => onLevelChanged(null),
                ),
                _LevelFilterPill(
                  label: 'DEBUG',
                  count: showStats ? stats?.debug : null,
                  isSelected: filterLevel == LogLevel.debug,
                  accentColor: palette.levelColor(LogLevel.debug),
                  dotColor: palette.levelColor(LogLevel.debug),
                  onTap: () => onLevelChanged(
                    filterLevel == LogLevel.debug ? null : LogLevel.debug,
                  ),
                ),
                _LevelFilterPill(
                  label: 'INFO',
                  count: showStats ? stats?.info : null,
                  isSelected: filterLevel == LogLevel.info,
                  accentColor: palette.levelColor(LogLevel.info),
                  dotColor: palette.levelColor(LogLevel.info),
                  onTap: () => onLevelChanged(
                    filterLevel == LogLevel.info ? null : LogLevel.info,
                  ),
                ),
                _LevelFilterPill(
                  label: 'WARN',
                  count: showStats ? stats?.warning : null,
                  isSelected: filterLevel == LogLevel.warning,
                  accentColor: palette.levelColor(LogLevel.warning),
                  dotColor: palette.levelColor(LogLevel.warning),
                  onTap: () => onLevelChanged(
                    filterLevel == LogLevel.warning ? null : LogLevel.warning,
                  ),
                ),
                _LevelFilterPill(
                  label: 'ERROR',
                  count: showStats ? stats?.error : null,
                  isSelected: filterLevel == LogLevel.error,
                  accentColor: palette.levelColor(LogLevel.error),
                  dotColor: palette.levelColor(LogLevel.error),
                  onTap: () => onLevelChanged(
                    filterLevel == LogLevel.error ? null : LogLevel.error,
                  ),
                ),
                if (showStats && stats != null && stats!.groupedCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: palette.subtleChipBackground,
                      borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          FluentIcons.list,
                          size: 11,
                          color: AppTheme.textTertiary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          t.logGroupedCount(stats!.groupedCount),
                          style: LogPalette.monoStyle(
                            fontSize: 10.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),

                // 仅书签筛选（存在书签或已激活时显示）
                if (bookmarkCount > 0 || bookmarksOnly)
                  _LevelFilterPill(
                    label: s.bookmarksOnly,
                    count: bookmarkCount,
                    isSelected: bookmarksOnly,
                    accentColor: palette.bookmarkColor,
                    icon: FluentIcons.single_bookmark_solid,
                    onTap: onToggleBookmarksOnly,
                  ),

                // 活动附加筛选标签（来源 / 时间 / Render）
                if (filterTags.isNotEmpty)
                  _RemovableFilterTag(
                    icon: FluentIcons.tag,
                    label: filterTags.length == 1
                        ? filterTags.first
                        : t.logFilterTagCount(filterTags.length),
                    color: palette.accentForeground,
                    onRemove: onClearSourceFilter,
                  )
                else if (filterSource != null)
                  _RemovableFilterTag(
                    icon: FluentIcons.source,
                    label: filterSource!,
                    color: palette.sourceColor(filterSource!),
                    onRemove: onClearSourceFilter,
                  ),

                if (_hasTimeFilter && timeRangeLabel != null)
                  _RemovableFilterTag(
                    icon: FluentIcons.clock,
                    label: timeRangeLabel!,
                    color: palette.accentForeground,
                    onRemove: onClearTimeRange,
                  ),

                if (showRenderLogs)
                  _RemovableFilterTag(
                    icon: FluentIcons.code,
                    label: s.renderChipLabel,
                    color: palette.sourceColor('Render'),
                    onRemove: onToggleRenderLogs,
                  ),

                if (_hasAnyFilter)
                  FluentInteractiveSurface(
                    onPressed: onResetAllFilters,
                    borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                    colors: FluentInteractionColors.tinted(
                      palette.levelColor(LogLevel.error),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          FluentIcons.clear,
                          size: 11,
                          color: palette.levelColor(LogLevel.error),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          s.resetAllFilters,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: palette.levelColor(LogLevel.error),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildViewSwitcher(AppLocalizations t, LogPalette palette) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: palette.controlTrackBackground,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(
          color: palette.consoleSurfaceBorder,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SegmentedViewButton(
            icon: FluentIcons.document,
            label: t.logCurrentTabLabel,
            selected: isCurrentView,
            onTap: onSelectCurrentView,
          ),
          const SizedBox(width: 2),
          _SegmentedViewButton(
            icon: FluentIcons.text_document,
            label: t.logFullTabLabel,
            selected: !isCurrentView,
            onTap: onSelectFullView,
          ),
        ],
      ),
    );
  }

  Widget _buildSearchField(
    BuildContext context,
    AppLocalizations t,
    LogPalette palette,
    LogConsoleStrings s,
  ) {
    final hasRegexError = useRegexSearch && regexError != null;
    final errorColor = palette.levelColor(LogLevel.error);

    return SizedBox(
      height: 30,
      child: TextBox(
        controller: searchController,
        focusNode: searchFocusNode,
        placeholder:
            useRegexSearch ? t.logSearchPlaceholderRegex : t.logSearchPlaceholder,
        unfocusedColor: Colors.transparent,
        highlightColor: Colors.transparent,
        style: TextStyle(
          fontSize: 12,
          color: AppTheme.textPrimary,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: WidgetStateProperty.resolveWith((states) {
          final focused = states.isFocused;
          return BoxDecoration(
            color: palette.inputBackground,
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            border: Border.all(
              color: hasRegexError
                  ? errorColor
                  : focused
                      ? AppTheme.accentPrimary
                      : palette.consoleSurfaceBorder,
              width: focused || hasRegexError ? 1.25 : 1.0,
            ),
          );
        }),
        prefix: Padding(
          padding: const EdgeInsets.only(left: 8, right: 2),
          child: Icon(
            useRegexSearch ? FluentIcons.code : FluentIcons.searchIcon,
            size: 13,
            color: hasRegexError
                ? errorColor
                : searchQuery.isNotEmpty
                    ? palette.accentForeground
                    : AppTheme.textTertiary,
          ),
        ),
        suffix: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasRegexError)
              Tooltip(
                message: s.invalidRegexTip(regexError!),
                child: Container(
                  margin: const EdgeInsets.only(right: 4),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: errorColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                  ),
                  child: Text(
                    s.invalidRegexBadge,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: errorColor,
                    ),
                  ),
                ),
              )
            else if (searchQuery.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(right: 4),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: palette.subtleChipBackground,
                  borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                ),
                child: Text(
                  '$visibleCount/$totalUnfilteredCount',
                  style: LogPalette.monoStyle(
                    fontSize: 10.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: palette.subtleChipBackground,
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(
                      color: palette.rowDivider,
                    ),
                  ),
                  child: Text(
                    s.searchShortcutHint,
                    style: LogPalette.monoStyle(
                      fontSize: 9.5,
                      color: AppTheme.textTertiary,
                    ),
                  ),
                ),
              ),
            if (searchQuery.isNotEmpty)
              FluentIconButton(
                icon: FluentIcons.dismiss_20,
                onPressed: onClearSearch,
                size: 24,
                iconSize: 12,
                tooltip: t.logClearFiltersButton,
              ),
            Padding(
              padding: const EdgeInsets.only(right: 4, left: 2),
              child: FluentInteractiveSurface(
                onPressed: onToggleRegex,
                tooltip: s.regexToggleTip,
                borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                colors: useRegexSearch
                    ? FluentInteractionColors.accent()
                    : FluentInteractionColors.subtle(),
                border: useRegexSearch
                    ? Border.all(
                        color: AppTheme.accentPrimary.withValues(alpha: 0.42),
                      )
                    : null,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  '.*',
                  style: LogPalette.monoStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: useRegexSearch
                        ? palette.accentForeground
                        : AppTheme.textTertiary,
                  ),
                ),
              ),
            ),
          ],
        ),
        onChanged: onSearchChanged,
      ),
    );
  }

  List<Widget> _buildRightToolButtons(
    BuildContext context,
    AppLocalizations t,
    LogPalette palette,
    LogConsoleStrings s,
  ) {
    final sourceLabel = filterTags.isNotEmpty
        ? (filterTags.length == 1
            ? filterTags.first
            : t.logFilterTagCount(filterTags.length))
        : (filterSource ?? t.logFilterSourceLabel);

    return [
      if (isCurrentView) ...[
        _ToolbarFilterButton(
          icon: FluentIcons.source,
          label: sourceLabel,
          isActive: _hasSourceFilter,
          onPressed: onOpenSourceFilter,
        ),
        _ToolbarFilterButton(
          icon: FluentIcons.clock,
          label: _hasTimeFilter
              ? (timeRangeLabel ?? t.logFilterTimeSelectedLabel)
              : t.logFilterTimeLabel,
          isActive: _hasTimeFilter,
          onPressed: onOpenTimeRange,
        ),
      ],
      FluentIconButton(
        icon: density == LogDisplayDensity.compact
            ? FluentIcons.list
            : FluentIcons.timeline_progress,
        onPressed: onToggleDensity,
        size: 28,
        iconSize: 13.5,
        tooltip: density == LogDisplayDensity.compact
            ? '${s.densityLabel}: ${s.compactDensity}'
            : '${s.densityLabel}: ${s.comfortableDensity}',
      ),
      FluentIconButton(
        icon: FluentIcons.split_vertical_20,
        onPressed: onToggleWrapLines,
        selected: !wrapLines,
        size: 28,
        iconSize: 13.5,
        tooltip: wrapLines ? s.wrapLinesOn : s.wrapLinesOff,
      ),
      FluentIconButton(
        icon: isLiveFollowing ? FluentIcons.chevron_down_20 : FluentIcons.pause,
        onPressed: onToggleLiveFollow,
        selected: !isLiveFollowing,
        size: 28,
        iconSize: 13.5,
        tooltip: isLiveFollowing
            ? '${s.liveFollowing} · ${s.toggleAutoScrollTip}'
            : '${s.pausedFollowing} · ${s.toggleAutoScrollTip}',
      ),
    ];
  }

  List<Widget> _spaced(List<Widget> items, double gap) {
    if (items.isEmpty) return items;
    final out = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      if (i > 0) out.add(SizedBox(width: gap));
      out.add(items[i]);
    }
    return out;
  }
}

class _SegmentedViewButton extends StatelessWidget {
  const _SegmentedViewButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = LogPalette.of(context);

    return FluentInteractiveSurface(
      onPressed: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusSm),
      colors: selected
          ? FluentInteractionColors(
              rest: palette.isDark
                  ? AppTheme.accentPrimary.withValues(alpha: 0.22)
                  : const Color(0xFFFFFFFF),
              hovered: palette.isDark
                  ? AppTheme.accentPrimary.withValues(alpha: 0.28)
                  : const Color(0xFFFFFFFF),
              pressed: palette.isDark
                  ? AppTheme.accentPrimary.withValues(alpha: 0.16)
                  : AppTheme.bgLayer1,
            )
          : FluentInteractionColors.subtle(),
      border: selected
          ? Border.all(
              color: palette.isDark
                  ? AppTheme.accentPrimary.withValues(alpha: 0.40)
                  : AppTheme.borderDefault,
            )
          : null,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 12,
            color: selected ? palette.accentForeground : AppTheme.textSecondary,
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? palette.accentForeground : AppTheme.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolbarFilterButton extends StatelessWidget {
  const _ToolbarFilterButton({
    required this.icon,
    required this.label,
    required this.isActive,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = LogPalette.of(context);
    final accent = palette.accentForeground;

    return FluentInteractiveSurface(
      onPressed: onPressed,
      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      colors: isActive
          ? FluentInteractionColors.accent()
          : FluentInteractionColors.subtle(),
      border: Border.all(
        color: isActive
            ? AppTheme.accentPrimary.withValues(alpha: 0.42)
            : palette.consoleSurfaceBorder,
      ),
      constraints: const BoxConstraints(minHeight: 28, maxWidth: 140),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      pressedScale: 0.98,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 13,
            color: isActive ? accent : AppTheme.textSecondary,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
                color: isActive ? accent : AppTheme.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LevelFilterPill extends StatelessWidget {
  const _LevelFilterPill({
    required this.label,
    required this.isSelected,
    required this.accentColor,
    required this.onTap,
    this.count,
    this.dotColor,
    this.icon,
  });

  final String label;
  final int? count;
  final bool isSelected;
  final Color accentColor;
  final VoidCallback onTap;
  final Color? dotColor;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = LogPalette.of(context);
    final dimmed = count == 0 && !isSelected;

    return FluentInteractiveSurface(
      onPressed: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusSm),
      colors: isSelected
          ? FluentInteractionColors(
              rest: accentColor.withValues(alpha: palette.isDark ? 0.20 : 0.14),
              hovered:
                  accentColor.withValues(alpha: palette.isDark ? 0.26 : 0.19),
              pressed:
                  accentColor.withValues(alpha: palette.isDark ? 0.14 : 0.10),
            )
          : FluentInteractionColors.subtle(),
      border: Border.all(
        color: isSelected
            ? accentColor.withValues(alpha: palette.isDark ? 0.45 : 0.35)
            : palette.rowDivider,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      pressedScale: 0.97,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(
              icon,
              size: 11,
              color: isSelected
                  ? accentColor
                  : accentColor.withValues(alpha: dimmed ? 0.45 : 0.85),
            ),
            const SizedBox(width: 5),
          ] else if (dotColor != null) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: dotColor!.withValues(alpha: dimmed ? 0.4 : 1.0),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              color: isSelected
                  ? accentColor
                  : dimmed
                      ? AppTheme.textTertiary
                      : AppTheme.textSecondary,
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 5),
            Text(
              '$count',
              style: LogPalette.monoStyle(
                fontSize: 10.5,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                color: isSelected
                    ? accentColor
                    : dimmed
                        ? AppTheme.textTertiary.withValues(alpha: 0.75)
                        : AppTheme.textPrimary.withValues(alpha: 0.82),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RemovableFilterTag extends StatelessWidget {
  const _RemovableFilterTag({
    required this.icon,
    required this.label,
    required this.color,
    required this.onRemove,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = LogPalette.of(context);

    return Container(
      padding: const EdgeInsets.only(left: 7, right: 3, top: 2.5, bottom: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: palette.isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
        border: Border.all(
          color: color.withValues(alpha: palette.isDark ? 0.34 : 0.28),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 140),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
          const SizedBox(width: 2),
          FluentIconButton(
            icon: FluentIcons.dismiss_20,
            onPressed: onRemove,
            size: 18,
            iconSize: 10,
            restColor: color,
            accentColor: color,
          ),
        ],
      ),
    );
  }
}
