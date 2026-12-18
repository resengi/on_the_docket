import 'package:docket/data/database/app_database.dart';
import 'package:docket/data/models/user_settings.dart';
import 'package:docket/data/repositories/docket_repository.dart';
import 'package:docket/data/repositories/settings_repository.dart';
import 'package:docket/data/services/notification_service.dart';
import 'package:docket/data/services/storage_service.dart';
import 'package:docket/providers/settings_provider.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_notification_service.dart';

/// Builds the planner's repository, as [DocketRepository.new] does.
typedef RepositoryBuilder =
    DocketRepository Function({
      required StorageService storageService,
      required NotificationService notificationService,
      required UserSettings Function() getSettings,
    });

/// An empty planner in memory, wired as the app wires one: its database,
/// its settings, and the repository over both.
final class TestPlanner {
  TestPlanner._(
    this.database,
    this.settingsRepository,
    this.settings,
    this.repository,
  );

  /// Opens a planner whose reminders go to [notificationService], with
  /// its repository built by [repository], and closes it when the current
  /// test ends.
  static Future<TestPlanner> open({
    NotificationService? notificationService,
    RepositoryBuilder repository = DocketRepository.new,
  }) async {
    final database = AppDatabase(NativeDatabase.memory());
    final settingsRepository = await SettingsRepository.create(database);
    final settings = SettingsProvider(repository: settingsRepository);
    final docket = repository(
      storageService: StorageService(db: database),
      notificationService: notificationService ?? FakeNotificationService(),
      getSettings: () => settingsRepository.currentSettings,
    );
    addTearDown(() async {
      settings.dispose();
      settingsRepository.dispose();
      await docket.dispose();
    });
    return TestPlanner._(database, settingsRepository, settings, docket);
  }

  final AppDatabase database;
  final SettingsRepository settingsRepository;
  final SettingsProvider settings;

  /// The planner's data; disposing it closes [database].
  final DocketRepository repository;
}

/// Lets a change the repository has made reach its listeners, then the
/// reminder sync that follows it run.
Future<void> letChangesSettle(WidgetTester tester) async {
  await tester.pump(DocketRepository.changeDeliveryDelay);
  await tester.pump(DocketRepository.reminderSyncDelay);
}
