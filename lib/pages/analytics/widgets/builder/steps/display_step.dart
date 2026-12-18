import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/constants/app_colors.dart';
import '../../../../../core/constants/ui_constants.dart';
import '../builder_compatibility.dart';
import '../selection_tile.dart';
import '../widget_builder_state.dart';

/// Step 5: choose a display type compatible with the inferred result shape.
///
/// The options come from the shape `InferResultShape.ofQuery` infers for the
/// query so far, so a display never mismatches what the executor produces;
/// the core validator still checks the whole payload before the save.
///
/// The options for each shape are `BuilderCompatibility.displaysFor`'s.
///
/// The result shape is shown to the user via [_ShapeBanner] at the top
/// of the step so they understand why some chart types are absent.
class DisplayStep extends StatelessWidget {
  const DisplayStep({required this.state, required this.onChanged, super.key});

  final WidgetBuilderState state;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final shape = InferResultShape.ofQuery(state.buildQuerySpec());
    final options = BuilderCompatibility.displaysFor(
      shape,
      streak: state.isStreak,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ShapeBanner(shape: shape),
        const SizedBox(height: UIConstants.spacingL),
        for (final option in options)
          SelectionTile(
            label: option.label,
            subtitle: option.subtitle,
            icon: option.icon,
            selected: state.displayType == option.id,
            onTap: () {
              state.displayType = option.id;
              onChanged();
            },
          ),
      ],
    );
  }
}

class _ShapeBanner extends StatelessWidget {
  const _ShapeBanner({required this.shape});
  final ResultShape shape;

  @override
  Widget build(BuildContext context) {
    final label = switch (shape) {
      ResultShape.scalar => 'Inferred result: a single number.',
      ResultShape.series => 'Inferred result: a series of buckets.',
      ResultShape.table => 'Inferred result: a table of rows.',
      ResultShape.pairedSeries => 'Inferred result: two aligned series.',
      ResultShape.multiSeries =>
        'Inferred result: multiple series sharing one axis.',
      ResultShape.multiMeasureSeries =>
        'Inferred result: multiple measures sharing one axis.',
    };
    return Container(
      padding: const EdgeInsets.all(UIConstants.spacingM),
      decoration: BoxDecoration(
        color: AppColors.borderSubtle.withValues(
          alpha: UIConstants.opacitySoft,
        ),
        borderRadius: BorderRadius.circular(UIConstants.radiusTile),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: UIConstants.fontSizeCompact,
          color: AppColors.textSecondary,
        ),
      ),
    );
  }
}
