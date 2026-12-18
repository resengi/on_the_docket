import 'package:hand_drawn_analytics/hand_drawn_analytics.dart'
    show WidgetQueryRunner;
import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/constants/ui_constants.dart';
import '../analytics_controller.dart';
import 'builder/widget_builder_page.dart';
import 'simple_mode_page.dart';

/// The bottom sheet the dashboard's "Add Widget" button opens: "Quick create"
/// opens [SimpleModePage] and "Advanced builder" opens [WidgetBuilderPage],
/// each full-screen in the sheet's place.
class AddWidgetSheet extends StatelessWidget {
  const AddWidgetSheet({
    required this.controller,
    required this.runner,
    super.key,
  });

  final AnalyticsController controller;
  final WidgetQueryRunner runner;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          UIConstants.spacingXL,
          UIConstants.spacingL,
          UIConstants.spacingXL,
          UIConstants.spacingXXL,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: UIConstants.sheetHandleWidth,
                height: UIConstants.sheetHandleHeight,
                decoration: BoxDecoration(
                  color: AppColors.borderSubtle,
                  borderRadius: BorderRadius.circular(UIConstants.radiusTiny),
                ),
              ),
            ),
            const SizedBox(height: UIConstants.spacingL),
            const Text(
              'New analytics widget',
              style: TextStyle(
                fontSize: UIConstants.fontSizeSheetTitle,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: UIConstants.spacingS),
            const Text(
              'Pick a preset to get started quickly, or use the advanced '
              'builder for full control over data sources, measures, '
              'filters, and chart types.',
              style: TextStyle(
                fontSize: UIConstants.fontSizeCompact,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: UIConstants.spacingXXL),
            // Simple mode — goal-oriented, preset-based.
            FilledButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        SimpleModePage(controller: controller, runner: runner),
                    fullscreenDialog: true,
                  ),
                );
              },
              icon: const Icon(Icons.auto_awesome, size: UIConstants.iconSizeM),
              label: const Text('Quick create'),
            ),
            const SizedBox(height: UIConstants.spacingS),
            // Advanced mode — full query builder.
            OutlinedButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => WidgetBuilderPage(
                      controller: controller,
                      runner: runner,
                    ),
                    fullscreenDialog: true,
                  ),
                );
              },
              icon: const Icon(Icons.tune, size: UIConstants.iconSizeM),
              label: const Text('Advanced builder'),
            ),
            const SizedBox(height: UIConstants.spacingS),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text(AppStrings.cancel),
            ),
          ],
        ),
      ),
    );
  }
}
