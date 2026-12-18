import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/app_typography.dart';
import '../../core/constants/font_catalog.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/user_settings.dart';
import '../../data/repositories/docket_repository.dart';
import '../../providers/notification_provider.dart';
import '../../providers/settings_provider.dart';
import '../../shared/utils/clock_math.dart';
import '../../shared/utils/date_utils.dart';
import '../../shared/utils/editor_messages.dart';
import '../../shared/widgets/action_row.dart';
import '../../shared/widgets/cupertino_time_picker.dart';
import 'about_page.dart';
import 'controllers/data_transfer_controller.dart';
import 'privacy_security_page.dart';
import 'trash_page.dart';
import 'widgets/settings_tile.dart';
import 'widgets/unsaved_changes_bar.dart';

/// Controller the parent (MainScreen) uses to request a commit
/// when leaving the Settings tab.
class SettingsPageController {
  Future<void> Function()? commit;
}

/// Settings page with local draft-state management.
///
/// ## Draft Lifecycle
///
/// Settings are copied from [SettingsProvider] on mount into [_initial] and
/// [_draft]. Edits mutate [_draft] locally via [_updateDraft]. Changes are
/// committed back to the provider on:
///   - explicit save (via [UnsavedChangesBar]),
///   - tab-leave (via [SettingsPageController.commit] from MainScreen),
///   - app-pause (via [didChangeAppLifecycleState]).
///
/// A commit writes this page's own fields onto the provider's current
/// settings; the fields other pages own (such as the Plans sort, the
/// analytics range and Privacy & Security's) stay as those pages left them.
/// A commit the store refuses keeps the draft unsaved and says so.
class SettingsPage extends StatefulWidget {
  const SettingsPage({required this.repository, this.controller, super.key});

  final DocketRepository repository;
  final SettingsPageController? controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  UserSettings? _initial;
  UserSettings? _draft;
  late final DataTransferController _dtc;

