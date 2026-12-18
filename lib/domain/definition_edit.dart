import 'package:collection/collection.dart';
import 'package:recurrence_kit/recurrence_kit.dart';

import '../core/constants/app_strings.dart';
import '../data/json_reader.dart';
import '../data/models/archive_state.dart';
import '../data/models/checklist_item.dart';
import '../data/models/definition_base.dart';
import '../data/models/event_definition.dart';
import '../data/models/occurrence_state.dart';
import '../data/models/pause_window.dart';
import '../data/models/reminder.dart';
import '../data/models/schedule.dart';
import '../data/models/task_definition.dart';
import '../data/services/change_set.dart';
import '../shared/utils/date_utils.dart';
import '../shared/utils/field_change.dart';
import 'definition_write.dart';
import 'occurrence/edit_census.dart';
import 'occurrence/history_diff.dart';
import 'occurrence/schedule_chain.dart';

/// How a changed metadata field on a recurring definition applies.
enum MetadataScope {
  /// A forward rule from today: history keeps the old value.
  applyToFuture,

  /// The base value changes and the field's series-scoped windows are
  /// cleared; single-anchor pins are untouched.
  applyToAll,
}

/// The fields an edit can set on a definition.
enum EditField {
  title,
  description,
  labelId,
  location,
  checklist,
  timing,
  recurrence,
  startDate,

  /// Whether a series' start date is occurrence one even when its pattern
  /// misses it: the base rule's flag, never a dated rule's.
  includeStartDate,
  pausedRanges,
  date,
  reminders,
  archive,

  // The dated histories a series keeps beyond its fields, each settable over a
  // window only: a shift in days or minutes, a duration or span, whether a day
  // is kept as a member, whether days are paused. A range import may state
  // them; a restore states each interval the backup differs on.
  shiftDays,
  shiftMinutes,
  timedDurationMinutes,
  allDaySpanDays,
  kept,
  paused;

  /// Whether a change to this field may carry a window (`from`, `until`):
  /// the fields a series keeps a dated history of.
  bool get isWindowable => switch (this) {
    EditField.title ||
    EditField.description ||
    EditField.labelId ||
    EditField.location ||
    EditField.checklist ||
    EditField.timing ||
    EditField.recurrence ||
    EditField.shiftDays ||
    EditField.shiftMinutes ||
    EditField.timedDurationMinutes ||
    EditField.allDaySpanDays ||
    EditField.kept ||
    EditField.paused => true,
    _ => false,
  };

  /// Whether a change to this field means nothing without a window.
  bool get needsWindow => switch (this) {
    EditField.shiftDays ||
    EditField.shiftMinutes ||
    EditField.timedDurationMinutes ||
    EditField.allDaySpanDays ||
    EditField.kept ||
    EditField.paused => true,
    _ => false,
  };

  /// The metadata field this edit pins, when it is one.
  PinField? get pinField => switch (this) {
    EditField.title => PinField.title,
    EditField.description => PinField.description,
    EditField.labelId => PinField.labelId,
    EditField.location => PinField.location,
    _ => null,
  };

  /// The question field a change to this field is asked and shown as.
  QuestionField get questionField => switch (this) {
    EditField.title => QuestionField.title,
    EditField.description => QuestionField.description,
    EditField.labelId => QuestionField.label,
    EditField.location => QuestionField.location,
    EditField.checklist => QuestionField.checklist,
    EditField.timing => QuestionField.timing,
    EditField.recurrence => QuestionField.pattern,
    EditField.startDate => QuestionField.startDate,
    EditField.date => QuestionField.date,
    EditField.shiftDays || EditField.shiftMinutes => QuestionField.shift,
    EditField.timedDurationMinutes ||
    EditField.allDaySpanDays => QuestionField.duration,
    EditField.kept => QuestionField.kept,
    EditField.paused => QuestionField.paused,
    EditField.reminders => QuestionField.reminders,
    EditField.archive => QuestionField.archive,
    EditField.includeStartDate => QuestionField.firstOccurrence,
    EditField.pausedRanges => QuestionField.pauseRanges,
  };

  /// The field a pin of [pin] sets.
  static EditField ofPin(PinField pin) => switch (pin) {
    PinField.title => EditField.title,
    PinField.description => EditField.description,
    PinField.labelId => EditField.labelId,
    PinField.location => EditField.location,
    PinField.checklist => EditField.checklist,
    PinField.reminders => EditField.reminders,
  };

