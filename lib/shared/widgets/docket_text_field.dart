import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';
import '../utils/keyboard_utils.dart';

/// Docket's standard text input: a [HandDrawnTextField] with the app's
/// input styling and outside-tap keyboard dismissal pre-applied.
///
/// Mirrors only the [HandDrawnTextField] parameters the app varies per
/// field. For bespoke styling needs, use [HandDrawnTextField] directly.
class DocketTextField extends StatelessWidget {
  /// Creates a text field with Docket's standard input styling.
  const DocketTextField({
    required this.controller,
    required this.seed,
    super.key,
    this.focusNode,
    this.hintText,
    this.onSubmitted,
    this.maxLines = 1,
    this.autofocus = false,
  });

  /// Controls the text being edited.
  final TextEditingController controller;

  /// Optional external focus node; when null the field manages its own.
  final FocusNode? focusNode;

  /// Seed for the deterministic hand-drawn underline wobble. Give each
  /// field a distinct seed so underlines don't repeat the same jitter.
  final int seed;

  /// Placeholder shown while the field is empty.
  final String? hintText;

  /// Called when the user submits the field (e.g. presses done).
  final ValueChanged<String>? onSubmitted;

  /// The maximum number of lines for the text field.
  final int maxLines;

  /// Whether the field focuses itself when first built.
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return HandDrawnTextField(
      controller: controller,
      focusNode: focusNode,
      seed: seed,
      hintText: hintText,
      onSubmitted: onSubmitted,
      onTapOutside: KeyboardUtils.dismissOnTapOutside,
      maxLines: maxLines,
      autofocus: autofocus,
      backgroundColor: AppColors.inputFieldBackground,
      textColor: AppColors.textPrimary,
      hintColor: AppColors.textSecondary,
      dividerColor: AppColors.borderSubtle,
      fontSize: UIConstants.fontSizeBody,
    );
  }
}
