import 'package:flutter/widgets.dart';

/// A navigation asked for from outside the open pages — a reminder tap — that
/// must first leave whatever is open. [run] pops to the root through each
/// page's own pop guard and then does the asked thing. A page that refuses to
/// pop takes the request from [PendingNavigations] as its guard starts, and
/// either runs it on once it closes or drops it when the user keeps editing:
/// unsaved work has one rule, the page's.
final class PendingNavigation {
  PendingNavigation(this._atRoot);

  final void Function() _atRoot;

  /// Pops [navigator] to its root through the guards, then runs the
  /// request. Stops at the first page that refuses: one that knows the
  /// request holds it, taken from [requests], and runs it on when it
  /// closes; one that does not drops it.
  Future<void> run(
    NavigatorState navigator,
    PendingNavigations requests,
  ) async {
    requests._pending = this;
    while (navigator.canPop()) {
      final top = requests._top;
      // True on a pop and on a veto alike; the slot and the top route tell
      // them apart.
      if (!await navigator.maybePop()) {
        break;
      }
      if (requests._pending != this) {
        return;
      }
      if (identical(requests._top, top)) {
        break;
      }
    }
    requests._pending = null;
    if (!navigator.canPop()) {
      _atRoot();
    }
  }

  /// Where a request from outside the pages goes: through the open pages'
  /// guards while [navigator] is up; straight to [atRoot] before it exists
  /// (a cold start's replayed tap), when nothing is open to leave.
  static Future<void> route(
    NavigatorState? navigator,
    PendingNavigations requests,
    void Function() atRoot,
  ) async {
    if (navigator == null) {
      atRoot();
      return;
    }
    await PendingNavigation(atRoot).run(navigator, requests);
  }
}

/// The one slot a pending navigation waits in while a page's guard runs: the
/// guard takes it as it starts, so a request never outlives the answer it waits
/// for. Also the navigator's observer, so a request can tell a pop from a veto.
final class PendingNavigations extends NavigatorObserver {
  PendingNavigation? _pending;
  Route<dynamic>? _top;

  /// The waiting request, if any, now the caller's.
  PendingNavigation? take() {
    final p = _pending;
    _pending = null;
    return p;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _top = route;
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _top = previousRoute;
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _top = previousRoute;
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _top = newRoute;
  }
}

/// Whether the route this context sits in is the open one: a page runs a
/// pending navigation, or a follow-up of its own, only while it is.
extension RouteIsOpen on BuildContext {
  bool get routeIsOpen => ModalRoute.of(this)?.isActive ?? false;
}
