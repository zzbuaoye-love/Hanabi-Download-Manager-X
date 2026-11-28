import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:window_manager/window_manager.dart';

import '../l10n/app_localizations.dart';
import '../l10n/fallback_localizations_delegate.dart';
import '../services/client_config_service.dart';
import '../services/font_service.dart';
import '../services/localization_service.dart';
import '../theme/app_theme.dart';
import '../utils/fluent_icons.dart' as CustomIcons;
import '../widgets/popup_download_dialog.dart';
import 'miuix_popup_kit.dart';
import 'popup_window_bootstrap.dart';

const MethodChannel _previewWindowChannel =
    MethodChannel('com.hanabi.download/window');

Future<({PopupWindowThemeConfig config, Map<String, String> customFonts})>
    _loadAppPopupThemeConfig(Locale locale) async {
  try {
    final clientConfig = ClientConfigService();
    final fontService = FontService();
    final localizationService = LocalizationService();
    await clientConfig.initialize();
    await fontService.loadFont();
    await localizationService.initialize(clientConfig);
    fontService.updateLanguagePackDefaults(localizationService.languagePacks);
    for (final entry in fontService.customFonts.entries) {
      try {
        final file = File(entry.value);
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          final loader = FontLoader(entry.key)
            ..addFont(Future.value(ByteData.view(bytes.buffer)));
          await loader.load();
        }
      } catch (_) {}
    }
    final fontStack = fontService.resolveFontStack(locale);
    return (
      config: PopupWindowThemeConfig(
        themeMode:
            AppThemeModeStorage.fromStorageValue(clientConfig.getThemeMode()),
        fontFamily: fontStack.primaryFamily,
        fontFamilyFallback: fontStack.fallbackFamilies,
        textScaleFactor: clientConfig.getWindowScaleFactor(),
        classicControlVisuals: clientConfig.getClassicControlVisuals(),
      ),
      customFonts: Map<String, String>.from(fontService.customFonts),
    );
  } catch (_) {
    return (
      config: const PopupWindowThemeConfig(fontFamily: ''),
      customFonts: const <String, String>{},
    );
  }
}

@pragma('vm:entry-point')
Future<void> popupMain(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final launchData = PopupWindowLaunchData.fromArgs(args);
  final locale = parsePopupLocaleTag(launchData.localeTag) ?? const Locale('zh');
  final loaded = await _loadAppPopupThemeConfig(locale);
  await runPopupWindowApp(args, themeConfig: loaded.config);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  await CustomIcons.FluentIcons.initialize();
  unawaited(preloadMiuixGlassShaders());
  final loaded = await _loadAppPopupThemeConfig(const Locale('zh'));
  runApp(_PopupPreviewStudioApp(
    themeConfig: loaded.config,
    customFonts: loaded.customFonts,
  ));
  try {
    await windowManager.setTitle('Hanabi Miuix Popup Preview');
    await windowManager.setSize(const Size(1280, 780));
    await windowManager.center();
    await windowManager.show();
    await windowManager.focus();
    await _previewWindowChannel.invokeMethod<void>('bringToFront');
  } catch (e) {
    debugPrint('Preview window show error: $e');
  }
}

class _PopupPreviewStudioApp extends StatefulWidget {
  const _PopupPreviewStudioApp({
    required this.themeConfig,
    required this.customFonts,
  });

  final PopupWindowThemeConfig themeConfig;
  final Map<String, String> customFonts;

  @override
  State<_PopupPreviewStudioApp> createState() => _PopupPreviewStudioAppState();
}

