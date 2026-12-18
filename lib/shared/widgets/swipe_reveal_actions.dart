import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_constants.dart';

/// Ancestor scope that enforces "only one row swiped open at a time"
/// across a group of [SwipeRevealActions] descendants, and closes the
/// open row on a press anywhere else in the scope. When a row begins a
/// horizontal drag, any currently-open sibling is closed automatically;
/// a pointer-down anywhere within the scope closes the open row unless
/// the press landed on that row itself (so its revealed buttons, its
/// content taps, and its own drags behave normally).
///
/// Place this once above the list or scrollview that hosts the rows.
/// Without an ancestor scope, rows still function individually but
/// neither the single-open-at-a-time policy nor press-anywhere close is
/// enforced.
class SwipeAutoCloseScope extends StatefulWidget {
  const SwipeAutoCloseScope({required this.child, super.key});

  final Widget child;

  @override
  State<SwipeAutoCloseScope> createState() => _SwipeAutoCloseScopeState();

  static _SwipeAutoCloseScopeState? _maybeOf(BuildContext context) {
    final element = context
        .getElementForInheritedWidgetOfExactType<_ScopeProvider>();
    return (element?.widget as _ScopeProvider?)?.scope;
  }
}

class _SwipeAutoCloseScopeState extends State<SwipeAutoCloseScope> {
  VoidCallback? _currentClose;

  /// The pointer most recently claimed by the open row. Leaf-first
  /// [Listener] dispatch runs the row's listener before the scope's, so
  /// a claim always precedes [_handlePointerDown] for the same press.
  int? _claimedPointer;

  /// Called by the open row for presses on itself, exempting them from
  /// the close-on-press-anywhere rule.
  void claimPointer(int pointer) {
    _claimedPointer = pointer;
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (event.pointer == _claimedPointer) {
      _claimedPointer = null;
      return;
    }
    _claimedPointer = null;
    _currentClose?.call();
  }

  void notifyInteractionStarted(VoidCallback ownCloseCallback) {
    final previous = _currentClose;
    if (previous != null && !identical(previous, ownCloseCallback)) {
      previous();
    }
  }

  void notifyOpened(VoidCallback ownCloseCallback) {
    _currentClose = ownCloseCallback;
  }

  void notifyClosed(VoidCallback ownCloseCallback) {
    if (identical(_currentClose, ownCloseCallback)) {
      _currentClose = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Translucent so presses register here even when no descendant
    // claims the hit — a press on inert space still closes the open row.
    return _ScopeProvider(
      scope: this,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _handlePointerDown,
        child: widget.child,
      ),
    );
  }
}

class _ScopeProvider extends InheritedWidget {
  const _ScopeProvider({required this.scope, required super.child});

  final _SwipeAutoCloseScopeState scope;

  @override
  bool updateShouldNotify(_ScopeProvider oldWidget) =>
      !identical(oldWidget.scope, scope);
}

/// Wraps a row with a horizontal swipe gesture that reveals a
/// [trailing] widget (typically [SkipTrashButtons]) over the child's
/// top-right corner. Swipe left to reveal, swipe right to hide; a press
/// anywhere else in the enclosing [SwipeAutoCloseScope] — or a tap on
/// an inert area of the row itself — closes it (taps on the row's
/// interactive content activate that content instead).
///
/// The reveal is an overlay: [child] keeps its full width and layout
/// at all times, and [trailing] slides in on a layer above it, its
/// occupied width animated from 0 (hidden, clipped) to full
/// (visible). Nothing reflows, so a ruled-row child never re-wraps
/// and its rules keep their length while the actions are open. The
/// trailing widget anchors to the child's top-right and must be sized
/// to one row of the child so the revealed actions overlay the first
/// row only.
///
/// The gesture drag extent is the trailing widget's rendered width, so a
/// compact checklist row with small buttons needs a shorter swipe than a
/// full-width popup row with large buttons.
///
/// When [enabled] is false the wrapper is a pass-through: [child]
/// is rendered directly with no gesture and no trailing widget.
///
/// Pair with a [SwipeAutoCloseScope] ancestor so rows share a
/// single "currently open" slot.
class SwipeRevealActions extends StatefulWidget {
  const SwipeRevealActions({
    required this.child,
    required this.trailing,
    this.enabled = true,
    super.key,
  });

  final Widget child;

