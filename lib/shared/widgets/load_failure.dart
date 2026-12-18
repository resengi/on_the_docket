import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';

/// A page's failed read, shown where the page is: "Couldn't load `what`"
/// with a Try again that runs the read once more. [say] is the same sentence
/// as a snackbar, for a read made at a tap that has no page of its own.
class LoadFailure extends StatelessWidget {
  const LoadFailure({required this.what, required this.onRetry, super.key});

  /// What failed to load, in the page's words: "tasks", "the calendar".
  final String what;
  final VoidCallback onRetry;

  static String sentence(String what) => "Couldn't load $what";

  static void say(BuildContext context, String what) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(sentence(what))));
  }

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          sentence(what),
          style: const TextStyle(
            fontSize: UIConstants.fontSizeBody,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: UIConstants.spacingM),
        TextButton(onPressed: onRetry, child: const Text('Try again')),
      ],
    ),
  );
}
