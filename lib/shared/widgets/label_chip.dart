import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/scaled_layout.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/task_label.dart';

/// A label's colour as the UI draws it.
extension TaskLabelColor on TaskLabel {
  Color get color => Color(colorValue);
}

class LabelChip extends StatelessWidget {
  const LabelChip({
    required this.name,
    required this.color,
    this.onTap,
    this.isSelected = false,
    super.key,
  });

  final String name;
  final Color color;
  final VoidCallback? onTap;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: ScaledLayout.of(context).chipHeight,
        padding: const EdgeInsets.symmetric(horizontal: UIConstants.spacingSM),
        decoration: BoxDecoration(
          color: isSelected
              ? color.withValues(alpha: UIConstants.opacityChipFill)
              : color.withValues(alpha: UIConstants.opacityLight),
          borderRadius: BorderRadius.circular(UIConstants.chipBorderRadius),
          border: isSelected
              ? Border.all(color: color, width: UIConstants.strokeSelected)
              : null,
        ),
        child: Center(
          child: Text(
            name,
            style: TextStyle(
              fontSize: UIConstants.fontSizeSmall,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              color: color.computeLuminance() > 0.5
                  ? AppColors.inkOnLight
                  : color,
            ),
          ),
        ),
      ),
    );
  }
}

/// A small dot in a label's colour, beside an Agenda row.
class LabelDot extends StatelessWidget {
  const LabelDot({required this.color, super.key});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: UIConstants.eventDotSize,
      height: UIConstants.eventDotSize,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}
