import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../data/models/user_settings.dart';
import '../../data/repositories/settings_repository.dart';
import 'device_owner_check.dart';
import 'platform_bridge.dart';

/// Asks the person holding the device to show they own it, with [reason]
/// where the system prompt has room for it.
typedef OwnerCheck = Future<OwnerCheckResult> Function(String reason);

/// Reads a clock that counts while the device sleeps and that setting the
/// date and time doesn't move.
typedef ElapsedClock = Future<Duration> Function();

/// The app lock: when its setting is on, the planner is covered from launch
/// and after the app has spent the grace period out of the foreground,
/// until Face ID, Touch ID or the device passcode confirms the owner.
///
/// One lock serves the app's whole run, through every planner the root
/// starts: each planner [attach]es its settings while it runs. Between
/// planners, as while the key is replaced, the lock keeps its state and the
/// last planner's setting, so time away then counts too.
///
/// The cover goes on as the app leaves the foreground and comes off by
/// itself when the app returns within the grace period, measured with an
/// [ElapsedClock]. The lock asks for the owner by itself once each time it
/// covers a planner in the foreground: as the planner starts locked, and on
/// each return that leaves it locked. Later attempts come from the lock
/// screen.
///
/// The lock covers the screen only; the database stays open behind it.
class AppLock extends ChangeNotifier with WidgetsBindingObserver {
  AppLock({
    OwnerCheck ownerCheck = DeviceOwnerCheck.run,
    ElapsedClock clock = PlatformBridge.elapsedTime,
  }) : _ownerCheck = ownerCheck,
       _clock = clock,
       _away = _isAway(WidgetsBinding.instance.lifecycleState) {
    WidgetsBinding.instance.addObserver(this);
  }

  final OwnerCheck _ownerCheck;
  final ElapsedClock _clock;

  /// The running planner's settings; null between planners.
  SettingsRepository? _settings;
  StreamSubscription<UserSettings>? _settingsSubscription;

  /// The app lock setting and grace period of the planner running, or of
  /// the last one between planners.
  bool _enabled = false;
  AppLockGrace _grace = AppLockGrace.immediately;

  /// No owner has been confirmed when the app starts.
  bool _locked = true;
  bool _checking = false;
  bool _passcodeRemoved = false;

  /// Whether the lock is to ask for the owner by itself at the next chance.
  bool _askPending = false;

  /// Whether the app is out of the foreground: hidden or paused, and not
  /// yet resumed.
  bool _away;

  /// How many times the app has left the foreground: an answer that comes
  /// after a later departure is not for the return it began in.
  int _departures = 0;

  /// When the app left with the planner uncovered, which it may come back
  /// to within the grace period; null otherwise. The time is null when the
  /// clock could not be read.
  Future<Duration?>? _leftAt;

  /// Whether the planner is covered.
  bool get locked => _locked;

  /// Whether the last check found that the device has no passcode, so the
  /// lock cannot confirm the owner: [continueWithoutLock] is the way on.
  bool get passcodeRemoved => _passcodeRemoved;

  /// Follows [settings], those of the planner starting, until [detach].
  /// [ownerConfirmed] says the user has just shown they own the planner,
  /// as by entering its key; in the foreground, that uncovers it. With the
  /// setting off, the planner is never covered.
  void attach(SettingsRepository settings, {required bool ownerConfirmed}) {
    if (_settings != null) {
      throw StateError('The lock follows a planner already.');
    }
    _settings = settings;
    _settingsSubscription = settings.settingsStream.listen(_follow);
    if (ownerConfirmed && !_away) _locked = false;
    _follow(settings.currentSettings);
    if (_locked) {
      _askPending = true;
      // After the frame that shows the planner's lock screen.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _askIfDue())
        ..ensureVisualUpdate();
    }
    notifyListeners();
  }

  /// Stops following the planner's settings as it closes.
  Future<void> detach() async {
    final subscription = _settingsSubscription;
    _settings = null;
    _settingsSubscription = null;
    await subscription?.cancel();
  }

  /// Asks for Face ID, Touch ID or the passcode, and uncovers the planner
  /// when it confirms the owner. Does nothing while a check is running. An
  /// answer that comes while the app is away, or after it has left again,
  /// leaves the planner covered.
  Future<void> unlock() async {
    if (!_locked || _checking) return;
    _checking = true;
    _askPending = false;
    final departures = _departures;
    final OwnerCheckResult result;
    try {
      result = await _ownerCheck('Unlock On the Docket');
    } finally {
      _checking = false;
    }
    if (_away || departures != _departures) {
      // A return while the check ran could not ask.
      _askIfDue();
      return;
    }
    _passcodeRemoved = result == OwnerCheckResult.noPasscode;
    if (result == OwnerCheckResult.passed) _locked = false;
    notifyListeners();
  }

  /// Turns the app lock off, which uncovers the planner, once a check found
  /// that the device has no passcode: without one, nothing can confirm the
  /// owner, and anyone holding the unlocked device can already use it.
  /// False, with the planner still covered, when the setting could not be
  /// saved.
  Future<bool> continueWithoutLock() async {
    final settings = _settings;
    if (!_passcodeRemoved || settings == null) {
      throw StateError('No check found the passcode removed.');
    }
    final saved = await settings.saveSettings(
      settings.currentSettings.copyWith(appLockEnabled: false),
    );
    if (saved) _follow(settings.currentSettings);
    return saved;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isAway(state)) {
      _leave();
    } else if (state == AppLifecycleState.resumed) {
      unawaited(_return());
    }
    // Face ID and the passcode prompt make the app inactive without
    // leaving the foreground.
  }

  /// Applies the running planner's lock setting. With it off, nothing is
  /// covered.
  void _follow(UserSettings settings) {
    _enabled = settings.appLockEnabled;
    _grace = settings.appLockGrace;
    if (_enabled || !_locked) return;
    _locked = false;
    _passcodeRemoved = false;
    _askPending = false;
    notifyListeners();
  }

  void _leave() {
    if (_away) return;
    _away = true;
    _departures++;
    if (!_enabled || _locked) return;
    _locked = true;
    _leftAt = _readClock();
    notifyListeners();
  }

  Future<void> _return() async {
    if (!_away) {
      _askIfDue();
      return;
    }
    _away = false;
    final departures = _departures;
    final leftAt = _leftAt;
    _leftAt = null;
    if (leftAt != null) {
      final left = await leftAt;
      final now = await _readClock();
      if (_away || departures != _departures) return;
      if (left != null && now != null && now - left < _grace.duration) {
        _locked = false;
        notifyListeners();
        return;
      }
    }
    if (!_locked) return;
    _askPending = true;
    _askIfDue();
  }

  /// Asks for the owner when the lock is to ask by itself and the system
  /// prompt can show: a planner is covered in the foreground, and no check
  /// is running.
  void _askIfDue() {
    if (!_askPending || !_locked || _checking || _settings == null) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    unawaited(unlock());
  }

  /// The clock's time, or null, with the error reported, when it can't be
  /// read: the planner then stays covered.
  Future<Duration?> _readClock() async {
    try {
      return await _clock();
    } on PlatformException catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'app lock',
          context: ErrorDescription('while reading the time away'),
        ),
      );
      return null;
    }
  }

  static bool _isAway(AppLifecycleState? state) =>
      state == AppLifecycleState.hidden || state == AppLifecycleState.paused;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(detach());
    super.dispose();
  }
}
