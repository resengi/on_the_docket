import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';

/// A short note to heed beside the content it is about: an icon in the
/// warning colour, then the text.
class Notice extends StatelessWidget {
  const Notice({required this.icon, required this.text, super.key});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: UIConstants.iconSizeM, color: AppColors.warning),
      const SizedBox(width: UIConstants.spacingS),
      Expanded(
        child: Text(
          text,
          style: const TextStyle(
            fontSize: UIConstants.fontSizeSmall,
            color: AppColors.textPrimary,
          ),
        ),
      ),
    ],
  );
}