  /// The history this field states, for the fields a series keeps one of.
  HistoryField? get historyField => switch (this) {
    EditField.title => HistoryField.title,
    EditField.description => HistoryField.description,
    EditField.labelId => HistoryField.labelId,
    EditField.location => HistoryField.location,
    EditField.checklist => HistoryField.checklist,
    EditField.timing => HistoryField.timing,
    EditField.recurrence => HistoryField.pattern,
    EditField.shiftDays => HistoryField.shiftDays,
    EditField.shiftMinutes => HistoryField.shiftMinutes,
    EditField.timedDurationMinutes => HistoryField.timedDurationMinutes,
    EditField.allDaySpanDays => HistoryField.allDaySpanDays,
    EditField.kept => HistoryField.kept,
    EditField.paused => HistoryField.paused,
    _ => null,
  };
}

/// One field set to a value. [sourceKey] says which payload action or
/// form contributed it.
final class FieldEdit {
  const FieldEdit(
    this.field,
    this.value, {
    required this.sourceKey,
    this.from,
    this.until,
  });

  final EditField field;

  /// The window the change applies over: [from] absent means today, or the
  /// anchor while the series has not started; [until] absent means open. The
  /// editors pass only a pattern's from-date; a range import states them; a
  /// restore passes the intervals its history diff found.
  final DateTime? from;
  final DateTime? until;

  bool get isWindowed => from != null || until != null;

  /// Domain-typed by field: `String?` (title, description, labelId,
  /// location), `List<ChecklistItem>`, `OccurrenceTiming`,
  /// `RecurrenceRule`, `DateTime?` (startDate, date), `bool`
  /// (includeStartDate, kept, paused), `int` (shiftDays, shiftMinutes),
  /// `int?` (timedDurationMinutes, allDaySpanDays), `List<PauseWindow>`,
  /// `List<Reminder>`, `ArchiveState?` (archive).
  final Object? value;
  final String sourceKey;

  bool sameValueAs(FieldEdit other) =>
      from == other.from &&
      until == other.until &&
      switch ((value, other.value)) {
        (List<Object?> a, List<Object?> b) =>
          const ListEquality<Object?>().equals(a, b),
        (final a, final b) => a == b,
      };

  /// A value of [field], for people: a history's value as
  /// [HistoryField.describe] writes it (a label by its name when [labelName]
  /// can give one), the other fields' here.
  static String describe(
    EditField field,
    Object? value, {
    LabelName? labelName,
  }) =>
      field.historyField?.describe(value, labelName: labelName) ??
      switch (value) {
        null => '(cleared)',
        DateTime d => AppDateUtils.formatShortDate(d),
        List<PauseWindow> p => AppStrings.plural(p.length, 'pause range'),
        List<Reminder> r =>
          r.isEmpty ? '(none)' : r.map((x) => x.label).join(', '),
        bool b => b ? AppStrings.yes : AppStrings.no,
        ArchiveState a =>
          'Archived ${AppDateUtils.formatShortDate(a.archivedOn)}'
              '${a.hideFromCalendar ? '' : ', completed days shown'}'
              '${a.hideFromAnalytics ? '' : ', counted in analytics'}',
        final v => '$v',
      };
}

/// Two edits setting one field differently: the edit kept so far and the
/// one that differs. Asked as a value question showing each side's value
/// with the answer it stated for the field; answered "after", the
/// differing edit's value and stated answer are chosen.
final class Disagreement {
  const Disagreement(
    this.field, {
    required this.kept,
    required this.other,
    this.change,
    this.deviceOrBackup = false,
    this.before,
    this.after,
    this.bothAllowed = false,
    this.definitionId,
    this.both,
    this.from,
    this.until,
  });

  final EditField field;
  final DefinitionEdit kept;
  final DefinitionEdit other;

  /// The interval of days the two sides differ on (a restore's row); null
  /// for a disagreement that is not dated.
  final DateTime? from;
  final DateTime? until;

  /// The change "Both" chooses (a union), where [bothAllowed].
  final FieldEdit? both;

  /// The one change of [other] this disagreement is about, when [other]
  /// holds several for [field] (a restore's windowed rows); else
  /// [other]'s change for the field.
  final FieldEdit? change;

  /// Whether the two sides are the device's and the backup's (a restore). The
  /// fill buttons set every such decision at once.
  final bool deviceOrBackup;

