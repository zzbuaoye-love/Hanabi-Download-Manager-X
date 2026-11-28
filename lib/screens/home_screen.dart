import 'dart:ui';
import 'dart:async';
import 'package:fluent_ui/fluent_ui.dart';
import 'dart:io';
import 'package:path/path.dart' as path;
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';
import '../main.dart' show systemTrayService;
import '../utils/fluent_icons.dart' as CustomIcons;
import '../services/integrated_download_service.dart';
import '../services/developer_mode_service.dart';
import '../services/app_logger_service.dart';
import '../services/app_power_mode_service.dart';
import '../services/kernel/kernel_manager.dart';
import '../services/plugin_diagnostic_logger.dart';
import '../services/window_effect_service.dart';
import '../services/window_size_persistence_service.dart';
import '../services/crash_report_service.dart';
import '../services/client_config_service.dart';
import '../services/update_service.dart';
import '../services/performance_monitor_service.dart';
import '../services/main_window_command_service.dart';
import '../models/download_task.dart';
import '../theme/app_theme.dart';
import '../widgets/app_logo.dart';
import '../widgets/animated_notifications.dart';
import '../widgets/page_transition.dart';
import '../widgets/smooth_scroll_wrapper.dart';
import '../l10n/app_localizations.dart';
import 'widgets/download_list.dart';
import 'widgets/add_download_dialog.dart';
import 'widgets/completed_list.dart';
import 'widgets/settings_page.dart';
import 'widgets/plugin_store_page.dart';
import 'widgets/about_page.dart';
import 'widgets/debug/log_page.dart';
import 'widgets/debug/status_page.dart';
import 'widgets/debug/connection_debug_page.dart';
import 'widgets/performance_monitor_page.dart';
import 'widgets/update_dialog.dart';
import 'widgets/plugin_sidebar_page.dart';
import 'widgets/plugin_custom_page.dart';
import '../services/plugin_lifecycle_service.dart';
import '../models/plugin_manifest.dart';

class NavigationItem {
  final String id;
  final IconData? icon;
  final Widget Function(BuildContext context, Color color)? iconBuilder;
  final String title;
  final Widget body;
  final InstalledPlugin? plugin;
  final PluginPageExtension? pageExtension;
  final bool isBottomPlacement;