class _PopupPreviewStudioAppState extends State<_PopupPreviewStudioApp> {
  AppThemeMode _themeMode = AppThemeMode.dark;
  String _stage = 'compose';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_openNativePopup(_stage));
    });
  }

  Map<String, Object?> _buildPayload(
    String stage, {
    bool uniqueTitle = false,
  }) {
    final fileName = switch (stage) {
      'progress' => 'hanabi-popup-preview-video.mp4',
      'completed' => 'hanabi-popup-preview.txt',
      _ => 'ZSnaper-v1.0.0-win-x64-full.zip',
    };
    return <String, Object?>{
      'url':
          'https://release-assets.githubusercontent.com/github-production-release-asset/$fileName',
      'filename': fileName,
      'save_path': r'C:\Users\Demo\Downloads',
      'window_title': uniqueTitle
          ? 'Hanabi Popup Preview $stage ${DateTime.now().microsecondsSinceEpoch}'
          : 'Hanabi Popup Preview $stage',
      'locale': 'zh-CN',
      'theme_mode': _themeMode == AppThemeMode.dark ? 'dark' : 'light',
      if (widget.themeConfig.hasFontFamily)
        'font_family': widget.themeConfig.fontFamily.trim(),
      if (widget.themeConfig.fontFamilyFallback.isNotEmpty)
        'font_family_fallback': widget.themeConfig.fontFamilyFallback,
      if (widget.customFonts.isNotEmpty) 'custom_fonts': widget.customFonts,
      'file_size': 268 * 1024 * 1024,
      'cookies': 'session=preview',
      'referer': 'https://github.com/demo/ZSnaper/releases',
      'user_agent': 'Mozilla/5.0',
      'headers': <String, Object?>{
        'Accept': '*/*',
        'Origin': 'https://github.com',
      },
      'debug_preview': <String, Object?>{'stage': stage},
    };
  }

  Future<void> _openNativePopup(String stage) async {
    final payload = _buildPayload(stage, uniqueTitle: true);
    try {
      await _previewWindowChannel.invokeMethod<bool>(
        'showPopupWindow',
        <String, Object?>{
          'payload': jsonEncode(payload),
          'title': payload['window_title'],
        },
      );
    } catch (e) {
      debugPrint('Preview showPopupWindow failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = AppTheme.themeDataForMode(
      _themeMode,
      platformBrightness:
          _themeMode == AppThemeMode.dark ? Brightness.dark : Brightness.light,
    );
    final fontFamily = widget.themeConfig.hasFontFamily
        ? widget.themeConfig.fontFamily.trim()
        : null;
    final fontFallbacks = widget.themeConfig.fontFamilyFallback;
    final hasFontOverride = fontFamily != null || fontFallbacks.isNotEmpty;
    final typography = baseTheme.typography;
    final theme = hasFontOverride
        ? baseTheme.copyWith(
            typography: Typography.raw(
              body: typography.body?.copyWith(
                fontFamily: fontFamily,
                fontFamilyFallback: fontFallbacks,
              ),
              bodyLarge: typography.bodyLarge?.copyWith(
                fontFamily: fontFamily,
                fontFamilyFallback: fontFallbacks,
              ),
              bodyStrong: typography.bodyStrong?.copyWith(
                fontFamily: fontFamily,
                fontFamilyFallback: fontFallbacks,
              ),
              caption: typography.caption?.copyWith(
                fontFamily: fontFamily,
                fontFamilyFallback: fontFallbacks,
              ),
              subtitle: typography.subtitle?.copyWith(
                fontFamily: fontFamily,
                fontFamilyFallback: fontFallbacks,
              ),
              title: typography.title?.copyWith(
                fontFamily: fontFamily,
                fontFamilyFallback: fontFallbacks,
              ),
              titleLarge: typography.titleLarge?.copyWith(
                fontFamily: fontFamily,
                fontFamilyFallback: fontFallbacks,
              ),
              display: typography.display?.copyWith(
                fontFamily: fontFamily,
                fontFamilyFallback: fontFallbacks,
              ),
            ),
          )
        : baseTheme;
    final isDark = theme.brightness == Brightness.dark;
    final launchData = PopupWindowLaunchData.fromJson(_buildPayload(_stage));

    return FluentApp(
      title: 'Hanabi Miuix Popup Preview',
      debugShowCheckedModeBanner: false,
      theme: theme,
      locale: const Locale('zh'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        FallbackFluentLocalizationsDelegate(),
        FallbackMaterialLocalizationsDelegate(),
        FallbackCupertinoLocalizationsDelegate(),
        GlobalWidgetsLocalizations.delegate,
      ],
      builder: (context, child) {
        final content = child ?? const SizedBox.shrink();
        if (!hasFontOverride) return content;
        return DefaultTextStyle.merge(
          style: TextStyle(
            fontFamily: fontFamily,
            fontFamilyFallback: fontFallbacks,
          ),
          child: content,
        );
      },
      home: MiuixPopupThemeBridge(
        child: ScaffoldPage(
          padding: EdgeInsets.zero,
          content: ColoredBox(
            color: isDark ? const Color(0xFF0D1117) : const Color(0xFFE9EEF5),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                  child: Row(
                    children: [
                      const Text(
                        'Miuix 柔光玻璃双版本弹窗预览',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 16),
                      for (final stage in const [
                        ('compose', '新建下载'),
                        ('progress', '下载进度'),
                        ('completed', '下载完成'),
                      ]) ...[
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ToggleButton(
                            checked: _stage == stage.$1,
                            onChanged: (_) =>
                                setState(() => _stage = stage.$1),
                            child: Text(stage.$2),
                          ),
                        ),
                      ],
                      const Spacer(),
                      ToggleButton(
                        checked: isDark,
                        onChanged: (dark) => setState(
                          () => _themeMode =
                              dark ? AppThemeMode.dark : AppThemeMode.light,
                        ),
                        child: Text(isDark ? '深色模式' : '浅色模式'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () => unawaited(_openNativePopup(_stage)),
                        child: const Text('拉起原生独立弹窗'),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _PreviewPane(
                            title: '版本 1：独立弹窗（PopupWindowPage）',
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                maxWidth: 584,
                                maxHeight: 520,
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: PopupWindowPage(
                                  key: ValueKey('standalone-$_stage-$isDark'),
                                  launchData: launchData.withWindowEffect(null),
                                  enableNativeWindowSync: false,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 20),
                        Expanded(
                          child: _PreviewPane(
                            title: '版本 2：嵌入式回退弹窗（PopupDownloadDialog）',
                            child: PopupDownloadDialog(
                              key: ValueKey('embedded-$isDark'),
                              url: launchData.url,
                              suggestedFilename: launchData.filename,
                              expectedSizeHint: launchData.expectedSizeHint,
                              referer: launchData.referer,
                              userAgent: launchData.userAgent,
                              cookies: launchData.cookies,
                              headers: launchData.headers,
                            ),
                          ),
                        ),
                      ],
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

class _PreviewPane extends StatelessWidget {
  const _PreviewPane({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 16),
        Flexible(
          child: Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(child: child),
          ),
        ),
      ],
    );
  }
}
