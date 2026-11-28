import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';
import '../l10n/app_localizations.dart';
import '../models/download_intent.dart';
import '../models/download_task.dart';
import '../popup/miuix_popup_kit.dart';
import '../services/integrated_download_service.dart';
import '../services/kernel/kernel_manager.dart';
import '../services/kernel/next/downloader/download_header_builder.dart';
import '../theme/app_theme.dart';
import '../utils/fluent_icons.dart' as CustomIcons;
import 'animated_notifications.dart';
import 'file_icon_widget.dart';

enum _DuplicateAction {
  useExisting,
  addNew,
  cancel,
}

/// Embedded fallback download popup dialog using the shared Miuix 0.9.5-beta03
/// popup component kit.
class PopupDownloadDialog extends StatefulWidget {
  final String url;
  final String? suggestedFilename;
  final String? referer;
  final String? userAgent;
  final String? cookies;
  final Map<String, dynamic>? headers;
  final int? expectedSizeHint;
  final bool isFromBrowser;

  const PopupDownloadDialog({
    super.key,
    required this.url,
    this.suggestedFilename,
    this.referer,
    this.userAgent,
    this.cookies,
    this.headers,
    this.expectedSizeHint,
    this.isFromBrowser = false,
  });

  @override
  State<PopupDownloadDialog> createState() => _PopupDownloadDialogState();
}

class _PopupDownloadDialogState extends State<PopupDownloadDialog> {
  late TextEditingController _urlController;
  late TextEditingController _fileNameController;
  bool _isLoading = false;
  String? _inlineError;
  String _defaultFileName = 'download';
  String? _parsedFileName;
  String? _lastSuggestedFileName;
  bool _hasUserEditedFileName = false;
  bool _isUpdatingFileNameProgrammatically = false;

