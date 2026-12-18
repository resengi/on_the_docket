import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';

/// A read-only row in the inline date field's clothes: a bold label in a
/// fixed box and a value beside it (the Duration row).
class LabelledValue extends StatelessWidget {
  const LabelledValue({required this.label, required this.value, super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(
        width: UIConstants.fieldLabelWidth,
        child: Text(
          label,
          style: const TextStyle(
            fontSize: UIConstants.fontSizeBody,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
      ),
      Expanded(
        child: Text(
          value,
          style: const TextStyle(
            fontSize: UIConstants.fontSizeBody,
            color: AppColors.textPrimary,
          ),
        ),
      ),
    ],
  );
}
