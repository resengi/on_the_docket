import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'app_root.dart';
import 'app_session.dart';
import 'core/constants/app_colors.dart';
import 'core/constants/app_strings.dart';
import 'core/constants/app_typography.dart';
import 'core/constants/font_catalog.dart';
import 'core/constants/scaled_layout.dart';
import 'core/constants/ui_constants.dart';
import 'data/models/user_settings.dart';
import 'pages/security/app_lock_screen.dart';
import 'pages/security/recovery_key_page.dart';
import 'pages/security/recovery_page.dart';
import 'pages/security/startup_status_page.dart';
import 'pages/shell/main_screen.dart';
import 'providers/notification_provider.dart';
import 'providers/settings_provider.dart';
import 'shared/navigation/pending_navigation.dart';
import 'shared/services/age_check.dart';
import 'shared/services/change_flow.dart';
import 'shared/services/ui_clock.dart';
import 'shared/services/undo_service.dart';

/// The app's top level: the planner while it runs, otherwise the screen of
/// the stage [controller] is in.
class DocketRoot extends StatelessWidget {
  const DocketRoot({
    required this.controller,
    required this.notificationProvider,
    required this.ageCheck,
    super.key,
  });

  final RootController controller;
  final NotificationProvider notificationProvider;
  final AgeCheck ageCheck;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final stage = controller.stage;
      // A new stage starts its screens afresh: the pages pushed over the
      // last one go with it.
      final gateKey = ObjectKey(stage);
      return switch (stage) {
        PlannerStage(:final session, :final intro) => MultiProvider(
          // A new session starts the planner's widgets afresh.
          key: ObjectKey(session),
          providers: [
            ChangeNotifierProvider(
              create: (_) =>
                  SettingsProvider(repository: session.settingsRepository),
            ),
            ChangeNotifierProvider.value(value: notificationProvider),
            ChangeNotifierProvider.value(value: session.appLock),
            Provider.value(value: ageCheck),
            Provider.value(value: session.recoveryKey),
            Provider.value(value: session.oldPlanners),
            Provider<PendingNavigations>.value(
              value: session.navigationRequests,
            ),
            Provider<UndoService>(
              create: (_) =>
                  UndoService(changes: session.repository.dataChangedStream),
              dispose: (_, service) => service.dispose(),
            ),
            Provider<UIClock>(
              create: (_) => UIClock(),
              dispose: (_, clock) => clock.dispose(),
            ),
          ],
          child: DocketApp(session: session, intro: intro),
        ),
        LockedStage() => GateApp(
          key: gateKey,
          home: RecoveryPage(controller: controller, damaged: false),
        ),
        DamagedStage() => GateApp(
          key: gateKey,
          home: RecoveryPage(controller: controller, damaged: true),
        ),
        BusyStage(:final reason) => GateApp(
          key: gateKey,
          home: BusyPage(reason),
        ),
        FailedStage(:final failure) => GateApp(
          key: gateKey,
          home: StartupFailedPage(failure, retry: controller.launch),
        ),
      };
    },
  );
}

/// The planner's app: its pages over one running [AppSession], with the
/// app lock above them. Once the planner is open, it runs the [AgeCheck].
class DocketApp extends StatefulWidget {
  const DocketApp({required this.session, this.intro, super.key});

  final AppSession session;

  /// What to show over the home screen once it is up.
  final PlannerIntro? intro;

  @override
  State<DocketApp> createState() => _DocketAppState();
}

class _DocketAppState extends State<DocketApp> with WidgetsBindingObserver {
  /// Whether the intro, if any, has ended.
  bool _introEnded = false;

