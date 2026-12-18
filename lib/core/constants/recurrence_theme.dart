import 'package:recurrence_kit/recurrence_kit.dart';

import '../../shared/utils/date_utils.dart';
import 'app_colors.dart';
import 'ui_constants.dart';

/// Maps Docket's design tokens into a [RecurrencePickerTheme] for the
/// recurrence_kit package's [RecurrencePicker] widget.
RecurrencePickerTheme buildRecurrenceTheme() {
  return const RecurrencePickerTheme(
    textColor: AppColors.textPrimary,
    secondaryTextColor: AppColors.textSecondary,
    accentColor: AppColors.accentPrimary,
    borderColor: AppColors.borderSubtle,
    fontSizeBody: UIConstants.fontSizeBody,
    fontSizeMedium: UIConstants.fontSizeMedium,
    fontSizeCompact: UIConstants.fontSizeCompact,
    fontSizeSmall: UIConstants.fontSizeSmall,
    spacingXS: UIConstants.spacingXS,
    spacingS: UIConstants.spacingS,
    spacingM: UIConstants.spacingM,
    spacingL: UIConstants.spacingL,
    dateFormatter: AppDateUtils.formatFullDate,
  );
}
