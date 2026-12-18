import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_strings.dart';
import '../../../core/constants/schema_docs.dart';
import '../../../data/repositories/docket_repository.dart';
import '../../../data/security/old_planners.dart';
import '../../../data/security/recovery_key_controller.dart';
import '../../../data/services/docket_import_export_service.dart';
import '../../../providers/notification_provider.dart';
import '../../../providers/settings_provider.dart';
import '../../../shared/services/backup_files.dart';
import '../../../shared/services/change_flow.dart';
import '../../../shared/utils/date_utils.dart';
import '../../../shared/utils/dialog_utils.dart';
import '../../security/enter_recovery_key_page.dart';
import '../dialogs/data_transfer_dialogs.dart';
import '../dialogs/range_export_dialog.dart';

/// Handles the settings page's import/export/reset logic.
///
/// The full-backup sheet offers an encrypted file first. Every plain-text
/// export, to a file or to the clipboard, is preceded by a warning the user
/// can turn off. Imports read encrypted backups and plain-text exports; a
/// file import ends with [BackupFiles.discardTemporaryFiles], for the file
/// picker's copy.
///
/// Uses [ValueNotifier] for loading state so the UI can react via
/// [ValueListenableBuilder] without passing setState closures.
class DataTransferController {
  DataTransferController({required this.repository});

  final DocketRepository repository;
  final ValueNotifier<bool> isExporting = ValueNotifier(false);
  final ValueNotifier<bool> isImporting = ValueNotifier(false);

  void dispose() {
    isExporting.dispose();
    isImporting.dispose();
  }

  static String _formatDateForFilename(DateTime d) =>
      '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

  /// Runs [body] with [busy] raised; an exception is said as [failure]. An
  /// `Error` is a programming error and propagates.
  Future<void> _run(
    BuildContext context,
    ValueNotifier<bool> busy,
    String failure,
    Future<void> Function() body,
  ) async {
    busy.value = true;
    try {
      await body();
    } on Exception {
      if (context.mounted) _say(context, failure);
    } finally {
      busy.value = false;
    }
  }

