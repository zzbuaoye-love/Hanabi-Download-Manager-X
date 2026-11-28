import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;

import '../l10n/app_localizations.dart';
import '../l10n/fallback_localizations_delegate.dart';
import '../models/download_intent.dart';
import '../services/client_config_service.dart';
import '../services/kernel/kernel_manager.dart';
import '../theme/app_theme.dart';
import '../utils/constants.dart';
import '../utils/fluent_icons.dart' as CustomIcons;
import '../widgets/file_icon_widget.dart';
import 'miuix_popup_kit.dart';

int? _readPositiveInt(Object? raw) {
  final value = raw is num ? raw.toInt() : int.tryParse('$raw');
  return value != null && value > 0 ? value : null;
}

const MethodChannel _popupWindowChannel =
    MethodChannel('com.hanabi.download/window');
const String _popupBridgeBaseUrl = 'http://127.0.0.1:19998';
bool get _disableWindowsSemanticsWorkaround =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

class PopupWindowThemeConfig {
  const PopupWindowThemeConfig({
    this.themeMode = AppThemeMode.system,
    required this.fontFamily,
    this.fontFamilyFallback = const [],
    this.textScaleFactor = 1.0,
    this.classicControlVisuals = true,
  });

  final AppThemeMode themeMode;
  final String fontFamily;
  final List<String> fontFamilyFallback;
  final double textScaleFactor;
  final bool classicControlVisuals;

  bool get hasFontFamily => fontFamily.trim().isNotEmpty;
  double get safeTextScaleFactor =>
      textScaleFactor.isFinite && textScaleFactor > 0 ? textScaleFactor : 1.0;
}

class PopupWindowEffectConfig {
  const PopupWindowEffectConfig({
    required this.enabled,
    required this.mode,
    required this.alpha,
    required this.isWindows11,
    this.roundedCornersEnabled = true,
    this.nativeMaterialReady = true,
  });

  final bool enabled;
  final String mode;
  final int alpha;
  final bool isWindows11;
  final bool roundedCornersEnabled;
  final bool nativeMaterialReady;

  bool get isMicaEffect =>
      enabled && (mode == 'mica_main' || mode == 'mica_transient');

  bool get isTransparentBackground =>
      enabled &&
      nativeMaterialReady &&
      (mode == 'acrylic' ||
          mode == 'blur' ||
          mode == 'mica_main' ||
          mode == 'mica_transient');

  double get panelBackgroundAlpha {
    if (!isTransparentBackground) {
      return 1.0;
    }
    // Dark translucent panels over DWM base (not milky white full-bleed).
    if (mode == 'mica_transient') {
      return isWindows11 ? 0.68 : 0.78;
    }
    if (isMicaEffect) {
      return isWindows11 ? 0.58 : 0.72;
    }
    if (mode == 'acrylic') {
      return isWindows11 ? 0.50 : 0.55;
    }
    if (mode == 'blur') {
      if (isWindows11) {
        // Win11 blur is remapped away; keep a safe fixed fill if forced.
        return 0.80;
      }
      final effectOpacity = (alpha / 255.0).clamp(0.0, 1.0);
      return 0.50 + effectOpacity * 0.30;
    }
    return 1.0;
  }

  factory PopupWindowEffectConfig.fromJson(Object? raw) {
    if (raw is! Map) {
      return const PopupWindowEffectConfig(
        enabled: false,
        mode: 'none',
        alpha: 255,
        isWindows11: false,
      );
    }

    bool readBool(String key, {bool fallback = false}) {
      final value = raw[key];
      return value is bool ? value : fallback;
    }

    int readAlpha() {
      final value = raw['alpha'];
      final parsed =
          value is int ? value : int.tryParse(value?.toString() ?? '');
      return (parsed ?? 255).clamp(0, 255).toInt();
    }

    return PopupWindowEffectConfig(
      enabled: readBool('enabled'),
      mode: raw['mode']?.toString() ?? 'none',
      alpha: readAlpha(),
      isWindows11: readBool('is_windows11'),
      roundedCornersEnabled: readBool(
        'rounded_corners_enabled',
        fallback: true,
      ),
      nativeMaterialReady: readBool(
        'native_material_ready',
        fallback: readBool('enabled'),
      ),
    );
  }

  PopupWindowEffectConfig withNativeState(Map<Object?, Object?> state) {
    final requestedMode = state['requestedMode']?.toString() ?? 'none';
    final expectedMode = enabled ? mode : 'none';
    if (requestedMode != expectedMode) return this;

    final hresult = (state['hresult'] as num?)?.toInt() ?? -1;
    final appliedMode = state['appliedMode']?.toString() ?? 'none';
    final ready = enabled &&
        hresult >= 0 &&
        state['compositionEnabled'] == true &&
        state['transparencyEnabled'] == true &&
        state['highContrast'] != true &&
        appliedMode != 'none';
    return PopupWindowEffectConfig(
      enabled: enabled,
      mode: mode,
      alpha: alpha,
      isWindows11: state['isWindows11'] is bool
          ? state['isWindows11'] == true
          : isWindows11,
      roundedCornersEnabled: roundedCornersEnabled,
      nativeMaterialReady: ready,
    );
  }
}

Future<void> runPopupWindowApp(
  List<String> args, {
  PopupWindowThemeConfig? themeConfig,
}) async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  await CustomIcons.FluentIcons.initialize();
  unawaited(preloadMiuixGlassShaders());
  final launchData = PopupWindowLaunchData.fromArgs(args);
  final locale = parsePopupLocaleTag(launchData.localeTag) ??
      binding.platformDispatcher.locale;

  runApp(PopupWindowApp(
    launchData: launchData,
    locale: locale,
    themeConfig: themeConfig,
  ));
}

class PopupWindowLaunchData {
  const PopupWindowLaunchData({
    required this.url,
    required this.filename,
    required this.savePath,
    required this.windowTitle,
    this.debugPreviewStage,
    this.localeTag,
    this.themeMode,
    this.textScaleFactor,
    this.fontFamily,
    this.fontFamilyFallback = const [],
    this.customFonts = const {},
    this.referer,
    this.userAgent,
    this.cookies,
    this.headers,
    this.expectedSizeHint,
    this.windowEffect,
  });

  final String url;
  final String? filename;
  final String savePath;
  final String windowTitle;
  final String? debugPreviewStage;
  final String? localeTag;
  final AppThemeMode? themeMode;
  final double? textScaleFactor;
  final String? fontFamily;
  final List<String> fontFamilyFallback;
  final Map<String, String> customFonts;
  final String? referer;
  final String? userAgent;
  final String? cookies;
  final Map<String, dynamic>? headers;
  final int? expectedSizeHint;
  final PopupWindowEffectConfig? windowEffect;

  double? get safeTextScaleFactor => (textScaleFactor != null &&
          textScaleFactor!.isFinite &&
          textScaleFactor! > 0)
      ? textScaleFactor
      : null;

  PopupWindowLaunchData withWindowEffect(PopupWindowEffectConfig? effect) {
    return PopupWindowLaunchData(
      url: url,
      filename: filename,
      savePath: savePath,
      windowTitle: windowTitle,
      debugPreviewStage: debugPreviewStage,
      localeTag: localeTag,
      themeMode: themeMode,
      textScaleFactor: textScaleFactor,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
      customFonts: customFonts,
      referer: referer,
      userAgent: userAgent,
      cookies: cookies,
      headers: headers,
      expectedSizeHint: expectedSizeHint,
      windowEffect: effect,
    );
  }

  factory PopupWindowLaunchData.fromArgs(List<String> args) {
    if (args.isEmpty) {
      return PopupWindowLaunchData.empty();
    }

    try {
      final json = jsonDecode(args.first) as Map<Object?, Object?>;
      return PopupWindowLaunchData.fromJson(json);
    } catch (_) {
      return PopupWindowLaunchData.empty();
    }
  }

  factory PopupWindowLaunchData.fromJson(Map<Object?, Object?> json) {
    final headersRaw = json['headers'];
    final debugPreviewRaw = json['debug_preview'];
    final rawThemeMode = json['theme_mode']?.toString().trim();
    final rawScale = json['scale_factor'];
    final parsedScale = rawScale is num
        ? rawScale.toDouble()
        : double.tryParse(rawScale?.toString() ?? '');
    final rawFontFamily = json['font_family']?.toString().trim();
    final rawFontFallbacks = json['font_family_fallback'];
    final parsedFontFallbacks = rawFontFallbacks is List
        ? rawFontFallbacks
            .map((e) => e?.toString().trim() ?? '')
            .where((e) => e.isNotEmpty)
            .toList()
        : const <String>[];
    final rawCustomFonts = json['custom_fonts'];
    final parsedCustomFonts = rawCustomFonts is Map
        ? <String, String>{
            for (final entry in rawCustomFonts.entries)
              if (entry.key != null &&
                  entry.value != null &&
                  entry.key.toString().trim().isNotEmpty &&
                  entry.value.toString().trim().isNotEmpty)
                entry.key.toString().trim(): entry.value.toString().trim(),
          }
        : const <String, String>{};
    return PopupWindowLaunchData(
      url: json['url']?.toString() ?? '',
      filename: json['filename']?.toString(),
      windowTitle: json['window_title']?.toString().trim().isNotEmpty == true
          ? json['window_title']!.toString().trim()
          : 'Hanabi Download Pop',
      savePath: json['save_path']?.toString().trim().isNotEmpty == true
          ? json['save_path']!.toString().trim()
          : _defaultDownloadDirectory(),
      debugPreviewStage: debugPreviewRaw is Map
          ? debugPreviewRaw['stage']?.toString()
          : json['debug_preview_stage']?.toString(),
      localeTag: json['locale']?.toString(),
      themeMode: (rawThemeMode != null && rawThemeMode.isNotEmpty)
          ? AppThemeModeStorage.fromStorageValue(rawThemeMode)
          : null,
      textScaleFactor:
          (parsedScale != null && parsedScale.isFinite && parsedScale > 0)
              ? parsedScale
              : null,
      fontFamily: (rawFontFamily != null && rawFontFamily.isNotEmpty)
          ? rawFontFamily
          : null,
      fontFamilyFallback: parsedFontFallbacks,
      customFonts: parsedCustomFonts,
      referer: json['referer']?.toString(),
      userAgent: (json['user_agent'] ?? json['userAgent'])?.toString(),
      cookies: json['cookies']?.toString(),
      headers: headersRaw is Map
          ? headersRaw.map(
              (key, value) => MapEntry(key.toString(), value),
            )
          : null,
      expectedSizeHint: _readPositiveInt(json['file_size'] ?? json['fileSize']),
      windowEffect: PopupWindowEffectConfig.fromJson(json['window_effect']),
    );
  }

  factory PopupWindowLaunchData.empty() => PopupWindowLaunchData(
        url: '',
        filename: null,
        windowTitle: 'Hanabi Download Pop',
        savePath: _defaultDownloadDirectory(),
        debugPreviewStage: null,
        windowEffect: null,
      );
}

Locale? parsePopupLocaleTag(String? tag) {
  final value = tag?.trim();
  if (value == null || value.isEmpty) {
    return null;
  }

  final parts = value.replaceAll('_', '-').split('-');
  if (parts.isEmpty || parts.first.isEmpty) {
    return null;
  }

  return Locale.fromSubtags(
    languageCode: parts.first.toLowerCase(),
    countryCode: parts.length > 1 ? parts[1].toUpperCase() : null,
  );
}

