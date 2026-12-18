import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/scaled_layout.dart';
import '../../core/constants/ui_constants.dart';

/// Compact circular action button used for inline skip/delete actions
/// on task rows across the app.
///
/// [size] controls the overall diameter. Defaults to [UIConstants.iconSizeXL].
/// When [filled] is true, the button renders as a solid circle with a white
/// icon instead of the default outlined style.
class SmallActionButton extends StatelessWidget {
  const SmallActionButton({
    required this.icon,
    required this.color,
    required this.onTap,
    this.size = UIConstants.iconSizeXL,
    this.filled = false,
    super.key,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final double size;

  /// When true, renders a solid [color] circle with a white icon.
  /// When false (default), renders an outlined circle with a [color] icon.
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final scaledSize = size * ScaledLayout.of(context).factor;
    final halfSize = scaledSize / 2;
    final iconSize = scaledSize * 0.58; // Keeps icon proportional.

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(halfSize),
      child: Container(
        width: scaledSize,
        height: scaledSize,
        decoration: BoxDecoration(
          color: filled ? color : null,
          border: filled
              ? null
              : Border.all(
                  color: color.withValues(alpha: UIConstants.opacityMedium),
                ),
          borderRadius: BorderRadius.circular(halfSize),
        ),
        child: Icon(
          icon,
          size: iconSize,
          color: filled ? AppColors.onAccent : color,
        ),
      ),
    );
  }
}
