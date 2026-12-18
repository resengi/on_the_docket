import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_typography.dart';
import '../../core/constants/ui_constants.dart';
import '../../shared/services/app_lock.dart';

/// [child], the app, under the cover the app lock puts over it while it is
/// on. The cover hides everything in [child], the snackbars included, and
/// while it shows nothing in [child] takes focus or reaches assistive
/// technologies. Its button asks for Face ID, Touch ID or the passcode, or,
/// once a check found that the device has no passcode, turns the app lock
/// off; the lock asks by itself as the cover first shows in the foreground
/// (see [AppLock]).
class AppLockScreen extends StatelessWidget {
  const AppLockScreen({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final locked = context.select<AppLock, bool>((lock) => lock.locked);
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          excluding: locked,
          child: ExcludeFocus(excluding: locked, child: child),
        ),
        if (locked) const Positioned.fill(child: _LockedCover()),
      ],
    );
  }
}

class _LockedCover extends StatefulWidget {
  const _LockedCover();

  @override
  State<_LockedCover> createState() => _LockedCoverState();
}

class _LockedCoverState extends State<_LockedCover> {
  /// Whether turning the app lock off could not be saved.
  bool _turnOffFailed = false;

  Future<void> _continueWithoutLock() async {
    final turnedOff = await context.read<AppLock>().continueWithoutLock();
    if (mounted) setState(() => _turnOffFailed = !turnedOff);
  }

  @override
  Widget build(BuildContext context) {
    final lock = context.watch<AppLock>();
    final typography = AppTypography.of(context);
    return Material(
      color: AppColors.backgroundPrimary,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(UIConstants.spacingXL),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.lock_outline,
                  size: UIConstants.iconSizeEmptyState,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(height: UIConstants.spacingL),
                Text(
                  'On the Docket is locked',
                  style: typography.displayMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: UIConstants.spacingXL),
                if (lock.passcodeRemoved) ...[
                  const Text(
                    'This phone has no passcode any more, so the app lock '
                    'can’t check that it’s you. Set a passcode to use the '
                    'app lock again.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: UIConstants.spacingL),
                  FilledButton(
                    onPressed: _continueWithoutLock,
                    child: const Text('Turn off the app lock and continue'),
                  ),
                  if (_turnOffFailed) ...[
                    const SizedBox(height: UIConstants.spacingM),
                    const Text(
                      'The app lock couldn’t be turned off. Try again.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.error),
                    ),
                  ],
                ] else
                  FilledButton.icon(
                    onPressed: lock.unlock,
                    icon: const Icon(Icons.lock_open),
                    label: const Text('Unlock'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