String _defaultDownloadDirectory() {
  final home = Platform.environment['USERPROFILE'] ??
      Platform.environment['HOME'] ??
      Directory.current.path;
  return '$home\\Downloads';
}

enum _PopupWindowStage {
  compose,
  progress,
  completed,
}

_PopupWindowStage? _parsePopupWindowStage(String? value) {
  return switch (value?.trim().toLowerCase()) {
    'compose' => _PopupWindowStage.compose,
    'progress' => _PopupWindowStage.progress,
    'completed' => _PopupWindowStage.completed,
    _ => null,
  };
}

const double _popupHorizontalInset = MiuixPopupMetrics.horizontalInset;
const double _popupVerticalInset = MiuixPopupMetrics.verticalInset;
const double _popupSectionGap = MiuixPopupMetrics.sectionGap;
const double _popupActionsInset = MiuixPopupMetrics.contentToActionsGap;
const double _popupPairedActionGap = MiuixPopupMetrics.pairedActionGap;

String sanitizePopupFileName(String raw) {
  final cleaned = raw
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'[. ]+$'), '');
  return cleaned;
}

class _PopupSegmentSnapshot {
  const _PopupSegmentSnapshot({
    required this.index,
    required this.progress,
    required this.status,
    required this.size,
  });

  final int index;
  final double progress;
  final String status;
  final int size;

  factory _PopupSegmentSnapshot.fromJson(Map<String, dynamic> json) {
    return _PopupSegmentSnapshot(
      index: _asInt(json['index']),
      progress: _asDouble(json['progress']).clamp(0, 1).toDouble(),
      status: json['status']?.toString() ?? 'pending',
      size: _asInt(json['size']),
    );
  }
}

class _PopupTaskSnapshot {
  const _PopupTaskSnapshot({
    required this.taskId,
    required this.fileName,
    this.filePath,
    required this.status,
    required this.progress,
    required this.downloadedSize,
    required this.totalSize,
    required this.speed,
    required this.remainingSeconds,
    required this.segments,
    this.error,
  });

  final String taskId;
  final String fileName;
  final String? filePath;
  final String status;
  final double progress;
  final int downloadedSize;
  final int totalSize;
  final int speed;
  final int remainingSeconds;
  final List<_PopupSegmentSnapshot> segments;
  final String? error;

  bool get isCompleted => status == 'completed';
  bool get isPaused => status == 'paused';
  bool get isFailed => status == 'failed';
  bool get isMerging => status == 'merging';
  bool get isPending => status == 'pending';
  bool get isDownloading => status == 'downloading';
  double get progressRatio => (progress / 100).clamp(0, 1).toDouble();

  _PopupTaskSnapshot copyWith({
    String? taskId,
    String? fileName,
    String? filePath,
    String? status,
    double? progress,
    int? downloadedSize,
    int? totalSize,
    int? speed,
    int? remainingSeconds,
    List<_PopupSegmentSnapshot>? segments,
    String? error,
    bool clearError = false,
  }) {
    return _PopupTaskSnapshot(
      taskId: taskId ?? this.taskId,
      fileName: fileName ?? this.fileName,
      filePath: filePath ?? this.filePath,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      downloadedSize: downloadedSize ?? this.downloadedSize,
      totalSize: totalSize ?? this.totalSize,
      speed: speed ?? this.speed,
      remainingSeconds: remainingSeconds ?? this.remainingSeconds,
      segments: segments ?? this.segments,
      error: clearError ? null : (error ?? this.error),
    );
  }

  factory _PopupTaskSnapshot.fromJson(Map<String, dynamic> json) {
    final segmentsRaw = json['segments'];
    final rawFilePath = json['file_path']?.toString().trim();
    return _PopupTaskSnapshot(
      taskId: json['task_id']?.toString() ?? '',
      fileName: json['filename']?.toString() ?? '',
      filePath:
          (rawFilePath != null && rawFilePath.isNotEmpty) ? rawFilePath : null,
      status: json['status']?.toString() ?? 'pending',
      progress: _asDouble(json['progress']).clamp(0, 100).toDouble(),
      downloadedSize: _asInt(json['downloaded_size']),
      totalSize: _asInt(json['total_size']),
      speed: _asInt(json['speed']),
      remainingSeconds: _asInt(json['remaining_seconds']),
      segments: segmentsRaw is List
          ? segmentsRaw
              .whereType<Map>()
              .map(
                (entry) => _PopupSegmentSnapshot.fromJson(
                  entry.map(
                    (key, value) => MapEntry(key.toString(), value),
                  ),
                ),
              )
              .toList()
          : const [],
      error: json['error']?.toString(),
    );
  }
}

int _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

double _asDouble(Object? value) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

class PopupWindowApp extends StatefulWidget {
  const PopupWindowApp({
    super.key,
    required this.launchData,
    required this.locale,
    this.themeConfig,
  });

  final PopupWindowLaunchData launchData;
  final Locale locale;
  final PopupWindowThemeConfig? themeConfig;

  @override
  State<PopupWindowApp> createState() => _PopupWindowAppState();
}

class _PopupWindowAppState extends State<PopupWindowApp>
    with WidgetsBindingObserver {
  late PopupWindowLaunchData _launchData;
  late Locale _locale;
  final Set<String> _loadedCustomFonts = <String>{};

  @override
  void initState() {
    super.initState();
    _launchData = widget.launchData;
    _locale = widget.locale;
    WidgetsBinding.instance.addObserver(this);
    _popupWindowChannel.setMethodCallHandler(_handleAppMethodCall);
    unawaited(_ensureCustomFontsLoaded(_launchData.customFonts));
  }

  Future<void> _ensureCustomFontsLoaded(Map<String, String> customFonts) async {
    if (customFonts.isEmpty) return;
    var loadedAny = false;
    for (final entry in customFonts.entries) {
      final cacheKey = '${entry.key}|${entry.value}';
      if (_loadedCustomFonts.contains(cacheKey)) continue;
      try {
        final file = File(entry.value);
        if (!await file.exists()) continue;
        final bytes = await file.readAsBytes();
        final loader = FontLoader(entry.key)
          ..addFont(Future.value(ByteData.view(bytes.buffer)));
        await loader.load();
        _loadedCustomFonts.add(cacheKey);
        loadedAny = true;
      } catch (e) {
        debugPrint('Failed to load popup custom font ${entry.key}: $e');
      }
    }
    if (loadedAny && mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _popupWindowChannel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<Object?> _handleAppMethodCall(MethodCall call) async {
    if (call.method == 'windowEffectStateChanged') {
      final arguments = call.arguments;
      final currentEffect = _launchData.windowEffect;
      if (!mounted || arguments is! Map || currentEffect == null) return false;
      setState(() {
        _launchData = _launchData.withWindowEffect(
          currentEffect.withNativeState(
            Map<Object?, Object?>.from(arguments),
          ),
        );
      });
      return true;
    }

    if (call.method != 'updatePopupPayload') {
      return null;
    }

    final args = call.arguments;
    String? rawPayload;
    if (args is Map) {
      rawPayload = args['payload']?.toString();
    } else if (args is String) {
      rawPayload = args;
    }

    if (rawPayload == null || rawPayload.trim().isEmpty) {
      return false;
    }

    try {
      final decoded = jsonDecode(rawPayload) as Map<Object?, Object?>;
      final launchData = PopupWindowLaunchData.fromJson(decoded);
      final locale = parsePopupLocaleTag(launchData.localeTag) ??
          WidgetsBinding.instance.platformDispatcher.locale;
      if (mounted) {
        setState(() {
          _launchData = launchData;
          _locale = locale;
        });
        unawaited(_ensureCustomFontsLoaded(launchData.customFonts));
      }
      return true;
    } catch (e) {
      debugPrint('Failed to update popup payload: $e');
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final effectiveThemeMode = _launchData.themeMode ??
        widget.themeConfig?.themeMode ??
        AppThemeMode.system;
    final effectiveScaleFactor = (_launchData.safeTextScaleFactor ??
            widget.themeConfig?.safeTextScaleFactor ??
            1.0)
        .clamp(0.85, 1.35)
        .toDouble();
    final baseTheme = AppTheme.themeDataForMode(
      effectiveThemeMode,
      platformBrightness:
          WidgetsBinding.instance.platformDispatcher.platformBrightness,
      classicControlVisuals: widget.themeConfig?.classicControlVisuals ?? true,
    );
    AppTheme.applyBrightness(
      baseTheme.brightness,
      classicControlVisuals: widget.themeConfig?.classicControlVisuals ?? true,
    );
    final typography = baseTheme.typography;
    final rawFamily =
        (_launchData.fontFamily ?? widget.themeConfig?.fontFamily ?? '').trim();
    final fontFamily = rawFamily.isNotEmpty ? rawFamily : null;
    final fontFallbacks = _launchData.fontFamilyFallback.isNotEmpty
        ? _launchData.fontFamilyFallback
        : (widget.themeConfig?.fontFamilyFallback ?? const <String>[]);
    final hasFontOverride = fontFamily != null || fontFallbacks.isNotEmpty;
    final appliedTheme = hasFontOverride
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

    return FluentApp(
      title: 'Hanabi Download Pop',
      debugShowCheckedModeBanner: false,
      theme: appliedTheme.copyWith(
        focusTheme: const FocusThemeData(
          borderRadius: BorderRadius.all(Radius.circular(14)),
        ),
      ),
      locale: _locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        FallbackFluentLocalizationsDelegate(),
        FallbackMaterialLocalizationsDelegate(),
        FallbackCupertinoLocalizationsDelegate(),
        GlobalWidgetsLocalizations.delegate,
      ],
      builder: (context, child) {
        Widget content = child ?? const SizedBox.shrink();
        if (hasFontOverride) {
          content = DefaultTextStyle.merge(
            style: TextStyle(
              fontFamily: fontFamily,
              fontFamilyFallback: fontFallbacks,
            ),
            child: content,
          );
        }
        if (_disableWindowsSemanticsWorkaround) {
          content = ExcludeSemantics(child: content);
        }
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(effectiveScaleFactor),
          ),
          child: content,
        );
      },
      home: MiuixPopupThemeBridge(
        child: PopupWindowPage(
          key: ValueKey(_launchData.windowTitle),
          launchData: _launchData,
          textScaleFactor: effectiveScaleFactor,
        ),
      ),
    );
  }
}

class PopupWindowPage extends StatefulWidget {
  const PopupWindowPage({
    super.key,
    required this.launchData,
    this.textScaleFactor = 1.0,
    this.enableNativeWindowSync = true,
  });

  final PopupWindowLaunchData launchData;
  final double textScaleFactor;
  final bool enableNativeWindowSync;

  @override
  State<PopupWindowPage> createState() => _PopupWindowPageState();
}

class _PopupWindowPageState extends State<PopupWindowPage> {
  late final TextEditingController _urlController;
  late final TextEditingController _fileNameController;
  late final TextEditingController _savePathController;
  Timer? _progressPollTimer;
  Timer? _copiedPathResetTimer;

  bool _isSubmitting = false;
  bool _isTransferActionBusy = false;
  bool _progressPollInFlight = false;
  bool _windowVisible = true;
  bool _requestDetailsExpanded = false;
  String? _errorText;
  String? _parsedFileName;
  String? _lastSuggestedFileName;
  bool _hasUserEditedFileName = false;
  bool _isUpdatingFileNameProgrammatically = false;
  String _defaultFileName = 'download';
  bool _windowHeightSyncScheduled = false;
  final _headerKey = GlobalKey();
  final _bodyKey = GlobalKey();
  final _actionsKey = GlobalKey();
  int? _lastRequestedWindowHeight;
  _PopupWindowStage _stage = _PopupWindowStage.compose;
  String? _activeTaskId;
  _PopupTaskSnapshot? _taskSnapshot;