  /// The widget revealed by the swipe gesture, overlaid at the
  /// child's top-right. Rendered at its natural size; its occupied
  /// width is animated by the gesture. Size this to one row of the
  /// [child] so it overlays the first row only.
  final Widget trailing;

  /// When false, returns [child] unchanged with no gesture handling.
  final bool enabled;

  static const double _flingVelocityThreshold = 700;
  static const double _positionSnapThreshold = 0.5;

  @override
  State<SwipeRevealActions> createState() => _SwipeRevealActionsState();
}

class _SwipeRevealActionsState extends State<SwipeRevealActions>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// Key attached to the trailing widget's container so we can read
  /// its rendered width after layout. This measured value drives the
  /// gesture-to-controller mapping — no hardcoded sizes.
  final _trailingKey = GlobalKey();

  /// Cached natural width of the trailing widget, measured in a
  /// post-frame callback after [initState] and after each
  /// [didUpdateWidget]. Zero before first layout; drags are no-ops until
  /// measured.
  double _trailingWidth = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: AnimationConstants.swipeSnapDuration,
    )..addStatusListener(_onStatusChanged);
    _measureAfterFrame();
  }

  @override
  void didUpdateWidget(covariant SwipeRevealActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled && _controller.value > 0) {
      _controller.animateTo(0);
    }
    // Re-measure in case the trailing widget changed size (e.g.
    // different SkipTrashButtons size parameter).
    _measureAfterFrame();
  }

  void _measureAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = _trailingKey.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) {
        _trailingWidth = box.size.width;
      }
    });
  }

  @override
  void dispose() {
    _controller
      ..removeStatusListener(_onStatusChanged)
      ..dispose();
    super.dispose();
  }

  void _onStatusChanged(AnimationStatus status) {
    if (!mounted) return;
    final scope = SwipeAutoCloseScope._maybeOf(context);
    if (scope == null) return;
    if (status == AnimationStatus.completed) {
      scope.notifyOpened(_close);
    } else if (status == AnimationStatus.dismissed) {
      scope.notifyClosed(_close);
    }
  }

  void _close() {
    if (!mounted) return;
    if (_controller.value > 0) _controller.animateTo(0);
  }

  // ── Gesture handlers ──────────────────────────────────────────────

  void _onDragStart(DragStartDetails _) {
    SwipeAutoCloseScope._maybeOf(context)?.notifyInteractionStarted(_close);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (_trailingWidth <= 0) return;
    final delta = -details.primaryDelta! / _trailingWidth;
    _controller.value = (_controller.value + delta).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails details) {
    if (_trailingWidth <= 0) return;
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() > SwipeRevealActions._flingVelocityThreshold) {
      _controller.fling(velocity: -velocity / _trailingWidth);
    } else if (_controller.value > SwipeRevealActions._positionSnapThreshold) {
      _controller.animateTo(1);
    } else {
      _controller.animateTo(0);
    }
  }

  void _onDragCancel() {
    if (_controller.value > SwipeRevealActions._positionSnapThreshold) {
      _controller.animateTo(1);
    } else {
      _controller.animateTo(0);
    }
  }

  /// Closes an open reveal on a plain tap. Interactive descendants
  /// (status squares, the revealed buttons, row-level tap targets) sit
  /// deeper in the tree and win the gesture arena, so this fires only
  /// for taps on otherwise-inert areas of the row.
  void _onTap() {
    if (_controller.value > 0) _controller.animateTo(0);
  }

  // ── Build ─────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    return Listener(
      // The open row exempts its own presses from the scope's
      // close-on-press-anywhere rule; leaf-first dispatch guarantees
      // this runs before the scope's listener.
      onPointerDown: (event) {
        if (_controller.value > 0) {
          SwipeAutoCloseScope._maybeOf(context)?.claimPointer(event.pointer);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _onTap,
        onHorizontalDragStart: _onDragStart,
        onHorizontalDragUpdate: _onDragUpdate,
        onHorizontalDragEnd: _onDragEnd,
        onHorizontalDragCancel: _onDragCancel,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            // The child is a non-positioned Stack member, so the wrapper
            // sizes to it; the trailing overlay never affects layout.
            return Stack(
              children: [
                widget.child,
                Positioned(
                  top: 0,
                  right: 0,
                  child: ClipRect(
                    child: Align(
                      alignment: Alignment.centerRight,
                      widthFactor: _controller.value,
                      child: KeyedSubtree(
                        key: _trailingKey,
                        child: widget.trailing,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