  NavigationItem({
    required this.id,
    this.icon,
    this.iconBuilder,
    required this.title,
    required this.body,
    this.plugin,
    this.pageExtension,
    this.isBottomPlacement = false,
  }) : assert(icon != null || iconBuilder != null);
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with TickerProviderStateMixin, WindowListener {
  static const String _pageDownloading = 'downloading';
  static const String _pageCompleted = 'completed';
  static const String _pagePlugins = 'plugins';
  static const String _pageLog = 'log';
  static const String _pageStatus = 'status';
  static const String _pagePerformance = 'performance';
  static const String _pageConnectionDebug = 'connection_debug';
  static const String _pageSettings = 'settings';
  static const String _pageAbout = 'about';

  static const Set<String> _debugPageIds = {
    _pageLog,
    _pageStatus,
    _pagePerformance,
    _pageConnectionDebug,
    _pagePlugins,
    _pageSettings,
    _pageAbout,
  };

  static const Set<String> _bottomPageIds = {
    _pagePlugins,
    _pageLog,
    _pageStatus,
    _pagePerformance,
    _pageConnectionDebug,
    _pageSettings,
    _pageAbout,
  };

  int _currentIndex = 0;
  bool _isSidebarExpanded = true;
  late AnimationController _sidebarController;
  late Animation<double> _widthAnimation;
  bool _isMaximized = false;

  // 当前选中的页面标识符与已访问页面集合（懒加载挂载：未访问的重型页不参与构建与侧边栏缩放重排）
  String _currentPageId = _pageDownloading;
  final Set<String> _visitedPageIds = <String>{_pageDownloading};

  // 窗口大小监听与空闲页面分批预热
  Timer? _windowSizeCheckTimer;
  Timer? _prewarmTimer;
  bool _forcedUpdateDialogShown = false;
  int _lastHandledMainWindowCommandToken = 0;
  final PluginDiagnosticLogger _diag = PluginDiagnosticLogger();
  String? _lastPluginNavSignature;
  String? _lastPageContentSignature;

  List<NavigationItem> _getNavItems(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final isChinese =
        Localizations.localeOf(context).languageCode.toLowerCase().startsWith(
              'zh',
            );
    // 使用 select 只监听影响导航列表的字段
    final showLogPage =
        context.select<DeveloperModeService, bool>((s) => s.showLogPage);
    final showStatusPage =
        context.select<DeveloperModeService, bool>((s) => s.showStatusPage);
    final showPerformanceMonitorPage =
        context.select<DeveloperModeService, bool>(
            (s) => s.showPerformanceMonitorPage);
    final showConnectionDebugPage = context
        .select<DeveloperModeService, bool>((s) => s.showConnectionDebugPage);

    final pluginService = context.watch<PluginLifecycleService>();

    // Resolve an enabled plugin page that replaces the built-in completed
    // page (highest manifest priority wins).
    InstalledPlugin? completedOverridePlugin;
    PluginPageExtension? completedOverridePage;
    for (final plugin in pluginService.plugins) {
      if (!plugin.enabled) continue;
      for (final page in plugin.manifest.pageExtensions) {
        if (page.replaces != _pageCompleted) continue;
        if (completedOverridePlugin == null ||
            plugin.manifest.priority >
                completedOverridePlugin.manifest.priority) {
          completedOverridePlugin = plugin;
          completedOverridePage = page;
        }
      }
    }

    NavigationItem completedItem;
    if (completedOverridePlugin != null && completedOverridePage != null) {
      final overrideIconRaw = completedOverridePage.icon;
      final overrideIcon = overrideIconRaw == null
          ? null
          : _resolvePluginNavIcon(completedOverridePlugin, overrideIconRaw);
      completedItem = NavigationItem(
        id: _pageCompleted,
        icon: overrideIcon?.builder != null
            ? null
            : (overrideIcon?.icon ?? CustomIcons.FluentIcons.completed_solid),
        iconBuilder: overrideIcon?.builder,
        title: completedOverridePage.title.isNotEmpty
            ? completedOverridePage.title
            : t.homeNavCompleted,
        body: PluginCustomPage(
          key: ValueKey(
            'plugin_page_${completedOverridePlugin.id}_${completedOverridePage.id}',
          ),
          plugin: completedOverridePlugin,
          page: completedOverridePage,
          isChinese: isChinese,
        ),
      );
    } else {
      completedItem = NavigationItem(
        id: _pageCompleted,
        icon: CustomIcons.FluentIcons.completed_solid,
        title: t.homeNavCompleted,
        body: const CompletedList(),
      );
    }

    final items = <NavigationItem>[
      NavigationItem(
        id: _pageDownloading,
        icon: CustomIcons.FluentIcons.download,
        title: t.homeNavDownloading,
        body: const DownloadList(),
      ),
      completedItem,
      NavigationItem(
        id: _pagePlugins,
        icon: CustomIcons.FluentIcons.app_icon_default,
        title: isChinese ? '插件' : 'Plugins',
        body: const PluginStorePage(key: ValueKey('plugin_store_page')),
      ),
    ];

    // Inject plugin sidebar panels and standalone plugin pages
    final pluginNavIds = <String>[];
    if (completedOverridePlugin != null && completedOverridePage != null) {
      pluginNavIds.add(
        '${completedOverridePlugin.id}:replaces:${completedOverridePage.id}',
      );
    }
    for (final plugin in pluginService.plugins) {
      if (!plugin.enabled) continue;

      if (plugin.manifest.uiExtensions?['sidebar']?.isNotEmpty == true) {
        pluginNavIds
            .add('${plugin.id}:${plugin.manifest.sidebarPlacement.name}');
        final iconParts = _resolvePluginNavIcon(plugin, plugin.manifest.icon);
        items.add(
          NavigationItem(
            id: 'plugin_${plugin.id}',
            icon: iconParts.icon,
            iconBuilder: iconParts.builder,
            title: plugin.name,
            body: const SizedBox.shrink(),
            plugin: plugin,
            isBottomPlacement: plugin.manifest.sidebarPlacement ==
                PluginSidebarPlacement.bottom,
          ),
        );
      }

      for (final page in plugin.manifest.pageExtensions) {
        if (page.replaces != null) continue; // replacements handled above
        pluginNavIds.add('${plugin.id}:page:${page.id}:${page.placement.name}');
        final iconParts =
            _resolvePluginNavIcon(plugin, page.icon ?? plugin.manifest.icon);
        items.add(
          NavigationItem(
            id: 'plugin_page_${plugin.id}_${page.id}',
            icon: iconParts.icon,
            iconBuilder: iconParts.builder,
            title: page.title.isNotEmpty ? page.title : plugin.name,
            body: const SizedBox.shrink(),
            plugin: plugin,
            pageExtension: page,
            isBottomPlacement: page.placement == PluginSidebarPlacement.bottom,
          ),
        );
      }
    }
    final pluginNavSignature = pluginNavIds.join('|');
    if (_lastPluginNavSignature != pluginNavSignature) {
      _lastPluginNavSignature = pluginNavSignature;
      _diag.mark('home.pluginNav.changed', data: <String, Object?>{
        'pluginNavIds': pluginNavIds,
        'allPlugins': pluginService.plugins
            .map((plugin) => <String, Object?>{
                  'id': plugin.id,
                  'enabled': plugin.enabled,
                  'state': plugin.state.name,
                  'hasSidebar':
                      plugin.manifest.uiExtensions?['sidebar']?.isNotEmpty ==
                          true,
                  'sidebarPlacement': plugin.manifest.sidebarPlacement.name,
                })
            .toList(),
      });
    }

    final bottomItems = <NavigationItem>[];

    if (showLogPage) {
      bottomItems.add(NavigationItem(
        id: _pageLog,
        icon: CustomIcons.FluentIcons.document,
        title: t.homeNavLog,
        body: const LogPage(key: ValueKey('log_page')),
      ));
    }

    if (showStatusPage) {
      bottomItems.add(NavigationItem(
        id: _pageStatus,
        icon: CustomIcons.FluentIcons.health,
        title: t.homeNavStatus,
        body: const StatusPage(key: ValueKey('status_page')),
      ));
    }

    // 性能监控页面
    if (showPerformanceMonitorPage) {
      bottomItems.add(NavigationItem(
        id: _pagePerformance,
        icon: CustomIcons.FluentIcons.speed_high,
        title: t.homeNavPerformance,
        body: const PerformanceMonitorPage(
            key: ValueKey('performance_monitor_page')),
      ));
    }

    // 连接调试页面
    if (showConnectionDebugPage) {
      bottomItems.add(NavigationItem(
        id: _pageConnectionDebug,
        icon: CustomIcons.FluentIcons.plug_disconnected,
        title: t.homeNavConnectionDebug,
        body: const ConnectionDebugPage(key: ValueKey('connection_debug_page')),
      ));
    }

    bottomItems.addAll([
      NavigationItem(
        id: _pageSettings,
        icon: CustomIcons.FluentIcons.settings,
        title: t.homeNavSettings,
        body: const SettingsPage(key: ValueKey('settings_page')),
      ),
      NavigationItem(
        id: _pageAbout,
        icon: CustomIcons.FluentIcons.info,
        title: t.homeNavAbout,
        body: const AboutPage(key: ValueKey('about_page')),
      ),
    ]);

    return [...items, ...bottomItems];
  }

  bool _isBottomNavItem(NavigationItem item) {
    return _bottomPageIds.contains(item.id) || item.isBottomPlacement;
  }

  /// Resolves a plugin-provided icon reference (`fluent:<name>` or a relative
  /// image path inside the plugin directory) into nav item icon parts.
  ({IconData? icon, Widget Function(BuildContext, Color)? builder})
      _resolvePluginNavIcon(InstalledPlugin plugin, String? iconRaw) {
    IconData? iconData;
    Widget Function(BuildContext, Color)? iconBuilder;

    if (iconRaw != null && iconRaw.isNotEmpty) {
      if (iconRaw.startsWith('fluent:')) {
        iconData = CustomIcons.FluentIcons.getIcon(iconRaw.substring(7));
      } else {
        // treat as a local file inside plugin.directory
        iconBuilder = (context, color) {
          final iconFile = File(path.join(plugin.directory, iconRaw));
          if (!iconFile.existsSync()) {
            _diag.mark(
              'home.pluginIcon.missing',
              pluginId: plugin.id,
              data: <String, Object?>{'path': iconFile.path},
            );
            return Icon(CustomIcons.FluentIcons.app_icon_default,
                size: 16, color: color);
          }
          return Image.file(
            iconFile,
            width: 16,
            height: 16,
            color: color,
            errorBuilder: (context, error, stackTrace) {
              _diag.error(
                'home.pluginIcon.error',
                error,
                pluginId: plugin.id,
                stackTrace: stackTrace,
                data: <String, Object?>{'path': iconFile.path},
              );
              return Icon(CustomIcons.FluentIcons.app_icon_default,
                  size: 16, color: color);
            },
          );
        };
      }
    } else {
      iconData = CustomIcons.FluentIcons.app_icon_default;
    }

    return (icon: iconData, builder: iconBuilder);
  }

  @override
  void initState() {
    super.initState();
    AppLoggerService().info('App', 'HomeScreen initialized');
    systemTrayService.onExitRequested = _confirmExitRequest;
    mainWindowCommandService.addListener(_handleMainWindowCommand);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkWindowEffectCrashRecovery();
      unawaited(_showPendingCrashReportIfNeeded());
    });

    // 侧边栏动画控制器。导航项内部也读取同一进度，避免宽度变化时切换两套布局造成跳帧感。
    _sidebarController = AnimationController(
      duration: const Duration(milliseconds: 280),
      vsync: this,
    );

    // 宽度动画：0 为展开，1 为收缩。
    _widthAnimation = Tween<double>(begin: 200, end: 52).animate(
      CurvedAnimation(
        parent: _sidebarController,
        curve: Curves.easeInOutCubicEmphasized,
        reverseCurve: Curves.easeInOutCubicEmphasized,
      ),
    );