  /// Labels for the two sides, when the edits' own description is not
  /// the right one (a restore names the values and the dates).
  final String? before;
  final String? after;

  /// Whether both sides can hold at once (a checklist or reminders, as
  /// unions).
  final bool bothAllowed;
  final String? definitionId;

  FieldEdit get otherChange => change ?? other.changes[field]!;

  String get key => 'disagree:${field.name}:${otherChange.sourceKey}';

  ValueQuestion question(String subject, {LabelName? labelName}) =>
      ValueQuestion(
        key: key,
        subject: subject,
        definitionId: definitionId,
        deviceOrBackup: deviceOrBackup,
        field: field.questionField,
        before: before ?? _label(kept, labelName),
        after: after ?? _label(other, labelName),
        bothAllowed: bothAllowed,
        from: from,
        until: until,
      );

  String _label(DefinitionEdit edit, LabelName? labelName) {
    final change = edit.changes[field]!;
    final answer = edit.statedAnswer(field);
    final value = FieldEdit.describe(field, change.value, labelName: labelName);
    return answer == null
        ? '$value (${change.sourceKey})'
        : '$value, $answer (${change.sourceKey})';
  }
}

/// A set of typed changes to one definition — the one meaning of "an edit"
/// shared by the editors and by range import — with the answers the edit
/// states for them: a scope per metadata field it changes, and how a
/// count applies after a recurrence change. Parsed from a payload or
/// built from a form once; merged, subtracted, and chosen as typed values;
/// turned into a definition in one place (`DefinitionWrite.derive` for an
/// existing definition, [create] for a new one).
final class DefinitionEdit {
  DefinitionEdit(
    Map<EditField, FieldEdit> changes, {
    Map<PinField, MetadataScope> scopes = const {},
    this.countResolution,
    List<FieldEdit> windowed = const [],
  }) : changes = Map.unmodifiable(changes),
       scopes = Map.unmodifiable(scopes),
       _windowed = List.unmodifiable(windowed);

  static final DefinitionEdit none = DefinitionEdit(const {});

  /// One change per field, each with its window or none.
  final Map<EditField, FieldEdit> changes;

  /// Changes over explicit windows, any number per field: a restore's
  /// intervals, and a windowed change a disagreement's answer chose.
  final List<FieldEdit> _windowed;

  /// The stated scopes, per metadata field the edit changes.
  final Map<PinField, MetadataScope> scopes;

  /// How a count applies after the recurrence change, when stated.
  final CountResolution? countResolution;

  bool get isEmpty => changes.isEmpty && _windowed.isEmpty;
  bool has(EditField field) => changes.containsKey(field);
  Object? valueOf(EditField field) => changes[field]?.value;

  Set<String> get sourceKeys => {
    for (final c in changes.values) c.sourceKey,
    for (final c in _windowed) c.sourceKey,
  };

  /// The answer stated for [field], for people: its scope, or the count
  /// resolution on the recurrence.
  String? statedAnswer(EditField field) {
    if (field == EditField.recurrence) {
      return switch (countResolution) {
        CountResolution.remaining => 'applies to the remaining occurrences',
        CountResolution.fresh => 'starts the count over from today',
        null => null,
      };
    }
    return switch (scopes[field.pinField]) {
      MetadataScope.applyToAll => 'applies to all occurrences',
      MetadataScope.applyToFuture => 'applies to future occurrences',
      null => null,
    };
  }

  // ── Building ────────────────────────────────────────────────────────

