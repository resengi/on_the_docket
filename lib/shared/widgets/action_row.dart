import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';

/// A bordered row that starts an action: an icon, a label and an optional
/// subtitle, in red for an action that discards something. While [loading],
/// a progress indicator takes the icon's place; without [onTap], the row is
/// disabled and greyed out.
class ActionRow extends StatelessWidget {
  const ActionRow({
    required this.label,
    required this.icon,
    required this.onTap,
    this.subtitle,
    this.loading = false,
    this.danger = false,
    super.key,
  });
  final String label;
  final String? subtitle;
  final IconData icon;
  final VoidCallback? onTap;
  final bool loading;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color = onTap == null
        ? AppColors.textSecondary
        : danger
        ? AppColors.destructive
        : AppColors.textPrimary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: UIConstants.spacingM,
          vertical: UIConstants.spacingML,
        ),
        decoration: BoxDecoration(
          border: Border.all(
            color: danger
                ? AppColors.destructive.withValues(
                    alpha: UIConstants.opacitySoft,
                  )
                : AppColors.borderSubtle,
          ),
          borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
        ),
        child: Row(
          children: [
            if (loading)
              const SizedBox(
                width: UIConstants.settingsIconBox,
                height: UIConstants.settingsIconBox,
                child: CircularProgressIndicator(
                  strokeWidth: UIConstants.progressStrokeWidth,
                ),
              )
            else
              Icon(icon, size: UIConstants.iconSizeAction, color: color),
            const SizedBox(width: UIConstants.spacingM),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: UIConstants.fontSizeBody,
                      color: color,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: const TextStyle(
                        fontSize: UIConstants.fontSizeXS,
                        color: AppColors.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
