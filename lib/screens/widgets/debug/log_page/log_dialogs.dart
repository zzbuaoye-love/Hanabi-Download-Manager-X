import 'package:fluent_ui/fluent_ui.dart' hide FluentIcons;

import '../../../../l10n/app_localizations.dart';
import '../../../../services/app_logger_service.dart';
import '../../../../theme/app_theme.dart';
import '../../../../utils/fluent_icons.dart';
import '../../../../widgets/fluent_interactions.dart';
import '../log_page.dart' show CustomRegexRule;
import 'log_palette.dart';

typedef LogSourceFilterResult = ({String? filterSource, Set<String> filterTags});
typedef LogTimeRangeResult = ({DateTime? startTime, DateTime? endTime});

/// 来源标签筛选弹窗（支持关键词速筛、分类全选与多标签精细勾选）
Future<LogSourceFilterResult?> showLogSourceFilterDialog({
  required BuildContext context,
  required Map<String, int> sourceCounts,
  required String? initialFilterSource,
  required Set<String> initialFilterTags,
}) {
  return showDialog<LogSourceFilterResult>(
    context: context,
    builder: (_) => _SourceFilterDialog(
      sourceCounts: sourceCounts,
      initialFilterSource: initialFilterSource,
      initialFilterTags: initialFilterTags,
    ),
  );
}

class _SourceFilterDialog extends StatefulWidget {
  const _SourceFilterDialog({
    required this.sourceCounts,
    required this.initialFilterSource,
    required this.initialFilterTags,
  });

  final Map<String, int> sourceCounts;
  final String? initialFilterSource;
  final Set<String> initialFilterTags;

  @override
  State<_SourceFilterDialog> createState() => _SourceFilterDialogState();
}

class _SourceFilterDialogState extends State<_SourceFilterDialog> {
  static const _appTagNames = {'App', 'Update', 'PopupTest'};
  static const _systemTagNames = {'Console', 'Zone'};

