import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';

/// Shown at the top of an occurrence page when the occurrence is
/// cancelled: it stays visible, struck, and one tap reinstates it.
class CancelledOccurrenceBanner extends StatelessWidget {
  const CancelledOccurrenceBanner({required this.onReinstate, super.key});

  final VoidCallback onReinstate;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: UIConstants.spacingL),
    padding: const EdgeInsets.symmetric(
      horizontal: UIConstants.spacingM,
      vertical: UIConstants.spacingS,
    ),
    decoration: BoxDecoration(
      color: AppColors.overdue.withValues(alpha: UIConstants.opacitySubtle),
      borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
    ),
    child: Row(
      children: [
        const Expanded(
          child: Text(
            'This occurrence is cancelled.',
            style: TextStyle(
              fontSize: UIConstants.fontSizeBody,
              color: AppColors.textPrimary,
            ),
          ),
        ),
        TextButton(
          onPressed: onReinstate,
          child: const Text(AppStrings.reinstate),
        ),
      ],
    ),
  );
}
