import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/app_typography.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/user_settings.dart';
import '../../data/repositories/docket_repository.dart';
import '../../data/security/old_planners.dart';
import '../../data/security/recovery_key_controller.dart';
import '../../providers/settings_provider.dart';
import '../../shared/services/device_owner_check.dart';
import '../../shared/utils/dialog_utils.dart';
import '../../shared/utils/editor_messages.dart';
import '../security/recovery_key_page.dart';
import 'old_planners_page.dart';
import 'widgets/settings_tile.dart';

/// Settings → Privacy & Security: the recovery key, with the old planners
/// when there are any or they can't be checked, the app lock and the
/// app-switcher cover. Changes here apply at once.
class PrivacySecurityPage extends StatefulWidget {
  const PrivacySecurityPage({required this.repository, super.key});

  /// The planner, which the old planners' data is brought back into.
  final DocketRepository repository;

  /// Opens the recovery key behind Face ID, Touch ID or the passcode. On a
  /// device without a passcode it opens after a warning that suggests
  /// setting one.
  static Future<void> showRecoveryKey(BuildContext context) async {
    final controller = context.read<RecoveryKeyController>();
    if (!await _confirmOwner(context, 'Show your recovery key')) return;
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RecoveryKeyPage(
          controller: controller,
          purpose: RecoveryKeyPurpose.viewing,
        ),
      ),
    );
  }

  /// Whether the device owner confirmed, or, on a device without a
  /// passcode, the user went ahead after the warning.
  static Future<bool> _confirmOwner(BuildContext context, String reason) async {
    switch (await DeviceOwnerCheck.run(reason)) {
      case OwnerCheckResult.passed:
        return true;
      case OwnerCheckResult.notPassed:
        return false;
      case OwnerCheckResult.noPasscode:
        if (!context.mounted) return false;
        return showConfirmation(
          context,
          title: 'This phone has no passcode',
          message:
              'Anyone who picks up this phone can open On the Docket and '
              'see your recovery key. Setting a passcode in the phone’s '
              'settings protects it.',
          confirmLabel: 'Continue',
          destructive: false,
        );
    }
  }

  @override
  State<PrivacySecurityPage> createState() => _PrivacySecurityPageState();
}

class _PrivacySecurityPageState extends State<PrivacySecurityPage> {
  bool _checking = false;

  /// The old planners on this phone, which the Old Planners row counts.
  late Future<List<OldPlanner>> _oldPlanners;

  @override
  void initState() {
    super.initState();
    _oldPlanners = context.read<OldPlanners>().list();
  }

  Future<void> _openOldPlanners() async {
    final oldPlanners = context.read<OldPlanners>();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OldPlannersPage(
          oldPlanners: oldPlanners,
          repository: widget.repository,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {
      _oldPlanners = oldPlanners.list();
    });
  }

  Future<void> _save(
    UserSettings Function(UserSettings) update,
    String what,
  ) async {
    final saved = await context.read<SettingsProvider>().updateSettings(update);
    if (!saved && mounted) EditorMessages.showSaveError(context, what);
  }

  Future<void> _replaceKey() async {
    final controller = context.read<RecoveryKeyController>();
    if (!await PrivacySecurityPage._confirmOwner(
          context,
          'Create a new recovery key',
        ) ||
        !mounted) {
      return;
    }
    final confirmed = await showConfirmation(
      context,
      title: 'Create a new recovery key?',
      message:
          'Your planner is re-encrypted with a new key, and your current '
          'key stops opening it. Backup files you have already made keep '
          'needing your current key, so keep it as long as you keep those '
          'backups.',
      confirmLabel: 'Create New Key',
      destructive: false,
    );
    if (confirmed) await controller.replace();
  }

