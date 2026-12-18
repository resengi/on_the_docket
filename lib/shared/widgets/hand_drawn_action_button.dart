import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';

/// A full-width action in the app's hand-drawn frame: the day popup's
/// "Add Event" and "Add Task", the review's "Use the backup's for
/// everything". An optional icon leads the label; the label wraps and
/// stays centred.
class HandDrawnActionButton extends StatelessWidget {
  const HandDrawnActionButton({
    required this.label,
    required this.onTap,
    this.icon,
    this.color = AppColors.accentPrimary,
    this.textColor,
    this.backgroundColor,
    super.key,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  /// The stroke, and the icon's and text's colour unless [textColor]
  /// says otherwise.
  final Color color;
  final Color? textColor;

  /// The fill; a faint tint of [color] by default.
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final foreground = textColor ?? color;
    return GestureDetector(
      onTap: onTap,
      child: HandDrawnContainer(
        strokeColor: color,
        backgroundColor:
            backgroundColor ??
            color.withValues(alpha: UIConstants.opacityFaint),
        strokeWidth: UIConstants.actionButtonStrokeWidth,
        irregularity: UIConstants.actionButtonIrregularity,
        padding: UIConstants.actionButtonPadding,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: UIConstants.iconSizeM, color: foreground),
              const SizedBox(width: UIConstants.iconTextGap),
            ],
            Flexible(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: UIConstants.fontSizeCompact,
                  fontWeight: FontWeight.w600,
                  color: foreground,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