  late String? _tempSource;
  late Set<String> _tempTags;
  bool _kernelExpanded = true;
  bool _appExpanded = false;
  bool _systemExpanded = false;
  final TextEditingController _filterCtrl = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _tempSource = widget.initialFilterSource;
    _tempTags = Set<String>.from(widget.initialFilterTags);
  }

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final palette = LogPalette.of(context);
    final s = LogConsoleStrings.of(context);

    final queryLower = _query.trim().toLowerCase();
    bool matchesQuery(String tag) =>
        queryLower.isEmpty || tag.toLowerCase().contains(queryLower);

    final kernelTags = widget.sourceCounts.keys
        .where((k) =>
            !_appTagNames.contains(k) &&
            !_systemTagNames.contains(k) &&
            matchesQuery(k))
        .toList()
      ..sort();
    final appTags = widget.sourceCounts.keys
        .where((k) => _appTagNames.contains(k) && matchesQuery(k))
        .toList()
      ..sort();
    final systemTags = widget.sourceCounts.keys
        .where((k) => _systemTagNames.contains(k) && matchesQuery(k))
        .toList()
      ..sort();

    final totalCount =
        widget.sourceCounts.values.fold<int>(0, (sum, c) => sum + c);
    final isAll = _tempSource == null && _tempTags.isEmpty;

    Widget buildTagRow(String tag) {
      final selected = _tempTags.contains(tag);
      final count = widget.sourceCounts[tag] ?? 0;
      final tagColor = palette.sourceColor(tag);

      return Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: FluentInteractiveSurface(
          onPressed: () {
            setState(() {
              _tempSource = null;
              if (selected) {
                _tempTags.remove(tag);
              } else {
                _tempTags.add(tag);
              }
            });
          },
          borderRadius: BorderRadius.circular(AppTheme.radiusSm),
          colors: selected
              ? FluentInteractionColors.accent()
              : FluentInteractionColors.subtle(),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            children: [
              Checkbox(
                checked: selected,
                onChanged: (checked) {
                  setState(() {
                    _tempSource = null;
                    if (checked == true) {
                      _tempTags.add(tag);
                    } else {
                      _tempTags.remove(tag);
                    }
                  });
                },
              ),
              const SizedBox(width: 8),
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: tagColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tag,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected
                        ? palette.accentForeground
                        : AppTheme.textPrimary,
                  ),
                ),
              ),
              Text(
                '$count',
                style: LogPalette.monoStyle(
                  fontSize: 11,
                  color: AppTheme.textTertiary,
                ),
              ),
            ],
          ),
        ),
      );
    }

    Widget buildCategory({
      required String categoryKey,
      required String title,
      required String subtitle,
      required IconData icon,
      required List<String> tags,
      required bool expanded,
      required VoidCallback onToggleExpand,
    }) {
      if (queryLower.isNotEmpty && tags.isEmpty) {
        return const SizedBox.shrink();
      }
      final isCategorySelected =
          _tempSource == categoryKey && _tempTags.isEmpty;
      final selectedTagCount =
          _tempTags.where((tag) => tags.contains(tag)).length;
      final categoryTotal = tags.fold<int>(
        0,
        (sum, tag) => sum + (widget.sourceCounts[tag] ?? 0),
      );
      final showTags = tags.isNotEmpty && (expanded || queryLower.isNotEmpty);

      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: palette.toolbarBackground,
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          border: Border.all(
            color: (isCategorySelected || selectedTagCount > 0)
                ? AppTheme.accentPrimary.withValues(alpha: 0.42)
                : palette.consoleSurfaceBorder,
          ),
        ),
        child: Column(
          children: [
            FluentInteractiveSurface(
              onPressed: () {
                setState(() {
                  _tempTags.clear();
                  _tempSource = isCategorySelected ? null : categoryKey;
                });
              },
              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
              colors: isCategorySelected
                  ? FluentInteractionColors.accent()
                  : FluentInteractionColors.subtle(),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 15,
                    color: (isCategorySelected || selectedTagCount > 0)
                        ? palette.accentForeground
                        : AppTheme.textSecondary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: isCategorySelected
                                    ? palette.accentForeground
                                    : AppTheme.textPrimary,
                              ),
                            ),
                            if (selectedTagCount > 0) ...[
                              const SizedBox(width: 6),
                              FluentChip(
                                label: '$selectedTagCount',
                                color: palette.accentForeground,
                                fontSize: 10,
                              ),
                            ],
                          ],
                        ),
                        Text(
                          subtitle,
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.textTertiary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    t.logSourceTotalCount(categoryTotal),
                    style: LogPalette.monoStyle(
                      fontSize: 11,
                      color: AppTheme.textTertiary,
                    ),
                  ),
                  if (tags.isNotEmpty) ...[
                    const SizedBox(width: 4),
                    FluentExpanderChevron(
                      expanded: showTags,
                      onPressed: onToggleExpand,
                      size: 26,
                    ),
                  ],
                ],
              ),
            ),
            if (showTags)
              Container(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(color: palette.rowDivider),
                  ),
                ),
                child: Column(
                  children: tags.map(buildTagRow).toList(),
                ),
              ),
          ],
        ),
      );
    }

    return ContentDialog(
      title: Text(t.logSourceFilterTitle),
      constraints: const BoxConstraints(maxWidth: 440, maxHeight: 540),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextBox(
            controller: _filterCtrl,
            placeholder: s.sourceSearchPlaceholder,
            prefix: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Icon(
                FluentIcons.searchIcon,
                size: 13,
                color: AppTheme.textTertiary,
              ),
            ),
            suffix: _query.isNotEmpty
                ? FluentIconButton(
                    icon: FluentIcons.dismiss_20,
                    onPressed: () {
                      _filterCtrl.clear();
                      setState(() => _query = '');
                    },
                    size: 24,
                    iconSize: 11,
                  )
                : null,
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 10),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FluentInteractiveSurface(
                      onPressed: () {
                        setState(() {
                          _tempSource = null;
                          _tempTags.clear();
                        });
                      },
                      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                      colors: isAll
                          ? FluentInteractionColors.accent()
                          : FluentInteractionColors.card(),
                      border: Border.all(
                        color: isAll
                            ? AppTheme.accentPrimary.withValues(alpha: 0.45)
                            : palette.consoleSurfaceBorder,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            FluentIcons.list,
                            size: 14,
                            color: isAll
                                ? palette.accentForeground
                                : AppTheme.textSecondary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              t.logFilterAllLabel,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight:
                                    isAll ? FontWeight.w600 : FontWeight.w500,
                                color: isAll
                                    ? palette.accentForeground
                                    : AppTheme.textPrimary,
                              ),
                            ),
                          ),
                          Text(
                            t.logSourceTotalCount(totalCount),
                            style: LogPalette.monoStyle(
                              fontSize: 11,
                              color: AppTheme.textTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  buildCategory(
                    categoryKey: 'Kernel',
                    title: t.logSourceCategoryKernel,
                    subtitle: t.logSourceKernelSubtitle(kernelTags.length),
                    icon: FluentIcons.server,
                    tags: kernelTags,
                    expanded: _kernelExpanded,
                    onToggleExpand: () =>
                        setState(() => _kernelExpanded = !_kernelExpanded),
                  ),
                  buildCategory(
                    categoryKey: 'App',
                    title: t.logSourceCategoryApp,
                    subtitle: t.logSourceAppSubtitle(appTags.length),
                    icon: FluentIcons.apps_20,
                    tags: appTags,
                    expanded: _appExpanded,
                    onToggleExpand: () =>
                        setState(() => _appExpanded = !_appExpanded),
                  ),
                  buildCategory(
                    categoryKey: 'System',
                    title: t.logSourceCategorySystem,
                    subtitle: t.logSourceSystemSubtitle(systemTags.length),
                    icon: FluentIcons.system,
                    tags: systemTags,
                    expanded: _systemExpanded,
                    onToggleExpand: () =>
                        setState(() => _systemExpanded = !_systemExpanded),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        Button(
          onPressed: () => Navigator.pop(context),
          child: Text(t.logDialogCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop<LogSourceFilterResult>(
            context,
            (filterSource: _tempSource, filterTags: _tempTags),
          ),
          child: Text(t.logDialogOk),
        ),
      ],
    );
  }
}