  /// From a range-import action's JSON, read once. Fields the payload does not
  /// mention are absent. Throws [FormatException] on a value that cannot be
  /// read and on input the action cannot take as written: a scope on a field
  /// that is not metadata, not changed or windowed, a window on a field with no
  /// dated history, a `countResolution` without a recurrence change.
  static DefinitionEdit fromPayload(
    Map<String, dynamic> map, {
    required String sourceKey,
  }) {
    final scopes = <PinField, MetadataScope>{};
    for (final entry
        in (JsonReader.optionalMap(map, 'scopes', '') ?? const {}).entries) {
      final field = EditField.values
          .where((f) => f.name == entry.key)
          .firstOrNull
          ?.pinField;
      if (field == null) {
        throw FormatException('scopes.${entry.key}: not a metadata field.');
      }
      switch (entry.value) {
        case 'future':
          scopes[field] = MetadataScope.applyToFuture;
        case 'all':
          scopes[field] = MetadataScope.applyToAll;
        case final other:
          throw FormatException(
            'scopes.${entry.key}: "$other" is not "future" or "all".',
          );
      }
    }
    final countResolution = switch (map['countResolution']) {
      'remaining' => CountResolution.remaining,
      'fresh' => CountResolution.fresh,
      null => null,
      final other => throw FormatException(
        'countResolution "$other" must be "remaining" or "fresh"',
      ),
    };
    // Every field is an object `{value, from?, until?}`; a window on a field
    // that keeps no history is refused.
    final changes = <EditField, FieldEdit>{};
    void set(EditField field, Object? value, Map<String, dynamic> f) {
      final key = field.name;
      final from = JsonReader.optionalDate(f, 'from', key);
      final until = JsonReader.optionalDate(f, 'until', key);
      if (from != null && until != null && until.isBefore(from)) {
        throw FormatException('$key.until: must not precede from');
      }
      if ((from != null || until != null) && !field.isWindowable) {
        throw FormatException('$key.from/until: $key has no dated history.');
      }
      if (field.needsWindow && from == null && until == null) {
        throw FormatException('$key: needs from or until');
      }
      changes[field] = FieldEdit(
        field,
        value,
        sourceKey: sourceKey,
        from: from,
        until: until,
      );
    }

    Map<String, dynamic>? fieldObject(String key) =>
        map.containsKey(key) ? JsonReader.map(map, key, '') : null;

    for (final field in const [
      EditField.title,
      EditField.description,
      EditField.labelId,
      EditField.location,
    ]) {
      if (fieldObject(field.name) case final f?) {
        final v = switch (field) {
          EditField.title => OccurrenceFields.readTitle(f, 'value', field.name),
          EditField.labelId => JsonReader.optionalString(
            f,
            'value',
            field.name,
          ),
          _ => JsonReader.optionalText(f, 'value', field.name),
        };
        set(field, v, f);
      }
    }
    if (fieldObject('checklist') case final f?) {
      set(EditField.checklist, _checklist(f), f);
    }
    if (fieldObject('timing') case final f?) {
      set(
        EditField.timing,
        OccurrenceTiming.fromJson(
          JsonReader.map(f, 'value', 'timing'),
          'timing.value',
        ),
        f,
      );
    }
    if (fieldObject('recurrence') case final f?) {
      set(EditField.recurrence, _recurrence(f), f);
    }
    if (fieldObject('startDate') case final f?) {
      set(EditField.startDate, JsonReader.date(f, 'value', 'startDate'), f);
    }
    if (fieldObject('includeStartDate') case final f?) {
      set(
        EditField.includeStartDate,
        JsonReader.boolean(f, 'value', 'includeStartDate'),
        f,
      );
    }
    if (fieldObject('pausedRanges') case final f?) {
      set(EditField.pausedRanges, _pauses(f), f);
    }
    for (final (field, key) in const [
      (EditField.shiftDays, 'shiftDays'),
      (EditField.shiftMinutes, 'shiftMinutes'),
      (EditField.timedDurationMinutes, 'timedDurationMinutes'),
      (EditField.allDaySpanDays, 'allDaySpanDays'),
    ]) {
      if (fieldObject(key) case final f?) {
        set(field, JsonReader.integer(f, 'value', key), f);
      }
    }
    for (final (field, key) in const [
      (EditField.kept, 'kept'),
      (EditField.paused, 'paused'),
    ]) {
      if (fieldObject(key) case final f?) {
        set(field, JsonReader.boolean(f, 'value', key), f);
      }
    }
    if (fieldObject('date') case final f?) {
      set(EditField.date, JsonReader.optionalDate(f, 'value', 'date'), f);
    }
    if (fieldObject('reminders') case final f?) {
      set(
        EditField.reminders,
        JsonReader.objects(f, 'value', 'reminders', Reminder.fromJson),
        f,
      );
    }
    if (fieldObject('archive') case final f?) {
      set(EditField.archive, _archive(f), f);
    }
    for (final e in scopes.entries) {
      final change = changes.values
          .where((c) => c.field.pinField == e.key)
          .firstOrNull;
      if (change == null) {
        throw FormatException(
          'scopes.${e.key.name}: ${e.key.name} is not changed by this action.',
        );
      } else if (change.isWindowed) {
        throw FormatException(
          'scopes.${e.key.name}: ${e.key.name} has a window, which applies instead.',
        );
      }
    }
    if (countResolution != null && !changes.containsKey(EditField.recurrence)) {
      throw const FormatException(
        'countResolution: applies with a recurrence change only.',
      );
    }
    return DefinitionEdit(
      changes,
      scopes: scopes,
      countResolution: countResolution,
    );
  }

