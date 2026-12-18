import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../shared/utils/date_utils.dart';

class MonthPickerDialog extends StatelessWidget {
  const MonthPickerDialog({required this.initialDate, super.key});

  final DateTime initialDate;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Select Month'),
      content: SizedBox(
        width: UIConstants.monthPickerWidth,
        child: GridView.builder(
          shrinkWrap: true,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            childAspectRatio: UIConstants.monthPickerCellAspect,
            crossAxisSpacing: UIConstants.spacingS,
            mainAxisSpacing: UIConstants.spacingS,
          ),
          itemCount: 12,
          itemBuilder: (context, index) {
            final isSelected = index + 1 == initialDate.month;
            return InkWell(
              onTap: () {
                Navigator.of(
                  context,
                ).pop(DateTime(initialDate.year, index + 1));
              },
              borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
              child: Container(
                decoration: BoxDecoration(
                  color: isSelected
                      ? AppColors.accentPrimary.withValues(
                          alpha: UIConstants.opacityTint,
                        )
                      : null,
                  borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
                  border: isSelected
                      ? Border.all(
                          color: AppColors.accentPrimary,
                          width: UIConstants.strokeSelected,
                        )
                      : null,
                ),
                alignment: Alignment.center,
                child: Text(
                  AppDateUtils.months[index].substring(0, 3),
                  style: TextStyle(
                    fontWeight: isSelected
                        ? FontWeight.w600
                        : FontWeight.normal,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