/// 时间范围筛选弹窗
Future<LogTimeRangeResult?> showLogTimeRangeDialog({
  required BuildContext context,
  required DateTime? initialStartTime,
  required DateTime? initialEndTime,
}) {
  return showDialog<LogTimeRangeResult>(
    context: context,
    builder: (_) => _TimeRangeDialog(
      initialStartTime: initialStartTime,
      initialEndTime: initialEndTime,
    ),
  );
}

class _TimeRangeDialog extends StatefulWidget {
  const _TimeRangeDialog({
    required this.initialStartTime,
    required this.initialEndTime,
  });

  final DateTime? initialStartTime;
  final DateTime? initialEndTime;

  @override
  State<_TimeRangeDialog> createState() => _TimeRangeDialogState();
}

class _TimeRangeDialogState extends State<_TimeRangeDialog> {
  DateTime? _start;
  DateTime? _end;

  @override
  void initState() {
    super.initState();
    _start = widget.initialStartTime;
    _end = widget.initialEndTime;
  }

  String _formatDateTime(DateTime dt) {
    return '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}:'
        '${dt.second.toString().padLeft(2, '0')}';
  }

  void _selectRecent(Duration duration) {
    setState(() {
      _start = DateTime.now().subtract(duration);
      _end = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final palette = LogPalette.of(context);

    return ContentDialog(
      title: Text(t.logTimeRangeTitle),
      constraints: const BoxConstraints(maxWidth: 420),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t.logTimeRangeQuickSelectLabel,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Button(
                onPressed: () => _selectRecent(const Duration(minutes: 5)),
                child: Text(t.logTimeRangePreset5Min),
              ),
              Button(
                onPressed: () => _selectRecent(const Duration(minutes: 10)),
                child: Text(t.logTimeRangePreset10Min),
              ),
              Button(
                onPressed: () => _selectRecent(const Duration(minutes: 30)),
                child: Text(t.logTimeRangePreset30Min),
              ),
              Button(
                onPressed: () => _selectRecent(const Duration(hours: 1)),
                child: Text(t.logTimeRangePreset1Hour),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: palette.codeWellBackground,
              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
              border: Border.all(color: palette.rowDivider),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Icon(FluentIcons.clock,
                        size: 13, color: AppTheme.textTertiary),
                    const SizedBox(width: 8),
                    Text(
                      t.logTimeRangeStartLabel,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _start != null
                            ? _formatDateTime(_start!)
                            : t.logTimeRangeNotSet,
                        textAlign: TextAlign.right,
                        style: LogPalette.monoStyle(
                          fontSize: 12,
                          color: _start != null
                              ? palette.accentForeground
                              : AppTheme.textTertiary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(FluentIcons.clock,
                        size: 13, color: AppTheme.textTertiary),
                    const SizedBox(width: 8),
                    Text(
                      t.logTimeRangeEndLabel,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _end != null
                            ? _formatDateTime(_end!)
                            : t.logTimeRangeNow,
                        textAlign: TextAlign.right,
                        style: LogPalette.monoStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        Button(
          onPressed: () => Navigator.pop<LogTimeRangeResult>(
            context,
            (startTime: null, endTime: null),
          ),
          child: Text(t.logDialogClear),
        ),
        Button(
          onPressed: () => Navigator.pop(context),
          child: Text(t.logDialogCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop<LogTimeRangeResult>(
            context,
            (startTime: _start, endTime: _end),
          ),
          child: Text(t.logDialogApply),
        ),
      ],
    );
  }
}

/// 高亮规则管理弹窗
Future<void> showLogRegexRulesDialog({
  required BuildContext context,
  required Map<LogHighlightType, bool> builtinRuleEnabled,
  required List<CustomRegexRule> customRules,
  required void Function(LogHighlightType type, bool enabled)
      onToggleBuiltinRule,
  required void Function(int index, bool enabled) onToggleCustomRule,
  required ValueChanged<int> onDeleteCustomRule,
  required ValueChanged<CustomRegexRule> onAddCustomRule,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) {
        final t = AppLocalizations.of(ctx)!;
        final palette = LogPalette.of(ctx);
        final builtinRules = LogPalette.builtinRules(t);

        return ContentDialog(
          title: Row(
            children: [
              Icon(FluentIcons.code, size: 17, color: palette.accentForeground),
              const SizedBox(width: 8),
              Text(t.logRulesDialogTitle),
            ],
          ),
          constraints: const BoxConstraints(maxWidth: 540, maxHeight: 620),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.logRulesBuiltinTitle,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: palette.toolbarBackground,
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                    border: Border.all(color: palette.consoleSurfaceBorder),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < builtinRules.length; i++)
                        _RuleListRow(
                          color: palette.highlightColor(builtinRules[i].type),
                          title: builtinRules[i].name,
                          pattern: builtinRules[i].pattern,
                          enabled:
                              builtinRuleEnabled[builtinRules[i].type] ?? true,
                          showTopDivider: i > 0,
                          onToggle: (v) {
                            onToggleBuiltinRule(builtinRules[i].type, v);
                            setDialogState(() {});
                          },
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      t.logRulesCustomTitle,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    FluentSubtleButton(
                      icon: FluentIcons.add,
                      label: t.logRulesAddButton,
                      filled: true,
                      iconSize: 12,
                      onPressed: () async {
                        final added = await showDialog<CustomRegexRule>(
                          context: ctx,
                          builder: (_) => const _AddCustomRuleDialog(),
                        );
                        if (added != null) {
                          onAddCustomRule(added);
                          setDialogState(() {});
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (customRules.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    decoration: BoxDecoration(
                      color: palette.codeWellBackground,
                      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                      border: Border.all(color: palette.rowDivider),
                    ),
                    child: Center(
                      child: Text(
                        t.logRulesCustomEmpty,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textTertiary,
                        ),
                      ),
                    ),
                  )
                else
                  Container(
                    decoration: BoxDecoration(
                      color: palette.toolbarBackground,
                      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                      border: Border.all(color: palette.consoleSurfaceBorder),
                    ),
                    child: Column(
                      children: [
                        for (var i = 0; i < customRules.length; i++)
                          _RuleListRow(
                            color: customRules[i].highlightColor ??
                                palette.accentForeground,
                            title: customRules[i].name,
                            pattern: customRules[i].pattern,
                            enabled: customRules[i].enabled,
                            showTopDivider: i > 0,
                            onToggle: (v) {
                              onToggleCustomRule(i, v);
                              setDialogState(() {});
                            },
                            onDelete: () {
                              onDeleteCustomRule(i);
                              setDialogState(() {});
                            },
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            Button(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t.logDialogClose),
            ),
          ],
        );
      },
    ),
  );
}

class _RuleListRow extends StatelessWidget {
  const _RuleListRow({
    required this.color,
    required this.title,
    required this.pattern,
    required this.enabled,
    required this.showTopDivider,
    required this.onToggle,
    this.onDelete,
  });

  final Color color;
  final String title;
  final String pattern;
  final bool enabled;
  final bool showTopDivider;
  final ValueChanged<bool> onToggle;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final palette = LogPalette.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        border: showTopDivider
            ? Border(top: BorderSide(color: palette.rowDivider))
            : null,
      ),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2.5),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color:
                        enabled ? AppTheme.textPrimary : AppTheme.textTertiary,
                  ),
                ),
                Text(
                  pattern,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: LogPalette.monoStyle(
                    fontSize: 10.5,
                    color: AppTheme.textTertiary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ToggleSwitch(checked: enabled, onChanged: onToggle),
          if (onDelete != null) ...[
            const SizedBox(width: 4),
            FluentIconButton(
              icon: FluentIcons.delete,
              onPressed: onDelete,
              size: 26,
              iconSize: 13,
              tinted: true,
              accentColor: palette.levelColor(LogLevel.error),
            ),
          ],
        ],
      ),
    );
  }
}

/// 添加自定义高亮规则弹窗（独立 StatefulWidget 管理 Controller 生命周期，内置实时正则测试预览）
class _AddCustomRuleDialog extends StatefulWidget {
  const _AddCustomRuleDialog();

  @override
  State<_AddCustomRuleDialog> createState() => _AddCustomRuleDialogState();
}

class _AddCustomRuleDialogState extends State<_AddCustomRuleDialog> {
  static const List<Color> _presetColors = <Color>[
    Color(0xFF60CDFF),
    Color(0xFF4EC9B0),
    Color(0xFFFBBF24),
    Color(0xFFF87171),
    Color(0xFFC4A7FF),
    Color(0xFF34D399),
    Color(0xFFFB923C),
    Color(0xFFF472B6),
  ];

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _patternController = TextEditingController();
  final TextEditingController _previewController = TextEditingController(
    text: 'task_id=9f8e7d6c5b4a3210 status=200 speed=12.4MB/s',
  );
  Color _selectedColor = _presetColors.first;
  String? _regexError;

  @override
  void dispose() {
    _nameController.dispose();
    _patternController.dispose();
    _previewController.dispose();
    super.dispose();
  }

  RegExp? _compilePattern() {
    final pattern = _patternController.text;
    if (pattern.isEmpty) {
      _regexError = null;
      return null;
    }
    try {
      final reg = RegExp(pattern, caseSensitive: false);
      _regexError = null;
      return reg;
    } catch (e) {
      _regexError = e.toString();
      return null;
    }
  }

  void _submit() {
    final name = _nameController.text.trim();
    final pattern = _patternController.text.trim();
    if (name.isEmpty || pattern.isEmpty) return;

    final compiled = _compilePattern();
    if (compiled == null) {
      setState(() {});
      return;
    }

    Navigator.pop(
      context,
      CustomRegexRule(
        name: name,
        pattern: pattern,
        enabled: true,
        highlightColor: _selectedColor,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final palette = LogPalette.of(context);
    final s = LogConsoleStrings.of(context);

    final compiled = _compilePattern();
    final previewText = _previewController.text;
    final previewMatches = compiled != null && previewText.isNotEmpty
        ? compiled
            .allMatches(previewText)
            .where((m) => m.start < m.end)
            .map((m) => LogHighlightMatch(
                  start: m.start,
                  end: m.end,
                  overrideColor: _selectedColor,
                  type: LogHighlightType.custom,
                ))
            .toList()
        : const <LogHighlightMatch>[];

    final canSubmit = _nameController.text.trim().isNotEmpty &&
        _patternController.text.trim().isNotEmpty &&
        _regexError == null;

    return ContentDialog(
      title: Text(t.logAddRuleTitle),
      constraints: const BoxConstraints(maxWidth: 440),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InfoLabel(
            label: t.logAddRuleNameLabel,
            child: TextBox(
              controller: _nameController,
              placeholder: t.logAddRuleNamePlaceholder,
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(height: 12),
          InfoLabel(
            label: t.logAddRulePatternLabel,
            child: TextBox(
              controller: _patternController,
              placeholder: t.logAddRulePatternPlaceholder,
              style: LogPalette.monoStyle(
                fontSize: 12,
                color: AppTheme.textPrimary,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          if (_regexError != null) ...[
            const SizedBox(height: 6),
            Text(
              t.logAddRuleInvalidMessage(_regexError!),
              style: TextStyle(
                fontSize: 11,
                color: palette.levelColor(LogLevel.error),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            t.logAddRuleColorLabel,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _presetColors.map((color) {
              final selected = color.toARGB32() == _selectedColor.toARGB32();
              return GestureDetector(
                onTap: () => setState(() => _selectedColor = color),
                child: AnimatedContainer(
                  duration: AppTheme.motionFast,
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected
                          ? AppTheme.textPrimary
                          : Colors.transparent,
                      width: 2,
                    ),
                  ),
                  child: selected
                      ? Icon(
                          FluentIcons.checkmark_20,
                          size: 12,
                          color: Colors.black,
                        )
                      : null,
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                s.regexPreviewLabel,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                ),
              ),
              if (compiled != null)
                Text(
                  previewMatches.isNotEmpty
                      ? s.regexPreviewMatches(previewMatches.length)
                      : s.regexPreviewNoMatch,
                  style: LogPalette.monoStyle(
                    fontSize: 10.5,
                    color: previewMatches.isNotEmpty
                        ? palette.liveDotColor
                        : AppTheme.textTertiary,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          TextBox(
            controller: _previewController,
            placeholder: s.regexPreviewPlaceholder,
            style: LogPalette.monoStyle(
              fontSize: 11.5,
              color: AppTheme.textPrimary,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: palette.codeWellBackground,
              borderRadius: BorderRadius.circular(AppTheme.radiusSm),
              border: Border.all(color: palette.rowDivider),
            ),
            child: Text.rich(
              TextSpan(
                style: LogPalette.monoStyle(
                  fontSize: 11.5,
                  color: AppTheme.textPrimary,
                ),
                children: palette.buildHighlightedSpans(
                  message: previewText,
                  matches: previewMatches,
                  textAlpha: 0.94,
                  fontSize: 11.5,
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        Button(
          onPressed: () => Navigator.pop(context),
          child: Text(t.logDialogCancel),
        ),
        FilledButton(
          onPressed: canSubmit ? _submit : null,
          child: Text(t.logRulesAddButton),
        ),
      ],
    );
  }
}

/// 归档导出选项弹窗
Future<void> showLogArchiveDialog({
  required BuildContext context,
  required bool showFullLogView,
  required int bookmarkCount,
  required VoidCallback onExportAll,
  required VoidCallback onExportFiltered,
  required VoidCallback onExportFull,
  required VoidCallback onExportBookmarked,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      final t = AppLocalizations.of(ctx)!;
      final palette = LogPalette.of(ctx);

      Widget option({
        required IconData icon,
        required String label,
        required VoidCallback onTap,
        Color? accent,
      }) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: FluentInteractiveSurface(
            onPressed: () {
              Navigator.pop(ctx);
              onTap();
            },
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            colors: FluentInteractionColors.card(),
            border: Border.all(color: palette.consoleSurfaceBorder),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(icon, size: 15, color: accent ?? palette.accentForeground),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
                Icon(
                  FluentIcons.chevron_right,
                  size: 13,
                  color: AppTheme.textTertiary,
                ),
              ],
            ),
          ),
        );
      }

      return ContentDialog(
        title: Text(t.logArchiveTitle),
        constraints: const BoxConstraints(maxWidth: 380),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              t.logArchivePrompt,
              style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            option(
              icon: FluentIcons.save,
              label: t.logArchiveExportAll,
              onTap: onExportAll,
            ),
            option(
              icon: FluentIcons.filter,
              label: t.logArchiveExportFiltered,
              onTap: onExportFiltered,
            ),
            if (showFullLogView)
              option(
                icon: FluentIcons.text_document,
                label: t.logArchiveExportFull,
                onTap: onExportFull,
              ),
            if (bookmarkCount > 0)
              option(
                icon: FluentIcons.single_bookmark_solid,
                label: t.logArchiveExportBookmarked(bookmarkCount),
                accent: palette.bookmarkColor,
                onTap: onExportBookmarked,
              ),
          ],
        ),
        actions: [
          Button(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t.logDialogCancel),
          ),
        ],
      );
    },
  );
}

/// 清空日志二次确认弹窗
Future<bool> showLogClearConfirmDialog(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final t = AppLocalizations.of(ctx)!;
      final palette = LogPalette.of(ctx);

      return ContentDialog(
        title: Row(
          children: [
            Icon(
              FluentIcons.warning,
              size: 18,
              color: palette.levelColor(LogLevel.error),
            ),
            const SizedBox(width: 8),
            Text(t.logClearConfirmTitle),
          ],
        ),
        content: Text(t.logClearConfirmMessage),
        actions: [
          Button(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t.logDialogCancel),
          ),
          FilledButton(
            style: ButtonStyle(
              backgroundColor:
                  WidgetStateProperty.all(palette.levelColor(LogLevel.error)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t.logClearConfirmButton),
          ),
        ],
      );
    },
  );
  return result == true;
}
