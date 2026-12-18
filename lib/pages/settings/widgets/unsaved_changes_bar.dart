import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/constants/ui_constants.dart';

class UnsavedChangesBar extends StatelessWidget {
  const UnsavedChangesBar({
    required this.visible,
    required this.onSave,
    required this.onCancel,
    super.key,
  });

  final bool visible;
  final VoidCallback onSave;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: AnimationConstants.revealDuration,
      height: visible ? UIConstants.unsavedBarHeight : 0,
      child: visible
          ? Container(
              padding: const EdgeInsets.symmetric(
                horizontal: UIConstants.spacingL,
              ),
              decoration: BoxDecoration(
                color: AppColors.accentPrimary.withValues(
                  alpha: UIConstants.opacityWash,
                ),
                border: Border(
                  top: BorderSide(
                    color: AppColors.accentPrimary.withValues(
                      alpha: UIConstants.opacitySoft,
                    ),
                  ),
                ),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Unsaved changes',
                      style: TextStyle(
                        fontSize: UIConstants.fontSizeBody,
                        color: AppColors.accentPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: onCancel,
                    child: const Text(AppStrings.cancel),
                  ),
                  const SizedBox(width: UIConstants.spacingS),
                  FilledButton(
                    onPressed: onSave,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.accentPrimary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: UIConstants.spacingL,
                        vertical: UIConstants.spacingS,
                      ),
                    ),
                    child: const Text(
                      AppStrings.save,
                      style: TextStyle(color: AppColors.onAccent),
                    ),
                  ),
                ],
              ),
            )
          : const SizedBox.shrink(),
    );
  }
}
