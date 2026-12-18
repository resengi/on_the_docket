import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';
import '../utils/date_utils.dart';

/// Layout style for the label in a [DatePickerField].
enum DatePickerLayout { inline, stacked }

/// A reusable date-display row with a label, formatted date, clear button,
/// and calendar icon button.
///
/// [inline] places the label in a fixed-width box to the left of the date.
/// [stacked] places the label above the date in a column.
class DatePickerField extends StatelessWidget {
  const DatePickerField({
    required this.label,
    required this.date,
    required this.onTap,
    this.placeholder = 'Select date',
    this.onClear,
    this.layout = DatePickerLayout.stacked,
    this.labelWidth = UIConstants.shortLabelWidth,
    super.key,
  });

  final String label;
  final DateTime? date;
  final String placeholder;
  final VoidCallback onTap;
  final VoidCallback? onClear;
  final DatePickerLayout layout;

  /// The inline label box's width, so the dates of a block align.
  final double labelWidth;

  @override
  Widget build(BuildContext context) {
    final dateText = date != null
        ? AppDateUtils.formatFullDate(date!)
        : placeholder;
    final dateColor = date != null
        ? AppColors.textPrimary
        : AppColors.textSecondary;

    const labelStyle = TextStyle(
      fontSize: UIConstants.fontSizeBody,
      fontWeight: FontWeight.w600,
      color: AppColors.textPrimary,
    );

    final compact = layout == DatePickerLayout.inline;

    return Row(
      children: [
        if (compact)
          SizedBox(
            width: labelWidth,
            child: Text(label, style: labelStyle),
          ),
        Expanded(
          child: compact
              ? GestureDetector(
                  onTap: onTap,
                  child: Text(
                    dateText,
                    style: TextStyle(
                      fontSize: UIConstants.fontSizeBody,
                      color: dateColor,
                    ),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: labelStyle),
                    const SizedBox(height: UIConstants.spacingXS),
                    Text(
                      dateText,
                      style: TextStyle(
                        fontSize: UIConstants.fontSizeBody,
                        color: dateColor,
                      ),
                    ),
                  ],
                ),
        ),
        if (onClear != null && date != null)
          IconButton(
            icon: const Icon(Icons.close, size: UIConstants.iconSizeAction),
            onPressed: onClear,
            color: AppColors.textSecondary,
            padding: compact ? EdgeInsets.zero : null,
            constraints: compact
                ? const BoxConstraints(
                    minWidth: UIConstants.iconButtonTapTarget,
                    minHeight: UIConstants.iconButtonTapTarget,
                  )
                : null,
          ),
        IconButton(
          icon: const Icon(
            Icons.calendar_today,
            size: UIConstants.iconSizeAction,
          ),
          onPressed: onTap,
          color: AppColors.accentPrimary,
          padding: compact ? EdgeInsets.zero : null,
          constraints: compact
              ? const BoxConstraints(
                  minWidth: UIConstants.iconButtonTapTarget,
                  minHeight: UIConstants.iconButtonTapTarget,
                )
              : null,
        ),
      ],
    );
  }
}
