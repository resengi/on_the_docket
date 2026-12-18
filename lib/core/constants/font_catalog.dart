import 'package:material_ui/material_ui.dart';

/// A font family selectable in settings.
///
/// All fonts ship as static TTFs in `assets/fonts/`, declared per-weight in
/// pubspec.yaml. Nothing is fetched at runtime.
@immutable
class FontOption {
  const FontOption({
    required this.id,
    required this.label,
    required this.family,
    this.sizeFactor = 1.0,
  });

  /// Stable key persisted in the settings table; a stored id the catalog
  /// does not hold reads as the default font ([FontCatalog.resolve]).
  final String id;

  /// Human-readable name shown in the settings dropdowns.
  final String label;

  /// Family name exactly as declared in pubspec.yaml (no spaces, by this
  /// project's convention).
  final String family;

  /// Corrects fonts whose internal metrics render visibly smaller or larger
  /// than average at the same nominal fontSize (e.g. Gaegu's Latin glyphs
  /// are sized to harmonize with Hangul, so it needs an upward correction
  /// to match other fonts' apparent size). Applied on top of any
  /// user-facing UI scale. Keep values modest (~0.85–1.25) — this is a
  /// metric correction, not a zoom control; UI Scale is the zoom control.
  ///
  /// When this font is the committed BODY font, the factor is folded into
  /// the app-root textScaler + ScaledLayout (see app.dart), so text and
  /// notebook-grid geometry scale together.
  final double sizeFactor;

  /// A [TextStyle] in this font.
  ///
  /// [fontSize] is multiplied by this font's [sizeFactor] and divided by
  /// [globalSizeFactor]. The division exists because the committed body
  /// font's factor is folded into the app-root textScaler (see app.dart),
  /// which multiplies *all* rendered text — so an explicitly-constructed
  /// style must divide that global factor back out or it is applied twice.
  /// Pass the committed body font's [sizeFactor] as [globalSizeFactor];
  /// the net rendered size is then `fontSize × this.sizeFactor × uiScale`.
  ///
  /// A null [fontSize] stays null (the style inherits its size and cannot
  /// be scaled here) — prefer passing an explicit size when either factor
  /// may be non-1.0.
  TextStyle textStyle({
    double? fontSize,
    FontWeight? fontWeight,
    FontStyle? fontStyle,
    Color? color,
    double? height,
    double globalSizeFactor = 1.0,
  }) {
    final scaledSize = fontSize == null
        ? null
        : fontSize * sizeFactor / globalSizeFactor;
    return TextStyle(
      fontFamily: family,
      fontSize: scaledSize,
      fontWeight: fontWeight,
      fontStyle: fontStyle,
      color: color,
      height: height,
    );
  }

  /// [base] with every style rendered in this font.
  ///
  /// Deliberately does NOT apply [sizeFactor]: when this font is the body
  /// font, its factor is folded into the app-root textScaler (see
  /// app.dart), which already scales every rendered style — including
  /// text with hardcoded inline fontSizes that a theme-level factor would
  /// miss. Applying the factor here as well would double it.
  TextTheme textTheme(TextTheme base) => base.apply(fontFamily: family);
}

/// Registry of every font the user can pick from.
///
/// Every family is static per-weight TTFs from Google Fonts under
/// `assets/fonts/` with its OFL text, declared in pubspec.yaml (weights
/// 400/500/600/700 and italics where available; the app leans on w500 and
/// w600) and registered in main.dart's [LicenseRegistry] block. Flutter
/// matches `fontWeight` against per-weight assets and does not drive
/// variable-font axes.
abstract final class FontCatalog {
  static const FontOption nunito = FontOption(
    id: 'nunito',
    label: 'Nunito',
    family: 'Nunito',
  );

  static const FontOption playfairDisplay = FontOption(
    id: 'playfair',
    label: 'Playfair Display',
    family: 'PlayfairDisplay',
  );

  static const FontOption gaegu = FontOption(
    id: 'gaegu',
    label: 'Gaegu',
    family: 'Gaegu',
    sizeFactor: 1.25,
  );

  static const FontOption shantellSans = FontOption(
    id: 'shantell_sans',
    label: 'Shantell Sans',
    family: 'ShantellSans',
  );

  static const FontOption mali = FontOption(
    id: 'mali',
    label: 'Mali',
    family: 'Mali',
  );

  static const FontOption playpenSans = FontOption(
    id: 'playpen_sans',
    label: 'Playpen Sans',
    family: 'PlaypenSans',
  );

  /// Every selectable font, in dropdown order.
  ///
  /// Known limitations, accepted by design: Gaegu and Playpen Sans have no
  /// italics (italic text renders upright), and Gaegu is declared only at
  /// weights 400 and 700, so the app's w500/w600 text in Gaegu snaps to the
  /// nearest declared weight.
  static const List<FontOption> all = [
    nunito,
    playfairDisplay,
    gaegu,
    shantellSans,
    mali,
    playpenSans,
  ];

  /// The fonts of `UserSettings.defaults()`, and the fallbacks the app
  /// passes to [resolve].
  static const FontOption defaultBody = mali;
  static const FontOption defaultDisplay = gaegu;

  /// The catalog's option with [id], or [fallback] when it holds none.
  static FontOption resolve(String id, {required FontOption fallback}) {
    for (final option in all) {
      if (option.id == id) return option;
    }
    return fallback;
  }
}