  bool get _hasUnsavedChanges =>
      _draft != null && _initial != null && _draft != _initial;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _dtc = DataTransferController(repository: widget.repository);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final sp = context.read<SettingsProvider>();
      _initial = sp.settings;
      _draft = sp.settings;
      widget.controller?.commit = _commitChanges;
      setState(() {});
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dtc.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _hasUnsavedChanges) {
      _commitChanges();
    }
  }

  Future<void> _commitChanges() async {
    if (!_hasUnsavedChanges || _draft == null) return;
    final d = _draft!;
    final sp = context.read<SettingsProvider>();
    final saved = await sp.updateSettings(
      (current) => current.copyWith(
        animationsEnabled: d.animationsEnabled,
        maxAnimatedMonths: d.maxAnimatedMonths,
        whatsOnTheDocketEnabled: d.whatsOnTheDocketEnabled,
        whatsOnTheDocketTimeMinutes: d.whatsOnTheDocketTimeMinutes,
        overdueNudgeEnabled: d.overdueNudgeEnabled,
        overdueNudgeTimeMinutes: d.overdueNudgeTimeMinutes,
        showCompletedOnCalendar: d.showCompletedOnCalendar,
        showCancelledOccurrences: d.showCancelledOccurrences,
        firstDayOfWeek: d.firstDayOfWeek,
        hideNotificationDetails: d.hideNotificationDetails,
        uiScale: d.uiScale,
        bodyFontId: d.bodyFontId,
        displayFontId: d.displayFontId,
      ),
    );
    if (!mounted) return;
    if (!saved) {
      EditorMessages.showSaveError(context, 'settings');
      return;
    }
    setState(() => _initial = d);
    await widget.repository.syncReminders();
  }

  void _revertChanges() => setState(() => _draft = _initial);

  void _updateDraft(UserSettings Function(UserSettings) updater) {
    if (_draft == null) return;
    setState(() => _draft = updater(_draft!));
  }

  /// Dropdown over [FontCatalog.all], previewing each option in its own font.
  Widget _fontDropdown({
    required String selectedId,
    required FontOption fallback,
    required ValueChanged<String> onChanged,
    required double globalSizeFactor,
  }) {
    return DropdownButton<String>(
      value: FontCatalog.resolve(selectedId, fallback: fallback).id,
      underline: const SizedBox.shrink(),
      items: [
        for (final font in FontCatalog.all)
          DropdownMenuItem(
            value: font.id,
            child: Text(
              font.label,
              style: font.textStyle(
                fontSize: UIConstants.fontSizeBodyLarge,
                globalSizeFactor: globalSizeFactor,
              ),
            ),
          ),
      ],
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
  }

  /// Handles a notification-backed toggle being turned on. Optimistically
  /// updates the draft, then requests permission and reverts if denied.
  Future<void> _enableNotificationSetting(
    UserSettings Function(UserSettings) enabler,
    UserSettings Function(UserSettings) disabler,
  ) async {
    _updateDraft(enabler);
    final np = context.read<NotificationProvider>();
    await EditorMessages.requestNotificationPermissions(context, np);
    if (!np.permissionsGranted && mounted) {
      _updateDraft(disabler);
    }
  }

  Future<void> _resetAllData() async {
    final sp = context.read<SettingsProvider>();
    final np = context.read<NotificationProvider>();
    await _dtc.resetAllData(context, sp, np, () {
      if (!mounted) return;
      setState(() {
        _initial = sp.settings;
        _draft = sp.settings;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_draft == null) return const SizedBox.shrink();

    // Font previews must divide out the COMMITTED body font's sizeFactor
    // (not the draft's): the app-root textScaler multiplying this page
    // reflects committed settings until save. Watched so previews re-size
    // immediately when a commit changes the body font.
    final committed = context.watch<SettingsProvider>().settings;
    final committedBodyFactor = FontCatalog.resolve(
      committed.bodyFontId,
      fallback: FontCatalog.defaultBody,
    ).sizeFactor;

    return Scaffold(
      backgroundColor: AppColors.backgroundPrimary,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(UIConstants.spacingL),
                children: [
                  Text(
                    AppStrings.settings,
                    style: AppTypography.of(context).displayLarge,
                  ),
                  const SizedBox(height: UIConstants.spacingXL),
                  if (!committed.recoveryKeySaved) ...[
                    const RecoveryKeyWarning(),
                    const SizedBox(height: UIConstants.spacingXL),
                  ],

                  // ── General ────────────────────────────────────────────
                  const _SectionHeader('General'),
                  const SizedBox(height: UIConstants.spacingS),

                  SettingsTile(
                    label: 'First Day of Week',
                    trailing: DropdownButton<int>(
                      value: _draft!.firstDayOfWeek,
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(
                          value: DateTime.sunday,
                          child: Text('Sunday'),
                        ),
                        DropdownMenuItem(
                          value: DateTime.monday,
                          child: Text('Monday'),
                        ),
                        DropdownMenuItem(
                          value: DateTime.tuesday,
                          child: Text('Tuesday'),
                        ),
                        DropdownMenuItem(
                          value: DateTime.wednesday,
                          child: Text('Wednesday'),
                        ),
                        DropdownMenuItem(
                          value: DateTime.thursday,
                          child: Text('Thursday'),
                        ),
                        DropdownMenuItem(
                          value: DateTime.friday,
                          child: Text('Friday'),
                        ),
                        DropdownMenuItem(
                          value: DateTime.saturday,
                          child: Text('Saturday'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          _updateDraft((d) => d.copyWith(firstDayOfWeek: v));
                        }
                      },
                    ),
                  ),
                  SettingsTile(
                    label: 'Animations',
                    trailing: Switch(
                      value: _draft!.animationsEnabled,
                      onChanged: (v) =>
                          _updateDraft((d) => d.copyWith(animationsEnabled: v)),
                    ),
                  ),
                  SettingsTile(
                    label: 'Max Animated Month Jump',
                    subtitle: AppStrings.plural(
                      _draft!.maxAnimatedMonths,
                      'month',
                    ),
                    trailing: SizedBox(
                      width: UIConstants.settingsSliderWidth,
                      child: Slider(
                        value: _draft!.maxAnimatedMonths.toDouble(),
                        min: 1,
                        max: 24,
                        divisions: 23,
                        onChanged: (v) => _updateDraft(
                          (d) => d.copyWith(maxAnimatedMonths: v.round()),
                        ),
                      ),
                    ),
                  ),
                  SettingsTile(
                    label: 'Show Completed on Calendar',
                    subtitle: 'Display completed tasks in calendar cells',
                    trailing: Switch(
                      value: _draft!.showCompletedOnCalendar,
                      onChanged: (v) => _updateDraft(
                        (d) => d.copyWith(showCompletedOnCalendar: v),
                      ),
                    ),
                  ),
                  SettingsTile(
                    label: 'Show Cancelled Occurrences',
                    subtitle:
                        'Show cancelled tasks and events, greyed and crossed out',
                    trailing: Switch(
                      value: _draft!.showCancelledOccurrences,
                      onChanged: (v) => _updateDraft(
                        (d) => d.copyWith(showCancelledOccurrences: v),
                      ),
                    ),
                  ),
                  SettingsTile(
                    label: 'UI Scale',
                    subtitle: '${(_draft!.uiScale * 100).round()}%',
                    trailing: SizedBox(
                      width: UIConstants.settingsSliderWidth,
                      child: Slider(
                        value: _draft!.uiScale,
                        min: 1.0,
                        max: 1.5,
                        divisions: 5,
                        onChanged: (v) => _updateDraft(
                          (d) => d.copyWith(uiScale: (v * 100).round() / 100.0),
                        ),
                      ),
                    ),
                  ),
                  SettingsTile(
                    label: 'Body Font',
                    subtitle: 'Used for all regular text',
                    trailing: _fontDropdown(
                      selectedId: _draft!.bodyFontId,
                      fallback: FontCatalog.defaultBody,
                      globalSizeFactor: committedBodyFactor,
                      onChanged: (id) =>
                          _updateDraft((d) => d.copyWith(bodyFontId: id)),
                    ),
                  ),
                  SettingsTile(
                    label: 'Header Font',
                    subtitle: 'Used for titles and section headers',
                    trailing: _fontDropdown(
                      selectedId: _draft!.displayFontId,
                      fallback: FontCatalog.defaultDisplay,
                      globalSizeFactor: committedBodyFactor,
                      onChanged: (id) =>
                          _updateDraft((d) => d.copyWith(displayFontId: id)),
                    ),
                  ),

                  const SizedBox(height: UIConstants.spacingXL),
                  const HandDrawnDivider(color: AppColors.borderSubtle),
                  const SizedBox(height: UIConstants.spacingL),

                  // ── Notifications ──────────────────────────────────────
                  const _SectionHeader('Notifications'),
                  const SizedBox(height: UIConstants.spacingS),

                  SettingsTile(
                    label: "What's on the Docket",
                    subtitle: _draft!.whatsOnTheDocketEnabled
                        ? AppDateUtils.formatTime(
                            _draft!.whatsOnTheDocketTimeMinutes,
                          )
                        : 'Disabled',
                    trailing: Switch(
                      value: _draft!.whatsOnTheDocketEnabled,
                      onChanged: (v) {
                        if (!v) {
                          _updateDraft(
                            (d) => d.copyWith(whatsOnTheDocketEnabled: false),
                          );
                          return;
                        }
                        _enableNotificationSetting(
                          (d) => d.copyWith(whatsOnTheDocketEnabled: true),
                          (d) => d.copyWith(whatsOnTheDocketEnabled: false),
                        );
                      },
                    ),
                  ),
                  if (_draft!.whatsOnTheDocketEnabled)
                    SettingsTile(
                      label: 'Notification Time',
                      trailing: TextButton(
                        onPressed: () async {
                          final time = await showCupertinoTimePicker(
                            context,
                            initialTime: ClockMath.minutesToTimeOfDay(
                              _draft!.whatsOnTheDocketTimeMinutes,
                            ),
                          );
                          if (time != null) {
                            _updateDraft(
                              (d) => d.copyWith(
                                whatsOnTheDocketTimeMinutes:
                                    ClockMath.timeOfDayToMinutes(time),
                              ),
                            );
                          }
                        },
                        child: Text(
                          AppDateUtils.formatTime(
                            _draft!.whatsOnTheDocketTimeMinutes,
                          ),
                        ),
                      ),
                    ),
                  SettingsTile(
                    label: 'Overdue Nudge',
                    subtitle: _draft!.overdueNudgeEnabled
                        ? AppDateUtils.formatTime(
                            _draft!.overdueNudgeTimeMinutes,
                          )
                        : 'Disabled',
                    trailing: Switch(
                      value: _draft!.overdueNudgeEnabled,
                      onChanged: (v) {
                        if (!v) {
                          _updateDraft(
                            (d) => d.copyWith(overdueNudgeEnabled: false),
                          );
                          return;
                        }
                        _enableNotificationSetting(
                          (d) => d.copyWith(overdueNudgeEnabled: true),
                          (d) => d.copyWith(overdueNudgeEnabled: false),
                        );
                      },
                    ),
                  ),
                  if (_draft!.overdueNudgeEnabled)
                    SettingsTile(
                      label: 'Nudge Time',
                      trailing: TextButton(
                        onPressed: () async {
                          final time = await showCupertinoTimePicker(
                            context,
                            initialTime: ClockMath.minutesToTimeOfDay(
                              _draft!.overdueNudgeTimeMinutes,
                            ),
                          );
                          if (time != null) {
                            _updateDraft(
                              (d) => d.copyWith(
                                overdueNudgeTimeMinutes:
                                    ClockMath.timeOfDayToMinutes(time),
                              ),
                            );
                          }
                        },
                        child: Text(
                          AppDateUtils.formatTime(
                            _draft!.overdueNudgeTimeMinutes,
                          ),
                        ),
                      ),
                    ),

                  SettingsTile(
                    label: 'Hide Details in Notifications',
                    subtitle:
                        'Reminders say “${AppStrings.hiddenReminderTitle}” '
                        'instead of the task or event name, and the daily '
                        'notifications leave out what they list, on the '
                        'lock screen too. The phone keeps scheduled '
                        'notifications outside On the Docket’s encryption: '
                        'with this off, they hold the names of your upcoming '
                        'tasks and events.',
                    trailing: Switch(
                      value: _draft!.hideNotificationDetails,
                      onChanged: (v) => _updateDraft(
                        (d) => d.copyWith(hideNotificationDetails: v),
                      ),
                    ),
                  ),

                  const SizedBox(height: UIConstants.spacingXL),
                  const HandDrawnDivider(color: AppColors.borderSubtle),
                  const SizedBox(height: UIConstants.spacingL),

                  // ── Privacy & Security ─────────────────────────────────
                  const _SectionHeader(AppStrings.privacyAndSecurity),
                  const SizedBox(height: UIConstants.spacingS),
                  ActionRow(
                    label: AppStrings.privacyAndSecurity,
                    subtitle: 'Recovery key, app lock, app switcher',
                    icon: Icons.lock_outline,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            PrivacySecurityPage(repository: widget.repository),
                      ),
                    ),
                  ),

                  const SizedBox(height: UIConstants.spacingXL),
                  const HandDrawnDivider(color: AppColors.borderSubtle),
                  const SizedBox(height: UIConstants.spacingL),

                  // ── Data ───────────────────────────────────────────────
                  const _SectionHeader('Data'),
                  const SizedBox(height: UIConstants.spacingS),

                  ValueListenableBuilder<bool>(
                    valueListenable: _dtc.isExporting,
                    builder: (context, exporting, _) => Column(
                      children: [
                        ActionRow(
                          label: 'Export All Data',
                          icon: Icons.upload_outlined,
                          onTap: exporting
                              ? null
                              : () => _dtc.exportData(context),
                          loading: exporting,
                        ),
                        const SizedBox(height: UIConstants.spacingS),
                        ActionRow(
                          label: 'Export Date Range (raw data)',
                          icon: Icons.date_range_outlined,
                          onTap: exporting
                              ? null
                              : () => _dtc.exportDateRange(context),
                          loading: exporting,
                        ),
                        const SizedBox(height: UIConstants.spacingS),
                        ActionRow(
                          label: 'Export for AI Assistant',
                          subtitle: 'Contains the dates you choose',
                          icon: Icons.auto_awesome_outlined,
                          onTap: exporting
                              ? null
                              : () => _dtc.exportDateRangeFormatted(context),
                          loading: exporting,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: UIConstants.spacingS),
                  ValueListenableBuilder<bool>(
                    valueListenable: _dtc.isImporting,
                    builder: (context, importing, _) => ActionRow(
                      label: AppStrings.importData,
                      icon: Icons.download_outlined,
                      onTap: importing ? null : () => _dtc.importData(context),
                      loading: importing,
                    ),
                  ),
                  const SizedBox(height: UIConstants.spacingS),
                  ActionRow(
                    label: AppStrings.trash,
                    subtitle: 'Deleted tasks and events, restorable',
                    icon: Icons.delete_outline,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            TrashPage(repository: widget.repository),
                      ),
                    ),
                  ),
                  const SizedBox(height: UIConstants.spacingS),
                  ActionRow(
                    label: AppStrings.resetAllData,
                    icon: Icons.delete_forever_outlined,
                    onTap: _resetAllData,
                    danger: true,
                  ),

                  const SizedBox(height: UIConstants.spacingXL),
                  const HandDrawnDivider(color: AppColors.borderSubtle),
                  const SizedBox(height: UIConstants.spacingL),

                  // ── About ──────────────────────────────────────────────
                  const _SectionHeader('About'),
                  const SizedBox(height: UIConstants.spacingS),
                  ActionRow(
                    label: 'About On the Docket',
                    subtitle: 'Version, privacy policy, support, licences',
                    icon: Icons.info_outline,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AboutPage(),
                      ),
                    ),
                  ),
                  const SizedBox(height: UIConstants.spacingSection),
                ],
              ),
            ),
            UnsavedChangesBar(
              visible: _hasUnsavedChanges,
              onSave: _commitChanges,
              onCancel: _revertChanges,
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.text);
  final String text;
  @override
  Widget build(BuildContext context) =>
      Text(text, style: AppTypography.of(context).displaySmall);
}
