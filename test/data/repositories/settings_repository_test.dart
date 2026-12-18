import 'package:docket/data/database/app_database.dart';
import 'package:docket/data/models/user_settings.dart';
import 'package:docket/data/repositories/settings_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase database;

  setUp(() => database = AppDatabase(NativeDatabase.memory()));
  tearDown(() => database.close());

  /// Every security and privacy setting away from its default.
  UserSettings changed(UserSettings settings) => settings.copyWith(
    recoveryKeyStatus: RecoveryKeyStatus.saved,
    appLockEnabled: true,
    appLockGrace: AppLockGrace.fiveMinutes,
    appSwitcherCover: true,
    plainExportWarningDismissed: true,
    clipboardExportWarningDismissed: true,
    hideNotificationDetails: true,
  );

  test(
    'a new planner has every privacy feature off and every warning on',
    () async {
      final repository = await SettingsRepository.create(database);
      addTearDown(repository.dispose);
      final settings = repository.currentSettings;

      expect(settings.appLockEnabled, isFalse);
      expect(settings.appLockGrace, AppLockGrace.immediately);
      expect(settings.appSwitcherCover, isFalse);
      expect(settings.coversAppSwitcher, isFalse);
      expect(settings.hideNotificationDetails, isFalse);
      expect(settings.plainExportWarningDismissed, isFalse);
      expect(settings.clipboardExportWarningDismissed, isFalse);
      expect(settings.recoveryKeyStatus, RecoveryKeyStatus.newKeyNotShown);
    },
  );

  test('the security and privacy settings read back as saved', () async {
    final first = await SettingsRepository.create(database);
    final saved = changed(first.currentSettings);
    expect(saved, isNot(first.currentSettings));
    expect(await first.saveSettings(saved), isTrue);
    first.dispose();

    final second = await SettingsRepository.create(database);
    addTearDown(second.dispose);
    expect(second.currentSettings, saved);
  });

  test("a reset keeps the recovery key's status", () async {
    final repository = await SettingsRepository.create(database);
    addTearDown(repository.dispose);
    await repository.saveSettings(changed(repository.currentSettings));

    expect(await repository.resetToDefaults(), isTrue);

    expect(
      repository.currentSettings,
      UserSettings(recoveryKeyStatus: RecoveryKeyStatus.saved),
    );
  });

  test('every key status written to a database reads back', () async {
    for (final status in RecoveryKeyStatus.values) {
      await SettingsRepository.writeKeyStatus(database, status);

      final repository = await SettingsRepository.create(database);
      expect(repository.currentSettings.recoveryKeyStatus, status);
      repository.dispose();
    }
  });

  test(
    'writing the key status to a database with no settings throws',
    () async {
      await database.delete(database.userSettingsTable).go();

      await expectLater(
        SettingsRepository.writeKeyStatus(database, RecoveryKeyStatus.saved),
        throwsStateError,
      );
    },
  );

  test('the app switcher is covered by its setting or by the app lock', () {
    final settings = UserSettings.defaults();
    expect(settings.coversAppSwitcher, isFalse);
    expect(settings.copyWith(appSwitcherCover: true).coversAppSwitcher, isTrue);
    expect(settings.copyWith(appLockEnabled: true).coversAppSwitcher, isTrue);
  });
}