  /// From an editor's form: every field the form controls, as it stands.
  /// A recurring form states [recurrence] (and [startDate] for a new
  /// definition); a one-off form states [date].
  static DefinitionEdit fromForm({
    required bool isTask,
    required String title,
    required String? description,
    required String? labelId,
    required List<Reminder> reminders,
    String? location,
    List<ChecklistItem>? checklist,
    OccurrenceTiming? timing,
    RecurrenceRule? recurrence,
    DateTime? patternFrom,
    DateTime? startDate,
    bool? includeStartDate,
    List<PauseWindow>? pausedRanges,
    DateTime? date,
    ArchiveState? archive,
  }) {
    const key = 'form';
    return DefinitionEdit({
      EditField.title: FieldEdit(EditField.title, title, sourceKey: key),
      EditField.description: FieldEdit(
        EditField.description,
        description,
        sourceKey: key,
      ),
      EditField.labelId: FieldEdit(EditField.labelId, labelId, sourceKey: key),
      if (!isTask)
        EditField.location: FieldEdit(
          EditField.location,
          location,
          sourceKey: key,
        ),
      if (isTask)
        EditField.checklist: FieldEdit(
          EditField.checklist,
          checklist ?? const [],
          sourceKey: key,
        ),
      if (timing != null)
        EditField.timing: FieldEdit(EditField.timing, timing, sourceKey: key),
      if (recurrence != null)
        EditField.recurrence: FieldEdit(
          EditField.recurrence,
          recurrence,
          sourceKey: key,
          from: patternFrom,
        ),
      if (startDate != null)
        EditField.startDate: FieldEdit(
          EditField.startDate,
          startDate,
          sourceKey: key,
        ),
      if (includeStartDate != null)
        EditField.includeStartDate: FieldEdit(
          EditField.includeStartDate,
          includeStartDate,
          sourceKey: key,
        ),
      if (pausedRanges != null)
        EditField.pausedRanges: FieldEdit(
          EditField.pausedRanges,
          pausedRanges,
          sourceKey: key,
        ),
      if (date != null)
        EditField.date: FieldEdit(EditField.date, date, sourceKey: key),
      EditField.reminders: FieldEdit(
        EditField.reminders,
        reminders,
        sourceKey: key,
      ),
      EditField.archive: FieldEdit(EditField.archive, archive, sourceKey: key),
    });
  }

  /// The archive alone: [archive] set archives, null un-archives (a series
  /// then gets the archived span as a pause). Touches nothing else.
  static DefinitionEdit archiving(ArchiveState? archive) => DefinitionEdit({
    EditField.archive: FieldEdit(
      EditField.archive,
      archive,
      sourceKey: 'archive',
    ),
  });

  // ── Composition ─────────────────────────────────────────────────────

  /// This edit's and [other]'s per-field changes as one edit; neither's
  /// windowed list is carried. Fields only one sets are taken with
  /// the answer stated for them; fields both set to the same value are
  /// taken once, with the answer when both state the same one and with
  /// none when they differ (the ordinary question then asks); fields set
  /// differently are disagreements, with this edit's change in the merged
  /// result until one is chosen.
  ({DefinitionEdit edit, List<Disagreement> disagreements}) merge(
    DefinitionEdit other,
  ) {
    final merged = Map<EditField, FieldEdit>.of(changes);
    final mergedScopes = Map<PinField, MetadataScope>.of(scopes);
    var mergedCount = countResolution;
    final disagreements = <Disagreement>[];
    for (final theirs in other.changes.values) {
      final field = theirs.field;
      final mine = merged[field];
      if (mine == null) {
        merged[field] = theirs;
        if (field.pinField case final pin? when other.scopes.containsKey(pin)) {
          mergedScopes[pin] = other.scopes[pin]!;
        }
        if (field == EditField.recurrence) {
          mergedCount = other.countResolution;
        }
      } else if (!mine.sameValueAs(theirs)) {
        disagreements.add(Disagreement(field, kept: this, other: other));
      } else if (field.pinField case final pin?
          when scopes[pin] != other.scopes[pin]) {
        mergedScopes.remove(pin);
      } else if (field == EditField.recurrence &&
          countResolution != other.countResolution) {
        mergedCount = null;
      }
    }
    return (
      edit: DefinitionEdit(
        merged,
        scopes: mergedScopes,
        countResolution: mergedCount,
      ),
      disagreements: disagreements,
    );
  }

