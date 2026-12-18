import 'package:hand_drawn_analytics/hand_drawn_analytics.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/constants/app_strings.dart';
import '../../../analytics_controller.dart';
import '../../../docket_analytics_theme.dart';
import '../widget_builder_state.dart';

/// Step 7: live preview of the widget being built.
///
/// Builds a transient `AnalyticsWidgetSpec` from the in-progress
/// builder state and renders it through the same `HandDrawnAnalyticsCard`
/// the dashboard uses — same query runner, page range, palette and card
/// chrome — so it shows the data and chart the saved widget will show.
///
/// `HandDrawnAnalyticsCard` already handles loading/error states,
/// dropping a stale load's response, and reruns its query in
/// `didUpdateWidget` whenever the spec's data-defining fields differ —
/// so a fresh spec on each rebuild is sufficient; no key trick
/// required.
class PreviewStep extends StatelessWidget {
  const PreviewStep({
    required this.state,
    required this.runner,
    required this.controller,
    super.key,
  });

  final WidgetBuilderState state;
  final WidgetQueryRunner runner;
  final AnalyticsController controller;

  @override
  Widget build(BuildContext context) {
    if (!state.canPreview) {
      return const Text(AppStrings.noPreviewAvailable);
    }
    final spec = state.toPreviewSpec();
    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      children: [
        HandDrawnAnalyticsCard(
          spec: spec,
          runner: runner,
          palette: docketAnalyticsPalette,
          colorResolver: docketSemanticColorResolver,
          tableTemplate: docketAnalyticsTableTemplate,
          pageRange: controller.resolvedDateRange,
          earliestDataDate: controller.earliestDataDate,
          reloadTrigger: controller.lastChange,
        ),
      ],
    );
  }
}
