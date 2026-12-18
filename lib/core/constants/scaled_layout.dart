import 'package:flutter/widgets.dart';
import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';

import 'popup_constants.dart';
import 'ui_constants.dart';

/// Provides the app-wide layout scale factor and pre-computed scaled
/// layout values to the widget tree.
///
/// [factor] is the composite scale that app.dart also feeds the root
/// [MediaQuery.textScaler]: the UI Scale setting multiplied by the body
/// font's sizeFactor. Text scaling is handled by that textScaler; this
/// widget provides the matching scaled CONTAINER heights so that
/// fixed-geometry layouts (notebook grid, calendar cells, event timeline)
/// grow in lockstep with the text.
///
/// Usage: `ScaledLayout.of(context).notebookLineHeight`
class ScaledLayout extends InheritedWidget {
  const ScaledLayout({required this.factor, required super.child, super.key})
    : notebookLineHeight = PopupConstants.notebookLineHeight * factor,
      compactButtonHeight = UIConstants.compactButtonHeight * factor,
      chipHeight = UIConstants.chipHeight * factor,
      hourSlotHeight = PopupConstants.hourSlotHeight * factor,
      timelineMaxHeight = PopupConstants.timelineMaxHeight * factor,
      decisionLabelWidth = UIConstants.decisionLabelWidth * factor,
      decisionCellMinHeight = UIConstants.decisionCellMinHeight * factor,
      decisionStripMinHeight = UIConstants.decisionStripMinHeight * factor;

  /// The composite scale factor (1.0 = default, 1.3 = 130%, etc).
  final double factor;

  /// Scaled notebook row height. Default 32.0.
  final double notebookLineHeight;

  /// Scaled compact button/row height. Default 32.0.
  final double compactButtonHeight;

  /// Scaled chip height. Default 28.0.
  final double chipHeight;

  /// Scaled hour slot height for event timeline. Default 48.0.
  final double hourSlotHeight;

  /// Scaled height of the event timeline's viewport. Default 240.0.
  final double timelineMaxHeight;

  /// The review's decision rows: the field column's width and the cells'
  /// least heights, scaled with the text they hold.
  final double decisionLabelWidth;
  final double decisionCellMinHeight;
  final double decisionStripMinHeight;

  /// Convenience: scaled compact button minimum size.
  Size get compactButtonMinSize => Size(0, compactButtonHeight);

  /// Convenience: compact button padding, unscaled (horizontal padding
  /// doesn't need to scale with text).
  EdgeInsets get compactButtonPadding => UIConstants.compactButtonPadding;

  /// The rendered extent (width and height) of a [HandDrawnStatusSquare]
  /// whose painted size is [paintedSize]: the painted square scales with
  /// [factor], while the tap-target padding on each side does not. Rows
  /// that lay content beside a square, or size a box to one, derive
  /// their geometry from this rather than restating the formula.
  double statusSquareExtent(double paintedSize) =>
      paintedSize * factor + 2 * HandDrawnDefaults.statusSquareTapPadding;

  /// The height of a task row's main line, [verticalPadding] above and below
  /// its status square: the buttons a swipe reveals take it, so they overlay
  /// the right end of that line, centred on it.
  double taskRowLineHeight(double verticalPadding) =>
      2 * verticalPadding +
      statusSquareExtent(UIConstants.taskStatusSquareSize);

  static ScaledLayout of(BuildContext context) {
    final result = context.dependOnInheritedWidgetOfExactType<ScaledLayout>();
    assert(result != null, 'No ScaledLayout found in context');
    return result!;
  }

  @override
  bool updateShouldNotify(ScaledLayout oldWidget) => factor != oldWidget.factor;
}
