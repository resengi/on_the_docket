import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/constants/app_strings.dart';
import '../../data/repositories/data_change_event.dart';

/// A pending undo: what it undoes, and the definition ids the action and
/// its undo touch, so their own change events do not dismiss it.
class UndoAction {
  const UndoAction({
    required this.description,
    required this.onUndo,
    this.definitionIds = const {},
  });

  final String description;
  final Future<void> Function() onUndo;
  final Set<String> definitionIds;
}

/// The app's one pending undo, offered in a snackbar until
/// `AppConstants.undoExpiry`. Registering a new action discards the previous
/// one. A data change event dismisses it unless the event names only
/// definitions in the action's [UndoAction.definitionIds]; a Trash change,
/// or one that does not name its definitions, always dismisses it.
///
/// The SnackBar is drawn on the app's outermost Scaffold (see `DocketApp`),
/// above every route, so it stays tappable while the day popup or an
/// editor is open and outlives the widget that showed it.
class UndoService {
  UndoService({required Stream<DataChangeEvent> changes})
    : _subscription = changes.listen(null) {
    _subscription.onData(_onChange);
  }

  UndoAction? _pendingAction;
  Timer? _expiryTimer;

  /// The undo bar while it is on screen: the messenger it is up on and the
  /// action it offers. A dismissal hides that bar and no other.
  ({ScaffoldMessengerState messenger, UndoAction action})? _bar;
  final StreamSubscription<DataChangeEvent> _subscription;
  bool _undoing = false;

  void _onChange(DataChangeEvent event) {
    final action = _pendingAction;
    if (action == null || _undoing) {
      return;
    }
    final own =
        event.type != DataChangeType.trash &&
        event.definitionIds != null &&
        action.definitionIds.containsAll(event.definitionIds!);
    if (!own) {
      _dismiss();
    }
  }

  void _dismiss() {
    _expiryTimer?.cancel();
    _pendingAction = null;
    _bar?.messenger.hideCurrentSnackBar();
    _bar = null;
  }

  /// Registers a new undo action, discarding any previous one.
  void _register(UndoAction action) {
    _expiryTimer?.cancel();
    _pendingAction = action;

    _expiryTimer = Timer(AppConstants.undoExpiry, _dismiss);
  }

  /// Executes the pending undo action if one exists.
  Future<void> _undo() async {
    final action = _pendingAction;
    if (action == null) {
      return;
    }
    _pendingAction = null;
    _expiryTimer?.cancel();
    _undoing = true;
    try {
      await action.onUndo();
    } finally {
      _undoing = false;
    }
  }

  /// Shows the undo bar, with its "Undo" button, until `AppConstants.undoExpiry`.
  void showUndoSnackbar(BuildContext context, UndoAction action) {
    _register(action);

    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger
        .showSnackBar(
          SnackBar(
            content: Text(action.description),
            // A bar that comes up after its action was dismissed, while it
            // waited for the message it replaced to leave, leaves at once.
            onVisible: () {
              if (_pendingAction != action) {
                messenger.hideCurrentSnackBar();
              } else {
                _bar = (messenger: messenger, action: action);
              }
            },
            action: SnackBarAction(
              label: AppStrings.undo,
              textColor: AppColors.accentPrimary,
              onPressed: _undo,
            ),
          ),
        )
        .closed
        .whenComplete(() {
          // The bar left without a dismissal (swiped away, its Undo pressed):
          // nothing is up for one to hide.
          if (_bar?.action == action) _bar = null;
        });
  }

  void dispose() {
    _subscription.cancel();
    _dismiss();
  }
}
