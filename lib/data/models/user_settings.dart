import '../../core/constants/app_constants.dart';
import '../../core/constants/font_catalog.dart';

/// The Plans list's order: by the item's occurrence nearest to today, forward
/// or reversed, or by name.
enum PlansSort { nextUp, latestFirst, nameAsc, nameDesc }

/// How long the app may stay in the background before the app lock asks
/// again.
enum AppLockGrace {
  immediately(Duration.zero),
  oneMinute(Duration(minutes: 1)),
  fiveMinutes(Duration(minutes: 5));

  const AppLockGrace(this.duration);

  final Duration duration;
}

/// Where the user is with the planner's recovery key.
enum RecoveryKeyStatus {
  /// The key of a database created with a new key, not yet shown to the
  /// user.
  newKeyNotShown,

  /// A key that replaced the planner's previous one, not yet shown to the
  /// user.
  replacementNotShown,

  /// Shown to the user, who has not confirmed keeping a copy.
  notSaved,

  /// The user confirmed keeping a copy.
  saved,
}

class UserSettings {
  UserSettings({
    bool? animationsEnabled,
    int? maxAnimatedMonths,
    bool? whatsOnTheDocketEnabled,
    int? whatsOnTheDocketTimeMinutes,
    bool? overdueNudgeEnabled,
    int? overdueNudgeTimeMinutes,
    bool? showCompletedOnCalendar,
    bool? showCancelledOccurrences,
    int? firstDayOfWeek,
    bool? hideNotificationDetails,
    double? uiScale,
    String? bodyFontId,
    String? displayFontId,
    String? analyticsRangePreset,
    this.analyticsRangeStart,
    this.analyticsRangeEnd,
    PlansSort? plansSort,
    RecoveryKeyStatus? recoveryKeyStatus,
    bool? appLockEnabled,
    AppLockGrace? appLockGrace,
    bool? appSwitcherCover,
    bool? plainExportWarningDismissed,
    bool? clipboardExportWarningDismissed,
  }) : animationsEnabled = animationsEnabled ?? true,
       maxAnimatedMonths =
           maxAnimatedMonths ?? AppConstants.defaultMaxAnimatedMonths,
       whatsOnTheDocketEnabled = whatsOnTheDocketEnabled ?? false,
       whatsOnTheDocketTimeMinutes =
           whatsOnTheDocketTimeMinutes ??
           AppConstants.whatsOnTheDocketDefaultMinutes,
       overdueNudgeEnabled = overdueNudgeEnabled ?? false,
       overdueNudgeTimeMinutes =
           overdueNudgeTimeMinutes ?? AppConstants.overdueNudgeDefaultMinutes,
       showCompletedOnCalendar = showCompletedOnCalendar ?? true,
       showCancelledOccurrences = showCancelledOccurrences ?? true,
       firstDayOfWeek = firstDayOfWeek ?? DateTime.sunday,
       hideNotificationDetails = hideNotificationDetails ?? false,
       uiScale = uiScale ?? 1.0,
       bodyFontId = bodyFontId ?? FontCatalog.defaultBody.id,
       displayFontId = displayFontId ?? FontCatalog.defaultDisplay.id,
       analyticsRangePreset = analyticsRangePreset ?? 'last30Days',
       plansSort = plansSort ?? PlansSort.nextUp,
       recoveryKeyStatus =
           recoveryKeyStatus ?? RecoveryKeyStatus.newKeyNotShown,
       appLockEnabled = appLockEnabled ?? false,
       appLockGrace = appLockGrace ?? AppLockGrace.immediately,
       appSwitcherCover = appSwitcherCover ?? false,
       plainExportWarningDismissed = plainExportWarningDismissed ?? false,
       clipboardExportWarningDismissed =
           clipboardExportWarningDismissed ?? false;

  factory UserSettings.defaults() => UserSettings();

  final bool animationsEnabled;

  final int maxAnimatedMonths;

  final bool whatsOnTheDocketEnabled;

  /// Minutes since midnight for "What's on the Docket" notification.
  final int whatsOnTheDocketTimeMinutes;

  final bool overdueNudgeEnabled;

  /// Minutes since midnight for overdue nudge notification.
  final int overdueNudgeTimeMinutes;

  final bool showCompletedOnCalendar;

  /// Whether cancelled occurrences are shown, greyed and struck through, on
  /// every surface that lists occurrences: the calendar cells, the day popup,
  /// the Agenda and Plans → List's one-offs. The only control for them, on by
  /// default. Rendering only.
  final bool showCancelledOccurrences;

  final int firstDayOfWeek;