  /// Every change that carries a window: the per-field ones that do and
  /// the windowed list, in field order.
  List<FieldEdit> get windowed =>
      [...changes.values.where((c) => c.isWindowed), ..._windowed]
        ..sort((a, b) => a.field.index.compareTo(b.field.index));

  /// This edit less its windowed changes: what applies forward from today
  /// in the derivation, the windowed ones being written over their own
  /// windows.
  DefinitionEdit get forwardOnly => windowed.isEmpty
      ? this
      : DefinitionEdit(
          {
            for (final e in changes.entries)
              if (!e.value.isWindowed) e.key: e.value,
          },
          scopes: scopes,
          countResolution: countResolution,
        );

  /// Without the changes contributed by [keys] and the answers stated
  /// for them; this edit itself when none of its changes came from them.
  DefinitionEdit without(Set<String> keys) {
    if (!sourceKeys.any(keys.contains)) {
      return this;
    }
    final kept = {
      for (final entry in changes.entries)
        if (!keys.contains(entry.value.sourceKey)) entry.key: entry.value,
    };
    return DefinitionEdit(
      kept,
      scopes: {
        for (final e in scopes.entries)
          if (kept.keys.any((f) => f.pinField == e.key)) e.key: e.value,
      },
      countResolution: kept.containsKey(EditField.recurrence)
          ? countResolution
          : null,
      windowed: [
        for (final c in _windowed)
          if (!keys.contains(c.sourceKey)) c,
      ],
    );
  }

  /// With [from]'s change for [field] — [change] when given, else the
  /// per-field one — and the answer it states for it. A windowed change
  /// joins the windowed list, replacing one with the same source.
  DefinitionEdit choosing(
    EditField field, {
    required DefinitionEdit from,
    FieldEdit? change,
  }) {
    final chosen = change ?? from.changes[field]!;
    if (chosen.isWindowed) {
      return DefinitionEdit(
        {
          for (final e in changes.entries)
            if (e.key != field) e.key: e.value,
        },
        scopes: scopes,
        countResolution: countResolution,
        windowed: [
          for (final c in _windowed)
            if (c.sourceKey != chosen.sourceKey) c,
          chosen,
        ],
      );
    }
    final pin = field.pinField;
    return DefinitionEdit(
      {...changes, field: chosen},
      scopes: pin == null
          ? scopes
          : {
              for (final e in scopes.entries)
                if (e.key != pin) e.key: e.value,
              if (from.scopes.containsKey(pin)) pin: from.scopes[pin]!,
            },
      countResolution: field == EditField.recurrence
          ? from.countResolution
          : countResolution,
      windowed: _windowed,
    );
  }

  // ── Applying ────────────────────────────────────────────────────────

  /// Input the target cannot take: the one list the range import consults
  /// before building or planning. An action stating any of it is skipped with
  /// the reasons, each named with the key of the payload action that stated it.
  /// A location on a task; a checklist on an event; an end on a task's time or
  /// a length on a task, windowed or not; a date on a series, beside a
  /// recurrence on a create, or on a one-off made recurring; a start date, the
  /// first-occurrence flag or pause ranges on an item that is no series and
  /// gains no recurrence; an archive on a create; a window on a create's or a
  /// one-off's field, which has no dated history. [existing] is the item an
  /// update changes, null for a create.
  List<({String key, String message})> refusedBy({
    required bool isTask,
    DefinitionBase? existing,
  }) {
    final series = existing?.isRecurring ?? false;
    final recurringAfter = series || has(EditField.recurrence);
    String? reason(FieldEdit c) => switch (c.field) {
      EditField.location when isTask => 'location does not apply to a task.',
      EditField.checklist when !isTask =>
        'checklist does not apply to an event.',
      EditField.timing when isTask && !(c.value as OccurrenceTiming).isPoint =>
        'end time does not apply to a task.',
      EditField.timedDurationMinutes || EditField.allDaySpanDays when isTask =>
        '${c.field.name} does not apply to a task.',
      EditField.date when recurringAfter =>
        existing != null && !series
            ? 'date does not apply to an item made recurring; its day is the start.'
            : 'date does not apply to a recurring item.',
      EditField.startDate ||
      EditField.includeStartDate ||
      EditField.pausedRanges when !recurringAfter =>
        '${c.field.name} applies to a series.',
      EditField.archive when existing == null =>
        'archive does not apply to a new item; archive it once it exists.',
      _ when c.isWindowed && !series =>
        '${c.field.name}.from/until: only an existing series has a dated history.',
      _ => null,
    };
    return [
      for (final c in [...changes.values, ..._windowed])
        if (reason(c) case final message?) (key: c.sourceKey, message: message),
    ];
  }

