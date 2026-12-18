import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/pause_window.dart';
import '../utils/date_utils.dart';
import '../utils/dialog_utils.dart';
import 'date_picker_field.dart';
import 'swipe_reveal_actions.dart';

/// Editor section for a recurring definition's paused ranges.
///
/// Fully controlled: the parent owns the draft [ranges] list and receives
/// every mutation through [onChanged]. The section renders three parts:
///
/// - A "Paused" switch whose value means "is any range covering today".
///   Turning it on appends an open-ended range starting today; turning it
///   off applies [PauseWindow.resumedAt] for today, which trims every
///   covering range to end yesterday and drops one the trim empties —
///   ranges scheduled for later days are untouched.
/// - A list of the closed ranges, chronological by start, each row showing
///   its days, a Past/Active/Upcoming tag, and how many occurrences the
///   schedule places inside it. Rows swipe to reveal delete (with
///   confirmation) and open the range popup on tap for editing.
///   Open-ended ranges are not listed; they become a listed range when
///   the switch closes them.
/// - An "Add pause range" action opening the same popup empty.
///
/// The popup requires both dates and a span of at least two days — a
/// single-day pause is what cancelling an occurrence is for. The toggle can
/// still produce a one-day range (pause today, resume tomorrow), which
/// lists normally and can be extended or deleted but not re-saved as-is.
///
/// [countOccurrencesInRange] supplies the per-range occurrence count for
/// an inclusive day span, judged against the caller's schedule oracle;
/// [scheduleSignature] identifies that oracle, so counts recompute when
/// it changes. Counts run in a deferred post-frame pass (one setState),
/// cached per range by signature and dates — opening the section renders
/// immediately, and the pass itself scales with the number of uncounted
/// ranges rather than blocking first paint.
class PauseRangesEditor extends StatefulWidget {
  const PauseRangesEditor({
    required this.ranges,
    required this.onChanged,
    required this.countOccurrencesInRange,
    required this.scheduleSignature,
    super.key,
  });

  final List<PauseWindow> ranges;
  final ValueChanged<List<PauseWindow>> onChanged;

  /// Occurrence count for the inclusive day span [start]..[end], judged
  /// against the definition's schedule alone (pause not consulted).
  final int Function(DateTime start, DateTime end) countOccurrencesInRange;

  /// Identity of the schedule the counts are judged against; a change
  /// invalidates every cached count.
  final String scheduleSignature;

  @override
  State<PauseRangesEditor> createState() => _PauseRangesEditorState();
}

class _PauseRangesEditorState extends State<PauseRangesEditor> {
  /// Occurrence counts keyed by [_countKey]. Entries are only ever added,
  /// so an edited range (which has a fresh key) is computed on demand and
  /// unchanged ranges never recompute.
  final Map<String, int> _counts = {};

  @override
  void initState() {
    super.initState();
    _scheduleMissingCounts();
  }

  @override
  void didUpdateWidget(PauseRangesEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleMissingCounts();
  }

  String _countKey(PauseWindow window) =>
      '${widget.scheduleSignature}|${window.start.toIso8601String()}|'
      '${window.end!.toIso8601String()}';

