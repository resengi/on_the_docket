import 'package:material_ui/material_ui.dart';

/// Keyboard-dismissal callback shared by every text field in the app.
///
/// `DocketTextField` applies [dismissOnTapOutside] by default; raw
/// [TextField]s opt in by passing it to [TextField.onTapOutside]. Together
/// they keep the app-wide rule: tapping anywhere outside the focused
/// field dismisses the keyboard.
abstract final class KeyboardUtils {
  /// Unfocuses whatever currently holds focus, dismissing the keyboard.
  ///
  /// Matches [TapRegionCallback] so call sites can pass it as a
  /// tear-off: `onTapOutside: KeyboardUtils.dismissOnTapOutside`.
  static void dismissOnTapOutside(PointerDownEvent event) {
    FocusManager.instance.primaryFocus?.unfocus();
  }
}
