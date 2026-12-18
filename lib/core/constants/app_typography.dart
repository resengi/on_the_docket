import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';
import 'font_catalog.dart';
import 'popup_constants.dart';
import 'ui_constants.dart';

/// Decorative text styles for headers and display text.
///
/// Carried as a [ThemeExtension] (registered in app.dart's `AppTheme.build`)
/// so the display font selected in settings propagates to every consumer
/// through [Theme.of] — including `const` widgets, which would never see
/// a change to a mutable static.
///
/// Body text uses the app-wide `fontFamily` set on [ThemeData] in app.dart.
class DocketTextStyles extends ThemeExtension<DocketTextStyles> {
  const DocketTextStyles({
    required this.displayLarge,
    required this.displayMedium,
    required this.displaySmall,
    required this.sectionHeader,
  });

  /// Builds the standard style set for the given display [font].
  ///
  /// [globalSizeFactor] must be the committed body font's sizeFactor —
  /// it is folded into the app-root textScaler (see app.dart), so every
  /// style built here divides it back out. The net rendered size is
  /// `fontSize × font.sizeFactor × uiScale`.
  factory DocketTextStyles.fromFont(
    FontOption font, {
    required double globalSizeFactor,
  }) {
    TextStyle style(double fontSize) => font.textStyle(
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      color: AppColors.textPrimary,
      globalSizeFactor: globalSizeFactor,
    );

    return DocketTextStyles(
      displayLarge: style(28),
      displayMedium: style(20),
      displaySmall: style(UIConstants.fontSizeMedium),
      sectionHeader: style(15),
    );
  }

  final TextStyle displayLarge;
  final TextStyle displayMedium;
  final TextStyle displaySmall;

  /// Section headers within the day popup.
  final TextStyle sectionHeader;

  @override
  DocketTextStyles copyWith({
    TextStyle? displayLarge,
    TextStyle? displayMedium,
    TextStyle? displaySmall,
    TextStyle? sectionHeader,
  }) {
    return DocketTextStyles(
      displayLarge: displayLarge ?? this.displayLarge,
      displayMedium: displayMedium ?? this.displayMedium,
      displaySmall: displaySmall ?? this.displaySmall,
      sectionHeader: sectionHeader ?? this.sectionHeader,
    );
  }

  @override
  DocketTextStyles lerp(ThemeExtension<DocketTextStyles>? other, double t) {
    if (other is! DocketTextStyles) return this;
    return DocketTextStyles(
      displayLarge: TextStyle.lerp(displayLarge, other.displayLarge, t)!,
      displayMedium: TextStyle.lerp(displayMedium, other.displayMedium, t)!,
      displaySmall: TextStyle.lerp(displaySmall, other.displaySmall, t)!,
      sectionHeader: TextStyle.lerp(sectionHeader, other.sectionHeader, t)!,
    );
  }
}

/// Convenience accessor keeping call sites short:
/// `AppTypography.of(context).sectionHeader`.
abstract final class AppTypography {
  static DocketTextStyles of(BuildContext context) =>
      Theme.of(context).extension<DocketTextStyles>()!;

  /// [DocketTextStyles.sectionHeader] with its line height pinned to one
  /// notebook ruled row.
  ///
  /// The multiplier is derived from the style's actual fontSize — which
  /// carries the display font's sizeFactor — rather than the nominal size,
  /// so the header stays on the ruling grid whichever header font is
  /// selected. Row height and rendered text then scale by the same
  /// app-root factor (see ScaledLayout and app.dart), keeping them aligned.
  static TextStyle ruledSectionHeader(BuildContext context) {
    final style = of(context).sectionHeader;
    // fontSize is always concrete: DocketTextStyles.fromFont builds every
    // style with an explicit size.
    return style.copyWith(
      height: PopupConstants.notebookLineHeight / style.fontSize!,
    );
  }

  /// A recovery key's characters in [fontSize]: monospaced, so its groups
  /// line up and each character stands apart.
  static TextStyle recoveryKey({required double fontSize}) => TextStyle(
    fontFamily: 'Courier',
    fontFamilyFallback: const ['monospace'],
    fontSize: fontSize,
    letterSpacing: UIConstants.recoveryKeyLetterSpacing,
  );

  /// A title in [color] (ink by default), greyed and struck through once
  /// [struck]: a cancelled occurrence on every surface, a completed task.
  static TextStyle title({
    required double fontSize,
    required bool struck,
    FontWeight? fontWeight,
    Color color = AppColors.textPrimary,
  }) => TextStyle(
    fontSize: fontSize,
    fontWeight: fontWeight,
    color: struck ? AppColors.textSecondary : color,
    decoration: struck ? TextDecoration.lineThrough : null,
  );
}
