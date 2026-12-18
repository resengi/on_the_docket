import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/constants/ui_constants.dart';
import '../../../shared/utils/date_utils.dart';

/// Dialog for selecting a date range to export.
///
/// Returns a [DateTimeRange] on confirmation, or null on cancel.
class RangeExportDialog extends StatefulWidget {
  const RangeExportDialog({super.key});

  @override
  State<RangeExportDialog> createState() => _RangeExportDialogState();
}

class _RangeExportDialogState extends State<RangeExportDialog> {
  late DateTime _start;
  late DateTime _end;

  @override
  void initState() {
    super.initState();
    _start = AppDateUtils.today;
    _end = AppDateUtils.addDays(_start, 7);
  }

  Future<void> _pickStart() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: AppDateUtils.pickerBounds().first,
      lastDate: AppDateUtils.pickerBounds().last,
    );
    if (picked != null) {
      setState(() {
        _start = picked;
        if (_end.isBefore(_start)) _end = _start;
      });
    }
  }

  Future<void> _pickEnd() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _end,
      firstDate: _start,
      lastDate: AppDateUtils.pickerBounds().last,
    );
    if (picked != null) {
      setState(() => _end = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Export Date Range'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _DateRow(label: 'Start', date: _start, onTap: _pickStart),
          const SizedBox(height: UIConstants.spacingM),
          _DateRow(label: 'End', date: _end, onTap: _pickEnd),
          const SizedBox(height: UIConstants.spacingS),
          Text(
            AppStrings.plural(
              AppDateUtils.daysBetween(_start, _end) + 1,
              'day',
            ),
            style: const TextStyle(
              fontSize: UIConstants.fontSizeSmall,
              color: AppColors.textSecondary,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text(AppStrings.cancel),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, DateTimeRange(start: _start, end: _end)),
          child: const Text('Export'),
        ),
      ],
    );
  }
}

class _DateRow extends StatelessWidget {
  const _DateRow({
    required this.label,
    required this.date,
    required this.onTap,
  });

  final String label;
  final DateTime date;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: UIConstants.spacingM,
          vertical: UIConstants.spacingSM,
        ),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.borderSubtle),
          borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
        ),
        child: Row(
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: UIConstants.fontSizeBody),
            ),
            const Spacer(),
            Text(
              AppDateUtils.formatShortDate(date),
              style: const TextStyle(
                fontSize: UIConstants.fontSizeBody,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(width: UIConstants.spacingXS),
            const Icon(
              Icons.calendar_today,
              size: UIConstants.iconSizeM,
              color: AppColors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}
