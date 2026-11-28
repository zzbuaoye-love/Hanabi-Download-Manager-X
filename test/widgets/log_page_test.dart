import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hanabi_download_manager_x/l10n/app_localizations.dart';
import 'package:hanabi_download_manager_x/models/download_task.dart';
import 'package:hanabi_download_manager_x/screens/widgets/debug/log_page.dart';
import 'package:hanabi_download_manager_x/screens/widgets/debug/log_page/log_detail_panel.dart';
import 'package:hanabi_download_manager_x/screens/widgets/debug/log_page/log_failure_banner.dart';
import 'package:hanabi_download_manager_x/screens/widgets/debug/log_page/log_row_tile.dart';
import 'package:hanabi_download_manager_x/screens/widgets/debug/log_page/log_toolbar.dart';
import 'package:hanabi_download_manager_x/services/app_logger_service.dart';
import 'package:hanabi_download_manager_x/services/client_config_service.dart';
import 'package:hanabi_download_manager_x/services/developer_mode_service.dart';
import 'package:hanabi_download_manager_x/services/download_failure_stats_service.dart';
import 'package:hanabi_download_manager_x/theme/app_theme.dart';
import 'package:provider/provider.dart';

Widget _buildLogApp({
  required Brightness brightness,
  Locale locale = const Locale('zh'),
}) {
  final theme = AppTheme.themeDataForBrightness(brightness);
  AppTheme.applyFluentTheme(theme);

  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AppLoggerService>.value(value: AppLoggerService()),
      ChangeNotifierProvider<DownloadFailureStatsService>.value(
        value: DownloadFailureStatsService(),
      ),
      ChangeNotifierProvider<ClientConfigService>.value(
        value: ClientConfigService(),
      ),
      ChangeNotifierProvider<DeveloperModeService>.value(
        value: DeveloperModeService(),
      ),
    ],
    child: FluentApp(
      debugShowCheckedModeBanner: false,
      locale: locale,
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizations.delegate,
        FluentLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      theme: theme,
      home: const LogPage(),
    ),
  );
}

Future<void> _resetAndSeedSampleLogs(
  WidgetTester tester,
  AppLoggerService logger,
) async {
  await tester.runAsync(() async {
    logger.clear();
    await Future<void>.delayed(const Duration(milliseconds: 40));
  });
  logger.debug('NSFX', 'Worker thread 1 initialized speed=12.4MB/s');
  logger.info(
    'NeoNSF',
    'Downloading https://cdn.example.com/archive.zip to C:\\Downloads\\archive.zip',
  );
  logger.warning('App', 'Retry attempt 1 after temporary timeout');
  logger.error('NeoNSF', 'HTTP 403 failed for https://cdn.example.com/blocked');
}