  final bool hideNotificationDetails;

  /// UI scale factor for accessibility, 1.0 to 1.5 on the Settings slider.
  final double uiScale;

  /// FontCatalog id of the body font (all regular text).
  final String bodyFontId;

  /// FontCatalog id of the display font (headers, section titles).
  final String displayFontId;

  /// Persisted page-level analytics date range preset name.
  final String analyticsRangePreset;

  /// Custom analytics range start (used when preset is 'custom').
  final DateTime? analyticsRangeStart;

  /// Custom analytics range end (used when preset is 'custom').
  final DateTime? analyticsRangeEnd;

  final PlansSort plansSort;

  // ── Security and privacy ────────────────────────────────────────────────

  /// Where the user is with the database's current recovery key. A new
  /// database starts with a key not yet shown.
  final RecoveryKeyStatus recoveryKeyStatus;

  /// Whether the user confirmed they keep a copy of the recovery key. Until
  /// they do, Settings shows a warning.
  bool get recoveryKeySaved => recoveryKeyStatus == RecoveryKeyStatus.saved;

  /// Whether the app lock covers the planner until the device owner
  /// authenticates.
  final bool appLockEnabled;

  final AppLockGrace appLockGrace;

  /// Whether the app-switcher snapshot shows a plain cover instead of the
  /// planner.
  final bool appSwitcherCover;

  /// Whether the app switcher shows a plain cover instead of the planner:
  /// with its own setting, and always with the app lock, which would be
  /// pointless if the app switcher showed the planner.
  bool get coversAppSwitcher => appSwitcherCover || appLockEnabled;

  /// Whether the user turned off the warning before a plain-text file
  /// export.
  final bool plainExportWarningDismissed;

  /// Whether the user turned off the warning before a plain-text copy to
  /// the clipboard.
  final bool clipboardExportWarningDismissed;

  // ── Copy ─────────────────────────────────────────────────────────────────

