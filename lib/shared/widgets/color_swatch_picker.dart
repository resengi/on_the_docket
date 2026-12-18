import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';

/// A grid of colored circles for choosing a label color.
///
/// Always uses [AppColors.labelColorOptions] as the palette.
class ColorSwatchPicker extends StatelessWidget {
  const ColorSwatchPicker({
    required this.selectedColorValue,
    required this.onChanged,
    this.swatchSize = UIConstants.swatchSizePicker,
    super.key,
  });

  final int selectedColorValue;
  final ValueChanged<int> onChanged;
  final double swatchSize;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: UIConstants.swatchGap,
      runSpacing: UIConstants.spacingXS,
      children: AppColors.labelColorOptions.map((color) {
        final isSelected = color.toARGB32() == selectedColorValue;
        return GestureDetector(
          onTap: () => onChanged(color.toARGB32()),
          child: Container(
            width: swatchSize,
            height: swatchSize,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: isSelected
                  ? Border.all(
                      color: AppColors.textPrimary,
                      width: UIConstants.swatchSelectedBorder,
                    )
                  : null,
            ),
          ),
        );
      }).toList(),
    );
  }
}