  Future<void> _setAppLock(bool enable) async {
    if (!enable) {
      await _save((s) => s.copyWith(appLockEnabled: false), 'app lock');
      return;
    }
    setState(() => _checking = true);
    try {
      switch (await DeviceOwnerCheck.run('Turn on the app lock')) {
        case OwnerCheckResult.passed:
          await _save((s) => s.copyWith(appLockEnabled: true), 'app lock');
        case OwnerCheckResult.notPassed:
          break;
        case OwnerCheckResult.noPasscode:
          if (!mounted) return;
          await showNotice(
            context,
            title: 'Set a passcode first',
            message:
                'The app lock uses this phone’s passcode, with Face ID or '
                'Touch ID. Set a passcode in the phone’s settings, then turn '
                'the app lock on.',
          );
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>().settings;
    final typography = AppTypography.of(context);

    return Scaffold(
      backgroundColor: AppColors.backgroundPrimary,
      appBar: AppBar(title: const Text(AppStrings.privacyAndSecurity)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(UIConstants.spacingL),
          children: [
            const Text(
              'Your planner is always encrypted on this phone and in the '
              'phone’s backups. These settings add protection against someone who '
              'picks up your unlocked phone.',
              style: TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: UIConstants.spacingXL),
            Text('Recovery Key', style: typography.displaySmall),
            const SizedBox(height: UIConstants.spacingS),
            if (!settings.recoveryKeySaved) ...[
              const RecoveryKeyWarning(),
              const SizedBox(height: UIConstants.spacingS),
            ],
            SettingsTile(
              label: 'Show My Recovery Key',
              subtitle: 'Opens your planner on a new phone',
              trailing: const Icon(Icons.chevron_right),
              onTap: () => PrivacySecurityPage.showRecoveryKey(context),
            ),
            SettingsTile(
              label: 'Create a New Recovery Key',
              subtitle: 'If you think someone else has seen yours',
              trailing: const Icon(Icons.chevron_right),
              onTap: _replaceKey,
            ),
            FutureBuilder(
              future: _oldPlanners,
              builder: (context, snapshot) {
                final String subtitle;
                if (snapshot.hasError) {
                  subtitle = 'Couldn’t be checked just now';
                } else if (snapshot.data case final planners?
                    when planners.isNotEmpty) {
                  subtitle =
                      '${AppStrings.plural(planners.length, 'planner')} set '
                      'aside on this phone';
                } else {
                  return const SizedBox.shrink();
                }
                return SettingsTile(
                  label: AppStrings.oldPlanners,
                  subtitle: subtitle,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openOldPlanners,
                );
              },
            ),
            const SizedBox(height: UIConstants.spacingXL),
            Text('App Lock', style: typography.displaySmall),
            const SizedBox(height: UIConstants.spacingS),
            SettingsTile(
              label: 'Lock the App',
              subtitle:
                  'Covers the planner until Face ID, Touch ID or your '
                  'passcode unlocks it. Your planner stays encrypted either '
                  'way.',
              trailing: Switch(
                value: settings.appLockEnabled,
                onChanged: _checking ? null : _setAppLock,
              ),
            ),
            if (settings.appLockEnabled)
              SettingsTile(
                label: 'Lock Again After',
                subtitle: 'Time away from the app',
                trailing: DropdownButton<AppLockGrace>(
                  value: settings.appLockGrace,
                  underline: const SizedBox.shrink(),
                  items: const [
                    DropdownMenuItem(
                      value: AppLockGrace.immediately,
                      child: Text('Immediately'),
                    ),
                    DropdownMenuItem(
                      value: AppLockGrace.oneMinute,
                      child: Text('1 minute'),
                    ),
                    DropdownMenuItem(
                      value: AppLockGrace.fiveMinutes,
                      child: Text('5 minutes'),
                    ),
                  ],
                  onChanged: (grace) {
                    if (grace == null) return;
                    _save((s) => s.copyWith(appLockGrace: grace), 'app lock');
                  },
                ),
              ),
            const SizedBox(height: UIConstants.spacingXL),
            Text('App Switcher', style: typography.displaySmall),
            const SizedBox(height: UIConstants.spacingS),
            SettingsTile(
              label: 'Hide Planner in App Switcher',
              subtitle: settings.appLockEnabled
                  ? 'Always on while the app lock is on'
                  : 'Shows a plain cover instead of your planner',
              trailing: Switch(
                value: settings.coversAppSwitcher,
                onChanged: settings.appLockEnabled
                    ? null
                    : (v) => _save(
                        (s) => s.copyWith(appSwitcherCover: v),
                        'app switcher setting',
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The reminder Settings shows until the user confirms they saved their
/// recovery key. Tapping it opens the key.
class RecoveryKeyWarning extends StatelessWidget {
  const RecoveryKeyWarning({super.key});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.warning.withValues(alpha: UIConstants.opacityLight),
      borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
      child: InkWell(
        borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
        onTap: () => PrivacySecurityPage.showRecoveryKey(context),
        child: const Padding(
          padding: EdgeInsets.all(UIConstants.spacingM),
          child: Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: AppColors.warning),
              SizedBox(width: UIConstants.spacingM),
              Expanded(
                child: Text(
                  'Save your recovery key. Without it, your planner can’t '
                  'be opened on a new phone.',
                  style: TextStyle(color: AppColors.textPrimary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
