import 'package:material_ui/material_ui.dart';

import '../../core/constants/scaled_layout.dart';
import '../../core/constants/ui_constants.dart';

/// Small inline button used for undo / switch-status options on task rows.
///
/// Renders an icon + label in a tappable row. Used on the occurrence page
/// and in the occurrence checklist.
class InlineOptionButton extends StatelessWidget {
  const InlineOptionButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
    super.key,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final factor = ScaledLayout.of(context).factor;
    return GestureDetector(
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: UIConstants.iconSizeS * factor, color: color),
          const SizedBox(width: UIConstants.spacingXS),
          Text(
            label,
            style: TextStyle(
              fontSize: UIConstants.fontSizeSmall,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
