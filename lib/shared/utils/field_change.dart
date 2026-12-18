/// Field-level changes for display: the rows a review, a scope picker
/// or the unsaved-work dialog lists, and the two diffs that build them
/// from a draft summary. `FieldChangeList` renders them.
library;

/// A field-level change for display, rendered by `FieldChangeList`.
///
/// Consumed by the review's Summary items, the series-edit scope
/// picker, and the unsaved-work dialog. All values are pre-formatted
/// strings — the renderer doesn't interpret them.
sealed class FieldChange {
  const FieldChange(this.field);

  final String field;
}

/// A scalar field change. A null [before] means the field had no value; a
/// null [after] means it is being cleared. The renderer shows
/// null ends as a styled "none" placeholder.
final class ValueChange extends FieldChange {
  const ValueChange(super.field, {required this.before, required this.after});

  final String? before;
  final String? after;
}

/// A list-valued field change, grouping its item-level [deltas]. A single
/// delta renders inline beside the field name; multiple deltas render as
/// a field header with one indented row per delta.
final class ListChange extends FieldChange {
  const ListChange(super.field, {required this.deltas});

  final List<ItemDelta> deltas;
}

/// One item-level delta inside a [ListChange].
sealed class ItemDelta {
  const ItemDelta();
}

final class ItemAdded extends ItemDelta {
  const ItemAdded(this.label);

  final String label;
}

final class ItemRemoved extends ItemDelta {
  const ItemRemoved(this.label);

  final String label;
}

final class ItemEdited extends ItemDelta {
  const ItemEdited({required this.before, required this.after});

  final String before;
  final String after;
}

/// One field of a draft summary: what a diff row renders ([display],
/// null meaning the field is unset) and what change detection is judged
/// on ([signature]). The signature carries full content where the
/// display is a summary, so content edits register even when the display
/// value is unchanged.
typedef FieldState = ({String? display, String signature});

/// One item of a list-valued field: [identity] pairs baseline and
/// current versions of the same item (a stable id where one exists, the
/// content signature otherwise), [label] is what a delta row renders,
/// and [signature] is what change detection is judged on.
typedef FieldItem = ({String identity, String label, String signature});

/// Scalar diff: one [ValueChange] per entry whose signature differs
/// between [baseline] and [current], in current-map order, followed by a
/// clearing change for each baseline-only entry.
List<ValueChange> diffFieldStates(
  Map<String, FieldState> baseline,
  Map<String, FieldState> current,
) {
  final changes = <ValueChange>[];
  for (final entry in current.entries) {
    final before = baseline[entry.key];
    if (before == null || before.signature != entry.value.signature) {
      changes.add(
        ValueChange(
          entry.key,
          before: before?.display,
          after: entry.value.display,
        ),
      );
    }
  }
  for (final entry in baseline.entries) {
    if (!current.containsKey(entry.key)) {
      changes.add(
        ValueChange(entry.key, before: entry.value.display, after: null),
      );
    }
  }
  return changes;
}

/// List diff: matches [baseline] and [current] items by [FieldItem]
/// identity (multiset-aware, so duplicate identical items pair off by
/// count) and returns their deltas as a [ListChange], or null when
/// nothing changed.
///
/// A matched pair with differing signatures becomes an [ItemEdited];
/// unmatched current items become [ItemAdded] rows in current order;
/// unmatched baseline items become [ItemRemoved] rows appended after them,
/// grouped by identity in the order each identity first appears in the
/// baseline. Reordering alone produces no deltas.
ListChange? diffFieldItems(
  String field,
  List<FieldItem> baseline,
  List<FieldItem> current,
) {
  final baselineByIdentity = <String, List<FieldItem>>{};
  for (final item in baseline) {
    (baselineByIdentity[item.identity] ??= []).add(item);
  }

  final deltas = <ItemDelta>[];
  final consumed = <String, int>{};
  for (final item in current) {
    final matches = baselineByIdentity[item.identity];
    final used = consumed[item.identity] ?? 0;
    if (matches == null || used >= matches.length) {
      deltas.add(ItemAdded(item.label));
      continue;
    }
    consumed[item.identity] = used + 1;
    final counterpart = matches[used];
    if (counterpart.signature != item.signature) {
      deltas.add(ItemEdited(before: counterpart.label, after: item.label));
    }
  }
  for (final entry in baselineByIdentity.entries) {
    for (var i = consumed[entry.key] ?? 0; i < entry.value.length; i++) {
      deltas.add(ItemRemoved(entry.value[i].label));
    }
  }
  return deltas.isEmpty ? null : ListChange(field, deltas: deltas);
}