  /// A new definition from this edit alone. A recurrence makes it
  /// recurring from the stated start date or [today]; without one it is a
  /// one-off on its date. Fields the edit does not set take their
  /// defaults: no pauses, no reminders, all-day. Throws [FormatException]
  /// when a required field is missing or the series would place no
  /// occurrence.
  DefinitionBase create({required bool isTask, required DateTime today}) {
    T pick<T>(EditField field, T fallback) =>
        has(field) ? valueOf(field) as T : fallback;
    final title = pick<String?>(EditField.title, null) ?? '';
    final description = pick<String?>(EditField.description, null);
    final labelId = pick<String?>(EditField.labelId, null);
    final reminders = pick<List<Reminder>>(EditField.reminders, const []);
    final recurrence = pick<RecurrenceRule?>(EditField.recurrence, null)
        ?.copyWith(
          includeStartDate: pick<bool>(EditField.includeStartDate, false),
        );
    final start = pick<DateTime?>(EditField.startDate, null) ?? today;
    final pauses = pick<List<PauseWindow>>(EditField.pausedRanges, const []);
    final date = pick<DateTime?>(EditField.date, null);
    // A document without a timing is all-day, for either kind.
    final timing = pick<OccurrenceTiming>(EditField.timing, AllDayTiming());

    final Schedule schedule;
    if (recurrence != null) {
      final RecurringSchedule series;
      try {
        series = RecurringSchedule(
          startDate: start,
          recurrence: recurrence,
          rules: const [],
          pausedRanges: pauses,
        );
      } on ArgumentError catch (e) {
        throw FormatException('${e.message}');
      }
      schedule = series;
    } else if (date != null) {
      schedule = OneOffSchedule(date: date);
    } else {
      throw FormatException(
        isTask
            ? 'a task needs a date or a recurrence'
            : 'an event needs a date or a recurrence',
      );
    }

    final DefinitionBase out = isTask
        ? TaskDefinition.create(
            fields: TaskFields(
              title: title,
              description: description,
              labelId: labelId,
              checklist: pick<List<ChecklistItem>>(
                EditField.checklist,
                const [],
              ),
            ),
            timing: timing,
            schedule: schedule,
            reminders: reminders,
          )
        : EventDefinition.create(
            fields: EventFields(
              title: title,
              description: description,
              labelId: labelId,
              location: pick<String?>(EditField.location, null),
            ),
            timing: timing,
            schedule: schedule,
            reminders: reminders,
          );
    // A series that would place no occurrence is never written.
    DefinitionWrite.requireOccurrences(out);
    return out;
  }

  /// The review's rows for this edit of [existing]: one per field edit, the
  /// field's name with its window, "before" read from [existing] on the day the
  /// change applies from (its window's first day; [today]; the start date for
  /// an undated pattern on a series not yet started), "after" the edit's value.
  /// A history's values are written as the restore writes them, the other
  /// fields' as the edit describes its own; an absent value is the renderer's
  /// "none".
  List<FieldChange> rowsAgainst(
    DefinitionBase existing,
    DateTime today, {
    LabelName? labelName,
  }) {
    String? describe(EditField field, Object? value) => value == null
        ? null
        : FieldEdit.describe(field, value, labelName: labelName);
    DateTime from(FieldEdit c) =>
        c.from ??
        ((c.field == EditField.recurrence || c.until != null) &&
                existing.recurring != null
            ? DefinitionWrite.appliesFrom(existing.recurring!, today)
            : today);
    Object? before(FieldEdit c) => switch (c.field.historyField) {
      final h? => HistoryDiff.valueOn(h, existing, from(c)),
      null => switch (c.field) {
        EditField.startDate => existing.recurring?.startDate,
        EditField.includeStartDate =>
          existing.recurring?.recurrence.includeStartDate,
        EditField.pausedRanges => existing.recurring?.pausedRanges,
        EditField.date => existing.oneOff?.date,
        EditField.reminders => existing.reminders,
        EditField.archive => existing.archive,
        _ => null,
      },
    };
    return [
      for (final c in [...changes.values, ..._windowed])
        ValueChange(
          [
            c.field.questionField.heading,
            ?AppDateUtils.describeInterval(c.from, c.until),
          ].join(' '),
          before: describe(c.field, before(c)),
          after: describe(c.field, c.value),
        ),
    ];
  }