  /// Computes counts for closed ranges not yet in the cache, off the
  /// build's critical path, in one pass with a single setState.
  void _scheduleMissingCounts() {
    final missing = _closedRanges
        .where((w) => !_counts.containsKey(_countKey(w)))
        .toList();
    if (missing.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        for (final window in missing) {
          _counts[_countKey(window)] = widget.countOccurrencesInRange(
            window.start,
            window.end!,
          );
        }
      });
    });
  }

  List<PauseWindow> get _closedRanges {
    final closed = widget.ranges.where((w) => !w.isOpenEnded).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    return closed;
  }

  List<PauseWindow> get _coveringToday =>
      widget.ranges.where((w) => w.containsDate(AppDateUtils.today)).toList();

  // ── Mutations ────────────────────────────────────────────────────────────

  void _toggle(bool value) {
    if (value) {
      widget.onChanged([
        ...widget.ranges,
        PauseWindow(start: AppDateUtils.today),
      ]);
    } else {
      widget.onChanged(
        PauseWindow.resumedAt(widget.ranges, AppDateUtils.today),
      );
    }
  }

  Future<void> _deleteRange(PauseWindow window) async {
    final confirmed = await showConfirmation(
      context,
      title: 'Delete Pause Range',
      message:
          'Remove this pause (${AppDateUtils.describeInterval(window.start, window.end)})? '
          'Its occurrences become visible again.',
      destructive: false,
    );
    if (!confirmed || !mounted) return;
    final updated = List<PauseWindow>.from(widget.ranges)..remove(window);
    widget.onChanged(updated);
  }

  Future<void> _openRangePopup({PauseWindow? existing}) async {
    final result = await showDialog<PauseWindow>(
      context: context,
      builder: (context) => _PauseRangeDialog(existing: existing),
    );
    if (result == null || !mounted) return;
    final updated = List<PauseWindow>.from(widget.ranges);
    if (existing != null) updated.remove(existing);
    widget.onChanged(updated..add(result));
  }

  String? _switchSubtitle() {
    final covering = _coveringToday;
    if (covering.isEmpty) return null;
    final from = covering
        .map((w) => w.start)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final parts = ['Paused from ${AppDateUtils.formatShortDate(from)}'];
    if (covering.every((w) => !w.isOpenEnded)) {
      final until = covering
          .map((w) => w.end!)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      parts.add('Paused until ${AppDateUtils.formatShortDate(until)}');
    }
    return parts.join(' · ');
  }

  _RangeTag _tagFor(PauseWindow window) {
    if (window.containsDate(AppDateUtils.today)) return _RangeTag.active;
    if (window.end!.isBefore(AppDateUtils.today)) return _RangeTag.past;
    return _RangeTag.upcoming;
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final subtitle = _switchSubtitle();
    final closed = _closedRanges;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          title: const Text(AppStrings.paused),
          subtitle: subtitle != null ? Text(subtitle) : null,
          value: _coveringToday.isNotEmpty,
          onChanged: _toggle,
          contentPadding: EdgeInsets.zero,
        ),
        if (closed.isNotEmpty)
          SwipeAutoCloseScope(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final window in closed) _buildRow(window)],
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => _openRangePopup(),
            icon: const Icon(Icons.add, size: UIConstants.iconSizeS),
            label: const Text('Add pause range'),
          ),
        ),
      ],
    );
  }

  Widget _buildRow(PauseWindow window) {
    final tag = _tagFor(window);
    final count = _counts[_countKey(window)];

    return SwipeRevealActions(
      trailing: IconButton(
        onPressed: () => _deleteRange(window),
        icon: const Icon(Icons.delete_outline),
        color: AppColors.textSecondary,
        iconSize: UIConstants.iconSizeM,
      ),
      child: InkWell(
        onTap: () => _openRangePopup(existing: window),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: UIConstants.spacingS,
            horizontal: UIConstants.spacingXS,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  count == null
                      ? AppDateUtils.describeInterval(window.start, window.end)!
                      : '${AppDateUtils.describeInterval(window.start, window.end)} ($count)',
                  style: const TextStyle(
                    fontSize: UIConstants.fontSizeBody,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Text(
                tag.label,
                style: TextStyle(
                  fontSize: UIConstants.fontSizeCompact,
                  color: tag.color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _RangeTag {
  past('Past', AppColors.textSecondary),
  active('Active', AppColors.skipped),
  upcoming('Upcoming', AppColors.textPrimary);

  const _RangeTag(this.label, this.color);
  final String label;
  final Color color;
}

/// Popup for creating or editing a pause range. Both dates are required and the
/// span floor is two days — the picker bounds enforce it, and the hint points
/// single-day pausing at cancelling the occurrence instead. Returns the range
/// on save, null on cancel.
class _PauseRangeDialog extends StatefulWidget {
  const _PauseRangeDialog({this.existing});

  final PauseWindow? existing;

  @override
  State<_PauseRangeDialog> createState() => _PauseRangeDialogState();
}

class _PauseRangeDialogState extends State<_PauseRangeDialog> {
  DateTime? _from;
  DateTime? _until;

  @override
  void initState() {
    super.initState();
    _from = widget.existing?.start;
    _until = widget.existing?.end;
  }

  bool get _valid => _from != null && _until != null && _until!.isAfter(_from!);

  Future<void> _pickFrom() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _from ?? AppDateUtils.addDays(AppDateUtils.today, 1),
      firstDate: AppDateUtils.pickerBounds().first,
      lastDate: AppDateUtils.pickerBounds().last,
    );
    if (picked == null) return;
    setState(() {
      _from = AppDateUtils.normalizeDate(picked);
      // Keep the two-day floor: an until on or before from is stale.
      if (_until != null && !_until!.isAfter(_from!)) _until = null;
    });
  }

  Future<void> _pickUntil() async {
    final from = _from;
    final floor = from != null
        ? AppDateUtils.addDays(from, 1)
        : AppDateUtils.addDays(AppDateUtils.today, 1);
    final initial = _until ?? floor;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(floor) ? floor : initial,
      firstDate: floor,
      lastDate: AppDateUtils.pickerBounds().last,
    );
    if (picked == null) return;
    setState(() => _until = AppDateUtils.normalizeDate(picked));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.existing == null ? 'Add Pause Range' : 'Edit Pause Range',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DatePickerField(label: 'From', date: _from, onTap: _pickFrom),
          const SizedBox(height: UIConstants.spacingM),
          DatePickerField(label: 'Until', date: _until, onTap: _pickUntil),
          const SizedBox(height: UIConstants.spacingM),
          const Text(
            'Occurrences scheduled on days in this range are paused. To pause a '
            'single day, cancel that occurrence instead.',
            style: TextStyle(
              fontSize: UIConstants.fontSizeCompact,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(AppStrings.cancel),
        ),
        TextButton(
          onPressed: _valid
              ? () => Navigator.of(
                  context,
                ).pop(PauseWindow(start: _from!, end: _until))
              : null,
          child: const Text(AppStrings.save),
        ),
      ],
    );
  }
}