  /// Whether this planner has started the age check.
  bool _ageCheckStarted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.session.appLock.addListener(_startAgeCheckIfDue);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_open()));
  }

  @override
  void dispose() {
    widget.session.appLock.removeListener(_startAgeCheckIfDue);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startAgeCheckIfDue();
      return;
    }
    // Any transition out of the foreground: pending timers won't survive
    // suspension, so run a queued notification sync while we still can.
    // `inactive` (not just `paused`) also covers force-quits from the app
    // switcher, which may never deliver `paused`.
    unawaited(widget.session.repository.flushPendingNotificationSync());
  }

  /// Shows the intro, if any, over the home screen, then lets the age
  /// check start.
  Future<void> _open() async {
    if (widget.intro case final intro?) await _showIntro(intro);
    _introEnded = true;
    _startAgeCheckIfDue();
  }

  /// Starts the age check, once, when nothing of the planner's start is
  /// over it: the intro has ended, the app lock is open, and the app is
  /// active in the foreground. A sheet the check shows then shows over the
  /// planner.
  void _startAgeCheckIfDue() {
    if (_ageCheckStarted || !_introEnded || !mounted) return;
    if (widget.session.appLock.locked) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    _ageCheckStarted = true;
    unawaited(context.read<AgeCheck>().find());
  }

  /// Shows [intro], completing when it ends.
  Future<void> _showIntro(PlannerIntro intro) async {
    final navigator = widget.session.navigatorKey.currentState;
    if (navigator == null) return;
    switch (intro) {
      case ShowNewKey(:final replacement):
        await _showUnseenKey(navigator, replacement: replacement);
      case ReviewBackup(:final document):
        await _reviewBackup(navigator.context, document);
      case KeyNotReplaced():
        ScaffoldMessenger.of(navigator.context).showSnackBar(
          const SnackBar(content: Text(AppStrings.keyNotReplaced)),
        );
    }
  }

  /// Shows the change review for the backup the user chose on the recovery
  /// screen, and says so when it ends without the backup restored.
  Future<void> _reviewBackup(
    BuildContext context,
    Map<String, dynamic> document,
  ) async {
    final restored = await ChangeFlow.restoreFullBackup(
      context,
      widget.session.repository,
      document,
    );
    if (restored || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'The backup wasn’t restored. You can restore it from '
          '${AppStrings.settings} → ${AppStrings.importData}.',
        ),
      ),
    );
  }

  /// Shows the key the user has not been shown, then records that they
  /// have. Should that record fail, the key shows again at the next start.
  Future<void> _showUnseenKey(
    NavigatorState navigator, {
    required bool replacement,
  }) async {
    final controller = widget.session.recoveryKey;
    await navigator.push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => RecoveryKeyPage(
          controller: controller,
          purpose: replacement
              ? RecoveryKeyPurpose.replacedKey
              : RecoveryKeyPurpose.newDatabase,
        ),
      ),
    );
    await controller.markShown();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>().settings;
    final session = widget.session;

    return MaterialApp(
      title: 'On the Docket',
      debugShowCheckedModeBanner: false,
      navigatorKey: session.navigatorKey,
      // A reminder tap's way out through the pages' guards.
      navigatorObservers: [session.navigationRequests],
      theme: AppTheme.build(settings),
      home: MainScreen(
        repository: session.repository,
        openDayRequest: session.openDayRequest,
        sourceProvider: session.sourceProvider,
        settingsRepository: session.settingsRepository,
      ),
      builder: (context, child) => AppLockScreen(
        child: AppTheme.scaled(context, settings, child: child),
      ),
    );
  }
}

/// The app before the planner runs: the recovery screen, the start-up
/// failure screen and the progress screen, in the default appearance.
class GateApp extends StatelessWidget {
  const GateApp({required this.home, super.key});

  final Widget home;

  @override
  Widget build(BuildContext context) {
    final settings = UserSettings.defaults();
    return MaterialApp(
      title: 'On the Docket',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(settings),
      home: home,
      builder: (context, child) =>
          AppTheme.scaled(context, settings, child: child),
    );
  }
}

