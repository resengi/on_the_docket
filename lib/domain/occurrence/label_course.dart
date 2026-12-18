/// Where a definition's occurrences can show a label that is listed. A label
/// reaches an occurrence in three ways, each stored: a pin on its anchor's
/// record, else the label rule active on the anchor, else the definition's
/// own label.
///
/// Pure Dart: no Flutter imports, no clock reads.
library;

import 'package:collection/collection.dart';

import '../../data/models/definition_base.dart';
import '../../data/models/occurrence_records.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/models/series_rule.dart';
import '../../shared/utils/date_utils.dart';
import 'schedule_chain.dart';

/// Whether a row that shows [labelId], or no label when null, is listed.
typedef LabelTest = bool Function(String? labelId);

final class LabelCourse {
  LabelCourse._(
    this._own,
    this._rules,
    this._passing,
    this._turns,
    this._pinned,
  ) : _passesFrom = List.filled(_turns.length, null);

  /// The anchors of [definition] on which an occurrence can show a label
  /// that [passes], with the pins of [records].
  factory LabelCourse.where(
    DefinitionBase definition,
    Iterable<OccurrenceRecord> records,
    LabelTest passes,
  ) {
    final own = definition.fields.labelId;
    final rules = [
      for (final rule in definition.recurring?.rules ?? const <SeriesRule>[])
        if (rule.field == RuleField.labelId) rule,
    ];
    final given = {own, for (final rule in rules) rule.value as String?};
    final passing = {
      for (final label in given)
        if (passes(label)) label,
    };
    return LabelCourse._(
      own,
      rules,
      passing,
      passing.isEmpty || passing.length == given.length
          ? const []
          : {
              for (final rule in rules) ...[
                rule.startDate,
                if (rule.endDate case final end?) AppDateUtils.addDays(end, 1),
              ],
            }.sorted(),
      {
        for (final record in records)
          if (record.intents.pins.containsKey(PinField.labelId) &&
              passes(record.intents.pins[PinField.labelId] as String?))
            record.anchorDate,
      }.sorted(),
    );
  }

  final String? _own;
  final List<SeriesRule> _rules;

  /// The labels among the definition's own and its rules' that pass.
  final Set<String?> _passing;

  /// The days on which the active label rule can change, in order: where a
  /// rule begins, and the day after one ends. From one to the next the rules
  /// and the definition give one label. None is kept where every label they
  /// give passes or none does: the answer is then the same on every day.
  final List<DateTime> _turns;

  /// For each of [_turns], whether the label given from it passes, once a
  /// read has asked.
  final List<bool?> _passesFrom;

  /// The anchors pinned to a label that passes, in order.
  final List<DateTime> _pinned;

  /// How many of [days], which are in order, are on or before [day].
  static int _through(List<DateTime> days, DateTime day) =>
      lowerBound(days, AppDateUtils.addDays(day, 1));

  /// Whether the label the rules and the definition give from turn [index]
  /// to the next passes; before the first turn, at -1, that label is the
  /// definition's own.
  bool _given(int index) => index < 0
      ? _passing.contains(_own)
      : _passesFrom[index] ??= _passing.contains(
          switch (ScheduleChain.activeRule(
            _rules,
            _turns[index],
            RuleField.labelId,
          )) {
            null => _own,
            final rule => rule.value,
          },
        );

  /// Whether an occurrence anchored on [day] can show a label that passes:
  /// the day is pinned to one, or the rule active on it, else the
  /// definition, gives one. A day pinned to another label counts where the
  /// rule or the definition gives one: a walk's caller tests each occurrence
  /// by the label it shows.
  bool holds(DateTime day) =>
      _given(_through(_turns, day) - 1) || binarySearch(_pinned, day) >= 0;

  /// The first day on or after [day] that [holds], or null when none does:
  /// [day], or the next turn a passing label is given from, or the next pinned
  /// day, whichever comes first.
  DateTime? onOrAfter(DateTime day) {
    if (holds(day)) {
      return day;
    }
    var turn = _through(_turns, day);
    while (turn < _turns.length && !_given(turn)) {
      turn++;
    }
    final given = turn < _turns.length ? _turns[turn] : null;
    final pinned = _pinned.elementAtOrNull(_through(_pinned, day));
    return given == null || pinned != null && pinned.isBefore(given)
        ? pinned
        : given;
  }

  /// The last day on or before [day] that [holds], or null when none does:
  /// [day], or the last day of the nearest earlier stretch a passing label is
  /// given on, or the last pinned day before it, whichever comes last.
  DateTime? onOrBefore(DateTime day) {
    if (holds(day)) {
      return day;
    }
    // The turn that begins the stretch [day] is in, stepped back to the first
    // that follows a stretch given a passing label.
    var turn = _through(_turns, day) - 1;
    while (turn >= 0 && !_given(turn - 1)) {
      turn--;
    }
    final given = turn < 0 ? null : AppDateUtils.addDays(_turns[turn], -1);
    final before = _through(_pinned, day) - 1;
    final pinned = before < 0 ? null : _pinned[before];
    return given == null || pinned != null && pinned.isAfter(given)
        ? pinned
        : given;
  }
}