  static void _say(BuildContext context, String message) =>
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));

  // ── Export ────────────────────────────────────────────────────────────────

  Future<void> exportData(BuildContext context) async {
    final destination = await showBackupExportSheet(context);
    if (destination == null || !context.mounted) return;
    final plain = destination.plain;
    if (plain != null && !await _confirmPlain(context, plain)) return;
    if (!context.mounted) return;

    await _run(context, isExporting, 'Could not export the backup.', () async {
      final jsonString = await repository.exportAsJson();
      final stamp = _formatDateForFilename(AppDateUtils.now());
      if (!context.mounted) return;
      if (plain == null) {
        await _saveEncrypted(context, jsonString, 'docket_backup_$stamp');
      } else {
        await _deliverPlain(
          context,
          plain,
          jsonString,
          'docket_export_$stamp.json',
        );
      }
    });
  }

  /// Exports a date range the user picks as plain JSON.
  Future<void> exportDateRange(BuildContext context) => _exportRange(
    context,
    extension: 'json',
    content: (_, jsonString) => jsonString,
  );

  /// Exports a date range the user picks as text to paste into an AI
  /// assistant: the format's documentation, the range's JSON, and what to
  /// ask the assistant.
  Future<void> exportDateRangeFormatted(BuildContext context) => _exportRange(
    context,
    note:
        'This export contains your plans for the dates you choose and is '
        'designed to be pasted into an AI assistant.',
    extension: 'txt',
    content: _forAssistant,
  );

  /// Asks for a date range and a plain destination, with [note] on the
  /// destination sheet, warns before the plain-text export, then delivers
  /// what [content] makes of the range's JSON, as a file named for the
  /// range with [extension] or on the clipboard.
  Future<void> _exportRange(
    BuildContext context, {
    required String extension,
    required String Function(DateTimeRange range, String jsonString) content,
    String? note,
  }) async {
    final range = await showDialog<DateTimeRange>(
      context: context,
      builder: (_) => const RangeExportDialog(),
    );
    if (range == null || !context.mounted) return;
    final destination = await showPlainExportSheet(context, note: note);
    if (destination == null || !context.mounted) return;
    if (!await _confirmPlain(context, destination) || !context.mounted) return;

    await _run(context, isExporting, 'Could not export the range.', () async {
      final jsonString = await repository.exportDateRangeAsJson(
        range.start,
        range.end,
      );
      final filename =
          'docket_range_${_formatDateForFilename(range.start)}_'
          '${_formatDateForFilename(range.end)}.$extension';
      if (context.mounted) {
        await _deliverPlain(
          context,
          destination,
          content(range, jsonString),
          filename,
        );
      }
    });
  }

  static String _forAssistant(DateTimeRange range, String jsonString) {
    final startFmt = AppDateUtils.formatShortDate(range.start);
    final endFmt = AppDateUtils.formatShortDate(range.end);
    return '''
I'm using an app called On the Docket. Below is the schema documentation for its export/import format, followed by my current schedule for $startFmt – $endFmt.

─────────────────────────────────
SCHEMA DOCUMENTATION
─────────────────────────────────

$schemaDocsText

─────────────────────────────────
MY CURRENT SCHEDULE ($startFmt – $endFmt)
─────────────────────────────────

$jsonString

─────────────────────────────────

Please review my current plans above so you understand what is already scheduled. Then ask me about any upcoming events, tasks, or changes I'd like to make for this time range. Once you have that information, generate an import JSON of kind "rangeImport" (per the schema documentation) that creates new events/tasks, updates existing ones as needed, and adds helpful day notes.''';
  }

  /// Whether a plain-text export to [destination] may go ahead: the
  /// warning, unless the user turned it off for this destination, has
  /// been answered with go ahead.
  static Future<bool> _confirmPlain(
    BuildContext context,
    PlainDestination destination,
  ) async {
    final clipboard = destination == PlainDestination.clipboard;
    final sp = context.read<SettingsProvider>();
    final dismissed = clipboard
        ? sp.settings.clipboardExportWarningDismissed
        : sp.settings.plainExportWarningDismissed;
    if (dismissed) return true;

    final answer = await showPlainExportWarning(context, clipboard: clipboard);
    if (answer.proceed && answer.dontShowAgain) {
      final saved = await sp.updateSettings(
        (s) => clipboard
            ? s.copyWith(clipboardExportWarningDismissed: true)
            : s.copyWith(plainExportWarningDismissed: true),
      );
      if (!saved && context.mounted) {
        _say(context, 'The warning will show again: that couldn’t be saved.');
      }
    }
    return answer.proceed;
  }

  static Future<void> _deliverPlain(
    BuildContext context,
    PlainDestination destination,
    String content,
    String filename,
  ) async {
    if (destination == PlainDestination.clipboard) {
      await Clipboard.setData(ClipboardData(text: content));
      if (context.mounted) _say(context, 'Copied to clipboard');
      return;
    }
    await BackupFiles.savePlain(content, filename);
  }

  /// Saves [jsonString] as an encrypted backup named [name], encrypted with
  /// the planner's recovery key.
  static Future<void> _saveEncrypted(
    BuildContext context,
    String jsonString,
    String name,
  ) async {
    final key = context.read<RecoveryKeyController>().key;
    if (await BackupFiles.saveEncrypted(jsonString, key, name) &&
        context.mounted) {
      _say(context, 'Backup saved. It opens with your recovery key.');
    }
  }

  // ── Import ───────────────────────────────────────────────────────────────

  Future<void> importData(BuildContext context) async {
    final source = await showImportSourceSheet(context);
    if (source == null || !context.mounted) return;

    await _run(context, isImporting, 'Could not import the file.', () async {
      final reading = switch (source) {
        ImportSource.file => _readPickedFile(context),
        ImportSource.clipboard => _readClipboard(context),
      };
      final jsonString = await reading;
      if (jsonString != null && context.mounted) {
        await _processImportJson(context, jsonString);
      }
    });
  }

  /// The JSON in a file the user picks: a plain-text export, or an
  /// encrypted backup, which opens with this planner's key or with the key
  /// the user enters for it. Null when the user backs out or the file
  /// cannot be read, which is said.
  static Future<String?> _readPickedFile(BuildContext context) async {
    try {
      final picked = await BackupFiles.pickAny();
      if (picked == null || !context.mounted) return null;
      if (!picked.isEncrypted) return await picked.readPlain();
      return await _readEncrypted(context, picked);
    } on BackupFileException catch (e) {
      if (context.mounted) _say(context, e.message);
      return null;
    } finally {
      await BackupFiles.discardTemporaryFiles();
    }
  }

  static Future<String?> _readEncrypted(
    BuildContext context,
    PickedBackup picked,
  ) async {
    final ownKey = context.read<RecoveryKeyController>().key;
    try {
      return await picked.readEncrypted(ownKey);
    } on BackupFileException catch (e) {
      if (!e.keyRejected || !context.mounted) rethrow;
    }
    return askForBackupKey(
      context,
      explanation:
          'Your recovery key doesn’t open this backup. It may have been '
          'made before you replaced your key, or by another planner. Type '
          'the key it was made with.',
      open: picked.readEncrypted,
    );
  }

  static Future<String?> _readClipboard(BuildContext context) async {
    final clipData = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clipData?.text;
    if (text == null || text.trim().isEmpty) {
      if (context.mounted) _say(context, 'Clipboard is empty');
      return null;
    }
    return text;
  }

  Future<void> _processImportJson(
    BuildContext context,
    String jsonString,
  ) async {
    final Map<String, dynamic> data;
    try {
      data = BackupFiles.documentOf(jsonString);
    } on FormatException catch (e) {
      if (context.mounted) {
        _say(context, 'This file cannot be read: ${e.message}');
      }
      return;
    }
    if (!context.mounted) return;
    switch (DocketImportExportService.kindOf(data)) {
      case DocketImportExportService.kindRangeImport:
        await _handleRangeImport(context, data);
      case DocketImportExportService.kindBackup:
        await ChangeFlow.restoreFullBackup(context, repository, data);
      default:
        _say(
          context,
          'Unrecognized file format. Expected an On the Docket export file.',
        );
    }
  }

  Future<void> _handleRangeImport(
    BuildContext context,
    Map<String, dynamic> data,
  ) async {
    final set = await repository.validateRangeImport(data);
    if (!context.mounted) return;
    await ChangeFlow.applyChangeSet(
      context,
      repository,
      set,
      entityType: 'import',
      review: ReviewPolicy.always,
      applied: 'Import applied',
    );
  }

  // ── Reset ────────────────────────────────────────────────────────────────

  /// Deletes the planner's data and the old planners, and resets the
  /// settings, after the user types RESET. When the old planners can't be
  /// listed, for the question to name them, nothing is reset.
  Future<void> resetAllData(
    BuildContext context,
    SettingsProvider sp,
    NotificationProvider np,
    VoidCallback onReset,
  ) async {
    final oldPlanners = context.read<OldPlanners>();
    final int oldPlannerCount;
    try {
      oldPlannerCount = (await oldPlanners.list()).length;
    } on FileSystemException {
      if (context.mounted) _say(context, 'Could not reset the data.');
      return;
    }
    if (!context.mounted) return;
    final confirmed = await showTypedConfirmation(
      context,
      title: AppStrings.resetAllData,
      message: _resetMessage(oldPlannerCount),
      word: 'RESET',
      confirmLabel: AppStrings.reset,
    );
    if (!confirmed || !context.mounted) return;

    // Captured before the awaits: the context is not read after them.
    final messenger = ScaffoldMessenger.of(context);

    if (!await repository.clearAllData()) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not reset the data.')),
      );
      return;
    }
    final settingsReset = await sp.resetToDefaults();
    var oldPlannersDeleted = true;
    try {
      await oldPlanners.deleteAll();
    } on FileSystemException {
      oldPlannersDeleted = false;
    }
    await np.service.cancelAllNotifications();

    onReset();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          _resetOutcome(
            settingsReset: settingsReset,
            oldPlannersDeleted: oldPlannersDeleted,
          ),
        ),
      ),
    );
  }

  /// What Reset All Data deletes, with [oldPlannerCount] old planners on
  /// the phone.
  static String _resetMessage(int oldPlannerCount) {
    const data =
        'This will permanently delete all tasks, events, notes, labels and '
        'settings';
    if (oldPlannerCount == 0) {
      return '$data, and empty the Trash. This cannot be undone: export a '
          'backup first if you want to keep anything.';
    }
    final (planners, them) = oldPlannerCount == 1
        ? ('the old planner', 'it')
        : ('the $oldPlannerCount old planners', 'them');
    return '$data, empty the Trash, and delete $planners set aside on this '
        'phone. This cannot be undone: to keep anything, first bring back '
        'what you want from $them, then export a backup.';
  }

  /// What Reset All Data says once the planner's data is deleted.
  static String _resetOutcome({
    required bool settingsReset,
    required bool oldPlannersDeleted,
  }) {
    final failures = [
      if (!settingsReset) 'the settings could not be reset',
      if (!oldPlannersDeleted) 'the old planners could not all be deleted',
    ];
    return failures.isEmpty
        ? 'All data has been reset'
        : 'The data was cleared, but ${failures.join(' and ')}.';
  }
}
