import 'package:material_ui/material_ui.dart';

import '../../core/constants/ui_constants.dart';

/// Compact status chip rendered beside a card title — a tinted pill
/// carrying a short label such as "Paused" or "Archived".
class CardBadge extends StatelessWidget {
  const CardBadge({required this.text, required this.color, super.key});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: UIConstants.badgeInset),
      padding: const EdgeInsets.symmetric(
        horizontal: UIConstants.badgeInset,
        vertical: UIConstants.spacingXXS,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: UIConstants.opacityLight),
        borderRadius: BorderRadius.circular(UIConstants.radiusSmall),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: UIConstants.fontSizeBadge,
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
