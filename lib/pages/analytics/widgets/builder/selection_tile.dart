import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/ui_constants.dart';

/// Selection card the analytics builder's choice steps (source, measure,
/// group by, display, date range) share.
///
/// Renders an icon, a label, an optional subtitle, and a check mark
/// when [selected] is true. Tapping the card invokes [onTap].
class SelectionTile extends StatelessWidget {
  const SelectionTile({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.subtitle,
    super.key,
  });

  final String label;
  final String? subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: UIConstants.spacingXS),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
        child: Container(
          padding: const EdgeInsets.all(UIConstants.spacingM),
          decoration: BoxDecoration(
            border: Border.all(
              color: selected
                  ? AppColors.accentPrimary
                  : AppColors.borderSubtle,
              width: selected
                  ? UIConstants.selectionTileBorderSelected
                  : UIConstants.strokeThin,
            ),
            borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: UIConstants.iconSizeL,
                color: selected
                    ? AppColors.accentPrimary
                    : AppColors.textSecondary,
              ),
              const SizedBox(width: UIConstants.spacingM),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: UIConstants.fontSizeBodyLarge,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        style: const TextStyle(
                          fontSize: UIConstants.fontSizeSmall,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              if (selected)
                const Icon(
                  Icons.check_circle,
                  size: UIConstants.iconSizeAction,
                  color: AppColors.accentPrimary,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
