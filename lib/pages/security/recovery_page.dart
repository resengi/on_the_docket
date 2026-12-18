import 'package:material_ui/material_ui.dart';

import '../../app_root.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/app_typography.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/security/recovery_key.dart';
import '../../shared/services/backup_files.dart';
import '../../shared/utils/dialog_utils.dart';
import '../../shared/widgets/action_row.dart';
import 'enter_recovery_key_page.dart';

/// The screen shown when the planner can't open: this device holds its
/// database but no key that opens it, as on a new phone set up from a
/// backup, or the database is [damaged]. It offers the ways on: enter the
/// recovery key, unless the database is damaged; restore an encrypted
/// backup; or start over. None of them deletes the database.
class RecoveryPage extends StatefulWidget {
  const RecoveryPage({
    required this.controller,
    required this.damaged,
    super.key,
  });

  final RootController controller;

  /// Whether the database opens with its key but is damaged: entering the
  /// key can't help, and restoring a backup always sets it aside.
  final bool damaged;

  @override
  State<RecoveryPage> createState() => _RecoveryPageState();
}

class _RecoveryPageState extends State<RecoveryPage> {
  /// The row that opens the key page, and that page's title.
  static const _enterKeyLabel = 'Enter your recovery key';

  /// Where the old planners are, in Settings.
  static const _oldPlannersPath =
      '${AppStrings.settings} > ${AppStrings.privacyAndSecurity} > '
      '${AppStrings.oldPlanners}';

  bool _working = false;

  RootController get _root => widget.controller;

  Future<void> _enterKey() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => EnterRecoveryKeyPage(
        title: _enterKeyLabel,
        explanation:
            'Type the recovery key you saved for this planner. The dashes '
            'and capital letters are optional.',
        onSubmit: (key) async {
          try {
            return await _root.unlockWith(key)
                ? null
                : 'This key doesn’t open your planner. Check it and try '
                      'again.';
          } on Exception {
            return 'Your planner couldn’t be opened just now. Try again.';
          }
        },
      ),
    ),
  );

  /// Where the planner on this phone goes when it is set aside, and,
  /// unless it is damaged, how its data comes back.
  String get _setAsideNote {
    const where =
        'Its data won’t show in the app, but its file stays on this phone '
        'as an old planner, under $_oldPlannersPath.';
    return widget.damaged
        ? where
        : '$where If you find its recovery key, you can bring its data back '
              'from there.';
  }

  /// Restores an encrypted backup the user picks: onto this phone's
  /// planner when the backup's key opens it too and it isn't damaged;
  /// otherwise, once the user confirms, onto a new planner with the current
  /// one set aside.
  Future<void> _restoreBackup() async {
    setState(() => _working = true);
    try {
      final backup = await _pickAndOpenBackup();
      if (backup == null) return;
      final outcome = widget.damaged
          ? BackupRestoreOutcome.damaged
          : await _root.restoreBackup(backup.document, backup.key);
      final reason = switch (outcome) {
        BackupRestoreOutcome.openedExisting => null,
        BackupRestoreOutcome.needsReplacing =>
          'This backup’s key doesn’t open the planner on this phone.',
        BackupRestoreOutcome.damaged => 'The planner on this phone is damaged.',
      };
      if (reason == null || !mounted) return;
      final confirmed = await showTypedConfirmation(
        context,
        title: 'Restore this backup?',
        message:
            '$reason To restore the backup, On the Docket sets that planner '
            'aside. $_setAsideNote',
        word: 'RESTORE',
        confirmLabel: 'Restore',
      );
      if (confirmed) {
        await _root.restoreBackupReplacing(backup.document, backup.key);
      }
    } on BackupFileException catch (e) {
      _showProblem(e.message);
    } on Exception {
      _showProblem(
        'The backup couldn’t be restored just now. Nothing was changed. '
        'Try again.',
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  /// The full backup in an encrypted backup file the user picks, and the
  /// key that opened it; null when the user backs out. It ends with
  /// [BackupFiles.discardTemporaryFiles], for the file picker's copies.
  Future<({Map<String, dynamic> document, RecoveryKey key})?>
  _pickAndOpenBackup() async {
    try {
      final picked = await BackupFiles.pickEncrypted();
      if (picked == null || !mounted) return null;
      return await askForBackupKey(
        context,
        explanation:
            'Type the recovery key of the planner this backup was made from.',
        open: (key) async =>
            (document: await picked.openFullBackup(key), key: key),
      );
    } finally {
      await BackupFiles.discardTemporaryFiles();
    }
  }

  Future<void> _startOver() async {
    final confirmed = await showTypedConfirmation(
      context,
      title: 'Start over?',
      message:
          'On the Docket starts a new, empty planner with a new recovery '
          'key, and sets the current planner aside. $_setAsideNote',
      word: 'START OVER',
      confirmLabel: 'Start over',
    );
    if (!confirmed || !mounted) return;
    setState(() => _working = true);
    try {
      await _root.startOver();
    } on Exception {
      if (mounted) setState(() => _working = false);
      _showProblem(
        'On the Docket couldn’t start over just now. Nothing was changed. '
        'Try again.',
      );
    }
  }

  void _showProblem(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final typography = AppTypography.of(context);
    return Scaffold(
      backgroundColor: AppColors.backgroundPrimary,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(UIConstants.spacingL),
          children: [
            const SizedBox(height: UIConstants.spacingXL),
            Text(
              widget.damaged
                  ? 'Your planner can’t be read'
                  : 'Unlock your planner',
              style: typography.displayLarge,
            ),
            const SizedBox(height: UIConstants.spacingM),
            Text(
              widget.damaged
                  ? 'Your planner’s file on this phone opens with its key, '
                        'but part of it is damaged, so On the Docket can’t '
                        'read it. Restore your most recent encrypted backup, '
                        'or start over. Either way, the damaged file stays '
                        'on this phone as an old planner, under '
                        '$_oldPlannersPath.'
                  : 'Your planner is on this phone, encrypted, but the key '
                        'that opens it isn’t. That happens on a new phone set '
                        'up from a backup, or when the phone’s secure storage '
                        'lost the key. Your data is safe.',
            ),
            const SizedBox(height: UIConstants.spacingXL),
            if (!widget.damaged) ...[
              ActionRow(
                icon: Icons.key_outlined,
                label: _enterKeyLabel,
                subtitle: 'The key you saved when you set up On the Docket.',
                onTap: _working ? null : _enterKey,
              ),
              const SizedBox(height: UIConstants.spacingM),
            ],
            ActionRow(
              icon: Icons.restore_outlined,
              label: 'Restore an encrypted backup',
              subtitle: 'A .docketbackup file and its recovery key.',
              onTap: _working ? null : _restoreBackup,
            ),
            const SizedBox(height: UIConstants.spacingM),
            ActionRow(
              icon: Icons.restart_alt,
              label: 'Start over',
              subtitle:
                  'A new, empty planner. The current one is kept as an old '
                  'planner.',
              onTap: _working ? null : _startOver,
              danger: true,
            ),
          ],
        ),
      ),
    );
  }
}
