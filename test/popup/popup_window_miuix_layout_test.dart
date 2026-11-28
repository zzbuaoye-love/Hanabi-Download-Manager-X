import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hanabi_download_manager_x/popup/popup_window_bootstrap.dart';
import 'package:hanabi_download_manager_x/theme/app_theme.dart';

void main() {
  const windowChannel = MethodChannel('com.hanabi.download/window');

  void installWindowChannelMock(
    WidgetTester tester, {
    List<MethodCall>? calls,
  }) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(windowChannel, (call) async {
      calls?.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(windowChannel, null));
  }

  for (final themeMode in const [AppThemeMode.dark, AppThemeMode.light]) {
    testWidgets('compose stage renders cleanly without overflow ($themeMode)',
        (tester) async {
      installWindowChannelMock(tester);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(565, 432);
      addTearDown(tester.view.reset);

      final launch = PopupWindowLaunchData.fromJson(<String, Object?>{
        'url':
            'https://release-assets.githubusercontent.com/github-production-release-asset/ZSnaper-v1.0.0-win-x64-full.zip',
        'filename': 'ZSnaper-v1.0.0-win-x64-full.zip',
        'save_path': r'C:\Users\Demo\Downloads',
        'window_title': 'Hanabi Popup Preview compose',
        'locale': 'zh-CN',
        'cookies': 'session=abc',
        'referer': 'https://github.com/demo/ZSnaper/releases',
        'user_agent': 'Mozilla/5.0',
        'headers': <String, Object?>{
          'Accept': '*/*',
          'Referer': 'https://github.com',
          'Origin': 'https://github.com',
          'Sec-Fetch-Mode': 'navigate',
        },
        'debug_preview': <String, Object?>{'stage': 'compose'},
      });

      await tester.pumpWidget(
        PopupWindowApp(
          launchData: launch.withWindowEffect(null),
          locale: const Locale('zh'),
          themeConfig: PopupWindowThemeConfig(
            themeMode: themeMode,
            fontFamily: '',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('新建下载'), findsOneWidget);
      expect(find.text('开始下载'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
      expect(find.text('Referer'), findsOneWidget);
      expect(find.text('User-Agent'), findsOneWidget);
      expect(find.byType(TextBox), findsNWidgets(3));
      final fields = find.byType(TextBox);
      expect(tester.getTopLeft(fields.at(1)).dy,
          closeTo(tester.getTopLeft(fields.at(2)).dy, 1));
      tester.view.physicalSize = const Size(368, 432);
      await tester.pump();
      expect(tester.getTopLeft(fields.at(2)).dy,
          greaterThan(tester.getBottomLeft(fields.at(1)).dy));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('progress stage renders cleanly without overflow ($themeMode)',
        (tester) async {
      installWindowChannelMock(tester);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(565, 332);
      addTearDown(tester.view.reset);

      final launch = PopupWindowLaunchData.fromJson(<String, Object?>{
        'url': 'https://example.com/hanabi-popup-preview-video.mp4',
        'filename': 'hanabi-popup-preview-video.mp4',
        'save_path': r'C:\Users\Demo\Downloads',
        'window_title': 'Hanabi Popup Preview progress',
        'locale': 'zh-CN',
        'debug_preview': <String, Object?>{'stage': 'progress'},
      });

      await tester.pumpWidget(
        PopupWindowApp(
          launchData: launch.withWindowEffect(null),
          locale: const Locale('zh'),
          themeConfig: PopupWindowThemeConfig(
            themeMode: themeMode,
            fontFamily: '',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('hanabi-popup-preview-video.mp4'), findsWidgets);
      expect(find.text('67.4%'), findsWidgets);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('completed stage renders cleanly without overflow ($themeMode)',
        (tester) async {
      installWindowChannelMock(tester);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(565, 290);
      addTearDown(tester.view.reset);

      final launch = PopupWindowLaunchData.fromJson(<String, Object?>{
        'url': 'https://example.com/hanabi-popup-preview.txt',
        'filename': 'hanabi-popup-preview.txt',
        'save_path': r'C:\Users\Demo\Downloads',
        'window_title': 'Hanabi Popup Preview completed',
        'locale': 'zh-CN',
        'debug_preview': <String, Object?>{'stage': 'completed'},
      });

      await tester.pumpWidget(
        PopupWindowApp(
          launchData: launch.withWindowEffect(null),
          locale: const Locale('zh'),
          themeConfig: PopupWindowThemeConfig(
            themeMode: themeMode,
            fontFamily: '',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('hanabi-popup-preview.txt'), findsWidgets);
      expect(find.text('用其他方式打开'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 200));
    });
  }

  testWidgets('invalid URL requests more height and Escape closes compose',
      (tester) async {
    final calls = <MethodCall>[];
    installWindowChannelMock(tester, calls: calls);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(584, 420);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      PopupWindowApp(
        launchData: PopupWindowLaunchData.fromJson({
          'url': 'not-a-download-link',
          'filename': 'file.zip',
          'save_path': r'C:\Users\Demo\Downloads',
          'window_title': 'Hanabi Popup Invalid URL',
        }),
        locale: const Locale('zh'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final initialResize = calls.where((call) => call.method == 'resizeWindow');
    final initialHeight =
        Platform.isWindows ? initialResize.last.arguments['height'] as int : 0;
    await tester.tap(find.text('开始下载'));
    await tester.pump();
    final error = find.text('请输入有效的下载链接');
    expect(error, findsOneWidget);
    if (Platform.isWindows) {
      final resized = calls.lastWhere((call) => call.method == 'resizeWindow');
      final height = resized.arguments['height'] as int;
      expect(height, greaterThan(initialHeight));
      tester.view.physicalSize = Size(584, height.toDouble());
      await tester.pump();
      expect(
          tester
              .getRect(find.byType(SingleChildScrollView).first)
              .contains(tester.getCenter(error)),
          isTrue);
    }

    await tester.enterText(find.byType(TextBox).first, '');
    await tester.pump();
    expect(error, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(calls.where((call) => call.method == 'closeWindow'), hasLength(1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('outgoing form cannot submit again during the stage transition',
      (tester) async {
    installWindowChannelMock(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(584, 452);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      PopupWindowApp(
        launchData: PopupWindowLaunchData.fromJson({
          'url': 'https://example.com/file.zip',
          'filename': 'file.zip',
          'save_path': r'C:\Users\Demo\Downloads',
          'window_title': 'Hanabi Popup Stage Transition',
          'debug_preview': {'stage': 'compose'},
        }),
        locale: const Locale('zh'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('开始下载'));
    await tester.pump(const Duration(milliseconds: 140));
    expect(find.byType(TextBox), findsNWidgets(3));

    final outgoing = tester.widget<TextBox>(find.byType(TextBox).first);
    expect(outgoing.focusNode?.canRequestFocus, isFalse);
    await tester.tap(find.text('暂停').hitTestable());
    await tester.pump();
    expect(find.text('已暂停'), findsOneWidget);

    outgoing.onSubmitted?.call('https://example.com/file.zip');
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.text('已暂停'), findsOneWidget);
    expect(find.byType(TextBox), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('narrow English progress pauses and resumes at 135% text scale',
      (tester) async {
    final calls = <MethodCall>[];
    installWindowChannelMock(tester, calls: calls);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(368, 366);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      PopupWindowApp(
        launchData: PopupWindowLaunchData.fromJson({
          'url': 'https://example.com/video.mp4',
          'filename': 'A long filename for the progress view at large text.mp4',
          'save_path': r'C:\Users\Demo\Downloads',
          'window_title': 'Hanabi Popup Large Text Progress',
          'scale_factor': 1.35,
          'debug_preview': {'stage': 'progress'},
        }),
        locale: const Locale('en'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('Pause').hitTestable());
    await tester.pump();
    expect(find.text('Paused').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Resume').hitTestable());
    await tester.pump();
    expect(find.text('Pause').hitTestable(), findsOneWidget);
    expect(find.text('67.4%'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(calls.where((call) => call.method == 'closeWindow'), hasLength(1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('narrow English completion keeps all actions visible at 135%',
      (tester) async {
    installWindowChannelMock(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(368, 340);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      PopupWindowApp(
        launchData: PopupWindowLaunchData.fromJson({
          'url': 'https://example.com/report.txt',
          'filename': 'A long filename for the finished download report.txt',
          'window_title': 'Hanabi Popup Large Text Completed',
          'scale_factor': 1.35,
          'debug_preview': {'stage': 'completed'},
        }),
        locale: const Locale('en'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    for (final action in [
      'Open with...',
      'Open folder',
      'Close',
      'Open file'
    ]) {
      expect(find.text(action).hitTestable(), findsOneWidget);
    }
    expect(
      tester.getTopLeft(find.text('Open file')).dy,
      greaterThan(tester.getTopLeft(find.text('Open folder')).dy),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 200));
  });
}