  UserSettings copyWith({
    bool? animationsEnabled,
    int? maxAnimatedMonths,
    bool? whatsOnTheDocketEnabled,
    int? whatsOnTheDocketTimeMinutes,
    bool? overdueNudgeEnabled,
    int? overdueNudgeTimeMinutes,
    bool? showCompletedOnCalendar,
    bool? showCancelledOccurrences,
    int? firstDayOfWeek,
    bool? hideNotificationDetails,
    double? uiScale,
    String? bodyFontId,
    String? displayFontId,
    String? analyticsRangePreset,
    DateTime? analyticsRangeStart,
    DateTime? analyticsRangeEnd,
    bool clearAnalyticsRangeStart = false,
    bool clearAnalyticsRangeEnd = false,
    PlansSort? plansSort,
    RecoveryKeyStatus? recoveryKeyStatus,
    bool? appLockEnabled,
    AppLockGrace? appLockGrace,
    bool? appSwitcherCover,
    bool? plainExportWarningDismissed,
    bool? clipboardExportWarningDismissed,
  }) {
    return UserSettings(
      animationsEnabled: animationsEnabled ?? this.animationsEnabled,
      maxAnimatedMonths: maxAnimatedMonths ?? this.maxAnimatedMonths,
      whatsOnTheDocketEnabled:
          whatsOnTheDocketEnabled ?? this.whatsOnTheDocketEnabled,
      whatsOnTheDocketTimeMinutes:
          whatsOnTheDocketTimeMinutes ?? this.whatsOnTheDocketTimeMinutes,
      overdueNudgeEnabled: overdueNudgeEnabled ?? this.overdueNudgeEnabled,
      overdueNudgeTimeMinutes:
          overdueNudgeTimeMinutes ?? this.overdueNudgeTimeMinutes,
      showCompletedOnCalendar:
          showCompletedOnCalendar ?? this.showCompletedOnCalendar,
      showCancelledOccurrences:
          showCancelledOccurrences ?? this.showCancelledOccurrences,
      firstDayOfWeek: firstDayOfWeek ?? this.firstDayOfWeek,
      hideNotificationDetails:
          hideNotificationDetails ?? this.hideNotificationDetails,
      uiScale: uiScale ?? this.uiScale,
      bodyFontId: bodyFontId ?? this.bodyFontId,
      displayFontId: displayFontId ?? this.displayFontId,
      analyticsRangePreset: analyticsRangePreset ?? this.analyticsRangePreset,
      analyticsRangeStart: clearAnalyticsRangeStart
          ? null
          : (analyticsRangeStart ?? this.analyticsRangeStart),
      analyticsRangeEnd: clearAnalyticsRangeEnd
          ? null
          : (analyticsRangeEnd ?? this.analyticsRangeEnd),
      plansSort: plansSort ?? this.plansSort,
      recoveryKeyStatus: recoveryKeyStatus ?? this.recoveryKeyStatus,
      appLockEnabled: appLockEnabled ?? this.appLockEnabled,
      appLockGrace: appLockGrace ?? this.appLockGrace,
      appSwitcherCover: appSwitcherCover ?? this.appSwitcherCover,
      plainExportWarningDismissed:
          plainExportWarningDismissed ?? this.plainExportWarningDismissed,
      clipboardExportWarningDismissed:
          clipboardExportWarningDismissed ??
          this.clipboardExportWarningDismissed,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UserSettings &&
          animationsEnabled == other.animationsEnabled &&
          maxAnimatedMonths == other.maxAnimatedMonths &&
          whatsOnTheDocketEnabled == other.whatsOnTheDocketEnabled &&
          whatsOnTheDocketTimeMinutes == other.whatsOnTheDocketTimeMinutes &&
          overdueNudgeEnabled == other.overdueNudgeEnabled &&
          overdueNudgeTimeMinutes == other.overdueNudgeTimeMinutes &&
          showCompletedOnCalendar == other.showCompletedOnCalendar &&
          showCancelledOccurrences == other.showCancelledOccurrences &&
          firstDayOfWeek == other.firstDayOfWeek &&
          hideNotificationDetails == other.hideNotificationDetails &&
          uiScale == other.uiScale &&
          bodyFontId == other.bodyFontId &&
          displayFontId == other.displayFontId &&
          analyticsRangePreset == other.analyticsRangePreset &&
          analyticsRangeStart == other.analyticsRangeStart &&
          analyticsRangeEnd == other.analyticsRangeEnd &&
          plansSort == other.plansSort &&
          recoveryKeyStatus == other.recoveryKeyStatus &&
          appLockEnabled == other.appLockEnabled &&
          appLockGrace == other.appLockGrace &&
          appSwitcherCover == other.appSwitcherCover &&
          plainExportWarningDismissed == other.plainExportWarningDismissed &&
          clipboardExportWarningDismissed ==
              other.clipboardExportWarningDismissed;

  @override
  int get hashCode => Object.hashAll([
    animationsEnabled,
    maxAnimatedMonths,
    whatsOnTheDocketEnabled,
    whatsOnTheDocketTimeMinutes,
    overdueNudgeEnabled,
    overdueNudgeTimeMinutes,
    showCompletedOnCalendar,
    showCancelledOccurrences,
    firstDayOfWeek,
    hideNotificationDetails,
    uiScale,
    bodyFontId,
    displayFontId,
    analyticsRangePreset,
    analyticsRangeStart,
    analyticsRangeEnd,
    plansSort,
    recoveryKeyStatus,
    appLockEnabled,
    appLockGrace,
    appSwitcherCover,
    plainExportWarningDismissed,
    clipboardExportWarningDismissed,
  ]);

  @override
  String toString() =>
      'UserSettings('
      'animationsEnabled: $animationsEnabled, '
      'maxAnimatedMonths: $maxAnimatedMonths, '
      'whatsOnTheDocketEnabled: $whatsOnTheDocketEnabled, '
      'whatsOnTheDocketTimeMinutes: $whatsOnTheDocketTimeMinutes, '
      'overdueNudgeEnabled: $overdueNudgeEnabled, '
      'overdueNudgeTimeMinutes: $overdueNudgeTimeMinutes, '
      'showCompletedOnCalendar: $showCompletedOnCalendar, '
      'showCancelledOccurrences: $showCancelledOccurrences, '
      'firstDayOfWeek: $firstDayOfWeek, '
      'hideNotificationDetails: $hideNotificationDetails, '
      'uiScale: $uiScale, '
      'bodyFontId: $bodyFontId, '
      'displayFontId: $displayFontId, '
      'analyticsRangePreset: $analyticsRangePreset, '
      'analyticsRangeStart: $analyticsRangeStart, '
      'analyticsRangeEnd: $analyticsRangeEnd, '
      'plansSort: ${plansSort.name}, '
      'recoveryKeyStatus: ${recoveryKeyStatus.name}, '
      'appLockEnabled: $appLockEnabled, '
      'appLockGrace: ${appLockGrace.name}, '
      'appSwitcherCover: $appSwitcherCover, '
      'plainExportWarningDismissed: $plainExportWarningDismissed, '
      'clipboardExportWarningDismissed: $clipboardExportWarningDismissed)';
}