  /// The metadata fields this edit changes on [existing]'s effective state
  /// on [today] — the ones a scope question can apply to.
  Set<PinField> changedMetadata(DefinitionBase existing, DateTime today) {
    final current = ScheduleChain.seriesStateOn(existing, today).fields;
    return {
      for (final c in changes.values)
        if (c.field.pinField != null)
          if (switch (c.field) {
            EditField.title => c.value != current.title,
            EditField.description => c.value != current.description,
            EditField.labelId => c.value != current.labelId,
            EditField.location =>
              current is EventFields && c.value != current.location,
            _ => false,
          })
            c.field.pinField!,
    };
  }

  /// Whether this edit may change [existing], judged on [today]: a windowed
  /// change, or a metadata value, start date, start-as-occurrence flag or
  /// archive that differs; any other field counts once the edit states it.
  bool changesAnything(DefinitionBase existing, DateTime today) {
    if (changes.values.any((c) => c.isWindowed)) {
      return true;
    }
    if (changedMetadata(existing, today).isNotEmpty) {
      return true;
    }
    // A start date on a series moves its anchor; on a one-off it is the start
    // of the series the edit makes of it, with its recurrence.
    if (has(EditField.startDate) &&
        valueOf(EditField.startDate) != existing.recurring?.startDate) {
      return true;
    }
    // The start-as-occurrence flag is the base rule's.
    if (has(EditField.includeStartDate) &&
        valueOf(EditField.includeStartDate) !=
            existing.recurring?.recurrence.includeStartDate) {
      return true;
    }
    for (final field in const [
      EditField.checklist,
      EditField.timing,
      EditField.recurrence,
      EditField.pausedRanges,
      EditField.date,
      EditField.reminders,
    ]) {
      if (has(field)) {
        return true;
      }
    }
    return has(EditField.archive) &&
        valueOf(EditField.archive) != existing.archive;
  }

  // ── Parsing helpers ─────────────────────────────────────────────────

  /// The archive: null, or an object with `archivedOn` (a date) and the
  /// two switches.
  static ArchiveState? _archive(Map<String, dynamic> f) {
    final raw = JsonReader.optionalMap(f, 'value', 'archive');
    if (raw == null) {
      return null;
    }
    return ArchiveState.fromJson(raw, 'archive.value');
  }

  static RecurrenceRule _recurrence(Map<String, dynamic> f) {
    final rule = RecurrenceRule.fromJson(
      JsonReader.map(f, 'value', 'recurrence'),
    );
    if (rule.includeStartDate) {
      throw const FormatException(
        'recurrence.value: includeStartDate is stated by the includeStartDate field',
      );
    }
    return rule;
  }

  /// Items as `{id, text, ...}` (a template item), `{text}` or plain text.
  static List<ChecklistItem> _checklist(Map<String, dynamic> f) => [
    for (final (i, item) in JsonReader.list(f, 'value', 'checklist').indexed)
      if (item is String)
        ChecklistItem.create(text: item, sortOrder: i)
      else
        _checklistItem(JsonReader.element(item, 'checklist.value[$i]'), i),
  ];

  static ChecklistItem _checklistItem(Map<String, dynamic> m, int i) =>
      m.containsKey('id')
      ? ChecklistItem.fromJson(m, 'checklist.value[$i]')
      : ChecklistItem.create(
          text: JsonReader.string(m, 'text', 'checklist.value[$i]'),
          sortOrder: i,
        );

  /// The pause ranges the payload states, as given.
  static List<PauseWindow> _pauses(Map<String, dynamic> f) =>
      JsonReader.objects(f, 'value', 'pausedRanges', PauseWindow.fromJson);
}
