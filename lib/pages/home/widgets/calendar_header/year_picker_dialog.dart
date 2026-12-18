import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../shared/utils/date_utils.dart';

class YearPickerDialog extends StatefulWidget {
  const YearPickerDialog({required this.initialYear, super.key});

  final int initialYear;

  @override
  State<YearPickerDialog> createState() => _YearPickerDialogState();
}

class _YearPickerDialogState extends State<YearPickerDialog> {
  late final ScrollController _scrollController;

  @override
  void initState() {
    super.initState();
    final index = widget.initialYear - AppDateUtils.pickerBounds().first.year;
    _scrollController = ScrollController(
      initialScrollOffset: (index * UIConstants.yearPickerItemExtent).clamp(
        0,
        double.infinity,
      ),
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bounds = AppDateUtils.pickerBounds();
    final years = List.generate(
      bounds.last.year - bounds.first.year + 1,
      (i) => bounds.first.year + i,
    );

    return AlertDialog(
      title: const Text('Select Year'),
      content: SizedBox(
        width: UIConstants.yearPickerWidth,
        height: UIConstants.yearPickerHeight,
        child: ListView.builder(
          controller: _scrollController,
          itemCount: years.length,
          itemExtent: UIConstants.yearPickerItemExtent,
          itemBuilder: (context, index) {
            final year = years[index];
            final isSelected = year == widget.initialYear;

            return InkWell(
              onTap: () => Navigator.of(context).pop(year),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isSelected
                      ? AppColors.accentPrimary.withValues(
                          alpha: UIConstants.opacityTint,
                        )
                      : null,
                  borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
                ),
                child: Text(
                  year.toString(),
                  style: TextStyle(
                    fontSize: UIConstants.fontSizeTitle,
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
