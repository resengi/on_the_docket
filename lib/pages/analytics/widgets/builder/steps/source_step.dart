import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/constants/app_colors.dart';
import '../../../../../core/constants/ui_constants.dart';
import '../selection_tile.dart';
import '../widget_builder_state.dart';

/// Step 1: pick a data source.
///
/// Lists every `SourceDef` from the catalog as a [SelectionTile]. The
/// user picks one, which sets `state.sourceId` and resets every
/// downstream choice via `state.resetBelow(1)`.
class SourceStep extends StatelessWidget {
  const SourceStep({
    required this.state,
    required this.sources,
    required this.onChanged,
    super.key,
  });

  final WidgetBuilderState state;
  final List<SourceDef> sources;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Pick a data source. Each source has its own set of fields '
          'you can filter, group, and aggregate by.',
          style: TextStyle(
            fontSize: UIConstants.fontSizeBody,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: UIConstants.spacingL),
        for (final source in sources)
          SelectionTile(
            label: source.displayName,
            subtitle: '${source.fields.length} fields',
            icon: source.sourceId == 'events' ? Icons.event : Icons.task_alt,
            selected: state.sourceId == source.sourceId,
            onTap: () {
              state.resetBelow(1);
              state.sourceId = source.sourceId;
              onChanged();
            },
          ),
      ],
    );
  }
}