    // 从配置中读取默认侧边栏状态
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadSidebarState();
      _startWindowSizeMonitoring();
      _checkForUpdates();
      _handleMainWindowCommand();
      _scheduleIdlePagePrewarm();
    });
    windowManager.addListener(this);
    _initIsMaximized();
  }

  Future<void> _initIsMaximized() async {
    bool isMaximized = await windowManager.isMaximized();
    if (mounted) {
      setState(() {
        _isMaximized = isMaximized;
      });
    }
  }

  @override
  void onWindowMaximize() {
    if (mounted) {
      setState(() {
        _isMaximized = true;
      });
    }
  }

  @override
  void onWindowUnmaximize() {
    if (mounted) {
      setState(() {
        _isMaximized = false;
      });
    }
  }

  @override
  void onWindowRestore() {
    unawaited(_initIsMaximized());
  }

  /// 检查更新并显示通知
  Future<void> _checkForUpdates() async {
    try {
      final updateService = Provider.of<UpdateService>(context, listen: false);

      // 检查是否应该自动检查更新
      final shouldCheck = await updateService.shouldAutoCheck();
      if (!shouldCheck) {
        AppLoggerService().info('Update', '跳过自动更新检查');
        return;
      }

      // 执行更新检查
      final hasUpdate = await updateService.checkForUpdates();

      // 如果有更新，显示通知
      if (hasUpdate && mounted) {
        final availableUpdate = updateService.availableUpdate;
        if (availableUpdate != null) {
          final t = AppLocalizations.of(context)!;
          final currentVersion = updateService.currentVersion;
          final newVersion = availableUpdate.version;
          final isZh = Localizations.localeOf(context).languageCode == 'zh';

          if (updateService.isForcedUpdate) {
            NotificationManager.of(context)?.showError(
              t.homeUpdateFoundTitle,
              message:
                  '${t.homeUpdateFoundMessage(currentVersion, newVersion)}${isZh ? '（强制更新）' : ' (Forced update)'}',
            );

            if (!_forcedUpdateDialogShown) {
              _forcedUpdateDialogShown = true;
              await showDialog<void>(
                context: context,
                barrierDismissible: false,
                builder: (dialogContext) => PopScope(
                  canPop: false,
                  child: UpdateDialog(
                    updateInfo: availableUpdate,
                    currentVersion: currentVersion,
                  ),
                ),
              );
            }
          } else if (updateService.isRecommendedUpdate) {
            NotificationManager.of(context)?.showInfo(
              t.homeUpdateFoundTitle,
              message:
                  '${t.homeUpdateFoundMessage(currentVersion, newVersion)}${isZh ? '（推荐更新）' : ' (Recommended)'}',
            );
          } else {
            NotificationManager.of(context)?.showInfo(
              t.homeUpdateFoundTitle,
              message: t.homeUpdateFoundMessage(currentVersion, newVersion),
            );
          }

          AppLoggerService().info(
            'Update',
            '发现新版本: $newVersion，紧急程度=${availableUpdate.urgency.name}',
          );
        }
      }
    } catch (e) {
      AppLoggerService().error('Update', '检查更新失败: $e');
    }
  }

  void _loadSidebarState() {
    try {
      final config = Provider.of<ClientConfigService>(context, listen: false);
      final defaultExpanded = config.getSidebarDefaultExpanded();

      setState(() {
        _isSidebarExpanded = defaultExpanded;
      });

      // 设置动画状态
      if (defaultExpanded) {
        _sidebarController.value = 0; // 展开状态
      } else {
        _sidebarController.value = 1; // 收缩状态
      }

      AppLoggerService().info('App',
          'Sidebar default state loaded: ${defaultExpanded ? "expanded" : "collapsed"}');
    } catch (e) {
      AppLoggerService().error('App', 'Failed to load sidebar state: $e');
      // 如果加载失败，使用默认展开状态
      _isSidebarExpanded = true;
      _sidebarController.value = 0;
    }
  }

  void _checkWindowEffectCrashRecovery() {
    if (!mounted) return;
    final windowEffect = context.read<WindowEffectService>();
    if (windowEffect.recoveredFromCrash) {
      final isZh =
          Localizations.localeOf(context).languageCode.startsWith('zh');
      NotificationManager.of(context)?.showWarning(
        isZh ? '已回退窗口特效' : 'Window Effect Reverted',
        message: isZh
            ? '检测到上次尝试开启亚克力(Acrylic)效果时导致了应用崩溃，已为您自动回退到云母(Mica)效果以保证正常运行。'
            : 'Detected a crash when trying to enable Acrylic effect last time. Automatically reverted to Mica effect to ensure stability.',
      );
      windowEffect.clearCrashRecoveryFlag();
    }
  }

  Future<void> _showPendingCrashReportIfNeeded() async {
    if (!mounted || !Platform.isWindows) return;

    final crashReportService = context.read<CrashReportService>();
    final report = crashReportService.pendingReport;
    if (report == null) return;

    final isZh =
        Localizations.localeOf(context).languageCode.toLowerCase().startsWith(
              'zh',
            );
    final title = isZh ? '检测到上次系统层崩溃' : 'Native Crash Detected';
    final description = isZh
        ? 'Hanabi 上次不是正常退出，而是在 Windows/native 层被终止。下面是启动器在崩溃瞬间保存的报告，能帮助判断是窗口特效、Flutter 引擎、插件还是系统 DLL 触发的问题。'
        : 'Hanabi did not exit normally last time. It was terminated in the Windows/native layer. The report below was written at crash time and can help identify whether window effects, the Flutter engine, plugins, or system DLLs were involved.';
    final openFolderLabel = isZh ? '打开报告目录' : 'Open Report Folder';
    final closeLabel = isZh ? '我知道了' : 'OK';

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => ContentDialog(
        constraints: const BoxConstraints(maxWidth: 620),
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(description),
            const SizedBox(height: 14),
            Text(
              report.userFacingReason(isChinese: isZh),
              style: FluentTheme.of(dialogContext).typography.bodyStrong,
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.bgLayer2.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: SelectableText(
                _formatCrashReportDetails(report, isZh: isZh),
                style: const TextStyle(
                  fontFamily: 'Consolas',
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
        actions: [
          Button(
            onPressed: () => unawaited(_openCrashReportDirectory(report)),
            child: Text(openFolderLabel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(closeLabel),
          ),
        ],
      ),
    );

    await crashReportService.acknowledgePendingReport();
  }

  String _formatCrashReportDetails(
    CrashReport report, {
    required bool isZh,
  }) {
    final lines = <String>[
      '${isZh ? '类型' : 'Type'}: ${report.kindLabel(isChinese: isZh)}',
      if (report.timestampLocal.isNotEmpty)
        '${isZh ? '时间' : 'Time'}: ${report.timestampLocal}',
      if (report.exceptionCode != null)
        '${isZh ? '异常代码' : 'Exception code'}: ${report.exceptionCode}',
      if (report.exceptionAddress != null)
        '${isZh ? '异常地址' : 'Exception address'}: ${report.exceptionAddress}',
      if (report.processId != null)
        '${isZh ? '进程 ID' : 'Process ID'}: ${report.processId}',
      if (report.threadId != null)
        '${isZh ? '线程 ID' : 'Thread ID'}: ${report.threadId}',
      if (report.modulePath != null)
        '${isZh ? '程序路径' : 'Module'}: ${report.modulePath}',
      if (report.reportPath.isNotEmpty)
        '${isZh ? '报告文件' : 'Report'}: ${report.reportPath}',
    ];
    return lines.join('\n');
  }

  Future<void> _openCrashReportDirectory(CrashReport report) async {
    final directoryPath = report.crashDirectory.isNotEmpty
        ? report.crashDirectory
        : context.read<CrashReportService>().crashDirectory.path;
    try {
      final directory = Directory(directoryPath);
      if (!await directory.exists()) {
        await directory.create(recursive: true);
      }
      await Process.start(
        'explorer',
        [directory.path.replaceAll('/', '\\')],
        mode: ProcessStartMode.detached,
      );
    } catch (e) {
      if (!mounted) return;
      final isZh =
          Localizations.localeOf(context).languageCode.toLowerCase().startsWith(
                'zh',
              );
      NotificationManager.of(context)?.showError(
        isZh ? '无法打开崩溃报告目录' : 'Unable to open crash report folder',
        message: e.toString(),
      );
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    if (identical(systemTrayService.onExitRequested, _confirmExitRequest)) {
      systemTrayService.onExitRequested = null;
    }
    mainWindowCommandService.removeListener(_handleMainWindowCommand);
    _sidebarController.dispose();
    _windowSizeCheckTimer?.cancel();
    _prewarmTimer?.cancel();
    super.dispose();
  }

  /// 首帧稳定后，在空闲时段逐页预热常用页面（避免首次点击时现场构建千行子树）
  void _scheduleIdlePagePrewarm() {
    const prewarmQueue = <String>[
      _pageCompleted,
      _pageSettings,
      _pagePlugins,
      _pageLog,
    ];
    var cursor = 0;

    void step() {
      if (!mounted) return;
      if (AppPowerModeService().isBackground) return;
      while (cursor < prewarmQueue.length &&
          _visitedPageIds.contains(prewarmQueue[cursor])) {
        cursor++;
      }
      if (cursor >= prewarmQueue.length) return;

      final targetId = prewarmQueue[cursor++];
      setState(() {
        _visitedPageIds.add(targetId);
      });
      if (cursor < prewarmQueue.length) {
        _prewarmTimer = Timer(const Duration(milliseconds: 220), step);
      }
    }

    _prewarmTimer = Timer(const Duration(milliseconds: 450), step);
  }

  void _handleMainWindowCommand() {
    final command = mainWindowCommandService.pendingCommand;
    final token = mainWindowCommandService.commandToken;
    if (command == null || token == _lastHandledMainWindowCommandToken) {
      return;
    }

    _lastHandledMainWindowCommandToken = token;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }

      switch (command.type) {
        case MainWindowCommandType.showDownloadingPage:
          _openDownloadingPage();
          break;
        case MainWindowCommandType.openAddDownloadDialog:
          _openDownloadingPage();
          _showAddDownloadDialog(context);
          break;
      }
      mainWindowCommandService.consume(token);
    });
  }

  void _openDownloadingPage() {
    final navItems = _getNavItems(context);
    final downloadingIndex =
        navItems.indexWhere((item) => item.id == _pageDownloading);
    if (downloadingIndex == -1) {
      return;
    }
    setState(() {
      _currentIndex = downloadingIndex;
      _currentPageId = _pageDownloading;
      _visitedPageIds.add(_pageDownloading);
    });
  }

  /// 启动窗口大小监听
  void _startWindowSizeMonitoring() {
    _windowSizeCheckTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!mounted) return;
      // 窗口不可见时尺寸不可能变化，这一趟原生查询纯属浪费。
      if (AppPowerModeService().isBackground) return;
      unawaited(_checkAndSaveWindowSize());
    });
  }

  /// 检查并保存窗口大小
  Future<void> _checkAndSaveWindowSize() async {
    if (!mounted) return;

    try {
      final config = Provider.of<ClientConfigService>(context, listen: false);
      await windowSizePersistenceService.save(config);
    } catch (e) {
      AppLoggerService().error('App', 'Failed to save window size: $e');
    }
  }

  void _toggleSidebar() {
    setState(() {
      _isSidebarExpanded = !_isSidebarExpanded;
      if (_isSidebarExpanded) {
        _sidebarController.reverse();
      } else {
        _sidebarController.forward();
      }
    });
  }

  Future<bool> _confirmExitRequest() async {
    if (!mounted) return true;

    final downloadService =
        Provider.of<IntegratedDownloadService>(context, listen: false);
    final activeTasks = downloadService.tasks
        .where((task) =>
            task.status == DownloadStatus.downloading ||
            task.status == DownloadStatus.merging)
        .toList(growable: false);

    if (activeTasks.isEmpty) {
      return true;
    }

    final wasVisible = await windowManager.isVisible();
    if (!wasVisible) {
      await systemTrayService.showMainWindow();
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }

    if (!mounted) return true;

    final t = AppLocalizations.of(context)!;
    final shouldExit = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => ContentDialog(
            title: Text(t.exitWithActiveDownloadsTitle),
            content: Text(
              t.exitWithActiveDownloadsMessage(activeTasks.length),
            ),
            actions: [
              Button(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(t.exitWithActiveDownloadsCancelButton),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(t.exitWithActiveDownloadsConfirmButton),
              ),
            ],
          ),
        ) ??
        false;

    if (!shouldExit && !wasVisible) {
      systemTrayService.hideMainWindow();
    }

    return shouldExit;
  }

  @override
  Widget build(BuildContext context) {
    // 追踪重建
    PerformanceMonitorService().trackRebuild('HomeScreen');
    AppTheme.applyFluentTheme(FluentTheme.of(context));

    // 窗口最小化时 Windows 会给极小尺寸（约 160x28），跳过布局避免溢出
    final windowSize = MediaQuery.of(context).size;
    if (windowSize.height < 100) {
      return const SizedBox.shrink();
    }

    final navItems = _getNavItems(context);
    final kernelManagerIsRunning =
        context.select<KernelManager, bool>((s) => s.isRunning);

    final windowEffect = context.watch<WindowEffectService>();
    final material = windowEffect.presentation(
      solidShell: AppTheme.shellBackground,
      solidContent: AppTheme.bgBase,
    );
    final isWin11Effect =
        windowEffect.isWindows11 && material.usesNativeBackdrop;

    // The title bar, navigation rail, and content pane consume one immutable
    // material snapshot so a rebuild cannot put them in different modes.
    final commandingColor = material.commandingLayerColor;
    final shellColor = material.windowColor;

    // Keep nav index in sync when items are added/removed.
    final correctIndex =
        navItems.indexWhere((item) => item.id == _currentPageId);

    if (correctIndex != -1) {
      _currentIndex = correctIndex;
    } else {
      if (_currentPageId.startsWith('plugin_')) {
        final pluginsIndex =
            navItems.indexWhere((item) => item.id == _pagePlugins);
        if (pluginsIndex != -1) {
          _currentIndex = pluginsIndex;
          _currentPageId = _pagePlugins;
        }
      }
      if (_currentIndex >= navItems.length) {
        _currentIndex = navItems.isNotEmpty ? navItems.length - 1 : 0;
      }
      if (navItems.isNotEmpty) {
        _currentPageId = navItems[_currentIndex].id;
      }
    }
    _visitedPageIds.add(_currentPageId);

    final shellCornerRadius = windowEffect.usesCustomWindowClip &&
            windowEffect.roundedCornersEnabled &&
            !_isMaximized
        ? windowEffect.windowCornerRadius
        : 0.0;

    // Avoid ClipRRect when radius is 0 — saveLayer can kill DWM transparency.
    Widget shellBody = Column(
      children: [
        ColoredBox(
          color: commandingColor,
          child: _buildUnifiedTitleBar(context),
        ),
        Expanded(
          child: Row(
            children: [
              _buildEdgeSidebar(context, navItems, commandingColor),
              Expanded(
                child: _buildContentArea(
                  context,
                  material,
                  kernelManagerIsRunning,
                  navItems,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    Widget shellContent = ColoredBox(
      color: shellColor,
      child: shellBody,
    );

    if (shellCornerRadius > 0) {
      shellContent = ClipRRect(
        borderRadius: BorderRadius.circular(shellCornerRadius),
        child: shellContent,
      );
    }

    // Win10 only: light BackdropFilter. Never on Win11.
    final shellSigma = material.legacyBlurSigma;
    if (shellSigma > 0 && !isWin11Effect) {
      shellContent = RepaintBoundary(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: shellSigma, sigmaY: shellSigma),
          child: shellContent,
        ),
      );
    }

    return shellContent;
  }

  /// 内容区域 - 根据窗口效果设置决定是否使用模糊
  Widget _buildContentArea(
    BuildContext context,
    WindowMaterialPresentation material,
    bool kernelManagerIsRunning,
    List<NavigationItem> navItems,
  ) {
    final useBackdrop = material.usesNativeBackdrop;
    final contentColor = material.contentLayerColor;

    const contentBorderRadius = BorderRadius.only(
      topLeft: Radius.circular(8),
    );
    final pageTransitionStyle = AppPageTransitionStyle.fromStorageValue(
      context.select<ClientConfigService, String>(
        (config) => config.getPageTransitionStyle(),
      ),
    );
    final pageContent = _buildPageContent(
      kernelManagerIsRunning,
      navItems,
      pageTransitionStyle,
    );

    if (!useBackdrop) {
      return Container(
        decoration: BoxDecoration(
          color: AppTheme.bgBase,
          borderRadius: contentBorderRadius,
        ),
        clipBehavior: Clip.antiAlias,
        child: pageContent,
      );
    }

    // 优化：移除内容区独立的 BackdropFilter，由外层 shell 统一处理模糊
    // 保持 Clip.antiAlias 让左上 8px 圆角在 Mica/Acrylic 上平滑无锯齿且不引入 saveLayer
    final contentContainer = Container(
      decoration: BoxDecoration(
        color: contentColor,
        borderRadius: contentBorderRadius,
      ),
      clipBehavior: Clip.antiAlias,
      child: pageContent,
    );

    return contentContainer;
  }

  /// 统一的顶部标题栏 - 横跨整个窗口
  Widget _buildUnifiedTitleBar(BuildContext context) {
    final windowWidth = MediaQuery.of(context).size.width;
    final isMicroWidth = windowWidth < 200;
    final menuWidth = isMicroWidth ? 40.0 : 44.0;
    final menuButtonSize = isMicroWidth ? 24.0 : 28.0;
    final menuIconSize = isMicroWidth ? 12.0 : 14.0;
    final logoSize = isMicroWidth ? 16.0 : 20.0;
    final logoSpacing = isMicroWidth ? 4.0 : 6.0;

    final titleBarContent = SizedBox(
      height: 48,
      // 不设独立背景色，由外层 shell 背景提供
      child: Row(
        children: [
          // 左侧：汉堡菜单
          SizedBox(
            width: menuWidth,
            child: Center(
              child: SizedBox(
                width: menuButtonSize,
                height: menuButtonSize,
                child: Button(
                  onPressed: _toggleSidebar,
                  style: ButtonStyle(
                    padding: WidgetStateProperty.all(EdgeInsets.zero),
                    backgroundColor: WidgetStateProperty.resolveWith((states) {
                      if (states.isHovered) {
                        return AppTheme.shellHoverBackground.withValues(
                          alpha: 0.5 + AppTheme.lightProgress * 0.35,
                        );
                      }
                      return Colors.transparent;
                    }),
                    shape: WidgetStateProperty.all(
                      RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                        side: BorderSide.none,
                      ),
                    ),
                  ),
                  child: Icon(
                    CustomIcons.FluentIcons.global_nav_button,
                    size: menuIconSize,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
            ),
          ),
          // 中间：Logo + 标题 + 可拖动区域
          Expanded(
            child: DragToMoveArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final showLogo = constraints.maxWidth >= 140;
                  return Row(
                    children: [
                      if (showLogo) ...[
                        SizedBox(width: logoSpacing + 2),
                        Container(
                          width: logoSize,
                          height: logoSize,
                          decoration: const BoxDecoration(),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Transform.scale(
                              scale: 1.0,
                              child: AppLogo(
                                width: logoSize,
                                height: logoSize,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(width: logoSpacing + 4),
                      ],
                      Expanded(
                        child: Text(
                          AppLocalizations.of(context)!.appTitle,
                          style: FluentTheme.of(context)
                              .typography
                              .caption
                              ?.copyWith(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                                letterSpacing: 0.3,
                              ),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
          // 右侧：操作按钮（不抢占拖动区域空间）
          _buildTitleBarActions(context, compactButtons: isMicroWidth),
        ],
      ),
    );

    // 优化：降低模糊强度从10到6，减少GPU负担
    // 不再单独模糊标题栏，由外层 shell 统一处理
    return titleBarContent;
  }

  /// 标题栏右侧操作按钮
  Widget _buildTitleBarActions(BuildContext context,
      {bool compactButtons = false}) {
    // 基于窗口宽度做响应式，不依赖父级约束
    final windowWidth = MediaQuery.of(context).size.width;
    final isNarrow = windowWidth < 800;
    final isVeryNarrow = windowWidth < 650;
    final isUltraNarrow = windowWidth < 500;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 统计信息 - 窄屏时隐藏
        if (!isNarrow) ...[
          _buildStatsChip(),
          const SizedBox(width: 12),
        ],
        // 新建按钮 - 极窄时隐藏
        if (!isUltraNarrow) ...[
          if (isVeryNarrow)
            _buildCompactNewTaskButton(context)
          else
            _buildNewTaskButton(context),
          const SizedBox(width: 8),
        ],
        // 托盘按钮 - 极窄时隐藏
        if (!isUltraNarrow) ...[
          _buildAnimatedTrayButton(context),
          const SizedBox(width: 8),
        ],
        // 窗口控制按钮（始终显示）
        _buildWindowButtons(context, compact: compactButtons),
      ],
    );
  }

  Widget _buildPageContent(
    bool kernelManagerIsRunning,
    List<NavigationItem> navItems,
    AppPageTransitionStyle pageTransitionStyle,
  ) {
    final isKernelRunning = kernelManagerIsRunning;

    // Safety clamp: navItems may have changed since _currentIndex was set
    if (navItems.isEmpty) {
      return const SizedBox.shrink();
    }
    if (_currentIndex >= navItems.length) {
      _currentIndex = navItems.length - 1;
    }

    // 如果内核正在运行，或者当前页面是调试页面（日志、状态、性能监控、连接调试等），直接显示页面
    final currentItem = navItems[_currentIndex];
    final currentPageId = currentItem.id;
    final isDebugPage = _debugPageIds.contains(currentPageId);
    final isPluginPage = currentItem.plugin != null;

    if (isKernelRunning || isDebugPage || isPluginPage) {
      final plugin = currentItem.plugin;
      if (plugin != null) {
        final isChinese = Localizations.localeOf(context)
            .languageCode
            .toLowerCase()
            .startsWith('zh');

        final pageExtension = currentItem.pageExtension;
        if (pageExtension != null) {
          _markPageContent(
            'pluginPage:${plugin.id}:${pageExtension.id}',
            <String, Object?>{
              'currentIndex': _currentIndex,
              'currentPageId': currentPageId,
              'pluginId': plugin.id,
              'pageId': pageExtension.id,
              'provider': pageExtension.provider,
              'enabled': plugin.enabled,
            },
          );
          return RepaintBoundary(
            child: KeyedSubtree(
              key: ValueKey(
                'plugin_${plugin.id}_page_${pageExtension.id}_active',
              ),
              child: PluginCustomPage(
                plugin: plugin,
                page: pageExtension,
                isChinese: isChinese,
              ),
            ),
          );
        }

        _markPageContent(
          'plugin:${plugin.id}',
          <String, Object?>{
            'currentIndex': _currentIndex,
            'currentPageId': currentPageId,
            'pluginId': plugin.id,
            'directory': plugin.directory,
            'state': plugin.state.name,
            'enabled': plugin.enabled,
          },
        );
        return RepaintBoundary(
          child: KeyedSubtree(
            key: ValueKey('plugin_${plugin.id}_active_page'),
            child: PluginSidebarPage(
              plugin: plugin,
              isChinese: isChinese,
            ),
          ),
        );
      }

      final pageItems =
          navItems.where((item) => item.plugin == null).toList(growable: false);
      final stackIndex = pageItems.indexWhere(
        (item) => item.id == currentPageId,
      );
      final safeStackIndex = stackIndex == -1
          ? pageItems.indexWhere((item) => item.id == _pagePlugins)
          : stackIndex;
      if (safeStackIndex == -1) {
        _markPageContent(
          'stack:missing:$currentPageId',
          <String, Object?>{
            'currentIndex': _currentIndex,
            'currentPageId': currentPageId,
            'pageIds': pageItems.map((item) => item.id).toList(),
          },
        );
        return const SizedBox.shrink();
      }

      _markPageContent(
        'stack:${pageItems[safeStackIndex].id}',
        <String, Object?>{
          'currentIndex': _currentIndex,
          'currentPageId': currentPageId,
          'safeStackIndex': safeStackIndex,
          'pageIds': pageItems.map((item) => item.id).toList(),
        },
      );
      return AnimatedIndexedStack(
        index: safeStackIndex,
        duration: WinUiEntranceMotion.duration,
        curve: WinUiEntranceMotion.curve,
        style: pageTransitionStyle,
        children: [
          for (var index = 0; index < pageItems.length; index++)
            KeyedSubtree(
              key: ValueKey(pageItems[index].id),
              child: (index == safeStackIndex ||
                      _visitedPageIds.contains(pageItems[index].id))
                  ? RepaintBoundary(child: pageItems[index].body)
                  : const SizedBox.shrink(),
            ),
        ],
      );
    }

    // 否则显示加载动画
    return _buildLoadingIndicator();
  }

  void _markPageContent(String signature, Map<String, Object?> data) {
    if (_lastPageContentSignature == signature) {
      return;
    }
    _lastPageContentSignature = signature;
    _diag.mark('home.pageContent.changed', data: data);
  }

  Widget _buildLoadingIndicator() {
    return Consumer<KernelManager>(
      builder: (context, kernelManager, child) {
        final progress = kernelManager.startupProgress;
        final status = kernelManager.startupStatus;

        final percentage = (progress * 100).toInt();

        return Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 450),
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: AppTheme.cardBackground(darkAlpha: 0.6, lightAlpha: 0.6),
              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
              border: Border.all(
                color: AppTheme.borderSubtle.withValues(alpha: 0.5),
              ),
            ),
            child: SmoothSingleChildScrollView(
              config: SmoothScrollConfig.fast,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ProgressRing(),
                  const SizedBox(height: 20),
                  Text(
                    AppLocalizations.of(context)!.homeKernelStartingTitle,
                    style: TextStyle(
                      color: AppTheme.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (status.isNotEmpty)
                    Text(
                      status,
                      style: TextStyle(
                        color: AppTheme.textSecondary,
                        fontSize: 13,
                      ),
                    )
                  else
                    Text(
                      AppLocalizations.of(context)!.homeKernelStartingHint,
                      style: TextStyle(
                        color: AppTheme.textTertiary,
                        fontSize: 12,
                      ),
                    ),
                  const SizedBox(height: 20),
                  // 进度条
                  Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Container(
                              height: 6,
                              decoration: BoxDecoration(
                                color: AppTheme.bgLayer2,
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: FractionallySizedBox(
                                alignment: Alignment.centerLeft,
                                widthFactor: progress.clamp(0.0, 1.0),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: AppTheme.accentPrimary,
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 45,
                            child: Text(
                              '$percentage%',
                              style: TextStyle(
                                color: AppTheme.textSecondary,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                              textAlign: TextAlign.right,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Button(
                        onPressed: () async {
                          // 打开日志页面
                          final devMode = Provider.of<DeveloperModeService>(
                              context,
                              listen: false);
                          if (!devMode.showLogPage) {
                            await devMode.setShowLogPage(true);
                          }
                          // 切换到日志页面
                          if (mounted) {
                            setState(() {
                              _currentPageId = _pageLog;
                            });
                          }
                        },
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(CustomIcons.FluentIcons.text_document,
                                size: 14),
                            SizedBox(width: 6),
                            Text(AppLocalizations.of(context)!.homeViewLog),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        onPressed: () async {
                          // 重试启动
                          final kernelManager = Provider.of<KernelManager>(
                              context,
                              listen: false);
                          await kernelManager.start();
                        },
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(CustomIcons.FluentIcons.refresh, size: 14),
                            SizedBox(width: 6),
                            Text(AppLocalizations.of(context)!.homeRetry),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Edge 风格侧边栏 - 只包含导航项（优化版，减少重建）
  Widget _buildEdgeSidebar(
    BuildContext context,
    List<NavigationItem> navItems,
    Color commandingColor,
  ) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _widthAnimation,
        builder: (context, child) {
          final width = _widthAnimation.value;
          final collapseProgress = _sidebarController.value.clamp(0.0, 1.0);
          final separatorInset = lerpDouble(16, 8, collapseProgress)!;

          final sidebarContent = Column(
            children: [
              const SizedBox(height: 8),

              // 主导航项
              ...navItems
                  .asMap()
                  .entries
                  .where((entry) => !_isBottomNavItem(entry.value))
                  .map((entry) => _buildNavItemWidget(
                        context,
                        entry.key,
                        entry.value,
                        collapseProgress,
                      )),

              const Spacer(),

              // 分隔线
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: separatorInset,
                  vertical: 8,
                ),
                child: Container(
                  height: 1,
                  color: AppTheme.borderSubtle.withValues(alpha: 0.3),
                ),
              ),

              // 底部导航项
              ..._buildBottomNavItems(context, navItems, collapseProgress),

              const SizedBox(height: 8),
            ],
          );

          return Stack(
            children: [
              ClipRect(
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: 1.0,
                  child: SizedBox(
                    width: width,
                    // 不再单独模糊侧边栏，由外层 shell 统一处理
                    child: ColoredBox(
                      color: commandingColor,
                      child: sidebarContent,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 紧凑版新建任务按钮（仅图标）
  Widget _buildCompactNewTaskButton(BuildContext context) {
    return SizedBox(
      height: 28,
      width: 28,
      child: Button(
        style: ButtonStyle(
          padding: WidgetStateProperty.all(EdgeInsets.zero),
        ),
        onPressed: () => _showAddDownloadDialog(context),
        child: Icon(CustomIcons.FluentIcons.add, size: 12),
      ),
    );
  }

  /// 构建底部导航项
  List<Widget> _buildBottomNavItems(
    BuildContext context,
    List<NavigationItem> navItems,
    double collapseProgress,
  ) {
    final bottomItems = navItems
        .asMap()
        .entries
        .where((entry) => _isBottomNavItem(entry.value))
        .toList();

    return bottomItems.map((entry) {
      final item = entry.value;
      final index = entry.key;
      return _buildNavItemWidget(context, index, item, collapseProgress);
    }).toList();
  }

  /// 新建任务按钮（标题栏）
  Widget _buildNewTaskButton(BuildContext context) {
    return SizedBox(
      height: 28,
      child: FilledButton(
        style: ButtonStyle(
          padding: WidgetStateProperty.all(
            const EdgeInsets.symmetric(horizontal: 12),
          ),
        ),
        onPressed: () => _showAddDownloadDialog(context),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(CustomIcons.FluentIcons.add, size: 12),
            SizedBox(width: 6),
            Text(
              AppLocalizations.of(context)!.homeNewTask,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }

  /// 托盘按钮（带动画效果）
  Widget _buildAnimatedTrayButton(BuildContext context) {
    // 优化：使用 select 只监听 closeButtonBehavior，避免整个配置变化时重建
    final closeButtonBehavior = context
        .select<ClientConfigService, String>((c) => c.getCloseButtonBehavior());
    final shouldShowTrayButton = closeButtonBehavior != 'minimize_to_tray';

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      // 优化：移除 ScaleTransition + elasticOut，改用简单的 FadeTransition
      // elasticOut 曲线会产生大量过冲帧，每帧都触发合成层重建
      transitionBuilder: (child, animation) {
        return FadeTransition(
          opacity: animation,
          child: child,
        );
      },
      child: shouldShowTrayButton
          ? SizedBox(
              key: const ValueKey('tray_button'),
              height: 28,
              width: 28,
              child: Button(
                style: ButtonStyle(
                  padding: WidgetStateProperty.all(EdgeInsets.zero),
                ),
                onPressed: () => systemTrayService.hideMainWindow(),
                child: Icon(CustomIcons.FluentIcons.chrome_minimize, size: 12),
              ),
            )
          : SizedBox(
              key: const ValueKey('empty_tray'),
              width: 0,
              height: 28,
            ),
    );
  }

  Widget _buildStatsChip() {
    // 使用 Selector 只在任务数量变化时重建，而不是每次任务更新都重建
    return Selector<IntegratedDownloadService, (int, int)>(
      selector: (_, service) {
        final downloading = service.tasks
            .where((t) => t.status == DownloadStatus.downloading)
            .length;
        final completed = service.tasks
            .where((t) => t.status == DownloadStatus.completed)
            .length;
        return (downloading, completed);
      },
      builder: (context, counts, _) {
        final (downloading, completed) = counts;

        return Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: AppTheme.bgLayer2.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(AppTheme.radiusRound),
            border:
                Border.all(color: AppTheme.borderSubtle.withValues(alpha: 0.5)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildStatItem(CustomIcons.FluentIcons.download, downloading,
                  AppTheme.accentPrimary),
              Container(
                width: 1,
                height: 12,
                margin: const EdgeInsets.symmetric(horizontal: 8),
                color: AppTheme.borderSubtle.withValues(alpha: 0.5),
              ),
              _buildStatItem(CustomIcons.FluentIcons.completed, completed,
                  AppTheme.statusSuccess),
            ],
          ),
        );
      },
    );
  }

  Widget _buildStatItem(IconData icon, int count, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 11, color: color),
        const SizedBox(width: 4),
        Text(
          '$count',
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w500,
            fontSize: 12,
          ),
        ),
      ],
    );
  }

  Widget _buildNavItemWidget(
    BuildContext context,
    int index,
    NavigationItem item,
    double collapseProgress,
  ) {
    final isSelected = _currentIndex == index;
    final progress = collapseProgress.clamp(0.0, 1.0);
    final horizontalPadding = lerpDouble(12, 6, progress)!;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: horizontalPadding,
        vertical: 2,
      ),
      child: _NavItem(
        key: ValueKey('nav_${item.id}'),
        id: item.id,
        pluginId: item.plugin?.id,
        icon: item.icon,
        iconBuilder: item.iconBuilder,
        title: item.title,
        isSelected: isSelected,
        collapseProgress: progress,
        onTap: () {
          if (_currentIndex == index && _currentPageId == item.id) {
            return;
          }
          final fromIndex = _currentIndex;
          final fromPageId = _currentPageId;
          setState(() {
            _currentIndex = index;
            _currentPageId = item.id;
            _visitedPageIds.add(item.id);
          });
          // 将导航日志与诊断埋点延后到首帧布局/合成之后，确保切换点击首帧零额外开销
          WidgetsBinding.instance.addPostFrameCallback((_) {
            AppLoggerService().info('App', 'Navigated to: ${item.title}');
            _diag.mark(
              'home.nav.tap',
              pluginId: item.plugin?.id,
              data: <String, Object?>{
                'fromIndex': fromIndex,
                'fromPageId': fromPageId,
                'toIndex': index,
                'toPageId': item.id,
                'title': item.title,
                'isPlugin': item.plugin != null,
              },
            );
          });
        },
      ),
    );
  }

  Widget _buildWindowButtons(BuildContext context, {bool compact = false}) {
    final buttonColors = WindowButtonColors(
      iconNormal: AppTheme.textSecondary,
      iconMouseDown: AppTheme.textPrimary,
      iconMouseOver: AppTheme.textPrimary,
      normal: Colors.transparent,
      mouseOver: AppTheme.shellHoverBackground.withValues(
        alpha: 0.8 + AppTheme.lightProgress * 0.15,
      ),
      mouseDown: Color.lerp(
        AppTheme.bgLayer3,
        AppTheme.shellHoverBackground,
        AppTheme.lightProgress,
      )!,
    );

    final closeButtonColors = WindowButtonColors(
      iconNormal: AppTheme.textSecondary,
      iconMouseDown: Colors.white,
      iconMouseOver: Colors.white,
      normal: Colors.transparent,
      mouseOver: const Color(0xFFc42b1c),
      mouseDown: const Color(0xFFb52a1c),
    );

    final buttonWidth = compact ? 32.0 : 36.0;
    final buttonHeight = compact ? 26.0 : 28.0;
    final iconSize = compact ? 14.0 : 16.0;

    return Padding(
      padding: EdgeInsets.only(right: compact ? 4 : 8),
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            _buildCustomMinimizeButton(
                buttonColors, buttonWidth, buttonHeight, iconSize),
            _buildCustomMaximizeButton(
                buttonColors, buttonWidth, buttonHeight, iconSize),
            _buildCustomCloseButton(
                closeButtonColors, buttonWidth, buttonHeight, iconSize),
          ],
        ),
      ),
    );
  }

  Widget _buildCustomMinimizeButton(
    WindowButtonColors colors,
    double width,
    double height,
    double iconSize,
  ) {
    return _buildWindowButton(
      colors: colors,
      icon: CustomIcons.FluentIcons.subtract_20,
      width: width,
      height: height,
      iconSize: iconSize,
      onPressed: () => windowManager.minimize(),
    );
  }

  Widget _buildCustomMaximizeButton(
    WindowButtonColors colors,
    double width,
    double height,
    double iconSize,
  ) {
    return _buildWindowButton(
      colors: colors,
      icon: _isMaximized
          ? CustomIcons.FluentIcons.chrome_unmaximize
          : CustomIcons.FluentIcons.chrome_maximize,
      width: width,
      height: height,
      iconSize: _isMaximized ? iconSize - 2 : iconSize - 4,
      onPressed: () async {
        bool isMaximized = await windowManager.isMaximized();
        if (isMaximized) {
          await windowManager.unmaximize();
        } else {
          await windowManager.maximize();
        }
      },
    );
  }

  Widget _buildCustomCloseButton(
    WindowButtonColors colors,
    double width,
    double height,
    double iconSize,
  ) {
    return _buildWindowButton(
      colors: colors,
      icon: CustomIcons.FluentIcons.dismiss_20,
      width: width,
      height: height,
      iconSize: iconSize,
      onPressed: () async {
        try {
          final config =
              Provider.of<ClientConfigService>(context, listen: false);
          final closeButtonBehavior = config.getCloseButtonBehavior();

          AppLoggerService().info(
              'App', 'Close button pressed, behavior: $closeButtonBehavior');

          if (closeButtonBehavior == 'minimize_to_tray') {
            systemTrayService.hideMainWindow();
          } else {
            await systemTrayService.requestExit();
          }
        } catch (e) {
          AppLoggerService().error('App', 'Error handling close button: $e');
          await systemTrayService.exitApp();
        }
      },
    );
  }

  Widget _buildWindowButton({
    required WindowButtonColors colors,
    required IconData icon,
    required VoidCallback onPressed,
    double width = 36,
    double height = 28,
    double iconSize = 16,
  }) {
    return SizedBox(
      width: width,
      height: height,
      child: HoverButton(
        onPressed: onPressed,
        builder: (context, states) {
          Color bgColor = colors.normal;
          Color iconColor = colors.iconNormal;

          if (states.isPressed) {
            bgColor = colors.mouseDown;
            iconColor = colors.iconMouseDown;
          } else if (states.isHovered) {
            bgColor = colors.mouseOver;
            iconColor = colors.iconMouseOver;
          }

          return Container(
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Center(
              child: Icon(
                icon,
                color: iconColor,
                size: iconSize,
              ),
            ),
          );
        },
      ),
    );
  }

  void _showAddDownloadDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => const AddDownloadDialog(),
    );
  }
}

/// Fluent Design 导航项组件 - 简洁版本（性能优化）
class _NavItem extends StatefulWidget {
  final String id;
  final String? pluginId;
  final IconData? icon;
  final Widget Function(BuildContext context, Color color)? iconBuilder;
  final String title;
  final bool isSelected;
  final double collapseProgress;
  final VoidCallback onTap;

  const _NavItem({
    super.key,
    required this.id,
    this.pluginId,
    this.icon,
    this.iconBuilder,
    required this.title,
    required this.isSelected,
    required this.collapseProgress,
    required this.onTap,
  });

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> with TickerProviderStateMixin {
  late AnimationController _selectController;
  late Animation<double> _selectAnimation;
  late AnimationController _hoverController;
  bool _isHovered = false;
  bool _loggedBuild = false;
  final PluginDiagnosticLogger _diag = PluginDiagnosticLogger();

  @override
  void initState() {
    super.initState();
    if (widget.pluginId != null) {
      _diag.mark(
        'navItem.initState',
        pluginId: widget.pluginId,
        data: <String, Object?>{
          'id': widget.id,
          'title': widget.title,
          'isSelected': widget.isSelected,
          'collapseProgress': widget.collapseProgress,
          'hasIconBuilder': widget.iconBuilder != null,
          'hasIcon': widget.icon != null,
        },
      );
    }
    _selectController = AnimationController(
      duration: const Duration(milliseconds: 200),
      vsync: this,
      value: widget.isSelected ? 1.0 : 0.0,
    );
    _selectAnimation = CurvedAnimation(
      parent: _selectController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeOutCubic,
    );
    _hoverController = AnimationController(
      duration: const Duration(milliseconds: 180),
      vsync: this,
      value: 0.0,
    );
  }

  @override
  void didUpdateWidget(_NavItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pluginId != null &&
        (oldWidget.id != widget.id ||
            oldWidget.title != widget.title ||
            oldWidget.isSelected != widget.isSelected)) {
      _diag.mark(
        'navItem.didUpdateWidget',
        pluginId: widget.pluginId,
        data: <String, Object?>{
          'id': widget.id,
          'title': widget.title,
          'oldSelected': oldWidget.isSelected,
          'newSelected': widget.isSelected,
        },
      );
    }
    if (oldWidget.isSelected != widget.isSelected) {
      if (widget.isSelected) {
        _selectController.forward();
      } else {
        // 取消选中时立即 snap 到 0，不播放动画，避免旧项残留选中态
        _selectController.value = 0.0;
      }
    }
  }

  @override
  void dispose() {
    if (widget.pluginId != null) {
      _diag.mark(
        'navItem.dispose',
        pluginId: widget.pluginId,
        data: <String, Object?>{
          'id': widget.id,
          'title': widget.title,
        },
      );
    }
    _selectController.dispose();
    _hoverController.dispose();
    super.dispose();
  }

  void _onEnter(PointerEvent _) {
    if (!_isHovered) {
      _isHovered = true;
      _hoverController.forward();
    }
  }

  void _onExit(PointerEvent _) {
    if (_isHovered) {
      _isHovered = false;
      _hoverController.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pluginId != null && !_loggedBuild) {
      _loggedBuild = true;
      _diag.mark(
        'navItem.build',
        pluginId: widget.pluginId,
        data: <String, Object?>{
          'id': widget.id,
          'title': widget.title,
          'isSelected': widget.isSelected,
          'collapseProgress': widget.collapseProgress,
          'hasIconBuilder': widget.iconBuilder != null,
          'hasIcon': widget.icon != null,
        },
      );
    }
    return RepaintBoundary(
      child: MouseRegion(
        onEnter: _onEnter,
        onExit: _onExit,
        child: GestureDetector(
          onTap: widget.onTap,
          behavior: HitTestBehavior.opaque,
          child: AnimatedBuilder(
            animation: Listenable.merge([_selectAnimation, _hoverController]),
            builder: (context, child) {
              final selectValue = _selectAnimation.value;
              final hoverValue = _hoverController.value;
              return _buildNavContent(hoverValue, selectValue);
            },
          ),
        ),
      ),
    );
  }

  Widget _buildNavContent(
    double hoverValue,
    double selectValue,
  ) {
    final collapseProgress = widget.collapseProgress.clamp(0.0, 1.0);
    final expandedProgress =
        Curves.easeOutCubic.transform(1.0 - collapseProgress);
    final textOpacity = Curves.easeOut
        .transform(((1.0 - collapseProgress) * 1.35).clamp(0.0, 1.0));
    final iconSlotWidth = lerpDouble(16, 40, collapseProgress)!;
    final iconAlignment = Alignment.lerp(
        Alignment.centerLeft, Alignment.center, collapseProgress)!;
    final contentHorizontalPadding = lerpDouble(12, 0, collapseProgress)!;
    final indicatorRightMargin = lerpDouble(12, 0, collapseProgress)!;
    final iconTextGap = lerpDouble(12, 0, collapseProgress)!;
    final compactIndicatorLeft = lerpDouble(0, 4, collapseProgress)!;

    final iconColor = Color.lerp(
      Color.lerp(AppTheme.textSecondary, AppTheme.textPrimary, hoverValue),
      AppTheme.accentLight,
      selectValue,
    )!;

    final textColor = Color.lerp(
      AppTheme.textSecondary,
      AppTheme.textPrimary,
      (selectValue + hoverValue * (1 - selectValue)).clamp(0.0, 1.0),
    )!;

    // WinUI 3 NavigationView: 深色模式下 pill 使用亮 accent，浅色使用深 accent
    final pillColor = Color.lerp(
      AppTheme.accentLight,
      AppTheme.accentPrimary,
      AppTheme.lightProgress,
    )!;

    return Container(
      height: 36,
      padding: EdgeInsets.symmetric(horizontal: contentHorizontalPadding),
      decoration: BoxDecoration(
        color: AppTheme.shellNavItemBackground(
          hoverValue: hoverValue,
          selectedValue: selectValue,
        ),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Stack(
        children: [
          if (selectValue > 0.005)
            Positioned(
              left: compactIndicatorLeft,
              top: (36 - (16 * selectValue).clamp(0.0, 16.0)) / 2,
              child: Container(
                width: 3,
                height: (16 * selectValue).clamp(0.0, 16.0),
                margin: EdgeInsets.only(right: indicatorRightMargin),
                decoration: BoxDecoration(
                  color: pillColor.withValues(alpha: selectValue.clamp(0.0, 1.0)),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              final availableWidth =
                  constraints.maxWidth.clamp(0.0, double.infinity);
              final leadingWidth =
                  (15 * expandedProgress).clamp(0.0, availableWidth).toDouble();
              final widthAfterLeading =
                  (availableWidth - leadingWidth).clamp(0.0, double.infinity);
              final resolvedIconSlotWidth =
                  iconSlotWidth.clamp(0.0, widthAfterLeading).toDouble();
              final widthAfterIcon = (widthAfterLeading - resolvedIconSlotWidth)
                  .clamp(0.0, double.infinity);
              final resolvedIconTextGap =
                  iconTextGap.clamp(0.0, widthAfterIcon).toDouble();
              final textWidth = (widthAfterIcon - resolvedIconTextGap)
                  .clamp(0.0, double.infinity);
              final showText = textOpacity > 0.01 && textWidth > 1;
              final isFullyExpanded = collapseProgress <= 0.001;

              Widget labelChild = Text(
                widget.title,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
                style: TextStyle(
                  color: isFullyExpanded
                      ? textColor
                      : textColor.withValues(
                          alpha: (textColor.a * (showText ? textOpacity : 0))
                              .clamp(0.0, 1.0),
                        ),
                  fontWeight:
                      widget.isSelected ? FontWeight.w600 : FontWeight.w400,
                  fontSize: 13,
                ),
              );

              if (!isFullyExpanded) {
                labelChild = ClipRect(
                  child: Transform.translate(
                    offset: Offset(-8 * collapseProgress, 0),
                    child: labelChild,
                  ),
                );
              }

              return Row(
                children: [
                  SizedBox(width: leadingWidth),
                  SizedBox(
                    width: resolvedIconSlotWidth,
                    height: 36,
                    child: Align(
                      alignment: iconAlignment,
                      child: widget.iconBuilder != null
                          ? widget.iconBuilder!(context, iconColor)
                          : Icon(widget.icon, size: 16, color: iconColor),
                    ),
                  ),
                  SizedBox(width: resolvedIconTextGap),
                  if (showText)
                    SizedBox(
                      width: textWidth,
                      child: labelChild,
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class WindowButtonColors {
  final Color normal;
  final Color mouseOver;
  final Color mouseDown;
  final Color iconNormal;
  final Color iconMouseOver;
  final Color iconMouseDown;
  const WindowButtonColors({
    required this.normal,
    required this.mouseOver,
    required this.mouseDown,
    required this.iconNormal,
    required this.iconMouseOver,
    required this.iconMouseDown,
  });
}
