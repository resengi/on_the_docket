import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/scaled_layout.dart';
import '../../core/constants/ui_constants.dart';
import 'small_action_button.dart';

/// Two-button trailing action cluster for pending tasks and subtasks: skip
/// (dash) and the trash can (red), which cancels a task's occurrence and
/// deletes a checklist item for the day. Completing is not offered here — each
/// row's tappable `HandDrawnStatusSquare` handles it.
///
/// A gap of half a button's width plus [spacing] separates the two buttons
/// to reduce accidental taps on the destructive action.
class SkipTrashButtons extends StatelessWidget {
  const SkipTrashButtons({
    required this.onSkip,
    required this.onTrash,
    this.size = UIConstants.iconSizeXL,
    this.spacing = UIConstants.spacingXXS,
    super.key,
  });

  final VoidCallback onSkip;

  /// The trash can's action: a task's Cancel, a checklist item's delete.
  final VoidCallback onTrash;

  /// Diameter of each action button.
  final double size;

  /// Extra space added to the half-button gap between the buttons.
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final factor = ScaledLayout.of(context).factor;
    final scaledHalf = (size * factor) / 2;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: scaledHalf),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SmallActionButton(
            icon: Icons.remove,
            color: AppColors.skipped,
            size: size,
            filled: true,
            onTap: onSkip,
          ),
          SizedBox(width: spacing * factor + scaledHalf),
          SmallActionButton(
            icon: Icons.delete_outline,
            color: AppColors.destructive,
            size: size,
            filled: true,
            onTap: onTrash,
          ),
        ],
      ),
    );
  }
}
