import 'dart:convert';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../services/app_logger_service.dart';
import '../../../../services/client_config_service.dart';
import '../../../../services/download_failure_stats_service.dart';
import '../../../../services/native_render_log_service.dart';
import '../../../../utils/failure_reason_localizer.dart';
import '../../../../widgets/folder_picker_dialog.dart';

/// 日志导出与完整诊断包打包工具
class LogExportHelper {
  const LogExportHelper._();

  static Future<String?> pickExportDirectory(BuildContext context) async {
    var initialPath = 'C:\\';
    try {
      initialPath = Directory.current.path;
    } catch (_) {}

    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => FolderPickerDialog(initialPath: initialPath),
    );
  }

  static String buildExportTimestamp() {
    return DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
  }

  static Future<void> showExportSuccess(
    BuildContext context,
    String message,
  ) async {
    if (!context.mounted) return;
    final t = AppLocalizations.of(context)!;
    await showDialog(
      context: context,
      builder: (ctx) => ContentDialog(
        title: Text(t.logExportSuccessTitle),
        content: Text(message),
        actions: [
          Button(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t.logDialogOk),
          ),
        ],
      ),
    );
  }

  static Future<void> showExportFailure(
    BuildContext context,
    Object error,
  ) async {
    if (!context.mounted) return;
    final t = AppLocalizations.of(context)!;
    await showDialog(
      context: context,
      builder: (ctx) => ContentDialog(
        title: Text(t.logExportFailedTitle),
        content: Text(t.logExportErrorMessage(error)),
        actions: [
          Button(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t.logDialogOk),
          ),
        ],
      ),
    );
  }

  static Future<void> exportLogEntries(
    BuildContext context,
    List<LogEntry> logs, {
    required String fileStem,
    bool includeSummaryHeader = true,
    bool fullTimestamp = false,
  }) async {
    final t = AppLocalizations.of(context)!;
    final selectedPath = await pickExportDirectory(context);
    if (selectedPath == null || !context.mounted) return;

    try {
      final timestamp = buildExportTimestamp();
      final file = File(p.join(selectedPath, '${fileStem}_$timestamp.log'));
      final buffer = StringBuffer();

      if (includeSummaryHeader) {
        buffer.writeln(t.logExportFileHeader(timestamp));
        buffer.writeln(t.logExportFileTotal(logs.length));
        buffer.writeln('');
      }

      for (final log in logs) {
        buffer.writeln(log.format(fullTimestamp: fullTimestamp));
      }

      await file.writeAsString(buffer.toString());
      if (!context.mounted) return;
      await showExportSuccess(
        context,
        includeSummaryHeader
            ? t.logExportSavedCountMessage(logs.length, file.path)
            : t.logExportSavedMessage(file.path),
      );
    } catch (e) {
      if (!context.mounted) return;
      await showExportFailure(context, e);
    }
  }

  static Future<void> exportTextLines(
    BuildContext context,
    List<String> lines, {
    required String fileStem,
    bool includeSummaryHeader = true,
  }) async {
    final t = AppLocalizations.of(context)!;
    final selectedPath = await pickExportDirectory(context);
    if (selectedPath == null || !context.mounted) return;

    try {
      final timestamp = buildExportTimestamp();
      final file = File(p.join(selectedPath, '${fileStem}_$timestamp.log'));
      final buffer = StringBuffer();

      if (includeSummaryHeader) {
        buffer.writeln(t.logExportFileHeader(timestamp));
        buffer.writeln(t.logExportFileTotal(lines.length));
        buffer.writeln('');
      }

      for (final line in lines) {
        buffer.writeln(line);
      }

      await file.writeAsString(buffer.toString());
      if (!context.mounted) return;
      await showExportSuccess(
        context,
        includeSummaryHeader
            ? t.logExportSavedCountMessage(lines.length, file.path)
            : t.logExportSavedMessage(file.path),
      );
    } catch (e) {
      if (!context.mounted) return;
      await showExportFailure(context, e);
    }
  }

  static Future<void> exportDiagnostics(BuildContext context) async {
    final t = AppLocalizations.of(context)!;
    final config = context.read<ClientConfigService>();
    final failureStats = context.read<DownloadFailureStatsService>();

    final selectedPath = await pickExportDirectory(context);
    if (selectedPath == null || !context.mounted) return;

    try {
      final timestamp = buildExportTimestamp();
      final exportRoot =
          Directory(p.join(selectedPath, 'hanabi_diagnostics_$timestamp'));
      final configDir = Directory(p.join(exportRoot.path, 'config'));
      final logsDir = Directory(p.join(exportRoot.path, 'logs'));

      await configDir.create(recursive: true);
      await logsDir.create(recursive: true);

      await config.exportAllConfigs(configDir.path);

      final kernelConfigFile =
          File(p.join(config.baseDir, 'kernel', 'config.json'));
      if (await kernelConfigFile.exists()) {
        await kernelConfigFile
            .copy(p.join(configDir.path, 'kernel_config.json'));
      }

      final docsDir = await getApplicationDocumentsDirectory();
      final logDir =
          Directory(p.join(docsDir.path, 'HanabiDownloadManagerX', 'logs'));
      if (await logDir.exists()) {
        await for (final entity in logDir.list()) {
          if (entity is File) {
            await entity.copy(p.join(logsDir.path, p.basename(entity.path)));
          }
        }
      } else {
        final placeholder = File(p.join(logsDir.path, 'no_logs.txt'));
        await placeholder.writeAsString('No log files found.');
      }

      final renderLogFile = await NativeRenderLogService().getRawLogFile();
      if (await renderLogFile.exists()) {
        await renderLogFile.copy(p.join(logsDir.path, 'window_render.log'));
      }

      String localizedReason(String key) =>
          FailureReasonLocalizer.localized(t, key);

      final reasonCounts = failureStats.reasonCounts.entries
          .map((entry) => {
                'reason': entry.key,
                'label': localizedReason(entry.key),
                'code': FailureReasonLocalizer.parseCode(entry.key),
                'count': entry.value,
              })
          .toList();

      final errorRecords = failureStats.records
          .map((record) => {
                'timestamp': record.timestamp.toIso8601String(),
                'task_id': record.taskId,
                'filename': record.filename,
                'url': record.url,
                'reason': record.reason,
                'reason_label': localizedReason(record.reason),
                'reason_code': FailureReasonLocalizer.parseCode(record.reason),
                'raw_error': record.rawError,
                'download_core': record.downloadCore,
              })
          .toList();

      await File(p.join(exportRoot.path, 'errors.json')).writeAsString(
        const JsonEncoder.withIndent('  ').convert({
          'total_failures': failureStats.totalFailures,
          'reason_counts': reasonCounts,
          'records': errorRecords,
        }),
      );

      final summary = StringBuffer()
        ..writeln('Hanabi Download Manager X Diagnostics')
        ..writeln('Export Time: $timestamp')
        ..writeln('Total Failures: ${failureStats.totalFailures}');

      if (failureStats.reasonCounts.isNotEmpty) {
        summary.writeln('Failure Reasons:');
        final sorted = failureStats.reasonCounts.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        for (final entry in sorted) {
          summary.writeln('- ${localizedReason(entry.key)}: ${entry.value}');
        }
      }

      await File(p.join(exportRoot.path, 'summary.txt'))
          .writeAsString(summary.toString());

      if (!context.mounted) return;
      await showExportSuccess(
        context,
        t.logDiagnosticsSavedMessage(exportRoot.path),
      );
    } catch (e) {
      if (!context.mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => ContentDialog(
          title: Text(t.logExportFailedTitle),
          content: Text(t.logDiagnosticsExportFailedMessage(e)),
          actions: [
            Button(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t.logDialogOk),
            ),
          ],
        ),
      );
    }
  }

  static Future<void> openLogDirectory(AppLoggerService logger) async {
    try {
      final dir = await logger.getLogDirectory();
      if (Platform.isWindows) {
        await Process.start('explorer.exe', [dir.path]);
      } else if (Platform.isMacOS) {
        await Process.start('open', [dir.path]);
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', [dir.path]);
      }
    } catch (_) {}
  }
}
