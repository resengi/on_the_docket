import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/constants/popup_constants.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../data/repositories/docket_repository.dart';
import 'day_popup.dart';

/// Custom route that expands a calendar cell into the day popup.
class DayPopupRoute extends PageRoute<void> {
  DayPopupRoute({
    required this.sourceRect,
    required this.date,
    required this.repository,
  });

  final Rect sourceRect;
  final DateTime date;
  final DocketRepository repository;

  @override
  Color? get barrierColor => Colors.transparent;
  @override
  String? get barrierLabel => null;
  @override
  bool get barrierDismissible => true;
  @override
  bool get maintainState => true;
  @override
  bool get opaque => false;

  @override
  Duration get transitionDuration => AnimationConstants.popupExpandDuration;
  @override
  Duration get reverseTransitionDuration =>
      AnimationConstants.popupExpandDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return Material(
      type: MaterialType.transparency,
      child: DayPopup(date: date, repository: repository),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return _CellToPopupTransition(
      animation: animation,
      sourceRect: sourceRect,
      child: child,
    );
  }
}

class _CellToPopupTransition extends StatelessWidget {
  const _CellToPopupTransition({
    required this.animation,
    required this.sourceRect,
    required this.child,
  });

  final Animation<double> animation;
  final Rect sourceRect;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final layout = _PopupLayout(context);
    final popupRect = layout.popupRect;

    // Single-phase: cell rect → popup rect with content fade-in at the end.
    final expandAnim = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOut,
    );
    final fadeAnim = CurvedAnimation(
      parent: animation,
      curve: const Interval(0.5, 1.0, curve: Curves.easeIn),
    );

    final rect = Rect.lerp(sourceRect, popupRect, expandAnim.value)!;

    return Stack(
      children: [
        // Scrim — IgnorePointer lets taps pass through to the framework's
        // ModalBarrier which already handles dismissal via barrierDismissible.
        Positioned.fill(
          child: IgnorePointer(
            child: FadeTransition(
              opacity: expandAnim,
              child: Container(
                color: AppColors.scrim.withValues(
                  alpha: UIConstants.opacitySoft,
                ),
              ),
            ),
          ),
        ),
        // Expanding box + content.
        Positioned.fromRect(
          rect: rect,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(
              PopupConstants.popupBorderRadius * expandAnim.value +
                  UIConstants.radiusSmall * (1.0 - expandAnim.value),
            ),
            child: Container(
              color: AppColors.dayPopupBackground,
              child: FadeTransition(opacity: fadeAnim, child: child),
            ),
          ),
        ),
      ],
    );
  }
}

class _PopupLayout {
  _PopupLayout(this.context) {
    _calculate();
  }

  final BuildContext context;

  late final double screenW;
  late final double screenH;
  late final double popupW;
  late final double popupH;
  late final double popupX;
  late final double popupY;

  Rect get popupRect => Rect.fromLTWH(popupX, popupY, popupW, popupH);

  void _calculate() {
    final size = MediaQuery.of(context).size;
    final padding = MediaQuery.of(context).padding;
    final viewInsets = MediaQuery.of(context).viewInsets;

    screenW = size.width;
    screenH = size.height;

    final safeTop = padding.top;
    final bottomSpacing = math.max(
      padding.bottom + AppConstants.navBarHeight,
      viewInsets.bottom,
    );
    final availableH = screenH - safeTop - bottomSpacing;

    popupW = screenW * PopupConstants.popupScreenCoverage;
    popupH = availableH * PopupConstants.popupScreenCoverage;

    popupX = (screenW - popupW) / 2;
    popupY = safeTop + (availableH - popupH) / 2;
  }
}