  AppLocalizations get t => AppLocalizations.of(context)!;
  bool get _isChinese =>
      Localizations.localeOf(context).languageCode.toLowerCase().startsWith(
            'zh',
          );
  bool get _isDebugPreview =>
      _parsePopupWindowStage(widget.launchData.debugPreviewStage) != null;
  _PopupWindowStage? get _debugPreviewStage =>
      _parsePopupWindowStage(widget.launchData.debugPreviewStage);
  String get _openWithActionLabel => _isChinese ? '用其他方式打开' : 'Open with...';

  @override
  void initState() {
    super.initState();
    final initialFileName =
        sanitizePopupFileName(widget.launchData.filename ?? '');
    final fallbackFileName = _extractFilenameFromUrl(widget.launchData.url);

    _urlController = TextEditingController(text: widget.launchData.url);
    _fileNameController = TextEditingController(
      text: initialFileName.isNotEmpty ? initialFileName : fallbackFileName,
    );
    _savePathController =
        TextEditingController(text: widget.launchData.savePath);

    _lastSuggestedFileName =
        initialFileName.isNotEmpty ? initialFileName : fallbackFileName;
    _parsedFileName =
        initialFileName.isNotEmpty ? initialFileName : fallbackFileName;
    _hasUserEditedFileName = initialFileName.isNotEmpty;
    _applyDebugPreviewStateIfNeeded();

    _urlController.addListener(_onUrlChanged);
    _fileNameController.addListener(_onFileNameChanged);
    _logToMain(
      'info',
      'Popup window initialized for ${widget.launchData.url} title=${widget.launchData.windowTitle}',
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_logChannelWindowDebugInfo('init'));
      unawaited(_syncWindowHeightForCurrentLayout(force: true));
      Future<void>.delayed(const Duration(milliseconds: 120), () {
        if (!mounted) {
          return;
        }
        unawaited(_syncWindowHeightForCurrentLayout(force: true));
      });
    });
  }

  @override
  void didUpdateWidget(covariant PopupWindowPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final payloadChanged = oldWidget.launchData.url != widget.launchData.url ||
        oldWidget.launchData.filename != widget.launchData.filename ||
        oldWidget.launchData.savePath != widget.launchData.savePath ||
        oldWidget.launchData.debugPreviewStage !=
            widget.launchData.debugPreviewStage;

    if (payloadChanged) {
      _progressPollTimer?.cancel();
      _progressPollTimer = null;
      _progressPollInFlight = false;
      _windowVisible = true;
      _requestDetailsExpanded = false;
      _isSubmitting = false;
      _isTransferActionBusy = false;
      _errorText = null;
      _activeTaskId = null;
      _taskSnapshot = null;
      _stage = _PopupWindowStage.compose;

      final initialFileName =
          sanitizePopupFileName(widget.launchData.filename ?? '');
      final fallbackFileName = _extractFilenameFromUrl(widget.launchData.url);
      _isUpdatingFileNameProgrammatically = true;
      _urlController.text = widget.launchData.url;
      _fileNameController.text =
          initialFileName.isNotEmpty ? initialFileName : fallbackFileName;
      _savePathController.text = widget.launchData.savePath;
      _isUpdatingFileNameProgrammatically = false;

      _lastSuggestedFileName =
          initialFileName.isNotEmpty ? initialFileName : fallbackFileName;
      _parsedFileName =
          initialFileName.isNotEmpty ? initialFileName : fallbackFileName;
      _hasUserEditedFileName = initialFileName.isNotEmpty;
      _applyDebugPreviewStateIfNeeded();
      _scheduleCurrentLayoutHeightSync(force: true);
    } else if ((oldWidget.textScaleFactor - widget.textScaleFactor).abs() >
        0.01) {
      _scheduleCurrentLayoutHeightSync(force: true);
    }
  }

  void _applyDebugPreviewStateIfNeeded() {
    final previewStage = _debugPreviewStage;
    if (previewStage == null) {
      return;
    }

    final fileName = _effectivePreviewFileName().trim().isNotEmpty
        ? _effectivePreviewFileName().trim()
        : 'hanabi-popup-preview.txt';
    _isSubmitting = false;
    _isTransferActionBusy = false;
    _errorText = null;
    _activeTaskId = 'debug-preview-${previewStage.name}';
    _stage = previewStage;
    _taskSnapshot = switch (previewStage) {
      _PopupWindowStage.compose => null,
      _PopupWindowStage.progress => _buildDebugPreviewSnapshot(
          stage: _PopupWindowStage.progress,
          fileName: fileName,
        ),
      _PopupWindowStage.completed => _buildDebugPreviewSnapshot(
          stage: _PopupWindowStage.completed,
          fileName: fileName,
        ),
    };

    if (previewStage == _PopupWindowStage.completed) {
      unawaited(_ensureDebugPreviewFile());
    }
  }

  _PopupTaskSnapshot _buildDebugPreviewSnapshot({
    required _PopupWindowStage stage,
    required String fileName,
    int? totalSize,
  }) {
    switch (stage) {
      case _PopupWindowStage.compose:
        throw StateError('Compose preview does not use a task snapshot');
      case _PopupWindowStage.progress:
        const totalBytes = 268 * 1024 * 1024;
        const progress = 67.4;
        return _PopupTaskSnapshot(
          taskId: 'debug-preview-progress',
          fileName: fileName,
          status: 'downloading',
          progress: progress,
          downloadedSize: ((progress / 100) * totalBytes).round(),
          totalSize: totalBytes,
          speed: 12 * 1024 * 1024,
          remainingSeconds: 19,
          segments: [
            _PopupSegmentSnapshot(
                index: 0,
                progress: 0.92,
                status: 'done',
                size: totalBytes ~/ 4),
            _PopupSegmentSnapshot(
                index: 1,
                progress: 0.76,
                status: 'downloading',
                size: totalBytes ~/ 4),
            _PopupSegmentSnapshot(
                index: 2,
                progress: 0.61,
                status: 'downloading',
                size: totalBytes ~/ 4),
            _PopupSegmentSnapshot(
                index: 3,
                progress: 0.38,
                status: 'pending',
                size: totalBytes ~/ 4),
          ],
        );
      case _PopupWindowStage.completed:
        final safeTotalSize = totalSize ?? 1536;
        return _PopupTaskSnapshot(
          taskId: 'debug-preview-completed',
          fileName: fileName,
          status: 'completed',
          progress: 100,
          downloadedSize: safeTotalSize,
          totalSize: safeTotalSize,
          speed: 0,
          remainingSeconds: 0,
          segments: const [],
        );
    }
  }

  Future<void> _ensureDebugPreviewFile() async {
    if (_debugPreviewStage != _PopupWindowStage.completed) {
      return;
    }

    final filePath = _resolvedDownloadedFilePath();
    if (filePath == null) {
      return;
    }

    try {
      final file = File(filePath);
      await file.parent.create(recursive: true);
      if (!await file.exists()) {
        final isChineseLocale =
            (widget.launchData.localeTag ?? '').toLowerCase().startsWith('zh');
        final content = isChineseLocale
            ? 'Hanabi Download Manager X\n这是用于调试完成态弹窗的本地预览文件。\n你可以直接测试打开、打开目录和“用其他方式打开”。\n'
            : 'Hanabi Download Manager X\nThis is a local preview file for debugging the completed popup state.\nYou can test open file, open folder, and Open with from here.\n';
        await file.writeAsString(content);
      }
      final size = await file.length();
      if (!mounted || _taskSnapshot == null || !_taskSnapshot!.isCompleted) {
        return;
      }
      setState(() {
        _taskSnapshot = _taskSnapshot!.copyWith(
          downloadedSize: size,
          totalSize: size,
        );
      });
    } catch (e) {
      _logToMain('warning', 'Failed to prepare popup debug preview file: $e');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final localizedDefault = t.popupDownloadDefaultFileName;
    if (localizedDefault.isNotEmpty && localizedDefault != _defaultFileName) {
      final previousDefault = _defaultFileName;
      _defaultFileName = localizedDefault;
      if (_fileNameController.text == previousDefault) {
        _fileNameController.text = localizedDefault;
      }
      if ((_parsedFileName ?? '').isEmpty ||
          _parsedFileName == previousDefault) {
        _parsedFileName = localizedDefault;
      }
    }
  }

  @override
  void dispose() {
    _progressPollTimer?.cancel();
    _copiedPathResetTimer?.cancel();
    _urlController.removeListener(_onUrlChanged);
    _fileNameController.removeListener(_onFileNameChanged);
    _urlController.dispose();
    _fileNameController.dispose();
    _savePathController.dispose();
    super.dispose();
  }

  MiuixPopupColors get _miuix => MiuixPopupColors.of(context);
  bool get _isTranslucent =>
      widget.launchData.windowEffect?.isTransparentBackground == true;

  @override
  Widget build(BuildContext context) {
    final miuix = _miuix;
    final windowEffect = widget.launchData.windowEffect;
    final panelBackgroundColor = miuix.surface.withValues(
      alpha: windowEffect?.panelBackgroundAlpha ?? 1.0,
    );
    final outerBackgroundColor = windowEffect?.isTransparentBackground == true
        ? Colors.transparent
        : panelBackgroundColor;
    final stageAccent = switch (_stage) {
      _PopupWindowStage.completed => miuix.success,
      _PopupWindowStage.progress => _statusAccent(_taskSnapshot?.status),
      _PopupWindowStage.compose => miuix.primary,
    };

    return ColoredBox(
      color: outerBackgroundColor,
      child: MiuixPopupGlassHost(
        colors: miuix,
        backgroundColor: panelBackgroundColor,
        translucent: _isTranslucent,
        expand: widget.enableNativeWindowSync,
        accentColor: stageAccent,
        child: MiuixGlassEntrance(
          key: ValueKey(widget.launchData.windowTitle),
          initialScale: 0.985,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: _popupHorizontalInset,
              vertical: _popupVerticalInset,
            ),
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () {
                  if (_requestDetailsExpanded) {
                    setState(() => _requestDetailsExpanded = false);
                    return;
                  }
                  if (!_isSubmitting) unawaited(_closeWindow());
                },
              },
              child: Focus(
                autofocus: _stage != _PopupWindowStage.compose,
                skipTraversal: true,
                child: _buildWorkspacePanel(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _syncWindowHeightForCurrentLayout({bool force = false}) async {
    if (!mounted || !Platform.isWindows) {
      return;
    }
    await _syncWindowHeight(force: force);
  }

  void _scheduleCurrentLayoutHeightSync({bool force = false}) {
    if (!Platform.isWindows || _windowHeightSyncScheduled) {
      return;
    }
    _windowHeightSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _windowHeightSyncScheduled = false;
      unawaited(_syncWindowHeightForCurrentLayout(force: force));
    });
  }

  int? _measureDesiredWindowHeight({double extraBodyHeight = 0}) {
    final header = _headerKey.currentContext?.size?.height;
    final body = _bodyKey.currentContext?.size?.height;
    final actions = _actionsKey.currentContext?.size?.height;
    if (header == null || body == null || actions == null) {
      return null;
    }
    return (header +
            body +
            extraBodyHeight +
            actions +
            2 * _popupVerticalInset +
            _popupSectionGap +
            _popupActionsInset)
        .ceil();
  }

  Future<void> _requestNativeWindowHeight(
    int desiredHeight, {
    bool force = false,
  }) async {
    if (!mounted || !Platform.isWindows || !widget.enableNativeWindowSync) {
      return;
    }
    if (!force && _lastRequestedWindowHeight == desiredHeight) {
      return;
    }
    _lastRequestedWindowHeight = desiredHeight;
    try {
      await _popupWindowChannel.invokeMethod<void>(
        'resizeWindow',
        <String, Object>{
          'height': desiredHeight,
        },
      );
    } catch (e) {
      _logToMain('warning', 'resizeWindow channel failed: $e');
    }
  }

  Future<void> _syncWindowHeight({bool force = false}) async {
    if (!mounted || !Platform.isWindows || !widget.enableNativeWindowSync) {
      return;
    }
    final desiredHeight = _measureDesiredWindowHeight();
    if (desiredHeight == null) {
      return;
    }
    await _requestNativeWindowHeight(desiredHeight, force: force);
  }

  void _toggleRequestDetails() {
    setState(() {
      _requestDetailsExpanded = !_requestDetailsExpanded;
    });
  }

  Widget _buildWorkspacePanel() {
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _scheduleCurrentLayoutHeightSync();
        return false;
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizeChangedLayoutNotifier(
            key: _headerKey,
            child: _buildWorkspaceSummary(),
          ),
          const SizedBox(height: _popupSectionGap),
          Flexible(
            fit: FlexFit.loose,
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(
                scrollbars: false,
              ),
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: SizeChangedLayoutNotifier(
                  key: _bodyKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    MiuixStageSwitcher(
                      child: KeyedSubtree(
                        key: ValueKey(_stage),
                        child: switch (_stage) {
                          _PopupWindowStage.compose => _buildComposeStageBody(),
                          _PopupWindowStage.progress =>
                            _buildProgressStageBody(),
                          _PopupWindowStage.completed =>
                            _buildCompletedStageBody(),
                        },
                      ),
                    ),
                    if (_errorText case final error?) ...[
                      const SizedBox(height: _popupSectionGap),
                      TweenAnimationBuilder<double>(
                        key: ValueKey(error),
                        tween: Tween<double>(begin: 0.0, end: 1.0),
                        duration: MiuixPopupMetrics.fastMotion,
                        curve: Curves.easeOutCubic,
                        builder: (context, t, child) => Opacity(
                          opacity: t.clamp(0.0, 1.0),
                          child: Transform.translate(
                            offset: Offset(0, (1 - t) * -6),
                            child: child,
                          ),
                        ),
                        child: _buildErrorBanner(error),
                      ),
                    ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: _popupActionsInset),
          SizeChangedLayoutNotifier(
            key: _actionsKey,
            child: MiuixStageSwitcher(
              duration: MiuixPopupMetrics.standardMotion,
              slideOffsetY: 0.06,
              child: KeyedSubtree(
                key: ValueKey('actions-${_stage.name}'),
                child: _buildActionBar(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWorkspaceSummary() {
    final miuix = _miuix;
    final subtitle = _summarySubtitle();
    final isCompleted = _stage == _PopupWindowStage.completed;
    final isProgress = _stage == _PopupWindowStage.progress;
    final statusAccent = _statusAccent(_taskSnapshot?.status);
    final sizeHint = widget.launchData.expectedSizeHint != null &&
            widget.launchData.expectedSizeHint! > 0
        ? _formatBytes(widget.launchData.expectedSizeHint!)
        : '';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: MouseRegion(
            cursor: SystemMouseCursors.move,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (event) {
                if (event.buttons != kPrimaryButton) return;
                _logToMain(
                  'debug',
                  'Workspace pointer down x=${event.position.dx.toStringAsFixed(1)} y=${event.position.dy.toStringAsFixed(1)}',
                );
                unawaited(_startWindowDrag());
              },
              child: Row(
                children: [
                  AnimatedContainer(
                    duration: MiuixPopupMetrics.standardMotion,
                    curve: Curves.easeOutCubic,
                    width: 44,
                    height: 44,
                    decoration: ShapeDecoration(
                      color: isCompleted
                          ? miuix.successContainer
                          : miuix.cardFill(translucent: _isTranslucent),
                      shape: miuixSquircleBorder(
                        14,
                        side: BorderSide(
                          color: isCompleted
                              ? miuix.success.withValues(alpha: 0.35)
                              : (isProgress
                                  ? statusAccent.withValues(alpha: 0.32)
                                  : miuix.rimStroke(
                                      translucent: _isTranslucent,
                                    )),
                        ),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: IgnorePointer(
                      child: AnimatedSwitcher(
                        duration: MiuixPopupMetrics.standardMotion,
                        switchInCurve: Curves.easeOutBack,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: ScaleTransition(
                            scale: Tween<double>(begin: 0.72, end: 1.0)
                                .animate(animation),
                            child: child,
                          ),
                        ),
                        child: isCompleted
                            ? Icon(
                                CustomIcons.FluentIcons.checkmark_circle_20,
                                key: const ValueKey('badge-completed'),
                                size: 24,
                                color: miuix.success,
                              )
                            : FileIconWidget(
                                key: ValueKey(
                                  'badge-${_effectivePreviewFileName()}',
                                ),
                                fileName: _effectivePreviewFileName(),
                                size: 24,
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: MiuixPopupMetrics.fastMotion,
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          ...previous,
                          if (current != null) current,
                        ],
                      ),
                      child: Column(
                        key: ValueKey('header-${_stage.name}'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  _summaryTitle(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: FluentTheme.of(context)
                                      .typography
                                      .bodyStrong
                                      ?.copyWith(
                                        color: miuix.onSurface,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.2,
                                        height: 1.2,
                                      ),
                                ),
                              ),
                              if (_stage == _PopupWindowStage.compose &&
                                  sizeHint.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                MiuixPopupTag(
                                  text: sizeHint,
                                  backgroundColor: miuix.tertiaryContainer,
                                  foregroundColor: miuix.onTertiaryContainer,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                ),
                              ] else if (isCompleted) ...[
                                const SizedBox(width: 8),
                                MiuixPopupTag(
                                  text: _formatBytes(
                                    _taskSnapshot?.totalSize ?? 0,
                                  ),
                                  backgroundColor: miuix.successContainer,
                                  foregroundColor: miuix.success,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Tooltip(
                            message: _stage == _PopupWindowStage.compose
                                ? ''
                                : subtitle,
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: FluentTheme.of(context)
                                  .typography
                                  .caption
                                  ?.copyWith(
                                    color: miuix.onSurfaceVariantSummary,
                                    fontSize: 12,
                                    height: 1.25,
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
        const SizedBox(width: 10),
        _WindowFrameButton(
          debugLabel: 'minimize',
          tooltip: _isChinese ? '最小化' : 'Minimize',
          icon: CustomIcons.FluentIcons.subtract_24,
          colors: miuix,
          onPointerDownLog: (message) => _logToMain('debug', message),
          onPressed: _isSubmitting ? null : _minimizeWindow,
        ),
        const SizedBox(width: 6),
        _WindowFrameButton(
          debugLabel: 'close',
          tooltip: t.popupDownloadActionClose,
          icon: CustomIcons.FluentIcons.dismiss_24,
          colors: miuix,
          isDestructive: true,
          onPointerDownLog: (message) => _logToMain('debug', message),
          onPressed: _isSubmitting ? null : _closeWindow,
        ),
      ],
    );
  }

  Widget _buildMiuixPill(
    String text, {
    required Color backgroundColor,
    required Color foregroundColor,
  }) {
    return MiuixPopupTag(
        text: text,
        backgroundColor: backgroundColor,
        foregroundColor: foregroundColor);
  }

  Widget _buildComposeStageBody() {
    final miuix = _miuix;
    final extension = _currentExtensionLabel();
    final filename = MiuixPopupTextField(
      controller: _fileNameController,
      label: t.popupDownloadFileNameLabel,
      placeholder: t.popupDownloadFileNamePlaceholder,
      leadingIcon: CustomIcons.FluentIcons.document_20,
      colors: miuix,
      autofocus: widget.launchData.url.trim().isNotEmpty,
      onSubmitted: _handleSubmit,
      trailing: extension == '--'
          ? null
          : ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 64),
              child: _buildMiuixPill(
                extension,
                backgroundColor: miuix.tertiaryContainer,
                foregroundColor: miuix.onTertiaryContainer,
              ),
            ),
    );
    final destination = MiuixPopupTextField(
      controller: _savePathController,
      label: t.popupDownloadSavePathLabel,
      placeholder: t.popupDownloadSavePathPlaceholder,
      leadingIcon: CustomIcons.FluentIcons.folder_20,
      colors: miuix,
      onSubmitted: _handleSubmit,
      trailing: MiuixSpringPress(
        enabled: !_isSubmitting,
        pressedScale: 0.92,
        child: Tooltip(
          message: t.settingsBrowseButton,
          child: SizedBox.square(
            dimension: 34,
            child: IconButton(
              icon: Icon(CustomIcons.FluentIcons.folder_open_20, size: 16),
              style: miuixPopupButtonStyle(miuix, iconOnly: true),
              onPressed: _isSubmitting ? null : _pickFolder,
            ),
          ),
        ),
      ),
    );
    final formCard = MiuixPopupCard(
      colors: miuix,
      translucent: _isTranslucent,
      padding: const EdgeInsets.all(12),
      child: Column(children: [
        MiuixPopupTextField(
          controller: _urlController,
          label: t.popupDownloadLinkLabel,
          placeholder: t.popupDownloadLinkPlaceholder,
          leadingIcon: CustomIcons.FluentIcons.link_20,
          colors: miuix,
          autofocus: widget.launchData.url.trim().isEmpty,
          onSubmitted: _handleSubmit,
        ),
        const SizedBox(height: MiuixPopupMetrics.fieldGap),
        LayoutBuilder(builder: (context, constraints) {
          final halves = constraints.maxWidth >= 480 * widget.textScaleFactor;
          final width = halves
              ? (constraints.maxWidth - MiuixPopupMetrics.fieldGap) / 2
              : constraints.maxWidth;
          return Wrap(
              spacing: MiuixPopupMetrics.fieldGap,
              runSpacing: MiuixPopupMetrics.fieldGap,
              children: [
                SizedBox(width: width, child: filename),
                SizedBox(width: width, child: destination),
              ]);
        }),
      ]),
    );

    final hasCookie = widget.launchData.cookies?.trim().isNotEmpty == true;
    final hasReferer = widget.launchData.referer?.trim().isNotEmpty == true;
    final hasUserAgent = widget.launchData.userAgent?.trim().isNotEmpty == true;
    final host = _currentHostLabel();
    final headers = widget.launchData.headers?.length ?? 0;
    final hasDetails =
        host.isNotEmpty || headers > 0 || hasCookie || hasReferer || hasUserAgent;
    final hasBadges = hasCookie || headers > 0 || hasReferer || hasUserAgent;

    if (!hasDetails) {
      return formCard;
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            formCard,
            _buildRequestDetailsTrigger(
              host: host,
              hasCookie: hasCookie,
              headers: headers,
              hasReferer: hasReferer,
              hasUserAgent: hasUserAgent,
            ),
          ],
        ),
        if (hasBadges) ...[
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            bottom: 34,
            child: IgnorePointer(
              ignoring: !_requestDetailsExpanded,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _requestDetailsExpanded = false),
                child: AnimatedOpacity(
                  opacity: _requestDetailsExpanded ? 1.0 : 0.0,
                  duration: MiuixPopupMetrics.fastMotion,
                  curve: Curves.easeOutCubic,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: Colors.black.withValues(
                        alpha: miuix.isDark ? 0.34 : 0.10,
                      ),
                      shape: miuixSquircleBorder(MiuixPopupMetrics.cardRadius),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 6,
            right: 6,
            bottom: 38,
            child: IgnorePointer(
              ignoring: !_requestDetailsExpanded,
              child: ExcludeFocus(
                excluding: !_requestDetailsExpanded,
                child: AnimatedOpacity(
                  opacity: _requestDetailsExpanded ? 1.0 : 0.0,
                  duration: MiuixPopupMetrics.fastMotion,
                  curve: Curves.easeOutCubic,
                  child: AnimatedSlide(
                    offset: _requestDetailsExpanded
                        ? Offset.zero
                        : const Offset(0, 0.08),
                    duration: MiuixPopupMetrics.standardMotion,
                    curve: Curves.easeOutCubic,
                    child: AnimatedScale(
                      scale: _requestDetailsExpanded ? 1.0 : 0.95,
                      alignment: Alignment.bottomCenter,
                      duration: MiuixPopupMetrics.standardMotion,
                      curve: Curves.easeOutCubic,
                      child: _buildRequestDetailsPopover(
                        host: host,
                        hasCookie: hasCookie,
                        headers: headers,
                        hasReferer: hasReferer,
                        hasUserAgent: hasUserAgent,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildRequestDetailsTrigger({
    required String host,
    required bool hasCookie,
    required int headers,
    required bool hasReferer,
    required bool hasUserAgent,
  }) {
    final miuix = _miuix;
    final hasBadges = hasCookie || headers > 0 || hasReferer || hasUserAgent;
    final badgeCount = (hasCookie ? 1 : 0) +
        (headers > 0 ? 1 : 0) +
        (hasReferer ? 1 : 0) +
        (hasUserAgent ? 1 : 0);

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: MiuixSpringPress(
        enabled: hasBadges,
        pressedScale: 0.985,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: hasBadges ? _toggleRequestDetails : null,
          child: MouseRegion(
            cursor: hasBadges
                ? SystemMouseCursors.click
                : SystemMouseCursors.basic,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                children: [
                  Icon(
                    CustomIcons.FluentIcons.globe_20,
                    size: 13.5,
                    color: _requestDetailsExpanded
                        ? (miuix.isDark
                            ? miuix.onTertiaryContainer
                            : miuix.primary)
                        : miuix.onSurfaceVariantSummary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    t.popupDownloadRequestDetails,
                    style: TextStyle(
                      color: _requestDetailsExpanded
                          ? miuix.onSurface
                          : miuix.onSurfaceVariantSummary,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (host.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Tooltip(
                        message: host,
                        child: Text(
                          host,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: TextStyle(
                            color: miuix.onSurfaceSecondary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ] else
                    const Spacer(),
                  if (hasBadges) ...[
                    const SizedBox(width: 6),
                    MiuixPopupTag(
                      text: _isChinese ? '$badgeCount 项' : '$badgeCount',
                      backgroundColor: _requestDetailsExpanded
                          ? miuix.tertiaryContainer
                          : miuix.secondaryContainer,
                      foregroundColor: _requestDetailsExpanded
                          ? miuix.onTertiaryContainer
                          : miuix.onSurfaceVariantSummary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                    ),
                    const SizedBox(width: 4),
                    AnimatedRotation(
                      turns: _requestDetailsExpanded ? 0.5 : 0.0,
                      duration: MiuixPopupMetrics.standardMotion,
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        CustomIcons.FluentIcons.chevron_down_20,
                        size: 13.5,
                        color: miuix.onSurfaceVariantSummary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRequestDetailsPopover({
    required String host,
    required bool hasCookie,
    required int headers,
    required bool hasReferer,
    required bool hasUserAgent,
  }) {
    final miuix = _miuix;
    final referer = widget.launchData.referer?.trim() ?? '';
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: miuixSquircleBorder(15),
        shadows: [
          BoxShadow(
            color: Colors.black.withValues(alpha: miuix.isDark ? 0.48 : 0.16),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: MiuixPopupCard(
        colors: miuix,
        translucent: false,
        useGlassBackdrop: false,
        fillColor: miuix.isDark
            ? const Color(0xF21E242E)
            : const Color(0xFAFFFFFF),
        borderColor: miuix.isDark
            ? Colors.white.withValues(alpha: 0.14)
            : miuix.outline.withValues(alpha: 0.65),
        radius: 15,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (hasCookie) _buildRequestChip('Cookie'),
                if (headers > 0)
                  Tooltip(
                    message: t.popupDownloadRequestHeaders,
                    child: _buildRequestChip(
                      _isChinese ? '$headers 个请求头' : 'Headers $headers',
                    ),
                  ),
                if (hasReferer) _buildRequestChip('Referer'),
                if (hasUserAgent) _buildRequestChip('User-Agent'),
              ],
            ),
            if (referer.isNotEmpty) ...[
              const SizedBox(height: 8),
              Tooltip(
                message: referer,
                child: Text(
                  referer,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: miuix.onSurfaceVariantSummary,
                    fontSize: 11,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRequestChip(String label) {
    final miuix = _miuix;
    return MiuixPopupTag(
      text: label,
      backgroundColor: miuix.secondaryContainer,
      foregroundColor: miuix.onSecondaryVariant,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    );
  }

  Widget _buildProgressStageBody() {
    final miuix = _miuix;
    final snapshot = _taskSnapshot;
    final statusAccent = _statusAccent(snapshot?.status);
    final indeterminate = snapshot == null ||
        ((snapshot.isPending || snapshot.isDownloading) &&
            snapshot.totalSize <= 0 &&
            snapshot.progress <= 0);
    final heroHint = _progressHeroMessage();
    final progressValue = snapshot?.progress ?? 0;
    final percent = _formatPercent(progressValue);
    final isDownloading = snapshot?.isDownloading == true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MiuixPopupCard(
          colors: miuix,
          translucent: _isTranslucent,
          padding: const EdgeInsets.fromLTRB(16, 15, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            AnimatedContainer(
                              duration: MiuixPopupMetrics.fastMotion,
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: statusAccent,
                                shape: BoxShape.circle,
                                boxShadow: isDownloading
                                    ? [
                                        BoxShadow(
                                          color: statusAccent.withValues(
                                            alpha: 0.45,
                                          ),
                                          blurRadius: 6,
                                          spreadRadius: 1,
                                        ),
                                      ]
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                isDownloading
                                    ? t.popupDownloadMetricProgress
                                    : _statusLabel(snapshot?.status),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: miuix.onSurface,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (heroHint.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            heroHint,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: miuix.onSurfaceVariantSummary,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (!indeterminate) ...[
                    const SizedBox(width: 12),
                    TweenAnimationBuilder<double>(
                      tween: Tween<double>(end: progressValue),
                      duration: MiuixPopupMetrics.progressMotion,
                      curve: Curves.easeOutCubic,
                      builder: (context, animatedPercent, _) {
                        return Text(
                          _formatPercent(animatedPercent),
                          style: TextStyle(
                            color: isDownloading
                                ? miuix.onSurface
                                : statusAccent,
                            fontWeight: FontWeight.w700,
                            fontSize: 28,
                            letterSpacing: -0.6,
                            height: 1.05,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              Semantics(
                label: t.popupDownloadMetricProgress,
                value: indeterminate ? null : percent,
                child: _buildPrimaryProgressBar(
                  value: snapshot?.progressRatio ?? 0,
                  indeterminate: indeterminate,
                  accentColor: statusAccent,
                  shimmer: isDownloading,
                ),
              ),
              const SizedBox(height: 14),
              ColoredBox(
                color: miuix.dividerLine.withValues(
                  alpha: miuix.isDark ? 0.65 : 0.75,
                ),
                child: const SizedBox(width: double.infinity, height: 1),
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final downloaded = _buildProgressMetricTile(
                    label: t.popupDownloadMetricDownloaded,
                    value: _downloadedSummary(),
                    icon: CustomIcons.FluentIcons.arrow_download_20,
                  );
                  final speed = _buildProgressMetricTile(
                    label: t.popupDownloadMetricSpeed,
                    value: _formatSpeed(snapshot?.speed ?? 0),
                    icon: CustomIcons.FluentIcons.top_speed_20,
                    emphasize: isDownloading,
                  );
                  final eta = _buildProgressMetricTile(
                    label: t.popupDownloadMetricEta,
                    value: _formatRemainingSeconds(
                      snapshot?.remainingSeconds ?? 0,
                    ),
                    icon: CustomIcons.FluentIcons.clock_20,
                  );
                  final width = constraints.maxWidth;
                  final singleRow = width >= 350 * widget.textScaleFactor;
                  final metricWidth =
                      singleRow ? (width - 20) / 4 : (width - 10) / 2;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      SizedBox(
                        width: singleRow ? metricWidth * 2 : width,
                        child: downloaded,
                      ),
                      SizedBox(width: metricWidth, child: speed),
                      SizedBox(width: metricWidth, child: eta),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _buildProgressFooterStrip(snapshot),
      ],
    );
  }

  Widget _buildProgressMetricTile({
    required String label,
    required String value,
    required IconData icon,
    bool emphasize = false,
  }) {
    final miuix = _miuix;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(
              icon,
              size: 12,
              color: emphasize
                  ? (miuix.isDark ? miuix.onTertiaryContainer : miuix.primary)
                  : miuix.onSurfaceVariantSummary,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: FluentTheme.of(context).typography.caption?.copyWith(
                      color: miuix.onSurfaceVariantSummary,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: FluentTheme.of(context).typography.body?.copyWith(
            color: emphasize
                ? (miuix.isDark ? miuix.onTertiaryContainer : miuix.primary)
                : miuix.onSurface,
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _buildProgressFooterStrip(_PopupTaskSnapshot? snapshot) {
    final miuix = _miuix;
    final previewSegments = _segmentPreviewData(snapshot);
    return MiuixPopupCard(
      colors: miuix,
      translucent: _isTranslucent,
      radius: 15,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                CustomIcons.FluentIcons.data_bar_vertical_20,
                size: 14,
                color: miuix.onSurfaceVariantSummary,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  t.popupDownloadProgressSegmentTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: miuix.onSurfaceSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              MiuixPopupTag(
                text:
                    '${previewSegments.length} ${t.popupDownloadMetricSegments}',
                backgroundColor: miuix.secondaryContainer,
                foregroundColor: miuix.onSurfaceVariantSummary,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              ),
            ],
          ),
          const SizedBox(height: 9),
          _buildSegmentPreviewStrip(previewSegments),
        ],
      ),
    );
  }

  List<_PopupSegmentSnapshot> _segmentPreviewData(
      _PopupTaskSnapshot? snapshot) {
    final segments = snapshot?.segments ?? const <_PopupSegmentSnapshot>[];
    if (segments.isNotEmpty) {
      return segments;
    }
    return <_PopupSegmentSnapshot>[
      _PopupSegmentSnapshot(
        index: 0,
        progress: (snapshot?.progressRatio ?? 0).clamp(0, 1).toDouble(),
        status: snapshot?.status ?? 'pending',
        size: snapshot?.totalSize ?? 0,
      ),
    ];
  }

  Widget _buildSegmentPreviewStrip(List<_PopupSegmentSnapshot> segments) {
    if (segments.isEmpty) {
      return const SizedBox.shrink();
    }
    return SizedBox(
      height: 7,
      child: Row(
        children: [
          for (var i = 0; i < segments.length; i++) ...[
            if (i > 0) const SizedBox(width: 3),
            Expanded(
              flex: math.max(1, (segments[i].size / 1024).round()),
              child: _buildSegmentPreviewBar(segments[i]),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSegmentPreviewBar(_PopupSegmentSnapshot segment) {
    final miuix = _miuix;
    final statusColor = _statusAccent(segment.status);
    final clamped = segment.progress.clamp(0.0, 1.0).toDouble();
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: clamped),
        duration: MiuixPopupMetrics.progressMotion,
        curve: Curves.easeOutCubic,
        builder: (context, animatedProgress, _) {
          return Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(color: miuix.secondaryContainer),
              ),
              FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: animatedProgress,
                heightFactor: 1,
                child: AnimatedContainer(
                  duration: MiuixPopupMetrics.fastMotion,
                  decoration: BoxDecoration(
                    color: statusColor,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCompletedStageBody() {
    final miuix = _miuix;
    final extension = _currentExtensionLabel();
    final fileName = _effectivePreviewFileName();
    return MiuixPopupCard(
      colors: miuix,
      translucent: _isTranslucent,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              DecoratedBox(
                decoration: ShapeDecoration(
                  color: miuix.secondaryContainer,
                  shape: miuixSquircleBorder(12),
                ),
                child: SizedBox.square(
                  dimension: 40,
                  child: Center(
                    child: FileIconWidget(fileName: fileName, size: 22),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Tooltip(
                      message: fileName,
                      child: Text(
                        fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: FluentTheme.of(context)
                            .typography
                            .bodyStrong
                            ?.copyWith(
                              color: miuix.onSurface,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        MiuixPopupTag(
                          text: t.popupDownloadStatusCompleted,
                          backgroundColor: miuix.successContainer,
                          foregroundColor: miuix.success,
                          dotColor: miuix.success,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2.5,
                          ),
                        ),
                        if (extension != '--') ...[
                          const SizedBox(width: 6),
                          MiuixPopupTag(
                            text: extension,
                            backgroundColor: miuix.secondaryContainer,
                            foregroundColor: miuix.onSecondaryVariant,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2.5,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ColoredBox(
            color: miuix.dividerLine.withValues(
              alpha: miuix.isDark ? 0.65 : 0.75,
            ),
            child: const SizedBox(width: double.infinity, height: 1),
          ),
          _buildGroupedDetailRow(
            icon: CustomIcons.FluentIcons.folder_open_20,
            label: t.popupDownloadMetricSaveTo,
            value: _currentSavePathLabel(),
          ),
          ColoredBox(
            color: miuix.dividerLine.withValues(
              alpha: miuix.isDark ? 0.45 : 0.55,
            ),
            child: const SizedBox(width: double.infinity, height: 1),
          ),
          _buildGroupedDetailRow(
            icon: CustomIcons.FluentIcons.data_bar_vertical_20,
            label: t.popupDownloadMetricTotalSize,
            value: _formatBytes(_taskSnapshot?.totalSize ?? 0),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupedDetailRow({
    required IconData icon,
    required String label,
    required String value,
  }) {
    final miuix = _miuix;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 38),
      child: Row(
        children: [
          Icon(icon, size: 14, color: miuix.onSurfaceVariantActions),
          const SizedBox(width: 8),
          Text(
            label,
            style: FluentTheme.of(context).typography.caption?.copyWith(
                  color: miuix.onSurfaceVariantSummary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Tooltip(
              message: value,
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: FluentTheme.of(context).typography.body?.copyWith(
                      color: miuix.onSurface,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Miuix rounded-capsule progress bar with smooth tweening and shimmer.
  Widget _buildPrimaryProgressBar({
    required double value,
    bool indeterminate = false,
    Color? accentColor,
    bool shimmer = false,
  }) {
    return MiuixAnimatedProgressBar(
      value: value,
      colors: _miuix,
      accentColor: accentColor,
      height: 8,
      indeterminate: indeterminate,
      shimmer: shimmer,
    );
  }

  Widget _buildErrorBanner(String text) {
    return MiuixPopupErrorBanner(
        colors: _miuix, text: text, icon: CustomIcons.FluentIcons.error_badge);
  }

  Widget _buildActionBar() {
    return switch (_stage) {
      _PopupWindowStage.compose => _buildComposeActionBar(),
      _PopupWindowStage.progress => _buildProgressActionBar(),
      _PopupWindowStage.completed => _buildCompletedActionBar(),
    };
  }

  Widget _buildComposeActionBar() {
    final miuix = _miuix;
    return _buildActionRow([
      MiuixPopupButton(
        label: t.popupDownloadCancel,
        icon: CustomIcons.FluentIcons.dismiss_20,
        colors: miuix,
        onPressed: _isSubmitting ? null : _closeWindow,
      ),
      MiuixPopupButton(
        label: _isSubmitting ? t.popupDownloadAdding : t.popupDownloadStart,
        icon: CustomIcons.FluentIcons.download,
        colors: miuix,
        isPrimary: true,
        isLoading: _isSubmitting,
        onPressed: _isSubmitting ? null : _handleSubmit,
      ),
    ], gap: _popupPairedActionGap);
  }

  Widget _buildProgressActionBar() {
    final miuix = _miuix;
    final snapshot = _taskSnapshot;
    final canResume = snapshot?.isPaused == true || snapshot?.isFailed == true;
    final canPause =
        snapshot?.isDownloading == true || snapshot?.isMerging == true;
    final canToggle = canPause || canResume;
    final isActiveTransfer = snapshot?.isDownloading == true ||
        snapshot?.isPending == true ||
        snapshot?.isMerging == true;

    return _buildActionRow([
      if (canToggle)
        MiuixPopupButton(
          label: canResume
              ? t.popupDownloadActionResume
              : t.popupDownloadActionPause,
          icon: canResume
              ? CustomIcons.FluentIcons.play_20
              : CustomIcons.FluentIcons.pause_20,
          colors: miuix,
          isLoading: _isTransferActionBusy,
          onPressed: _isTransferActionBusy ? null : _toggleTransferState,
        ),
      MiuixPopupButton(
        label: isActiveTransfer
            ? t.popupDownloadActionBackground
            : t.popupDownloadActionClose,
        icon: isActiveTransfer
            ? CustomIcons.FluentIcons.arrow_download_20
            : CustomIcons.FluentIcons.dismiss_20,
        colors: miuix,
        isPrimary: true,
        onPressed: _closeWindow,
      ),
    ], gap: _popupPairedActionGap);
  }

  Widget _buildCompletedActionBar() {
    final miuix = _miuix;
    final actions = [
      MiuixPopupButton(
        label: _openWithActionLabel,
        icon: CustomIcons.FluentIcons.apps_20,
        colors: miuix,
        onPressed: _openDownloadedFileWithChooser,
      ),
      MiuixPopupButton(
        label: t.popupDownloadActionOpenFolder,
        icon: CustomIcons.FluentIcons.folder_open_20,
        colors: miuix,
        onPressed: _openDownloadFolder,
      ),
      MiuixPopupButton(
        label: t.popupDownloadActionClose,
        colors: miuix,
        onPressed: _closeWindow,
      ),
      MiuixPopupButton(
        label: t.popupDownloadActionOpenFile,
        icon: CustomIcons.FluentIcons.document_20,
        colors: miuix,
        isPrimary: true,
        onPressed: _openDownloadedFile,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final singleRow = constraints.maxWidth >= 620 * widget.textScaleFactor;
        if (singleRow) return _buildActionRow(actions);
        return Column(
          children: [
            _buildActionRow(actions.take(2).toList()),
            const SizedBox(height: 8),
            _buildActionRow(actions.skip(2).toList()),
          ],
        );
      },
    );
  }

  Widget _buildActionRow(List<Widget> actions, {double gap = 8}) {
    return Row(
      children: [
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0) SizedBox(width: gap),
          Expanded(child: actions[i]),
        ],
      ],
    );
  }

  String _effectivePreviewFileName() {
    final tracked = _taskSnapshot?.fileName.trim();
    if (tracked != null && tracked.isNotEmpty) {
      return tracked;
    }
    final typed = _fileNameController.text.trim();
    if (typed.isNotEmpty) {
      return typed;
    }
    final suggested = (_parsedFileName ?? '').trim();
    if (suggested.isNotEmpty) {
      return suggested;
    }
    return _defaultFileName;
  }

  String _currentHostLabel() {
    final uri = Uri.tryParse(_urlController.text.trim());
    final host = uri?.host.trim() ?? '';
    return host.isNotEmpty ? host : (uri?.scheme.toUpperCase() ?? '');
  }

  String _currentExtensionLabel() {
    final fileName = _effectivePreviewFileName().trim();
    final dotIndex = fileName.lastIndexOf('.');
    if (dotIndex > -1 && dotIndex < fileName.length - 1) {
      return fileName.substring(dotIndex + 1).toUpperCase();
    }
    return '--';
  }

  String _currentSavePathLabel() {
    final path = _savePathController.text.trim();
    return path.isEmpty ? t.popupDownloadSavePathPlaceholder : path;
  }

  String _summaryTitle() {
    return switch (_stage) {
      _PopupWindowStage.compose => t.popupDownloadTitle,
      _PopupWindowStage.progress => t.popupDownloadProgressTitle,
      _PopupWindowStage.completed => t.popupDownloadCompletedTitle,
    };
  }

  String _summarySubtitle() {
    return switch (_stage) {
      _PopupWindowStage.compose => _composeTaskCapabilitySummary(),
      _PopupWindowStage.progress ||
      _PopupWindowStage.completed =>
        _effectivePreviewFileName(),
    };
  }

  String _composeTaskCapabilitySummary() {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      return _isChinese ? '请输入或粘贴下载链接' : 'Enter or paste a download link';
    }
    final intent = DownloadIntent.parse(url);
    if (!intent.isRecognized) {
      return _isChinese ? '未识别的链接格式' : 'Unrecognized link format';
    }
    final kernel = KernelManager().isNeoNsfSelected ? 'NeoNSF' : 'NSFX';
    final hasSessionAuth =
        (widget.launchData.cookies?.trim().isNotEmpty ?? false) ||
            (widget.launchData.referer?.trim().isNotEmpty ?? false) ||
            (widget.launchData.headers?.isNotEmpty ?? false);
    final hasKnownSize = widget.launchData.expectedSizeHint != null &&
        widget.launchData.expectedSizeHint! > 0;

    switch (intent.type) {
      case DownloadIntentType.http:
        final scheme = (intent.uri?.scheme ?? 'http').toUpperCase();
        final parts = <String>[
          scheme,
          _isChinese ? '$kernel 内核' : kernel,
          if (hasKnownSize)
            (_isChinese ? '支持分片续传' : 'Multi-segment ready')
          else
            (_isChinese ? '大小待探测' : 'Size pending probe'),
          if (hasSessionAuth)
            (_isChinese ? '已附带凭证' : 'Auth attached'),
        ];
        return parts.join(' · ');
      case DownloadIntentType.magnet:
        return _isChinese
            ? 'Magnet 磁力链接 · 交由扩展插件处理'
            : 'Magnet link · Handled by plugin';
      case DownloadIntentType.torrentFile:
        return _isChinese
            ? 'Torrent 种子 · 交由扩展插件处理'
            : 'Torrent file · Handled by plugin';
      case DownloadIntentType.ed2k:
        return _isChinese
            ? 'ED2K 链接 · 交由扩展插件处理'
            : 'ED2K link · Handled by plugin';
      case DownloadIntentType.resolver:
      case DownloadIntentType.custom:
        return _isChinese
            ? '扩展解析链接 · 将自动匹配处理器'
            : 'Plugin resolver link · Auto-matched';
      case DownloadIntentType.unsupported:
        return _isChinese ? '未识别的链接格式' : 'Unrecognized link format';
    }
  }

  String _statusLabel(String? status) {
    switch (status) {
      case 'downloading':
        return t.popupDownloadStatusDownloading;
      case 'paused':
        return t.popupDownloadStatusPaused;
      case 'merging':
        return t.popupDownloadStatusMerging;
      case 'completed':
        return t.popupDownloadStatusCompleted;
      case 'failed':
        return t.popupDownloadStatusFailed;
      case 'pending':
        return t.popupDownloadStatusPending;
      default:
        return t.popupDownloadStatusUnknown;
    }
  }

  Color _statusAccent(String? status) {
    final miuix = _miuix;
    switch (status) {
      case 'completed':
        return miuix.success;
      case 'failed':
        return miuix.error;
      case 'paused':
        return miuix.warning;
      case 'merging':
        return miuix.onTertiaryContainer;
      case 'pending':
        return miuix.onSurfaceVariantSummary;
      default:
        return miuix.primary;
    }
  }

  String _progressHeroMessage() {
    final snapshot = _taskSnapshot;
    if (snapshot == null) {
      return t.popupDownloadProgressWaiting;
    }
    if (snapshot.isFailed) {
      return '';
    }
    if (snapshot.isPending) {
      final languageCode = Localizations.localeOf(context).languageCode;
      if (languageCode.toLowerCase() == 'zh') {
        return '当前有其他下载在进行，任务正在队列中等待启动';
      }
      return 'Waiting in queue for an available download slot';
    }
    final mode = ClientConfigService().popupNsfxTextMode;
    if (mode == ClientConfigService.popupNsfxTextModeHidden) {
      return '';
    }
    final isNeo = KernelManager().isNeoNsfSelected;
    final kernelVersion = isNeo
        ? AppConstants.neoKernelFullVersion
        : AppConstants.newKernelFullVersion;
    return '${isNeo ? 'NeoNSF' : 'NSFX'} v$kernelVersion';
  }

  String _downloadedSummary() {
    final snapshot = _taskSnapshot;
    if (snapshot == null) {
      return '--';
    }
    final downloaded = _formatBytes(snapshot.downloadedSize);
    if (snapshot.totalSize <= 0) {
      return downloaded;
    }
    return '$downloaded / ${_formatBytes(snapshot.totalSize)}';
  }

  String _formatPercent(double value) {
    final safe = value.clamp(0, 100).toDouble();
    return '${safe.toStringAsFixed(safe >= 100 ? 0 : 1)}%';
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '--';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String _formatSpeed(int bytesPerSecond) {
    if (bytesPerSecond <= 0) return '--';
    return '${_formatBytes(bytesPerSecond)}/s';
  }

  String _formatRemainingSeconds(int seconds) {
    if (seconds <= 0) return '--';
    final duration = Duration(seconds: seconds);
    if (duration.inHours > 0) {
      return '${duration.inHours}:${(duration.inMinutes % 60).toString().padLeft(2, '0')}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}';
    }
    return '${duration.inMinutes.toString().padLeft(2, '0')}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}';
  }

  String _extractFilenameFromUrl(String url) {
    return DownloadIntent.parse(url).suggestedFileName() ?? _defaultFileName;
  }

  void _onUrlChanged() {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      final shouldClearSuggestedName = !_hasUserEditedFileName &&
          (_fileNameController.text.trim().isEmpty ||
              _fileNameController.text.trim() == _lastSuggestedFileName);
      setState(() {
        _parsedFileName = null;
        _errorText = null;
      });
      if (shouldClearSuggestedName) {
        _setFileNameFromSuggestion('');
      }
      _lastSuggestedFileName = null;
      return;
    }

    final nextSuggestedName = DownloadIntent.parse(url).suggestedFileName();
    final previousSuggestion = _lastSuggestedFileName;
    final currentFileName = _fileNameController.text.trim();
    final shouldApplySuggestion = currentFileName.isEmpty ||
        !_hasUserEditedFileName ||
        (previousSuggestion != null && currentFileName == previousSuggestion);

    setState(() {
      _parsedFileName = nextSuggestedName;
      _lastSuggestedFileName = nextSuggestedName;
      _errorText = null;
    });

    if (shouldApplySuggestion) {
      _setFileNameFromSuggestion(nextSuggestedName ?? '');
    }
  }

  void _onFileNameChanged() {
    if (_isUpdatingFileNameProgrammatically) {
      return;
    }

    final text = _fileNameController.text.trim();
    final suggestion = _lastSuggestedFileName?.trim();
    setState(() {
      _hasUserEditedFileName = text.isNotEmpty && text != (suggestion ?? '');
      _errorText = null;
    });
  }

  void _setFileNameFromSuggestion(String value) {
    _isUpdatingFileNameProgrammatically = true;
    _fileNameController.text = value;
    _fileNameController.selection =
        TextSelection.collapsed(offset: _fileNameController.text.length);
    _isUpdatingFileNameProgrammatically = false;
    _hasUserEditedFileName = false;
  }

  Future<void> _pickFolder() async {
    try {
      final selected =
          await _popupWindowChannel.invokeMethod<String>('pickFolder');
      if (!mounted || selected == null || selected.trim().isEmpty) {
        return;
      }
      setState(() {
        _savePathController.text = selected.trim();
        _errorText = null;
      });
      _scheduleCurrentLayoutHeightSync();
    } catch (e) {
      _logToMain('error', 'Folder picker failed: $e');
      if (!mounted) {
        return;
      }
      setState(() {
        _errorText = t.popupDownloadErrorAddFailed(e.toString());
      });
      _scheduleCurrentLayoutHeightSync();
    }
  }

  Future<void> _openDownloadFolder() async {
    final savePath = _savePathController.text.trim();
    if (savePath.isEmpty) {
      setState(() => _errorText = t.popupDownloadSavePathPlaceholder);
      _scheduleCurrentLayoutHeightSync();
      return;
    }

    try {
      final fileName = _effectivePreviewFileName().trim();
      final candidateFile = fileName.isEmpty
          ? null
          : File('${savePath.replaceAll('/', '\\')}\\$fileName');
      if (candidateFile != null && await candidateFile.exists()) {
        await Process.start(
          'explorer',
          ['/select,', candidateFile.path],
          mode: ProcessStartMode.detached,
        );
      } else {
        await Process.start(
          'explorer',
          [savePath.replaceAll('/', '\\')],
          mode: ProcessStartMode.detached,
        );
      }
      if (mounted && _errorText != null) {
        setState(() => _errorText = null);
      }
      await _closeWindow();
    } catch (e) {
      _logToMain('error', 'Open download folder failed: $e');
      if (!mounted) {
        return;
      }
      setState(() {
        _errorText = t.popupDownloadErrorOpenFolderFailed(e.toString());
      });
      _scheduleCurrentLayoutHeightSync();
    }
  }

  Future<void> _openDownloadedFileWithChooser() async {
    final filePath = _resolvedDownloadedFilePath();
    if (filePath == null) {
      setState(() => _errorText = t.popupDownloadSavePathPlaceholder);
      _scheduleCurrentLayoutHeightSync();
      return;
    }

    try {
      final file = File(filePath);
      if (!await file.exists()) {
        throw StateError(file.path);
      }
      if (Platform.isWindows) {
        final safePath = file.path.replaceAll('/', '\\');
        // Cmd.exe interprets some characters as operators, we must escape them with ^
        // We pass the whole command as a single string to cmd /c so Dart doesn't auto-quote the path
        final escapedPath = safePath.replaceAllMapped(
          RegExp(r'[&|()<>^]'),
          (Match m) => '^${m.group(0)}',
        );
        await Process.start(
          'cmd',
          ['/c', 'rundll32.exe shell32.dll,OpenAs_RunDLL $escapedPath'],
          mode: ProcessStartMode.detached,
        );
      } else {
        await Process.start(
          file.path,
          const <String>[],
          mode: ProcessStartMode.detached,
          runInShell: true,
        );
      }
      if (mounted && _errorText != null) {
        setState(() => _errorText = null);
      }
    } catch (e) {
      _logToMain('error', 'Open downloaded file with chooser failed: $e');
      if (!mounted) {
        return;
      }
      setState(() {
        _errorText = t.popupDownloadErrorOpenFileFailed(e.toString());
      });
      _scheduleCurrentLayoutHeightSync();
    }
  }

  Future<void> _openDownloadedFile() async {
    final filePath = _resolvedDownloadedFilePath();
    if (filePath == null) {
      setState(() => _errorText = t.popupDownloadSavePathPlaceholder);
      _scheduleCurrentLayoutHeightSync();
      return;
    }

    try {
      final file = File(filePath);
      if (!await file.exists()) {
        throw StateError(file.path);
      }
      await Process.start(
        file.path,
        const <String>[],
        mode: ProcessStartMode.detached,
        runInShell: true,
      );
      if (mounted && _errorText != null) {
        setState(() => _errorText = null);
      }
      await _closeWindow();
    } catch (e) {
      _logToMain('error', 'Open downloaded file failed: $e');
      if (!mounted) {
        return;
      }
      setState(() {
        _errorText = t.popupDownloadErrorOpenFileFailed(e.toString());
      });
      _scheduleCurrentLayoutHeightSync();
    }
  }

  String? _resolvedDownloadedFilePath() {
    final savePath = _savePathController.text.trim();
    final fileName = _effectivePreviewFileName().trim();
    if (savePath.isEmpty || fileName.isEmpty) {
      return null;
    }
    return '${savePath.replaceAll('/', '\\')}\\$fileName';
  }

  void _startProgressTracking({
    required String taskId,
    required String fileName,
  }) {
    _progressPollTimer?.cancel();
    _windowVisible = true;
    setState(() {
      _activeTaskId = taskId;
      _taskSnapshot = _PopupTaskSnapshot(
        taskId: taskId,
        fileName: fileName,
        status: 'pending',
        progress: 0,
        downloadedSize: 0,
        totalSize: 0,
        speed: 0,
        remainingSeconds: 0,
        segments: const [],
      );
      _stage = _PopupWindowStage.progress;
    });
    _scheduleCurrentLayoutHeightSync(force: true);
    _progressPollTimer = Timer.periodic(
      const Duration(milliseconds: 450),
      (_) => unawaited(_pollTaskSnapshot()),
    );
    unawaited(_pollTaskSnapshot(forceLog: true));
  }

  Future<void> _pollTaskSnapshot({bool forceLog = false}) async {
    final taskId = _activeTaskId;
    if (!_windowVisible ||
        !mounted ||
        taskId == null ||
        taskId.isEmpty ||
        _progressPollInFlight) {
      return;
    }

    _progressPollInFlight = true;
    try {
      final response = await http
          .get(
            Uri.parse('$_popupBridgeBaseUrl/api/progress')
                .replace(queryParameters: {'task_id': taskId}),
          )
          .timeout(const Duration(milliseconds: 900));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (forceLog) {
          _logToMain(
            'warning',
            'Progress polling returned HTTP ${response.statusCode}',
          );
        }
        return;
      }

      final raw = jsonDecode(response.body);
      if (raw is! Map) {
        return;
      }

      final payload = raw.map((key, value) => MapEntry(key.toString(), value));
      if (payload['task_id'] == null || payload['task_id'].toString().isEmpty) {
        return;
      }

      final snapshot = _PopupTaskSnapshot.fromJson(payload);
      if (!mounted) {
        return;
      }

      final nextStage = snapshot.isCompleted
          ? _PopupWindowStage.completed
          : _PopupWindowStage.progress;
      final stageChanged = nextStage != _stage;
      final hadError = (_errorText?.trim().isNotEmpty ?? false);
      final nextErrorText = snapshot.isFailed
          ? ((snapshot.error?.trim().isNotEmpty ?? false)
              ? snapshot.error!.trim()
              : t.popupDownloadStatusFailed)
          : null;
      setState(() {
        _taskSnapshot = snapshot;
        _stage = nextStage;
        _errorText = nextErrorText;
      });
      if (stageChanged || hadError != (nextErrorText != null)) {
        _scheduleCurrentLayoutHeightSync();
      }

      if (snapshot.isCompleted) {
        _progressPollTimer?.cancel();
        _progressPollTimer = null;
        _logToMain('info', 'Popup task completed: ${snapshot.fileName}');
      }
    } catch (e) {
      if (forceLog) {
        _logToMain('warning', 'Progress polling failed: $e');
      }
    } finally {
      _progressPollInFlight = false;
    }
  }

  Future<void> _toggleTransferState() async {
    final snapshot = _taskSnapshot;
    if (snapshot == null || _activeTaskId == null || _isTransferActionBusy) {
      return;
    }

    if (_isDebugPreview) {
      _toggleDebugPreviewTransferState(snapshot);
      return;
    }

    final endpoint =
        snapshot.isPaused || snapshot.isFailed ? 'resume' : 'pause';
    setState(() => _isTransferActionBusy = true);
    try {
      final response = await http.post(
        Uri.parse('$_popupBridgeBaseUrl/api/$endpoint'),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({'task_id': _activeTaskId}),
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final body = response.body.trim();
        var errorMessage = body;
        try {
          final decoded = jsonDecode(body);
          if (decoded is Map && decoded['error'] != null) {
            errorMessage = decoded['error'].toString();
          }
        } catch (_) {}

        if (mounted) {
          setState(() {
            _errorText = errorMessage.isNotEmpty
                ? errorMessage
                : t.popupDownloadErrorAddFailed('HTTP ${response.statusCode}');
          });
          _scheduleCurrentLayoutHeightSync();
        }
        return;
      }

      if (mounted) {
        setState(() => _errorText = null);
        _scheduleCurrentLayoutHeightSync();
      }
      await _pollTaskSnapshot(forceLog: true);
    } catch (e) {
      _logToMain('error', 'Popup transfer action failed: $e');
      if (mounted) {
        setState(() {
          _errorText = t.popupDownloadErrorAddFailed(e.toString());
        });
        _scheduleCurrentLayoutHeightSync();
      }
    } finally {
      if (mounted) {
        setState(() => _isTransferActionBusy = false);
      } else {
        _isTransferActionBusy = false;
      }
    }
  }

  void _toggleDebugPreviewTransferState(_PopupTaskSnapshot snapshot) {
    final resume = snapshot.isPaused || snapshot.isFailed;
    setState(() {
      _errorText = null;
      _taskSnapshot = snapshot.copyWith(
        status: resume ? 'downloading' : 'paused',
        speed: resume ? 12 * 1024 * 1024 : 0,
        remainingSeconds: resume ? 19 : snapshot.remainingSeconds,
        clearError: true,
      );
    });
  }

  Future<void> _closeWindow() async {
    _logToMain('debug', 'Close requested');
    _prepareForHiddenWindow();
    await _logChannelWindowDebugInfo('close');
    try {
      await _popupWindowChannel.invokeMethod<void>('closeWindow');
      return;
    } catch (e) {
      _logToMain('warning', 'closeWindow channel failed: $e');
    }

    if (mounted) {
      Navigator.of(context).maybePop();
    }
  }

  void _prepareForHiddenWindow() {
    _windowVisible = false;
    _progressPollTimer?.cancel();
    _progressPollTimer = null;
    _progressPollInFlight = false;
  }

  Future<void> _minimizeWindow() async {
    _logToMain('debug', 'Minimize requested');
    await _logChannelWindowDebugInfo('minimize');
    try {
      await _popupWindowChannel.invokeMethod<void>('minimizeWindow');
    } catch (e) {
      _logToMain('warning', 'minimizeWindow channel failed: $e');
    }
  }

  Future<void> _startWindowDrag() async {
    _logToMain('debug', 'Start drag requested');
    await _logChannelWindowDebugInfo('drag');
    try {
      await _popupWindowChannel.invokeMethod<void>('startWindowDrag');
    } catch (e) {
      _logToMain('warning', 'startWindowDrag channel failed: $e');
    }
  }

  Future<void> _logChannelWindowDebugInfo(String reason) async {
    try {
      final raw = await _popupWindowChannel.invokeMethod<Object?>(
        'getWindowDebugInfo',
      );
      if (raw is Map) {
        final info = raw.map(
          (key, value) => MapEntry(key.toString(), value),
        );
        _logToMain(
          'debug',
          'Channel window info[$reason]: hwnd=${info['hwnd']} kind=${info['kind']} title=${info['title']}',
        );
      } else {
        _logToMain('warning', 'Channel window info[$reason] returned $raw');
      }
    } catch (e) {
      _logToMain('warning', 'Channel window info[$reason] failed: $e');
    }
  }

  void _logToMain(String level, String message) {
    final payload = jsonEncode({
      'level': level,
      'source': 'PopupWindow',
      'message': message,
    });

    unawaited(
      () async {
        try {
          await http
              .post(
                Uri.parse('$_popupBridgeBaseUrl/api/log'),
                headers: const {'Content-Type': 'application/json'},
                body: payload,
              )
              .timeout(const Duration(milliseconds: 400));
        } catch (_) {
          // Ignore popup log relay failures.
        }
      }(),
    );
  }

  Future<void> _handleSubmit() async {
    if (_stage != _PopupWindowStage.compose ||
        !_windowVisible ||
        _isSubmitting) {
      return;
    }

    if (_isDebugPreview) {
      await _simulateDebugPreviewSubmit();
      return;
    }

    final url = _urlController.text.trim();
    final savePath = _savePathController.text.trim();
    var fileName = _fileNameController.text.trim();

    if (url.isEmpty || savePath.isEmpty) {
      setState(() => _errorText = t.popupDownloadErrorMissingInfo);
      _scheduleCurrentLayoutHeightSync();
      return;
    }

    final intent = DownloadIntent.parse(url);
    if (!intent.isRecognized) {
      setState(() => _errorText = t.popupDownloadErrorInvalidUrl);
      _scheduleCurrentLayoutHeightSync();
      return;
    }

    if (fileName.isEmpty) {
      fileName = (_parsedFileName ?? intent.suggestedFileName() ?? '').trim();
    }
    if (fileName.isEmpty) {
      fileName = _defaultFileName;
    }

    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });
    _scheduleCurrentLayoutHeightSync();
    _logToMain('info', 'Submitting popup download: $fileName');

    try {
      final response = await http.post(
        Uri.parse('$_popupBridgeBaseUrl/api/download'),
        headers: const {
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'url': intent.normalizedValue,
          'filename': fileName,
          'save_path': savePath,
          if (widget.launchData.referer?.trim().isNotEmpty ?? false)
            'referer': widget.launchData.referer!.trim(),
          if (widget.launchData.userAgent?.trim().isNotEmpty ?? false)
            'user_agent': widget.launchData.userAgent!.trim(),
          if (widget.launchData.cookies?.trim().isNotEmpty ?? false)
            'cookies': widget.launchData.cookies!.trim(),
          if (widget.launchData.headers != null &&
              widget.launchData.headers!.isNotEmpty)
            'headers': widget.launchData.headers,
          if (widget.launchData.expectedSizeHint != null)
            'file_size': widget.launchData.expectedSizeHint,
        }),
      );

      if (!mounted) {
        return;
      }

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final raw = jsonDecode(response.body);
        final payload = raw is Map
            ? raw.map((key, value) => MapEntry(key.toString(), value))
            : const <String, dynamic>{};
        final taskId = payload['task_id']?.toString().trim();
        _logToMain(
          'info',
          'Popup download accepted: $fileName taskId=${taskId ?? 'unknown'}',
        );
        setState(() {
          _isSubmitting = false;
          _errorText = null;
        });
        if (taskId != null && taskId.isNotEmpty) {
          _startProgressTracking(taskId: taskId, fileName: fileName);
        } else {
          _logToMain(
            'warning',
            'Popup download accepted without task id, staying on progress placeholder',
          );
          setState(() {
            _stage = _PopupWindowStage.progress;
            _taskSnapshot = _PopupTaskSnapshot(
              taskId: '',
              fileName: fileName,
              status: 'pending',
              progress: 0,
              downloadedSize: 0,
              totalSize: 0,
              speed: 0,
              remainingSeconds: 0,
              segments: const [],
            );
          });
          _scheduleCurrentLayoutHeightSync(force: true);
        }
        return;
      }

      final body = response.body.trim();
      var errorMessage = body;
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map && decoded['error'] != null) {
          errorMessage = decoded['error'].toString();
        }
      } catch (_) {}

      setState(() {
        _isSubmitting = false;
        _errorText = errorMessage.isNotEmpty
            ? t.popupDownloadErrorAddFailed(errorMessage)
            : t.popupDownloadErrorAddFailed(
                'HTTP ${response.statusCode}',
              );
      });
      _scheduleCurrentLayoutHeightSync();
      _logToMain(
        'error',
        'Popup download failed with HTTP ${response.statusCode}: $body',
      );
    } catch (e) {
      _logToMain('error', 'Popup download submit failed: $e');
      if (!mounted) {
        return;
      }
      setState(() {
        _isSubmitting = false;
        _errorText = t.popupDownloadErrorAddFailed(e.toString());
      });
      _scheduleCurrentLayoutHeightSync();
    }
  }

  Future<void> _simulateDebugPreviewSubmit() async {
    final fileName = _fileNameController.text.trim().isNotEmpty
        ? _fileNameController.text.trim()
        : _defaultFileName;
    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });
    _scheduleCurrentLayoutHeightSync();

    await Future<void>.delayed(const Duration(milliseconds: 140));
    if (!mounted) {
      return;
    }

    setState(() {
      _isSubmitting = false;
      _activeTaskId = 'debug-preview-progress';
      _stage = _PopupWindowStage.progress;
      _taskSnapshot = _buildDebugPreviewSnapshot(
        stage: _PopupWindowStage.progress,
        fileName: fileName,
      );
    });
    _scheduleCurrentLayoutHeightSync(force: true);
  }
}

class _WindowFrameButton extends StatelessWidget {
  const _WindowFrameButton({
    required this.debugLabel,
    required this.tooltip,
    required this.icon,
    required this.colors,
    this.onPointerDownLog,
    required this.onPressed,
    this.isDestructive = false,
  });

  final String debugLabel;
  final String tooltip;
  final IconData icon;
  final MiuixPopupColors colors;
  final ValueChanged<String>? onPointerDownLog;
  final VoidCallback? onPressed;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    return MiuixPopupIconButton(
      tooltip: tooltip,
      icon: icon,
      colors: colors,
      dimension: 32,
      iconSize: 15,
      subtle: true,
      isDestructive: isDestructive,
      onPressed: onPressed,
      onTapDown: onPressed == null
          ? null
          : (details) {
              final position = details.globalPosition;
              onPointerDownLog?.call(
                'Window button $debugLabel pointer down x=${position.dx.toStringAsFixed(1)} y=${position.dy.toStringAsFixed(1)} enabled=${onPressed != null}',
              );
            },
    );
  }
}
