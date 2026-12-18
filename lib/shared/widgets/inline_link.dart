import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';

/// A small accent-coloured text action inside a form, such as "Ends on another
/// day…" under a one-day event's rows.
class InlineLink extends StatelessWidget {
  const InlineLink({required this.text, required this.onTap, super.key});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: UIConstants.spacingXS),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: UIConstants.fontSizeSmall,
          color: AppColors.accentPrimary,
        ),
      ),
    ),
  );
}
