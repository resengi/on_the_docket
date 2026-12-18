import 'package:local_auth/local_auth.dart';

/// How a device-owner check ended.
enum OwnerCheckResult {
  /// Face ID, Touch ID or the passcode confirmed the device owner.
  passed,

  /// The check did not confirm the owner: the user cancelled, the system
  /// interrupted the check, it failed, or another check was already
  /// showing.
  notPassed,

  /// The device has no passcode, so nothing can confirm its owner.
  noPasscode,
}

/// Confirms that the person holding the device is its owner: Face ID or
/// Touch ID, falling back to the device passcode.
abstract final class DeviceOwnerCheck {
  static final LocalAuthentication _auth = LocalAuthentication();

  /// Whether a check is showing.
  static bool _running = false;

  /// Asks for Face ID, Touch ID or the passcode, showing [reason] where
  /// the system prompt has room for it.
  ///
  /// One check shows at a time: asked while one is showing, as by a
  /// second tap, it ends [OwnerCheckResult.notPassed] without asking.
  static Future<OwnerCheckResult> run(String reason) async {
    if (_running) return OwnerCheckResult.notPassed;
    _running = true;
    try {
      final passed = await _auth.authenticate(localizedReason: reason);
      return passed ? OwnerCheckResult.passed : OwnerCheckResult.notPassed;
    } on LocalAuthException catch (e) {
      return e.code == LocalAuthExceptionCode.noCredentialsSet
          ? OwnerCheckResult.noPasscode
          : OwnerCheckResult.notPassed;
    } finally {
      _running = false;
    }
  }
}
