import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'app_root.dart';
import 'data/security/database_vault.dart';
import 'data/security/recovery_key_store.dart';
import 'data/services/notification_service.dart';
import 'providers/notification_provider.dart';
import 'shared/navigation/notification_tap_router.dart';
import 'shared/services/age_check.dart';
import 'shared/services/app_lock.dart';
import 'shared/services/backup_files.dart';
import 'shared/services/network_guard.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  NetworkGuard.install();

  // Bundled fonts ship with their SIL OFL 1.1 license texts; register
  // them so each font's copyright notice and license show on Flutter's
  // standard license page (showLicensePage), which the About screen opens.
  // Keys are the display names shown on the license page.
  LicenseRegistry.addLicense(() async* {
    const oflAssets = <String, String>{
      'Nunito': 'assets/fonts/Nunito-OFL.txt',
      'Playfair Display': 'assets/fonts/PlayfairDisplay-OFL.txt',
      'Shantell Sans': 'assets/fonts/ShantellSans-OFL.txt',
      'Mali': 'assets/fonts/Mali-OFL.txt',
      'Playpen Sans': 'assets/fonts/PlaypenSans-OFL.txt',
      'Gaegu': 'assets/fonts/Gaegu-OFL.txt',
    };
    for (final entry in oflAssets.entries) {
      yield LicenseEntryWithLineBreaks([
        entry.key,
      ], await rootBundle.loadString(entry.value));
    }
  });

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  final notificationService = await NotificationService.create();
  final notificationProvider = NotificationProvider(
    notificationService: notificationService,
  );
  // Eagerly refresh notification permission state so the UI does not
  // start in a stale "not granted" state.
  await notificationProvider.refreshPermissions();

  // Files left by an import or export the app stopped in.
  unawaited(BackupFiles.discardTemporaryFiles());

  final keyStore = SecureRecoveryKeyStore();
  final root = RootController(
    vault: DatabaseVault(
      directory: await getApplicationSupportDirectory(),
      keyStore: keyStore,
    ),
    keyStore: keyStore,
    notificationService: notificationService,
    tapRouter: NotificationTapRouter(notificationService),
    appLock: AppLock(),
  );
  // Opened before the first frame, so it shows the populated planner.
  await root.launch();

  runApp(
    DocketRoot(
      controller: root,
      notificationProvider: notificationProvider,
      ageCheck: AgeCheck(),
    ),
  );
}
