import 'package:material_ui/material_ui.dart';

import '../../app_root.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_typography.dart';
import '../../core/constants/ui_constants.dart';

/// Progress while the planner's database opens or changes.
class BusyPage extends StatelessWidget {
  const BusyPage(this.reason, {super.key});

  final BusyReason reason;

  @override
  Widget build(BuildContext context) => _StatusLayout(
    children: [
      const CircularProgressIndicator(),
      const SizedBox(height: UIConstants.spacingL),
      Text(switch (reason) {
        BusyReason.opening => 'Opening your planner…',
        BusyReason.replacingKey => 'Creating your new recovery key…',
      }, textAlign: TextAlign.center),
    ],
  );
}

/// Why the app cannot start, with a way to try again where that may work.
class StartupFailedPage extends StatefulWidget {
  const StartupFailedPage(this.failure, {required this.retry, super.key});

  final StartupFailure failure;

  /// Starts the app again.
  final Future<void> Function() retry;

  @override
  State<StartupFailedPage> createState() => _StartupFailedPageState();
}

class _StartupFailedPageState extends State<StartupFailedPage> {
  bool _retrying = false;

  Future<void> _retry() async {
    setState(() => _retrying = true);
    try {
      await widget.retry();
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) => _StatusLayout(
    children: [
      const Icon(
        Icons.error_outline,
        size: UIConstants.iconSizeEmptyState,
        color: AppColors.error,
      ),
      const SizedBox(height: UIConstants.spacingL),
      Text(
        switch (widget.failure) {
          StartupFailure.encryptionUnavailable => 'On the Docket can’t start',
          StartupFailure.cannotOpen => 'Your planner couldn’t be opened',
        },
        style: AppTypography.of(context).displayMedium,
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: UIConstants.spacingM),
      Text(switch (widget.failure) {
        StartupFailure.encryptionUnavailable =>
          'Its encryption is missing from this installation, so it won’t '
              'open or save any data. Your data is untouched. An update to '
              'On the Docket should fix this; don’t delete the app, which '
              'would delete your data with it.',
        StartupFailure.cannotOpen =>
          'This can happen while the phone is locked or very low on '
              'storage. Try again in a moment.',
      }, textAlign: TextAlign.center),
      if (widget.failure == StartupFailure.cannotOpen) ...[
        const SizedBox(height: UIConstants.spacingXL),
        FilledButton(
          onPressed: _retrying ? null : _retry,
          child: const Text('Try again'),
        ),
      ],
    ],
  );
}

class _StatusLayout extends StatelessWidget {
  const _StatusLayout({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.backgroundPrimary,
    body: SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(UIConstants.spacingXL),
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    ),
  );
}
