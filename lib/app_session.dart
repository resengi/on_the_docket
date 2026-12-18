import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'data/models/user_settings.dart';
import 'data/repositories/docket_repository.dart';
import 'data/repositories/settings_repository.dart';
import 'data/security/database_vault.dart';
import 'data/security/old_planners.dart';
import 'data/security/recovery_key_controller.dart';
import 'data/security/recovery_key_store.dart';
import 'data/services/notification_service.dart';
import 'data/services/storage_service.dart';
import 'pages/analytics/services/docket_source_provider.dart';
import 'shared/navigation/notification_tap_router.dart';
import 'shared/navigation/pending_navigation.dart';
import 'shared/services/app_lock.dart';
import 'shared/services/platform_bridge.dart';
import 'shared/utils/date_utils.dart';

/// The planner running on one open database: the services its screens use,
/// from the database's opening to its closing.
class AppSession {
  AppSession._({
    required this.repository,
    required this.settingsRepository,
    required this.sourceProvider,
    required this.recoveryKey,
    required this.oldPlanners,
    required this.appLock,
    required NotificationTapRouter tapRouter,
  }) : _tapRouter = tapRouter;

  /// Starts the planner on [vault]'s database: loads the settings and the
  /// first screen's data, schedules the reminders, routes notification taps
  /// to it, and puts it under [appLock].
  ///
  /// [keyEntered] says the user just entered the key. That records that
  /// they hold a copy of it; should the settings refuse, the warning to
  /// save the key stays up, which the user can clear from it. And it tells
  /// the app lock the user has shown they own the planner.
  ///
  /// Closes the database and rethrows when a step fails.
  static Future<AppSession> start({
    required OpenedVault vault,
    required OldPlanners oldPlanners,
    required NotificationService notificationService,
    required NotificationTapRouter tapRouter,
    required RecoveryKeyStore keyStore,
    required Future<void> Function() replaceKey,
    required AppLock appLock,
    bool keyEntered = false,
  }) async {
    final storageService = StorageService(db: vault.database);
    SettingsRepository? settings;
    DocketRepository? repository;
    try {
      final settingsRepository = settings = await SettingsRepository.create(
        vault.database,
      );
      final docket = repository = DocketRepository(
        storageService: storageService,
        notificationService: notificationService,
        getSettings: () => settingsRepository.currentSettings,
      );
      await docket.initialize();
      await _preloadHome(docket);
      await docket.syncReminders();

      final recoveryKey = RecoveryKeyController(
        key: vault.key,
        store: keyStore,
        settings: settingsRepository,
        replace: replaceKey,
      );
      if (keyEntered) await recoveryKey.confirmSaved();

      final session = AppSession._(
        repository: docket,
        settingsRepository: settingsRepository,
        sourceProvider: DocketSourceProvider(storage: storageService),
        recoveryKey: recoveryKey,
        oldPlanners: oldPlanners,
        appLock: appLock,
        tapRouter: tapRouter,
      );
      appLock.attach(settingsRepository, ownerConfirmed: keyEntered);
      session._followLeavingBehaviour();
      tapRouter.attach(
        navigatorKey: session.navigatorKey,
        openDayRequest: session.openDayRequest,
        requests: session.navigationRequests,
      );
      return session;
    } on Object {
      settings?.dispose();
      if (repository != null) {
        await repository.dispose();
      } else {
        await vault.database.close();
      }
      rethrow;
    }
  }

  final DocketRepository repository;
  final SettingsRepository settingsRepository;
  final DocketSourceProvider sourceProvider;
  final RecoveryKeyController recoveryKey;

  /// The planners set aside beside this one.
  final OldPlanners oldPlanners;

  /// The app's lock, which covers this planner while it runs.
  final AppLock appLock;
  final NotificationTapRouter _tapRouter;

  /// The planner's navigator, for routing reminder taps.
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  /// Cross-layer request channel: a notification tap sets the target day
  /// and MainScreen/HomePage react — switching to the Home tab and opening
  /// that day's popup from its calendar cell, the same flow the overdue
  /// popup's "go to day" uses.
  final ValueNotifier<DateTime?> openDayRequest = ValueNotifier(null);

  /// A reminder tap leaves the open pages through their own pop guards
  /// before the day opens.
  final PendingNavigations navigationRequests = PendingNavigations();

  StreamSubscription<UserSettings>? _leavingSubscription;

  /// Stops the planner and closes its database. The widgets showing the
  /// session must be gone first.
  Future<void> close() async {
    await appLock.detach();
    _tapRouter.detach();
    await _leavingSubscription?.cancel();
    settingsRepository.dispose();
    openDayRequest.dispose();
    await repository.dispose();
  }

  /// Keeps what the app hides as it leaves the foreground as the settings
  /// ask, from the session's start and on each change: the app-switcher
  /// cover, and with the app lock on, the system sheets closed. A change
  /// the platform refuses is reported as an error, and asked for again
  /// with the next change of the settings.
  void _followLeavingBehaviour() {
    ({bool cover, bool closeSheets})? applied;
    Future<void> apply(UserSettings settings) async {
      final wanted = (
        cover: settings.coversAppSwitcher,
        closeSheets: settings.appLockEnabled,
      );
      if (wanted == applied) return;
      try {
        await PlatformBridge.setLeavingBehaviour(
          coverAppSwitcher: wanted.cover,
          closeSheets: wanted.closeSheets,
        );
        applied = wanted;
      } on PlatformException catch (error, stack) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'app session',
            context: ErrorDescription(
              'while setting what the app hides as it leaves',
            ),
          ),
        );
      }
    }

    unawaited(apply(settingsRepository.currentSettings));
    _leavingSubscription = settingsRepository.settingsStream.listen(
      (settings) => unawaited(apply(settings)),
    );
  }

  /// Pre-warms the Home page's data so the first frame shows a populated
  /// calendar: the current month, its neighbours (for the flip animations)
  /// and the overdue count, the four loads `HomePage.initState` queues after
  /// the first frame, which find them loaded. A failed read leaves the first
  /// frame empty, and the post-frame loads read again and show a failure in
  /// place of the calendar; before the first frame nothing could show it, so
  /// it is not fatal here. An `Error` is a programming error and ends the
  /// start.
  static Future<void> _preloadHome(DocketRepository repository) async {
    try {
      final now = AppDateUtils.now();
      await Future.wait([
        repository.loadMonthSummary(DateTime(now.year, now.month)),
        repository.loadMonthSummary(DateTime(now.year, now.month - 1)),
        repository.loadMonthSummary(DateTime(now.year, now.month + 1)),
        repository.loadOverdueCount(now),
      ]);
    } on Exception catch (_) {
      // The first frame starts empty.
    }
  }
}
