import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/occurrence_records.dart';
import '../../data/models/trash_item.dart';
import '../../data/repositories/docket_repository.dart';
import '../../domain/occurrence/in_force.dart';
import '../../shared/services/change_flow.dart';
import '../../shared/utils/date_utils.dart';
import '../../shared/utils/dialog_utils.dart';
import '../../shared/utils/editor_messages.dart';
import '../../shared/widgets/load_failure.dart';

/// The Trash: every whole task or event deleted, newest first, with the
/// size each takes and the total. Each row restores or is deleted for
/// good with a confirmation; Empty removes them all with a confirmation.
/// Restoring an item whose id is live again asks: replace, keep the live
/// one, keep both, or merge through the backup compare.
class TrashPage extends StatefulWidget {
  const TrashPage({required this.repository, super.key});

  final DocketRepository repository;

  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  List<TrashItem>? _items;
  Object? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await widget.repository.trashItems();
      if (mounted) {
        setState(() {
          _items = items;
          _loadError = null;
        });
      }
    } on Exception catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  int get _totalBytes =>
      _items?.fold<int>(0, (sum, i) => sum + i.sizeBytes) ?? 0;

  /// Shown unless the page is gone: every caller comes back from a write.
  void _say(String text) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// [restored] for a restore; the reason for a failure.
  void _sayOutcome(
    TrashRestoreOutcome outcome,
    TrashItem item, {
    required String restored,
  }) {
    switch (outcome) {
      case TrashRestored():
        _say(restored);
      case TrashRestoreFailed(:final reason):
        _say('"${item.title}" was not restored: $reason');
    }
  }

  Future<void> _restore(TrashItem item) async {
    final outcome = await widget.repository.restoreFromTrash(item.id);
    if (!mounted) {
      return;
    }
    switch (outcome) {
      case TrashRestoreOutcome():
        _sayOutcome(outcome, item, restored: 'Restored "${item.title}"');
        await _load();
      case TrashConflict():
        await _resolveConflict(outcome);
    }
  }

  Future<void> _resolveConflict(TrashConflict conflict) async {
    final item = conflict.item;
    final choice = await showDialog<_ConflictChoice>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('"${item.title}" already exists'),
        content: Text(
          'A ${_kindName(item.kind)} with the same identity is in your data '
          '(${InForce.on(conflict.live, AppDateUtils.today).title}). What should happen?',
        ),
        actions: [
          for (final choice in _ConflictChoice.values)
            TextButton(
              onPressed: () => Navigator.pop(context, choice),
              child: Text(choice.label),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(AppStrings.cancel),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) {
      return;
    }
    switch (choice) {
      case _ConflictChoice.replace:
        _sayOutcome(
          await widget.repository.restoreReplacing(item.id),
          item,
          restored: 'Restored "${item.title}"; the other copy is in the Trash',
        );
      case _ConflictChoice.keep:
        return;
      case _ConflictChoice.keepBoth:
        _sayOutcome(
          await widget.repository.restoreAsCopy(item.id),
          item,
          restored:
              'Restored "${item.title}" as a separate ${_kindName(item.kind)}',
        );
      case _ConflictChoice.merge:
        final set = await widget.repository.planMergeFromTrash(item);
        if (!mounted) {
          return;
        }
        final applied = await ChangeFlow.applyChangeSet(
          context,
          widget.repository,
          set,
          entityType: _kindName(item.kind),
          review: ReviewPolicy.always,
          applied: 'Merged "${item.title}" from the Trash',
        );
        if (applied && !await widget.repository.removeFromTrash(item.id)) {
          _say('Merged "${item.title}", but its copy stays in the Trash.');
        }
    }
    if (mounted) {
      await _load();
    }
  }

  Future<void> _delete(TrashItem item) async {
    final confirmed = await showConfirmation(
      context,
      title: 'Delete from Trash',
      message:
          'Delete "${item.title}" from the Trash for good? This cannot be undone.',
    );
    if (!confirmed || !mounted) {
      return;
    }
    if (!await widget.repository.removeFromTrash(item.id) && mounted) {
      EditorMessages.showDeleteError(context, _kindName(item.kind));
    }
    await _load();
  }

  Future<void> _empty() async {
    final confirmed = await showConfirmation(
      context,
      title: 'Empty Trash',
      message:
          'Delete everything in the Trash for good? This cannot be undone.',
      confirmLabel: AppStrings.empty,
    );
    if (!confirmed || !mounted) {
      return;
    }
    if (!await widget.repository.emptyTrash() && mounted) {
      _say('Could not empty the Trash.');
    }
    await _load();
  }

  static String _kindName(OccurrenceKind kind) => switch (kind) {
    OccurrenceKind.task => 'task',
    OccurrenceKind.event => 'event',
  };

  static String _formatBytes(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      backgroundColor: AppColors.backgroundPrimary,
      appBar: AppBar(
        title: const Text(AppStrings.trash),
        backgroundColor: AppColors.backgroundPrimary,
        actions: [
          TextButton(
            onPressed: items == null || items.isEmpty ? null : _empty,
            child: const Text(AppStrings.empty),
          ),
        ],
      ),
      body: _loadError != null
          ? LoadFailure(what: 'the Trash', onRetry: _load)
          : items == null
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty
          ? const Center(
              child: Text(
                'The Trash is empty',
                style: TextStyle(color: AppColors.textSecondary),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(UIConstants.spacingL),
              children: [
                Text(
                  '${AppStrings.plural(items.length, 'item')} · '
                  '${_formatBytes(_totalBytes)} in total',
                  style: const TextStyle(
                    fontSize: UIConstants.fontSizeCompact,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: UIConstants.spacingS),
                for (final item in items)
                  Card(
                    margin: const EdgeInsets.only(bottom: UIConstants.spacingS),
                    color: AppColors.cardBackground,
                    child: ListTile(
                      leading: Icon(
                        item.kind == OccurrenceKind.task
                            ? Icons.check_box_outlined
                            : Icons.event_outlined,
                      ),
                      title: Text(item.title),
                      subtitle: Text(
                        '${_kindName(item.kind)} · deleted '
                        '${AppDateUtils.formatShortDate(item.deletedAt)} · '
                        '${_formatBytes(item.sizeBytes)}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: () => _restore(item),
                            child: const Text('Restore'),
                          ),
                          IconButton(
                            tooltip: AppStrings.delete,
                            icon: const Icon(Icons.delete_forever_outlined),
                            color: AppColors.destructive,
                            onPressed: () => _delete(item),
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

enum _ConflictChoice {
  replace('Replace it with this'),
  keep('Keep it, leave this in the Trash'),
  keepBoth(AppStrings.keepBoth),
  merge('Merge');

  const _ConflictChoice(this.label);

  final String label;
}
