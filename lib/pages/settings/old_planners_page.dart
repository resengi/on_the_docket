import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/repositories/docket_repository.dart';
import '../../data/security/old_planners.dart';
import '../../data/services/change_set.dart';
import '../../shared/services/backup_files.dart';
import '../../shared/services/change_flow.dart';
import '../../shared/utils/date_utils.dart';
import '../../shared/utils/dialog_utils.dart';
import '../../shared/widgets/load_failure.dart';
import '../security/enter_recovery_key_page.dart';

/// Settings → Privacy & Security → Old Planners: the planners set aside on
/// this phone, the most recent first. Bringing one back asks for its
/// recovery key and merges what a full backup of it holds into the planner
/// through the change review, then asks whether to remove it. Deleting one
/// asks the user to type DELETE.
class OldPlannersPage extends StatefulWidget {
  const OldPlannersPage({
    required this.oldPlanners,
    required this.repository,
    super.key,
  });

  final OldPlanners oldPlanners;

  /// The planner the old planners' data is brought back into.
  final DocketRepository repository;

  @override
  State<OldPlannersPage> createState() => _OldPlannersPageState();
}

class _OldPlannersPageState extends State<OldPlannersPage> {
  List<OldPlanner>? _planners;
  Object? _loadError;

  /// The planner a bring back or a delete is running for.
  OldPlanner? _working;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final planners = await widget.oldPlanners.list();
      if (mounted) {
        setState(() {
          _planners = planners;
          _loadError = null;
        });
      }
    } on Exception catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  /// Runs [work] for [planner] with every row's buttons off, and its row
  /// showing progress while the page is on top: what the app does between
  /// the pages and the questions of a bring back or a delete shows, and the
  /// page starts no other meanwhile.
  Future<T> _work<T>(OldPlanner planner, Future<T> Function() work) async {
    if (mounted) setState(() => _working = planner);
    try {
      return await work();
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// "Sep 15, 2026 at 3:41 PM".
  static String _whenSetAside(OldPlanner planner) =>
      '${AppDateUtils.formatDateWithYear(planner.setAsideAt)} at '
      '${AppDateUtils.formatTime(planner.setAsideAt.minutesSinceMidnight)}';

  /// Merges [planner]'s data into the planner, then asks whether to remove
  /// it, saying whether all that a full backup of it holds is in the
  /// planner.
  Future<void> _bringBack(OldPlanner planner) async {
    final allIn = await _work(planner, () => _merge(planner));
    if (allIn != null &&
        mounted &&
        await showConfirmation(
          context,
          title: 'Remove the old planner?',
          message: allIn
              ? 'Its tasks, events, notes, labels and Trash are all in your '
                    'planner now. Removing it deletes it from this phone for '
                    'good, with its settings and Analytics widgets.'
              : 'Removing it deletes it from this phone for good, with its '
                    'settings and Analytics widgets and any of its data that '
                    'differs from your planner.',
          confirmLabel: 'Remove',
          dismissLabel: 'Keep',
        )) {
      await _work(
        planner,
        () => _deleteFile(planner, deleted: 'Old planner removed'),
      );
    }
    await _load();
  }

  /// Merges [planner]'s data into the planner, once its recovery key opens
  /// it, through the change review; when the planner holds all of it
  /// already, there is no review. Returns whether all that a full backup of
  /// the old planner holds is in the planner afterwards, or null when there
  /// is nothing to ask: the user backed out, the merge failed, which is
  /// said, or the page has gone.
  Future<bool?> _merge(OldPlanner planner) async {
    final document = await askForKey<Map<String, dynamic>>(
      context,
      title: 'The old planner’s recovery key',
      explanation:
          'Enter the recovery key this planner had when it was set aside on '
          '${_whenSetAside(planner)}.',
      open: (key) async => BackupFiles.documentOf(
        await widget.oldPlanners.readBackup(planner, key),
      ),
      failureMessage: _readFailure,
    );
    if (document == null) return null;
    final ChangeSet set;
    try {
      set = await widget.repository.validateFullImport(document);
    } on Exception {
      _say('The old planner couldn’t be brought back just now. Try again.');
      return null;
    }
    if (_holdsAll(set)) return true;
    if (!mounted ||
        !await ChangeFlow.applyChangeSet(
          context,
          widget.repository,
          set,
          entityType: 'old planner’s data',
          review: ReviewPolicy.always,
        )) {
      return null;
    }
    try {
      return _holdsAll(await widget.repository.validateFullImport(document));
    } on Exception {
      // Unchecked, the question doesn't say all of it is in the planner.
      return false;
    }
  }

  /// Whether the planner already holds everything [set], planned from an
  /// old planner's data, would bring in: no change, and no row skipped.
  static bool _holdsAll(ChangeSet set) =>
      set.isEmpty && set.problems.isEmpty && set.documentProblems.isEmpty;

  static String _readFailure(Exception failure) => switch (failure) {
    OldPlannerException(problem: OldPlannerProblem.wrongKeyOrDamaged) =>
      'This key doesn’t open this old planner, or the planner is damaged. '
          'Check the key and try again.',
    OldPlannerException(problem: OldPlannerProblem.damaged) =>
      'This old planner is damaged, so its data can’t be brought back. You '
          'can delete it from the list.',
    PathNotFoundException() => 'This old planner is no longer on this phone.',
    _ => 'The old planner couldn’t be opened just now. Try again.',
  };

  Future<void> _delete(OldPlanner planner) async {
    final confirmed = await showTypedConfirmation(
      context,
      title: 'Delete this old planner?',
      message:
          'The planner set aside on ${_whenSetAside(planner)} is deleted '
          'from this phone for good, even if you find its recovery key '
          'later. Anything you haven’t brought back into your planner is '
          'lost.',
      word: 'DELETE',
      confirmLabel: AppStrings.delete,
    );
    if (!confirmed) return;
    await _work(
      planner,
      () => _deleteFile(planner, deleted: 'Old planner deleted'),
    );
    await _load();
  }

  /// Deletes [planner] and says [deleted], or that it could not.
  Future<void> _deleteFile(
    OldPlanner planner, {
    required String deleted,
  }) async {
    try {
      await widget.oldPlanners.delete(planner);
      _say(deleted);
    } on FileSystemException {
      _say('Could not delete the old planner.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final planners = _planners;
    // Progress shows while the app works, not under a page or a question
    // that waits for the user.
    final showsProgress = ModalRoute.of(context)?.isCurrent ?? true;
    return Scaffold(
      backgroundColor: AppColors.backgroundPrimary,
      appBar: AppBar(
        title: const Text(AppStrings.oldPlanners),
        backgroundColor: AppColors.backgroundPrimary,
      ),
      body: _loadError != null
          ? LoadFailure(what: 'the old planners', onRetry: _load)
          : planners == null
          ? const Center(child: CircularProgressIndicator())
          : planners.isEmpty
          ? const Center(
              child: Text(
                'No old planners on this phone',
                style: TextStyle(color: AppColors.textSecondary),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(UIConstants.spacingL),
              children: [
                const Text(
                  'Planners set aside on this phone when you started over '
                  'or restored a backup in their place. Each still needs '
                  'the recovery key it had. Bringing one back merges its '
                  'tasks, events, notes, labels and Trash into your '
                  'planner, after you review the changes; where its data '
                  'differs from yours, the review calls it the backup. Its '
                  'settings and Analytics widgets aren’t brought back.',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
                const SizedBox(height: UIConstants.spacingL),
                for (final planner in planners)
                  Card(
                    margin: const EdgeInsets.only(bottom: UIConstants.spacingS),
                    color: AppColors.cardBackground,
                    child: ListTile(
                      title: Text(
                        'Set aside '
                        '${AppDateUtils.formatDateWithYear(planner.setAsideAt)}',
                      ),
                      subtitle: Text(
                        'at ${AppDateUtils.formatTime(planner.setAsideAt.minutesSinceMidnight)}',
                      ),
                      trailing: planner == _working && showsProgress
                          ? const SizedBox(
                              width: UIConstants.settingsIconBox,
                              height: UIConstants.settingsIconBox,
                              child: CircularProgressIndicator(
                                strokeWidth: UIConstants.progressStrokeWidth,
                              ),
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TextButton(
                                  onPressed: _working != null
                                      ? null
                                      : () => _bringBack(planner),
                                  child: const Text('Bring Back'),
                                ),
                                IconButton(
                                  tooltip: AppStrings.delete,
                                  icon: const Icon(
                                    Icons.delete_forever_outlined,
                                  ),
                                  color: AppColors.destructive,
                                  onPressed: _working != null
                                      ? null
                                      : () => _delete(planner),
                                ),
                              ],
                            ),
                    ),
                  ),
              ],
            ),
    );
  }
}
