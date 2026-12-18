import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/constants/app_colors.dart';
import '../../../../../core/constants/app_strings.dart';
import '../../../../../core/constants/ui_constants.dart';
import '../../../../../shared/utils/keyboard_utils.dart';
import '../widget_builder_state.dart';

/// Step 8: title input + final validation + save.
///
/// Stateful because the `TextEditingController` must persist across
/// rebuilds: allocating a fresh controller inside `build` — combined
/// with `onChanged` mutating the parent state and triggering a
/// rebuild — causes a cursor-jump on every keystroke.
class SaveStep extends StatefulWidget {
  const SaveStep({
    required this.state,
    required this.validationError,
    required this.onChanged,
    super.key,
  });

  final WidgetBuilderState state;
  final AnalyticsError? validationError;
  final VoidCallback onChanged;

  @override
  State<SaveStep> createState() => _SaveStepState();
}

class _SaveStepState extends State<SaveStep> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.state.title);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Give the widget a title and save.',
          style: TextStyle(
            fontSize: UIConstants.fontSizeBody,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: UIConstants.spacingL),
        TextField(
          controller: _controller,
          onTapOutside: KeyboardUtils.dismissOnTapOutside,
          decoration: const InputDecoration(
            labelText: AppStrings.widgetTitle,
            hintText: 'e.g. Tasks completed this week',
          ),
          onChanged: (v) {
            widget.state.title = v;
            widget.onChanged();
          },
        ),
        if (widget.validationError != null) ...[
          const SizedBox(height: UIConstants.spacingL),
          Container(
            padding: const EdgeInsets.all(UIConstants.spacingM),
            decoration: BoxDecoration(
              color: AppColors.overdue.withValues(
                alpha: UIConstants.opacityWash,
              ),
              borderRadius: BorderRadius.circular(UIConstants.radiusTile),
            ),
            child: Text(
              widget.validationError!.humanMessage,
              style: const TextStyle(
                fontSize: UIConstants.fontSizeCompact,
                color: AppColors.overdue,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