void main() {
  late Directory tempDocsDir;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDocsDir = Directory.systemTemp.createTempSync('hanabi_log_ui_test_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => tempDocsDir.path);
  });

  tearDownAll(() {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (tempDocsDir.existsSync()) {
      try {
        tempDocsDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  Future<void> drainLoggerTimers(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 200));
  }

  testWidgets('renders cleanly in dark & light themes across wide and narrow layouts',
      (tester) async {
    final logger = AppLoggerService();
    await _resetAndSeedSampleLogs(tester, logger);

    for (final brightness in const [Brightness.dark, Brightness.light]) {
      for (final size in const [Size(1280, 820), Size(740, 720)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(_buildLogApp(brightness: brightness));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(LogControlToolbar), findsOneWidget);
        expect(find.byType(LogRowTile), findsNWidgets(4));
      }
    }

    await drainLoggerTimers(tester);
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('1-click level filtering preserves cross-level pill counts',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final logger = AppLoggerService();
    await _resetAndSeedSampleLogs(tester, logger);

    await tester.pumpWidget(_buildLogApp(brightness: Brightness.dark));
    await tester.pumpAndSettle();

    expect(find.byType(LogRowTile), findsNWidgets(4));

    // 点击工具栏中的 ERROR 级别胶囊
    final toolbar = find.byType(LogControlToolbar);
    await tester.tap(
      find.descendant(of: toolbar, matching: find.text('ERROR')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LogRowTile), findsOneWidget);
    // 其他级别胶囊仍保留准确数量（而非归零）
    expect(find.descendant(of: toolbar, matching: find.text('INFO')),
        findsOneWidget);

    // 再次点击 ERROR 取消筛选，恢复全部 4 条
    await tester.tap(
      find.descendant(of: toolbar, matching: find.text('ERROR')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LogRowTile), findsNWidgets(4));
    await drainLoggerTimers(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('regex search shows invalid regex badge without crashing',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final logger = AppLoggerService();
    await _resetAndSeedSampleLogs(tester, logger);

    await tester.pumpWidget(_buildLogApp(brightness: Brightness.dark));
    await tester.pumpAndSettle();

    // 开启正则模式
    await tester.tap(find.text('.*'));
    await tester.pumpAndSettle();

    // 输入非法正则
    await tester.enterText(find.byType(TextBox).first, '[unclosed');
    await tester.pumpAndSettle();

    expect(find.text('正则错误'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 输入合法正则命中 NeoNSF 行
    await tester.enterText(find.byType(TextBox).first, 'https://cdn\\.example\\.com');
    await tester.pumpAndSettle();

    expect(find.text('正则错误'), findsNothing);
    expect(find.byType(LogRowTile), findsNWidgets(2));
    await drainLoggerTimers(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('clicking a log row opens inspector with extracted URL/path and closes on Escape',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final logger = AppLoggerService();
    await _resetAndSeedSampleLogs(tester, logger);

    await tester.pumpWidget(_buildLogApp(brightness: Brightness.light));
    await tester.pumpAndSettle();

    expect(find.byType(LogDetailPanel), findsNothing);

    // 点击包含 URL 与 Windows 路径的第二条日志
    await tester.tap(find.byType(LogRowTile).at(1));
    await tester.pumpAndSettle();

    expect(find.byType(LogDetailPanel), findsOneWidget);
    expect(find.text('https://cdn.example.com/archive.zip'), findsOneWidget);
    expect(find.text(r'C:\Downloads\archive.zip'), findsOneWidget);

    // 收藏并验证“仅书签”筛选胶囊出现
    final inspector = find.byType(LogDetailPanel);
    await tester.tap(
      find.descendant(
        of: inspector,
        matching: find.bySemanticsLabel('添加书签'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('仅书签'), findsOneWidget);
    await tester.tap(find.text('仅书签'));
    await tester.pumpAndSettle();
    expect(find.byType(LogRowTile), findsOneWidget);

    // 按 Escape 关闭详情检查器
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(LogDetailPanel), findsNothing);
    await drainLoggerTimers(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('grouped repeated logs expand and >60 highlight matches never throw',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final logger = AppLoggerService();
    await tester.runAsync(() async {
      logger.clear();
      await Future<void>.delayed(const Duration(milliseconds: 40));
    });

    // 连续 4 条可去重归并的进度日志
    for (var i = 1; i <= 4; i++) {
      logger.info('NSFX', 'Segment #$i progress ${i * 10}% speed=8.${i}MB/s');
    }

    // 超密集语法高亮行（包含 75 个 key=val 匹配，验证旧版 fixed-length removeRange 崩溃已根除）
    final denseMessage =
        List.generate(75, (i) => 'k$i=v$i').join(' ');
    logger.info('NeoNSF', denseMessage);

    await tester.pumpWidget(_buildLogApp(brightness: Brightness.dark));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(LogRowTile), findsNWidgets(2));
    expect(find.text('×4'), findsOneWidget);

    // 展开重复日志时间线
    await tester.tap(find.text('×4'));
    await tester.pumpAndSettle();

    expect(find.text('#1'), findsOneWidget);
    expect(find.text('#4'), findsOneWidget);
    await drainLoggerTimers(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failure banner stays compact when empty and expands with clickable reasons',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final logger = AppLoggerService();
    await _resetAndSeedSampleLogs(tester, logger);

    await tester.pumpWidget(_buildLogApp(brightness: Brightness.dark));
    await tester.pumpAndSettle();

    final banner = find.byType(LogFailureBanner);
    expect(banner, findsOneWidget);
    final emptyHeight = tester.getSize(banner).height;
    expect(emptyHeight, equals(0));

    // 深色模式下工具栏表面色必须保持低透明度 WinUI 暗色质感，绝不能被覆盖为不透明浅灰白底
    final toolbarContainer = tester.widget<Container>(
      find.descendant(
        of: find.byType(LogControlToolbar),
        matching: find.byType(Container),
      ).first,
    );
    final toolbarDecoration = toolbarContainer.decoration as BoxDecoration;
    expect(toolbarDecoration.color!.a, lessThan(0.2));

    // 注入一条下载失败记录并展开
    DownloadFailureStatsService().recordFailure(
      DownloadTask(
        id: 'fail-task-log-ui-test',
        url: 'https://cdn.example.com/blocked',
        fileName: 'blocked.bin',
        progress: 0.0,
        status: DownloadStatus.failed,
        error: 'HTTP 403 Forbidden',
        downloadCore: 'NeoNSF',
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('下载失败统计'));
    await tester.pumpAndSettle();

    expect(find.text('blocked.bin'), findsOneWidget);
    await drainLoggerTimers(tester);
    expect(tester.takeException(), isNull);
  });
}
