import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';

/// A labelled time field for the editors' time rows: tap to pick.
class TimePickerButton extends StatelessWidget {
  const TimePickerButton({
    required this.label,
    required this.time,
    required this.onTap,
    super.key,
  });

  final String label;
  final TimeOfDay time;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
        child: Container(
          padding: const EdgeInsets.symmetric(
            vertical: UIConstants.spacingSM,
            horizontal: UIConstants.spacingM,
          ),
          decoration: BoxDecoration(
            color: AppColors.inputFieldBackground,
            border: Border.all(color: AppColors.borderSubtle),
            borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: UIConstants.fontSizeXS,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: UIConstants.spacingXXS),
              Text(
                time.format(context),
                style: const TextStyle(
                  fontSize: UIConstants.fontSizeBody,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
