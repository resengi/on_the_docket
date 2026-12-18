import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/ui_constants.dart';

class SettingsTile extends StatelessWidget {
  const SettingsTile({
    required this.label,
    required this.trailing,
    this.subtitle,
    this.onTap,
    super.key,
  });

  final String label;
  final String? subtitle;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: UIConstants.spacingSM),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: UIConstants.fontSizeBodyLarge,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: UIConstants.spacingXXS),
                    Text(
                      subtitle!,
                      style: const TextStyle(
                        fontSize: UIConstants.fontSizeSmall,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }
}