  AppLocalizations get t => AppLocalizations.of(context)!;
  MiuixPopupColors get _miuix => MiuixPopupColors.of(context);

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.url);
    final initialFileName = (widget.suggestedFilename ?? '').trim();
    final fallbackFileName = _extractFilenameFromUrl(widget.url);
    _fileNameController = TextEditingController(
      text: initialFileName.isNotEmpty ? initialFileName : fallbackFileName,
    );
    _lastSuggestedFileName =
        initialFileName.isNotEmpty ? initialFileName : null;
    _parsedFileName =
        initialFileName.isNotEmpty ? initialFileName : fallbackFileName;
    _hasUserEditedFileName = initialFileName.isNotEmpty;
    _urlController.addListener(_onUrlChanged);
    _fileNameController.addListener(_onFileNameChanged);
    if (initialFileName.isEmpty) {
      _onUrlChanged();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final localized =
        AppLocalizations.of(context)?.popupDownloadDefaultFileName;
    if (localized != null &&
        localized.isNotEmpty &&
        localized != _defaultFileName) {
      final previous = _defaultFileName;
      _defaultFileName = localized;
      if (_fileNameController.text == previous) {
        _fileNameController.text = localized;
      }
      if ((_parsedFileName ?? '').isEmpty || _parsedFileName == previous) {
        _parsedFileName = localized;
      }
    }
  }

  @override
  void dispose() {
    _urlController.removeListener(_onUrlChanged);
    _fileNameController.removeListener(_onFileNameChanged);
    _urlController.dispose();
    _fileNameController.dispose();
    super.dispose();
  }

  String _extractFilenameFromUrl(String url) {
    final raw =
        DownloadIntent.parse(url).suggestedFileName() ?? _defaultFileName;
    final cleaned = raw
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .replaceAll(RegExp(r'[. ]+$'), '');
    return cleaned.isEmpty ? _defaultFileName : cleaned;
  }

  String _currentFileName() {
    final typed = _fileNameController.text.trim();
    if (typed.isNotEmpty) return typed;
    final parsed = (_parsedFileName ?? '').trim();
    if (parsed.isNotEmpty) return parsed;
    return _defaultFileName;
  }

  String _currentExtensionLabel() {
    final name = _currentFileName();
    final dotIndex = name.lastIndexOf('.');
    if (dotIndex > -1 && dotIndex < name.length - 1) {
      return name.substring(dotIndex + 1).toUpperCase();
    }
    return '--';
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  void _onUrlChanged() {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      final shouldClearSuggestedName = !_hasUserEditedFileName &&
          (_fileNameController.text.trim().isEmpty ||
              _fileNameController.text.trim() == _lastSuggestedFileName);
      setState(() {
        _parsedFileName = null;
        _inlineError = null;
      });
      if (shouldClearSuggestedName) {
        _setFileNameFromSuggestion('');
      }
      _lastSuggestedFileName = null;
      return;
    }

    final nextSuggestedName = _extractFilenameFromUrl(url);
    final previousSuggestion = _lastSuggestedFileName;
    final currentFileName = _fileNameController.text.trim();
    final shouldApplySuggestion = currentFileName.isEmpty ||
        !_hasUserEditedFileName ||
        (previousSuggestion != null && currentFileName == previousSuggestion);

    setState(() {
      _parsedFileName = nextSuggestedName;
      _inlineError = null;
    });
    _lastSuggestedFileName = nextSuggestedName;

    if (shouldApplySuggestion) {
      _setFileNameFromSuggestion(nextSuggestedName);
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
      _inlineError = null;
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

  @override
  Widget build(BuildContext context) {
    final miuix = _miuix;
    final dialogWidth =
        (MediaQuery.sizeOf(context).width - 32).clamp(320.0, 520.0).toDouble();
    final maxDialogHeight =
        (MediaQuery.sizeOf(context).height - 48).clamp(260.0, 620.0).toDouble();

    return MiuixPopupThemeBridge(
      child: MiuixGlassEntrance(
        initialScale: 0.96,
        child: Container(
          width: dialogWidth,
          constraints: BoxConstraints(maxHeight: maxDialogHeight),
          decoration: ShapeDecoration(
            shape: miuixSquircleBorder(MiuixPopupMetrics.windowRadius),
            shadows: AppTheme.shadowLg,
          ),
          child: MiuixPopupGlassHost(
            colors: miuix,
            backgroundColor: miuix.surface,
            translucent: false,
            expand: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: MiuixPopupMetrics.horizontalInset,
                vertical: MiuixPopupMetrics.verticalInset,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(),
                  const SizedBox(height: MiuixPopupMetrics.sectionGap),
                  Flexible(
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context).copyWith(
                        scrollbars: false,
                      ),
                      child: SingleChildScrollView(
                        physics: const ClampingScrollPhysics(),
                        child: _buildContent(),
                      ),
                    ),
                  ),
                  const SizedBox(height: MiuixPopupMetrics.contentToActionsGap),
                  _buildActions(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final miuix = _miuix;
    final sizeHint = widget.expectedSizeHint != null &&
            widget.expectedSizeHint! > 0
        ? _formatBytes(widget.expectedSizeHint!)
        : '';

    return Row(
      children: [
        MiuixPopupCard(
          colors: miuix,
          radius: 13,
          padding: EdgeInsets.zero,
          child: SizedBox.square(
            dimension: 42,
            child: Center(
              child: FileIconWidget(
                fileName: _currentFileName(),
                size: 24,
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      t.popupDownloadTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: FluentTheme.of(context)
                          .typography
                          .bodyStrong
                          ?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: miuix.onSurface,
                            fontSize: 18,
                            height: 1.2,
                          ),
                    ),
                  ),
                  if (sizeHint.isNotEmpty) ...[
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
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                t.appTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: FluentTheme.of(context).typography.caption?.copyWith(
                      color: miuix.onSurfaceVariantSummary,
                      fontSize: 12,
                      height: 1.2,
                    ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        MiuixPopupIconButton(
          tooltip: t.popupDownloadActionClose,
          icon: CustomIcons.FluentIcons.dismiss_24,
          colors: miuix,
          isDestructive: true,
          onPressed: _isLoading ? null : () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  String _taskCapabilitySummary() {
    final isZh =
        Localizations.localeOf(context).languageCode.toLowerCase().startsWith(
              'zh',
            );
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      return isZh ? '请输入或粘贴下载链接' : 'Enter or paste a download link';
    }
    final intent = DownloadIntent.parse(url);
    if (!intent.isRecognized) {
      return isZh ? '未识别的链接格式' : 'Unrecognized link format';
    }
    final kernel = KernelManager().isNeoNsfSelected ? 'NeoNSF' : 'NSFX';
    final hasSessionAuth = (widget.cookies?.trim().isNotEmpty ?? false) ||
        (widget.referer?.trim().isNotEmpty ?? false) ||
        (widget.headers?.isNotEmpty ?? false);
    final hasKnownSize =
        widget.expectedSizeHint != null && widget.expectedSizeHint! > 0;
    return switch (intent.type) {
      DownloadIntentType.http => <String>[
          (intent.uri?.scheme ?? 'http').toUpperCase(),
          isZh ? '$kernel 内核' : kernel,
          if (hasKnownSize)
            (isZh ? '支持分片续传' : 'Multi-segment ready')
          else
            (isZh ? '大小待探测' : 'Size pending probe'),
          if (hasSessionAuth) (isZh ? '已附带凭证' : 'Auth attached'),
        ].join(' · '),
      DownloadIntentType.magnet => isZh
          ? 'Magnet 磁力链接 · 交由扩展插件处理'
          : 'Magnet link · Handled by plugin',
      DownloadIntentType.torrentFile => isZh
          ? 'Torrent 种子 · 交由扩展插件处理'
          : 'Torrent file · Handled by plugin',
      DownloadIntentType.ed2k => isZh
          ? 'ED2K 链接 · 交由扩展插件处理'
          : 'ED2K link · Handled by plugin',
      DownloadIntentType.resolver || DownloadIntentType.custom => isZh
          ? '扩展解析链接 · 将自动匹配处理器'
          : 'Plugin resolver link · Auto-matched',
      DownloadIntentType.unsupported =>
        isZh ? '未识别的链接格式' : 'Unrecognized link format',
    };
  }

  Widget _buildContent() {
    final miuix = _miuix;
    final extension = _currentExtensionLabel();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MiuixPopupCard(
          colors: miuix,
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MiuixPopupTextField(
                controller: _urlController,
                label: t.popupDownloadLinkLabel,
                placeholder: t.popupDownloadLinkPlaceholder,
                leadingIcon: CustomIcons.FluentIcons.link_20,
                colors: miuix,
                maxLines: 2,
                enabled: !_isLoading,
                hasError: _inlineError != null,
                onSubmitted: _isLoading ? null : _handleDownload,
              ),
              const SizedBox(height: MiuixPopupMetrics.fieldGap),
              MiuixPopupTextField(
                controller: _fileNameController,
                label: t.popupDownloadFileNameLabel,
                placeholder: t.popupDownloadFileNamePlaceholder,
                leadingIcon: CustomIcons.FluentIcons.document_20,
                colors: miuix,
                maxLines: 1,
                enabled: !_isLoading,
                onSubmitted: _isLoading ? null : _handleDownload,
                trailing: extension == '--'
                    ? null
                    : ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 68),
                        child: MiuixPopupTag(
                          text: extension,
                          backgroundColor: miuix.tertiaryContainer,
                          foregroundColor: miuix.onTertiaryContainer,
                        ),
                      ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Icon(
                CustomIcons.FluentIcons.info_20,
                size: 13.5,
                color: miuix.onSurfaceVariantSummary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _taskCapabilitySummary(),
                  style: FluentTheme.of(context).typography.caption?.copyWith(
                        color: miuix.onSurfaceVariantSummary,
                        fontSize: 11.5,
                        height: 1.3,
                      ),
                ),
              ),
            ],
          ),
        ),
        MiuixErrorReveal(
          errorText: _inlineError,
          icon: CustomIcons.FluentIcons.error_badge,
          colors: miuix,
        ),
      ],
    );
  }

  Widget _buildActions() {
    final miuix = _miuix;
    return Row(
      children: [
        Expanded(
          child: MiuixPopupButton(
            label: t.popupDownloadCancel,
            icon: CustomIcons.FluentIcons.dismiss_20,
            colors: miuix,
            onPressed: _isLoading ? null : () => Navigator.of(context).pop(),
          ),
        ),
        const SizedBox(width: MiuixPopupMetrics.pairedActionGap),
        Expanded(
          child: MiuixPopupButton(
            label: _isLoading ? t.popupDownloadAdding : t.popupDownloadStart,
            icon: CustomIcons.FluentIcons.download,
            colors: miuix,
            isPrimary: true,
            isLoading: _isLoading,
            onPressed: _isLoading ? null : _handleDownload,
          ),
        ),
      ],
    );
  }

  String _getStatusLabel(DownloadStatus status) {
    switch (status) {
      case DownloadStatus.downloading:
        return t.downloadStatusDownloading;
      case DownloadStatus.paused:
        return t.downloadStatusPaused;
      case DownloadStatus.completed:
        return t.downloadStatusCompleted;
      case DownloadStatus.failed:
        return t.downloadStatusFailed;
      case DownloadStatus.merging:
        return t.downloadStatusMerging;
      case DownloadStatus.pending:
        return t.downloadStatusPending;
    }
  }

  Future<_DuplicateAction> _showDuplicateDialog(DownloadTask task) async {
    final statusLabel = _getStatusLabel(task.status);
    final result = await showDialog<_DuplicateAction>(
      context: context,
      builder: (context) => ContentDialog(
        title: Text(t.downloadDuplicateTitle),
        content: Text(t.downloadDuplicateMessage(task.fileName, statusLabel)),
        actions: [
          Button(
            onPressed: () => Navigator.pop(context, _DuplicateAction.cancel),
            child: Text(t.downloadDuplicateCancelButton),
          ),
          Button(
            onPressed: () => Navigator.pop(context, _DuplicateAction.addNew),
            child: Text(t.downloadDuplicateAddNewButton),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, _DuplicateAction.useExisting),
            child: Text(t.downloadDuplicateUseExistingButton),
          ),
        ],
      ),
    );
    return result ?? _DuplicateAction.cancel;
  }

  Future<void> _handleDownload() async {
    final url = _urlController.text.trim();
    var filename = _fileNameController.text.trim();

    if (url.isEmpty) {
      setState(() => _inlineError = t.popupDownloadErrorMissingInfo);
      return;
    }

    final intent = DownloadIntent.parse(url);
    if (!intent.isRecognized) {
      setState(() => _inlineError = t.popupDownloadErrorInvalidUrl);
      return;
    }

    if (filename.isEmpty) {
      filename = (_parsedFileName ?? intent.suggestedFileName() ?? '').trim();
    }
    if (filename.isEmpty) {
      filename = _defaultFileName;
    }

    try {
      final downloadService = context.read<IntegratedDownloadService>();
      final duplicate = downloadService.findDuplicateTask(url);
      if (duplicate != null) {
        final action = await _showDuplicateDialog(duplicate);
        if (!mounted) return;
        if (action == _DuplicateAction.cancel) {
          setState(() => _isLoading = false);
          return;
        }
        if (action == _DuplicateAction.useExisting) {
          if (mounted) {
            NotificationManager.of(context)?.showSuccess(
              t.addDownloadSuccessTitle,
              message: t.addDownloadSuccessMessage(duplicate.fileName),
            );
            Navigator.of(context).pop(true);
          }
          return;
        }
      }

      setState(() {
        _isLoading = true;
        _inlineError = null;
      });

      final taskId = await downloadService.addTask(
        intent.normalizedValue,
        filename,
        referer: widget.referer,
        userAgent: widget.userAgent,
        cookies: widget.cookies ?? lookupHeaderValue(widget.headers, 'cookie'),
        headers: widget.headers,
        expectedSizeHint: widget.expectedSizeHint,
      );
      if (taskId == null) {
        throw StateError(
          downloadService.lastAddTaskError ?? 'Failed to add task',
        );
      }

      if (mounted) {
        NotificationManager.of(context)?.showSuccess(
          t.addDownloadSuccessTitle,
          message: t.addDownloadSuccessMessage(filename),
        );
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _inlineError = t.popupDownloadErrorAddFailed(e.toString());
        });
      }
    }
  }
}
