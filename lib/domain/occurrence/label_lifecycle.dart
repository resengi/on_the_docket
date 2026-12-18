/// The label lifecycle. Label assignment references label identity, never
/// a copy of its name or color, so renaming or recoloring a label needs no
/// cascade. Deleting one clears its identity from every place it can be
/// assigned: the definition's fields, forward rules and single-anchor
/// pins. A rule or pin naming the deleted label becomes an explicit clear,
/// so where it applied it gives no label rather than letting the label
/// beneath it show through.
///
/// Each function that clears a label returns the same instance when
/// nothing referenced the label, so callers write only what changed.
///
/// Pure Dart: no Flutter imports.
library;

import '../../data/models/definition_base.dart';
import '../../data/models/occurrence_records.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/models/series_rule.dart';

abstract final class LabelLifecycle {
  /// Every label id [definition]'s fields and label rules name, and the
  /// pins of [records].
  static Set<String> labelsNamedBy(
    DefinitionBase definition, [
    Iterable<OccurrenceRecord> records = const [],
  ]) => {
    ?definition.fields.labelId,
    for (final rule in definition.recurring?.rules ?? const <SeriesRule>[])
      if (rule.value case final String id when rule.field == RuleField.labelId)
        id,
    ...labelsPinnedBy(records),
  };

  /// Every label id the pins of [records] name.
  static Set<String> labelsPinnedBy(Iterable<OccurrenceRecord> records) => {
    for (final r in records)
      if (r.intents.pins[PinField.labelId] case final String id) id,
  };

  /// [d] with the label cleared from its fields and turned into an
  /// explicit clear in its rules; the same instance when nothing
  /// referenced it.
  static DefinitionBase definitionWithoutLabel(
    DefinitionBase d,
    String labelId,
  ) {
    var out = d;
    if (d.fields.labelId == labelId) {
      out = out.withFields(d.fields.withPins({PinField.labelId: null}));
    }
    if (d.recurring case final s?) {
      final rules = rulesWithoutLabel(s.rules, labelId);
      if (!identical(rules, s.rules)) {
        out = out.withSchedule(
          s.withChain(recurrence: s.recurrence, rules: rules),
        );
      }
    }
    return out;
  }

  /// [rules] with every label rule assigning [labelId] turned into an
  /// explicit clear; the same list when none did.
  static List<SeriesRule> rulesWithoutLabel(
    List<SeriesRule> rules,
    String labelId,
  ) {
    if (!rules.any((r) => r.field == RuleField.labelId && r.value == labelId)) {
      return rules;
    }
    return [
      for (final r in rules)
        if (r.field == RuleField.labelId && r.value == labelId)
          SeriesRule(
            id: r.id,
            startDate: r.startDate,
            endDate: r.endDate,
            field: r.field,
            value: null,
          )
        else
          r,
    ];
  }

  /// [intents] with a label pin to [labelId] turned into an explicit
  /// clear; the same instance when there is none.
  static OccurrenceIntents intentsWithoutLabel(
    OccurrenceIntents intents,
    String labelId,
  ) {
    if (intents.pins[PinField.labelId] != labelId) {
      return intents;
    }
    return intents.withPin(PinField.labelId, null);
  }

  static OccurrenceRecord recordWithoutLabel(
    OccurrenceRecord r,
    String labelId,
  ) {
    final intents = intentsWithoutLabel(r.intents, labelId);
    if (identical(intents, r.intents)) {
      return r;
    }
    return r.withIntents(intents);
  }
}
