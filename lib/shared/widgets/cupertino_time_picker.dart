import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';

/// Shows a Cupertino-style scrolling time picker in a modal bottom sheet.
///
/// Returns the selected [TimeOfDay], or null if dismissed without confirming.
/// Used across the app in place of the Material clock-face picker.
Future<TimeOfDay?> showCupertinoTimePicker(
  BuildContext context, {
  required TimeOfDay initialTime,
}) async {
  TimeOfDay selected = initialTime;

  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: AppColors.cardBackground,
    builder: (ctx) => SafeArea(
      child: SizedBox(
        height: UIConstants.timePickerHeight,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: UIConstants.spacingL,
                vertical: UIConstants.spacingS,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text(AppStrings.cancel),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text(
                      AppStrings.done,
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: UIConstants.dividerHeightTight),
            Expanded(
              child: CupertinoDatePicker(
                mode: CupertinoDatePickerMode.time,
                initialDateTime: DateTime(
                  2000,
                  1,
                  1,
                  initialTime.hour,
                  initialTime.minute,
                ),
                use24hFormat: false,
                onDateTimeChanged: (dt) {
                  selected = TimeOfDay(hour: dt.hour, minute: dt.minute);
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );

  if (confirmed == true) {
    return selected;
  }
  return null;
}