/// The app's appearance from the settings: the theme, and the scale every
/// text and layout size follows.
abstract final class AppTheme {
  /// Applies the UI Scale setting and the body font's metric correction.
  ///
  /// The body font's metric correction rides the same scale as the UI Scale
  /// setting. Routing it through the textScaler + ScaledLayout pair (rather
  /// than the theme) means ALL text — including hardcoded inline fontSizes
  /// a theme-level factor would miss — and the notebook-grid geometry move
  /// together, keeping ruled layouts aligned. Styles built by
  /// FontOption.textStyle(globalSizeFactor:) divide the factor back out.
  static Widget scaled(
    BuildContext context,
    UserSettings settings, {
    required Widget? child,
  }) {
    final scale = settings.uiScale * _bodyFont(settings).sizeFactor;
    final mediaQuery = MediaQuery.of(context);
    return MediaQuery(
      data: mediaQuery.copyWith(textScaler: TextScaler.linear(scale)),
      child: ScaledLayout(
        factor: scale,
        // The one Scaffold above every route: the ScaffoldMessenger shows
        // its snackbars on the outermost Scaffold, so a snackbar (the Undo
        // among them) is drawn and tappable above the day popup and the
        // editors, wherever it was raised. It does not resize for the
        // keyboard: each route meets the keyboard itself, painting its own
        // background beneath it.
        child: Scaffold(
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: false,
          body: child ?? const SizedBox.shrink(),
        ),
      ),
    );
  }

  static FontOption _bodyFont(UserSettings settings) => FontCatalog.resolve(
    settings.bodyFontId,
    fallback: FontCatalog.defaultBody,
  );

  static ThemeData build(UserSettings settings) {
    final bodyFont = _bodyFont(settings);
    final displayFont = FontCatalog.resolve(
      settings.displayFontId,
      fallback: FontCatalog.defaultDisplay,
    );

    // The default light text theme with the selected body font applied to
    // every style. sizeFactor is handled by the textScaler `scaled` sets,
    // not by the theme.
    final baseTextTheme = bodyFont.textTheme(ThemeData.light().textTheme);

    return ThemeData(
      useMaterial3: true,
      // Covers widgets that bypass textTheme.
      fontFamily: bodyFont.family,
      extensions: [
        DocketTextStyles.fromFont(
          displayFont,
          globalSizeFactor: bodyFont.sizeFactor,
        ),
      ],
      scaffoldBackgroundColor: AppColors.backgroundPrimary,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.accentPrimary,
        surface: AppColors.backgroundPrimary,
      ),
      textTheme: baseTextTheme.copyWith(
        bodyLarge: baseTextTheme.bodyLarge?.copyWith(
          color: AppColors.textPrimary,
        ),
        bodyMedium: baseTextTheme.bodyMedium?.copyWith(
          color: AppColors.textPrimary,
        ),
        bodySmall: baseTextTheme.bodySmall?.copyWith(
          color: AppColors.textSecondary,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return AppColors.accentPrimary;
          }
          return AppColors.borderSubtle;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return AppColors.accentSecondary.withValues(
              alpha: UIConstants.opacityMedium,
            );
          }
          return AppColors.borderSubtle.withValues(
            alpha: UIConstants.opacitySoft,
          );
        }),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.accentPrimary,
          foregroundColor: AppColors.onAccent,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return AppColors.accentPrimary.withValues(
                alpha: UIConstants.opacityLight,
              );
            }
            return Colors.transparent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return AppColors.accentPrimary;
            }
            return AppColors.textSecondary;
          }),
          side: const WidgetStatePropertyAll(
            BorderSide(color: AppColors.borderSubtle),
          ),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.backgroundPrimary,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        titleTextStyle: bodyFont.textStyle(
          fontSize: UIConstants.fontSizeTitle,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
          globalSizeFactor: bodyFont.sizeFactor,
        ),
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: AppColors.cardBackground,
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: AppColors.textPrimary,
        contentTextStyle: TextStyle(color: AppColors.cardBackground),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
