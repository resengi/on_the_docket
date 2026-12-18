import 'dart:convert';

import '../../core/constants/app_strings.dart';
import '../../domain/definition_edit.dart';
import '../../domain/occurrence/edit_census.dart';
import '../../domain/occurrence/history_diff.dart';
import '../../shared/utils/date_utils.dart';
import '../models/day_note.dart';
import '../models/definition_base.dart';
import '../models/occurrence.dart';
import '../models/occurrence_checklist_custom_item.dart';
import '../models/occurrence_checklist_state.dart';
import '../models/occurrence_records.dart';
import '../models/occurrence_state.dart';
import '../models/task_label.dart';
import '../models/trash_item.dart';
import '../repositories/docket_repository.dart';

/// A change set: the planned actions a save, an import, or a restore will
/// apply, the shaping choices and questions they raise, and the problems
/// they report. The editor produces one with one action; the validators
/// produce many. One review surface shapes it; the repository applies the
/// approved set inside one transaction, or nothing.
class ChangeSet {
  ChangeSet({
    this.actions = const [],
    this.pairs = const [],
    this.problems = const [],
    this.documentProblems = const [],
    this.notes = const [],
    this.fromBackup = false,
  });

  final List<PlannedAction> actions;

  /// Lines of information for the review that are neither problems nor
  /// actions ("9 rows already identical").
  final List<String> notes;

  /// Whether the set came from a backup or the Trash merge: its
  /// device-or-backup decisions take the fill buttons, and the review's Summary
  /// lists its updated items by name, their changes being those decisions.
  final bool fromBackup;

  /// Groups of contradicting actions on one occurrence; each asks which
  /// applies, pairwise.
  final List<ActionPair> pairs;

  /// Action-level problems, reported; each skips its action.
  final List<ImportProblem> problems;

  /// Problems with the document itself: nothing to shape, cancel only.
  final List<String> documentProblems;

  // Views by action kind, for the review's summary and for execution.
  Iterable<DefinitionSave> get definitionSaves =>
      actions.whereType<DefinitionSave>();
  Iterable<DefinitionCreate> get creates =>
      actions.whereType<DefinitionCreate>();
  Iterable<DefinitionUpdate> get updates =>
      actions.whereType<DefinitionUpdate>();
  Iterable<DefinitionDelete> get deletes =>
      actions.whereType<DefinitionDelete>();
  Iterable<OccurrenceAction> get occurrenceActions =>
      actions.whereType<OccurrenceAction>();
  Iterable<NoteCreate> get noteCreates => actions.whereType<NoteCreate>();
  Iterable<RecordCreate> get recordCreates => actions.whereType<RecordCreate>();
  Iterable<NoteUpdate> get noteUpdates => actions.whereType<NoteUpdate>();
  Iterable<NoteDelete> get noteDeletes => actions.whereType<NoteDelete>();
  Iterable<LabelCreate> get labelCreates => actions.whereType<LabelCreate>();
  Iterable<LabelUpdate> get labelUpdates => actions.whereType<LabelUpdate>();
  Iterable<TrashCreate> get trashCreates => actions.whereType<TrashCreate>();

  bool get isEmpty => actions.isEmpty;
  int get deleteCount => deletes.length + noteDeletes.length;

  /// The shaping choices, in action order: Future/All per metadata field
  /// and the count question. They precede the comparison and are not
  /// conflicts.
  List<Shaping> get shaping => [for (final a in actions) ...a.shaping];

  /// Every question, in a stable order: each action's own, then the
  /// deletes that meet another change, then the contradicting pairs. A
  /// question two actions share (a record's standing) is one
  /// question, listed where it first arises.
  List<Question> get questions {
    final seen = <String>{};
    return [
      for (final q in [
        for (final a in actions) ...a.questions,
        for (final d in deletes) ...d.questions,
        for (final p in pairs) ...p.questions,
      ])
        if (seen.add(q.key)) q,
    ];
  }

  /// Whether the review must be shown: any shaping choice, question or
  /// problem.
  bool get needsReview =>
      shaping.isNotEmpty ||
      questions.isNotEmpty ||
      problems.isNotEmpty ||
      documentProblems.isNotEmpty;

  bool get canApply => documentProblems.isEmpty && !isEmpty;
}

// ── Questions ───────────────────────────────────────────────────────

/// A decision the comparison of before and after raises. Each subtype
/// carries exactly what its kind needs; the answer types are its own.
sealed class Question {
  const Question({
    required this.key,
    required this.subject,
    this.definitionId,
    this.day,
  });

  /// Stable across re-planning: the same conflict keeps its answer.
  final String key;

  /// The item concerned, for people.
  final String subject;

  /// The item and, for a decision about one occurrence, its day: what any
  /// layout groups on.
  final String? definitionId;
  final DateTime? day;
}

/// Two values for one field: the one in force before the change and the
/// one the change brings. Answered [ValueAnswer.before] or
/// [ValueAnswer.after]; [ValueAnswer.both] only where [bothAllowed]: a
/// shift or a checklist over a later dated change, where both apply from
/// the later date, and values a restore can join (a checklist, reminders,
/// a day note's text).
final class ValueQuestion extends Question {
  const ValueQuestion({
    required super.key,
    required super.subject,
    required this.field,
    required this.before,
    required this.after,
    required this.bothAllowed,
    super.definitionId,
    super.day,
    this.deviceOrBackup = false,
    this.joinedDays = const [],
    this.from,
    this.until,
    this.beforeColour,
    this.afterColour,
  });

  final QuestionField field;
  final String before;
  final String after;
  final bool bothAllowed;

  /// Whether [before] is the device's and [after] the backup's (a restore).
  final bool deviceOrBackup;

  /// For a field over an interval of days: the first day the two sides differ
  /// on and the last, null while open.
  final DateTime? from;
  final DateTime? until;

  /// For a colour field: the two colours as ARGB, shown as swatches.
  final int? beforeColour;
  final int? afterColour;

  /// For a merge decision: the days whose records are joining on [day].
  final List<DateTime> joinedDays;
}

/// An occurrence the change does not produce, with something recorded on
/// it: keep it as a member of the series on [shownDay], move what was
/// recorded onto the new pattern's occurrence on [nextDay] or
/// [previousDay] (each null when there is none), or erase it.
final class ExistenceQuestion extends Question {
  const ExistenceQuestion({
    required super.key,
    required super.subject,
    required this.occurrence,
    required this.shownDay,
    required this.nextDay,
    required this.previousDay,
    super.definitionId,
    super.day,
  });

  final Occurrence occurrence;
  final DateTime shownDay;
  final DateTime? nextDay;
  final DateTime? previousDay;
}

/// A hand-moved occurrence that the change shows on a day the series also
/// produces: keep both, make it that day's occurrence, or move it back.
final class CollisionQuestion extends Question {
  const CollisionQuestion({
    required super.key,
    required super.subject,
    required this.moved,
    required this.own,
    super.definitionId,
    super.day,
  });

  final Occurrence moved;
  final Occurrence own;
}

/// What a [ValueQuestion] is about. The value type behind a field is the
/// kind's own; the question shows both values as text.
enum QuestionField {
  title,
  description,
  label,
  location,
  timing,
  checklist,
  pattern,
  startDate,
  firstOccurrence,
  pauseRanges,
  shift,

  /// A hand move carried onto another occurrence.
  move,

  /// The shifted occurrences a new pattern reaches.
  occurrences,

  /// Whether a day the pattern stopped placing is kept.
  kept,

  /// A timed occurrence's length or an all-day one's span (the Duration row).
  duration,

  /// Whether days are paused.
  paused,
  status,
  checklistState,
  note,

  /// A delete that meets another change to the same item.
  existence,

  /// Two contradicting actions on one occurrence.
  action,

  // The fields a restore decides whole and its per-fact rows; reminders,
  // archive and date are a range import's fields too.
  reminders,
  archive,
  date,
  name,
  colour,
  content,
  completion,
  cancelled;

  /// The field's name as the app names it (Title Case): the
  /// editor's control label where the field has one.
  String get heading => switch (this) {
    QuestionField.title => AppStrings.title,
    QuestionField.description => AppStrings.description,
    QuestionField.label => AppStrings.label,
    QuestionField.location => AppStrings.location,
    QuestionField.timing => 'Time',
    QuestionField.checklist => AppStrings.checklist,
    QuestionField.pattern => AppStrings.repeats,
    QuestionField.startDate => AppStrings.startDate,
    QuestionField.firstOccurrence => 'First Occurrence',
    QuestionField.pauseRanges => 'Pause Ranges',
    QuestionField.shift => 'Shift',
    QuestionField.move => 'Move',
    QuestionField.occurrences => 'Occurrences',
    QuestionField.kept => 'Kept Day',
    QuestionField.duration => AppStrings.duration,
    QuestionField.paused => AppStrings.paused,
    QuestionField.status => AppStrings.status,
    QuestionField.checklistState => 'Checklist Ticks',
    QuestionField.note => AppStrings.note,
    QuestionField.existence => 'Delete or Keep',
    QuestionField.action => 'Which Change',
    QuestionField.reminders => AppStrings.reminders,
    QuestionField.archive => AppStrings.archived,
    QuestionField.date => AppStrings.date,
    QuestionField.name => 'Name',
    QuestionField.colour => 'Colour',
    QuestionField.content => 'Text',
    QuestionField.completion => AppStrings.completedOn,
    QuestionField.cancelled => AppStrings.cancelled,
  };

  /// The name inside a sentence.
  String get describe => heading.toLowerCase();

  /// The question field a pin of [field] is asked and shown as.
  static QuestionField ofPin(PinField field) => switch (field) {
    PinField.title => QuestionField.title,
    PinField.description => QuestionField.description,
    PinField.labelId => QuestionField.label,
    PinField.location => QuestionField.location,
    PinField.checklist => QuestionField.checklist,
    PinField.reminders => QuestionField.reminders,
  };
}

enum ValueAnswer { before, after, both }

enum ExistenceAnswer { keep, next, previous, erase }

enum CollisionAnswer { keepBoth, makeThatDays, moveBack }

// ── Shaping choices ─────────────────────────────────────────────────

/// A choice that shapes a definition write before the comparison: a
/// metadata scope (Future or All, default Future) or how a count applies
/// after a pattern change (no default).
sealed class Shaping {
  const Shaping({required this.definitionId, required this.subject});

  final String definitionId;
  final String subject;
}

final class ScopeChoice extends Shaping {
  const ScopeChoice({
    required super.definitionId,
    required super.subject,
    required this.field,
  });

  final PinField field;
}

final class CountQuestion extends Shaping {
  const CountQuestion({
    required super.definitionId,
    required super.subject,
    required this.choice,
  });

  final CountChoice choice;
}

// ── Problems ────────────────────────────────────────────────────────

/// An action-level problem, reported in the review; the action is skipped.
final class ImportProblem {
  const ImportProblem({
    required this.actionKey,
    required this.describe,
    required this.message,
  });

  /// The action's or row's key.
  final String actionKey;
  final String describe;
  final String message;
}

// ── Resolutions ─────────────────────────────────────────────────────

/// The review's answers, keyed by question key or definition id.
class ChangeResolutions {
  ChangeResolutions({
    Map<String, Map<PinField, MetadataScope>> metadataScopes = const {},
    Map<String, CountResolution> countResolutions = const {},
    Map<String, ValueAnswer> values = const {},
    Map<String, ExistenceAnswer> existence = const {},
    Map<String, CollisionAnswer> collisions = const {},
  }) : metadataScopes = Map.unmodifiable(metadataScopes),
       countResolutions = Map.unmodifiable(countResolutions),
       values = Map.unmodifiable(values),
       existence = Map.unmodifiable(existence),
       collisions = Map.unmodifiable(collisions);

  static final ChangeResolutions none = ChangeResolutions();

  /// Per definition id, per field.
  final Map<String, Map<PinField, MetadataScope>> metadataScopes;

  /// Per definition id.
  final Map<String, CountResolution> countResolutions;

  /// Per [ValueQuestion.key].
  final Map<String, ValueAnswer> values;

  /// Per [ExistenceQuestion.key].
  final Map<String, ExistenceAnswer> existence;

  /// Per [CollisionQuestion.key].
  final Map<String, CollisionAnswer> collisions;

  /// The answers to the questions with these keys, for one planner.
  CensusAnswers censusAnswers() => CensusAnswers(
    values: values,
    existence: existence,
    collisions: collisions,
  );
}

/// What the review hands back: the set as last reshaped under the answers
/// — every plan in it built against the final answers — and the answers.
final class ReviewOutcome {
  const ReviewOutcome({required this.set, required this.answers});

  final ChangeSet set;
  final ChangeResolutions answers;
}

// ── Planned actions ─────────────────────────────────────────────────

/// One thing the change set will do, with the key its problems are filed
/// under (a payload position such as `tasks[2]`, or `form`).
sealed class PlannedAction {
  const PlannedAction({required this.key});

  final String key;

  String get describe;

  List<Shaping> get shaping => const [];

  List<Question> get questions => const [];
}

/// A planned definition write: a create, an update, or a series ended,
/// revived or converted to a one-off. Each carries what its kind needs.
sealed class DefinitionSave extends PlannedAction {
  const DefinitionSave({required super.key, required this.subject});

  /// The definition as it will be stored.
  DefinitionBase get draft;

  /// The title in force today, naming the item in text and questions.
  final String subject;
}

/// A definition created: nothing to compare, nothing to ask.
final class DefinitionCreate extends DefinitionSave {
  const DefinitionCreate({
    required super.key,
    required super.subject,
    required this.draft,
    required this.today,
  });

  @override
  final DefinitionBase draft;

  /// The day the plan was built on; the review's line reads the draft on it.
  final DateTime today;

  @override
  String get describe => 'Create "$subject"';
}

/// A planned write of an existing definition: the [plan] the repository
/// worked out and the comparison answers it was built under.
sealed class PlannedWrite extends DefinitionSave {
  const PlannedWrite({
    required super.key,
    required super.subject,
    required this.plan,
    this.plannedAnswers = const CensusAnswers(),
  });

  final SavePlan plan;

  /// The comparison answers the plan was built under.
  final CensusAnswers plannedAnswers;

  DefinitionBase get existing => plan.before;

  @override
  DefinitionBase get draft => plan.after;

  @override
  List<Question> get questions => plan.questions;
}

/// How the count of a count-limited series stands under an update: the
/// edit raises no count question, or it does and the question is
/// unanswered (the plan then starts the count over), or answered.
sealed class CountState {
  const CountState();
}

final class NoCountQuestion extends CountState {
  const NoCountQuestion();
}

final class CountUnanswered extends CountState {
  const CountUnanswered(this.choice);

  final CountChoice choice;
}

final class CountAnswered extends CountState {
  const CountAnswered(this.choice, this.resolution);

  final CountChoice choice;
  final CountResolution resolution;
}

/// An edit of an existing definition, as `DocketRepository.planEdit` plans it:
/// the merged [edit] and its same-field [disagreements]; the plan is built
/// under [plannedScopes], [count] and the census answers — the answers
/// the edit states plus, once the review has answered, the user's — and
/// re-planned by `DocketRepository.reshape` whenever an answer changes,
/// so the plan applied is the one the review showed.
final class DefinitionUpdate extends PlannedWrite {
  DefinitionUpdate({
    required super.key,
    required super.subject,
    required super.plan,
    required this.edit,
    required this.today,
    required this.count,
    this.disagreements = const [],
    this.labelName,
    Map<PinField, MetadataScope> plannedScopes = const {},
    super.plannedAnswers,
  }) : plannedScopes = Map.unmodifiable(plannedScopes);

  final DefinitionEdit edit;

  /// The day the plan was built on; the metadata comparison and the
  /// review's rows read the existing definition on it.
  final DateTime today;

  /// Names a label for the review's rows and the disagreements' options,
  /// from the labels the planner held; null leaves the id.
  final LabelName? labelName;

  /// Same-field disagreements between merged updates, each a pair: the
  /// change kept so far and the change that differs.
  final List<Disagreement> disagreements;

  /// The count state the plan was built under.
  final CountState count;

  /// The metadata scopes the plan was built under.
  final Map<PinField, MetadataScope> plannedScopes;

  /// The payload keys that contributed to [edit].
  Set<String> get sourceKeys => edit.sourceKeys;

  @override
  String get describe => 'Update "$subject"';

  @override
  List<Shaping> get shaping {
    final disagreeing = {for (final d in disagreements) d.field};
    return [
      // A scope for a metadata field with no stated scope, on a series
      // that already exists — unless a disagreement decides it, since the
      // chosen change brings its own. A conversion has no recurring
      // history to scope over.
      if (existing.isRecurring && draft.isRecurring)
        for (final field in edit.changedMetadata(existing, today))
          if (!edit.scopes.containsKey(field) &&
              !disagreeing.any((f) => f.pinField == field))
            ScopeChoice(
              definitionId: existing.id,
              subject: subject,
              field: field,
            ),
      if (count case CountUnanswered(
        :final choice,
      ) when !disagreeing.contains(EditField.recurrence))
        CountQuestion(
          definitionId: existing.id,
          subject: subject,
          choice: choice,
        ),
    ];
  }

  @override
  List<Question> get questions => [
    for (final d in disagreements) d.question(subject, labelName: labelName),
    ...plan.questions,
  ];
}

/// "End series before this one": the series ended before an occurrence, planned
/// through the comparison.
final class SeriesEnd extends PlannedWrite {
  const SeriesEnd({
    required super.subject,
    required super.plan,
    required this.endsBefore,
    super.plannedAnswers,
  }) : super(key: 'end-series');

  /// The own day of the occurrence the series ends before: its last day is the
  /// day before. The plan is rebuilt from it under the review's answers.
  final DateTime endsBefore;

  /// The series' last day once ended.
  DateTime get lastDay => AppDateUtils.addDays(endsBefore, -1);

  @override
  String get describe =>
      'End "$subject" after ${AppDateUtils.formatShortDate(lastDay)}';
}

/// "Make it repeat" on a one-off made from a series: the series revived,
/// the one-off's day merged onto the series'
/// occurrence through the comparison, the one-off's row removed by the
/// kind's own commit step, in one transaction.
final class SeriesRevive extends PlannedWrite {
  const SeriesRevive({
    required super.subject,
    required super.plan,
    required this.oneOff,
    super.plannedAnswers,
  }) : super(key: 'revive');

  /// The one-off whose row the commit removes once the series is saved.
  final DefinitionBase oneOff;

  @override
  String get describe => 'Make "$subject" repeat again';
}

/// "Convert to a one-off" on a series occurrence: the series archived,
/// the day's record moved to the one-off
/// the kind's own commit step creates, in one transaction; nothing asks.
final class SeriesConvert extends PlannedWrite {
  const SeriesConvert({
    required super.subject,
    required super.plan,
    required this.oneOff,
    this.moved,
  }) : super(key: 'convert');

  /// The one-off the commit creates.
  final DefinitionBase oneOff;

  /// The day's record re-keyed to the one-off, when the day had one.
  final OccurrenceRecord? moved;

  @override
  String get describe => 'Convert "$subject" to a one-off';
}

final class DefinitionDelete extends PlannedAction {
  const DefinitionDelete({
    required super.key,
    required this.subject,
    required this.definition,
    required this.cascadeCount,
    this.otherKeys = const [],
  });

  final DefinitionBase definition;

  /// The title in force today.
  final String subject;

  /// Records the delete removes.
  final int cascadeCount;

  /// Keys of the other changes to this item in the same set; when any,
  /// the delete asks: delete, or keep it and apply them.
  final List<String> otherKeys;

  String get questionKey => 'delete:${definition.id}';

  @override
  String get describe => 'Delete "$subject"';

  @override
  List<Question> get questions => [
    if (otherKeys.isNotEmpty)
      ValueQuestion(
        key: questionKey,
        subject: subject,
        field: QuestionField.existence,
        before:
            'Keep it and apply the ${AppStrings.plural(otherKeys.length, 'other change')}',
        after: 'Delete it',
        bothAllowed: false,
      ),
  ];
}

final class NoteCreate extends PlannedAction {
  const NoteCreate({required super.key, required this.note});

  final DayNote note;

  @override
  String get describe => 'Add day note';
}

/// A record only in the backup, written as its row: the app keeps a record
/// whether or not its day shows ("hidden and remembered"), and there is no
/// device value to choose against.
final class RecordCreate extends PlannedAction {
  const RecordCreate({
    required super.key,
    required this.record,
    required this.subject,
    this.onlyIfTaken,
  });

  final OccurrenceRecord record;

  /// The owner's title in force today.
  final String subject;

  /// The key of the device-or-backup question this row stands or falls
  /// with: a one-off the device holds on another day keeps its day unless
  /// the backup's is taken, and the backup's row on that day is moot
  /// otherwise. Null when the row stands on its own.
  final String? onlyIfTaken;

  @override
  String get describe =>
      'Restore "$subject" on ${AppDateUtils.formatShortDate(record.anchorDate)}';
}

final class NoteDelete extends PlannedAction {
  const NoteDelete({required super.key, required this.note});

  final DayNote note;

  @override
  String get describe => 'Delete day note';
}

final class LabelCreate extends PlannedAction {
  const LabelCreate({required super.key, required this.label});

  final TaskLabel label;

  @override
  String get describe => 'Create label "${label.name}"';
}

/// A day note's text replaced (a restore taking the backup's); [choice]
/// is the device-or-backup decision it waits on.
final class NoteUpdate extends PlannedAction {
  const NoteUpdate({required super.key, required this.note, this.choice});

  final DayNote note;
  final ValueQuestion? choice;

  @override
  String get describe => 'Change day note';

  @override
  List<Question> get questions => [?choice];
}

/// A label's name or colour replaced (a restore taking the backup's):
/// the given parts overlay the stored label at apply.
final class LabelUpdate extends PlannedAction {
  const LabelUpdate({
    required super.key,
    required this.labelId,
    required this.subject,
    this.name,
    this.colorValue,
    this.choice,
  });

  final String labelId;
  final String subject;
  final String? name;
  final int? colorValue;
  final ValueQuestion? choice;

  @override
  String get describe => 'Change label "$subject"';

  @override
  List<Question> get questions => [?choice];
}

/// A Trash row the device lacks, added as it is (a restore).
final class TrashCreate extends PlannedAction {
  const TrashCreate({required super.key, required this.item});

  final TrashItem item;

  @override
  String get describe => 'Add "${item.title}" to the Trash';
}

// ── Occurrence actions ──────────────────────────────────────────────

/// A validated action on one occurrence, resolved to its identity. Each
/// subtype carries exactly what its kind needs.
sealed class OccurrenceAction extends PlannedAction {
  const OccurrenceAction({
    required super.key,
    required this.identity,
    required this.occurrence,
    this.choice,
  });

  final OccurrenceIdentity identity;

  /// The occurrence as it projected at validation.
  final Occurrence occurrence;

  /// A restore's device-or-backup decision this action waits on: it applies
  /// only when answered "the backup's".
  final ValueQuestion? choice;

  /// The verb [describe] begins with.
  String get verb;

  @override
  List<Question> get questions => [?choice];

  @override
  String get describe =>
      '$verb "${occurrence.title}" on '
      '${AppDateUtils.formatShortDate(occurrence.placement.startDay)}';

  /// Whether [other] states the same instruction on the same occurrence
  /// (identical instructions agree; the repeat is reported, not
  /// applied twice and not asked about).
  bool sameAs(OccurrenceAction other) {
    if (identity.key != other.identity.key) {
      return false;
    }
    return switch ((this, other)) {
      (FactAction a, FactAction b) => a.fact.sameAs(b.fact),
      (StateAction a, StateAction b) => a.kind == b.kind,
      (EditAction a, EditAction b) =>
        a.scope == b.scope && a.intents == b.intents,
      _ => false,
    };
  }

  /// Whether this action and [other] can both apply to one occurrence:
  /// reset composes with nothing; two facts or two state changes contradict;
  /// a fact and a cancel contradict, a fact and a reinstate compose (the
  /// reinstate runs first, the way a cancelled occurrence takes a fact); two
  /// edits pinning one field differently contradict (disagreeing
  /// instructions ask); everything else composes.
  bool composesWith(OccurrenceAction other) {
    bool terminal(OccurrenceAction a) =>
        a is StateAction && a.kind == StateKind.reset;
    if (terminal(this) || terminal(other)) {
      return false;
    }
    final a = this;
    if (a is FactAction && other is FactAction) {
      return false;
    }
    if (a is FactAction && other is StateAction) {
      return other.kind == StateKind.reinstate;
    }
    if (a is StateAction && other is FactAction) {
      return a.kind == StateKind.reinstate;
    }
    if (a is StateAction && other is StateAction) {
      return false;
    }
    if (a is EditAction && other is EditAction) {
      for (final entry in a.intents.pins.entries) {
        if (other.intents.pins.containsKey(entry.key) &&
            !OccurrenceIntents.pinValueEqual(
              entry.key,
              other.intents.pins[entry.key],
              entry.value,
            )) {
          return false;
        }
      }
    }
    return true;
  }
}

/// Recording a fact on a task occurrence.
final class FactAction extends OccurrenceAction {
  const FactAction({
    required super.key,
    required super.identity,
    required super.occurrence,
    required this.fact,
    super.choice,
  });

  final Fact fact;

  @override
  String get verb => fact.verb;
}

/// A fact verb with what it states: each holds exactly the values its write
/// applies.
sealed class Fact {
  const Fact();

  /// The verb [OccurrenceAction.describe] begins with.
  String get verb;

  /// Writes this fact on the record at [identity].
  Future<bool> write(DocketRepository repository, OccurrenceIdentity identity);

  /// Whether [other] is the same verb stating the same values.
  bool sameAs(Fact other);

  static bool _sameJsonList(List<Object>? a, List<Object>? b) {
    if (a == null || b == null) {
      return a == b;
    }
    return jsonEncode(a.map((e) => (e as dynamic).toJson()).toList()) ==
        jsonEncode(b.map((e) => (e as dynamic).toJson()).toList());
  }
}

/// [clearsNote] clears the note, otherwise a null [note] keeps it; a null
/// [completedOn] stamps now; a null [checklistState] leaves the ticks.
final class CompleteFact extends Fact {
  const CompleteFact({
    this.note,
    this.clearsNote = false,
    this.completedOn,
    this.checklistState,
  });

  final String? note;
  final bool clearsNote;
  final DateTime? completedOn;
  final List<OccurrenceChecklistItemState>? checklistState;

  @override
  String get verb => AppStrings.complete;

  @override
  Future<bool> write(
    DocketRepository repository,
    OccurrenceIdentity identity,
  ) => repository.completeTask(
    identity,
    note: note,
    clearNote: clearsNote,
    completedOn: completedOn,
    checklistState: checklistState,
  );

  @override
  bool sameAs(Fact other) =>
      other is CompleteFact &&
      other.note == note &&
      other.clearsNote == clearsNote &&
      other.completedOn == completedOn &&
      Fact._sameJsonList(other.checklistState, checklistState);
}

/// [clearsNote] clears the note, otherwise a null [note] keeps it.
final class SkipFact extends Fact {
  const SkipFact({this.note, this.clearsNote = false});

  final String? note;
  final bool clearsNote;

  @override
  String get verb => AppStrings.skip;

  @override
  Future<bool> write(
    DocketRepository repository,
    OccurrenceIdentity identity,
  ) => repository.skipTask(identity, note: note, clearNote: clearsNote);

  @override
  bool sameAs(Fact other) =>
      other is SkipFact && other.note == note && other.clearsNote == clearsNote;
}

final class UncompleteFact extends Fact {
  const UncompleteFact();

  @override
  String get verb => 'Un-complete';

  @override
  Future<bool> write(
    DocketRepository repository,
    OccurrenceIdentity identity,
  ) => repository.uncompleteTask(identity);

  @override
  bool sameAs(Fact other) => other is UncompleteFact;
}

/// A null [note] clears the note.
final class SetNoteFact extends Fact {
  const SetNoteFact(this.note);

  final String? note;

  @override
  String get verb => 'Set the note of';

  @override
  Future<bool> write(
    DocketRepository repository,
    OccurrenceIdentity identity,
  ) => repository.updateTaskNote(identity, note);

  @override
  bool sameAs(Fact other) => other is SetNoteFact && other.note == note;
}

/// The ticks and the occurrence's own items; a null list leaves that part.
final class SetChecklistFact extends Fact {
  const SetChecklistFact({this.checklistState, this.occurrenceChecklistItems});

  final List<OccurrenceChecklistItemState>? checklistState;
  final List<OccurrenceChecklistCustomItem>? occurrenceChecklistItems;

  @override
  String get verb => 'Set the checklist of';

  @override
  Future<bool> write(
    DocketRepository repository,
    OccurrenceIdentity identity,
  ) => repository.setChecklist(
    identity,
    state: checklistState,
    customItems: occurrenceChecklistItems,
  );

  @override
  bool sameAs(Fact other) =>
      other is SetChecklistFact &&
      Fact._sameJsonList(other.checklistState, checklistState) &&
      Fact._sameJsonList(
        other.occurrenceChecklistItems,
        occurrenceChecklistItems,
      );
}

enum StateKind {
  cancel(AppStrings.cancel),
  reinstate(AppStrings.reinstate),
  reset(AppStrings.reset);

  const StateKind(this.verb);

  final String verb;
}

/// Changing an occurrence's existence state.
final class StateAction extends OccurrenceAction {
  const StateAction({
    required super.key,
    required super.identity,
    required super.occurrence,
    required this.kind,
    super.choice,
  });

  final StateKind kind;

  @override
  String get verb => kind.verb;
}

/// Editing an occurrence, here or from here forward, planned: a move onto a day
/// the series also produces or a forward change over a later dated change
/// raises its questions in the preview, unless the edit is [stated] by an
/// import. Re-planned by `DocketRepository.reshape` with the answers, and again
/// at apply against the state the batch's earlier actions left.
final class EditAction extends OccurrenceAction {
  const EditAction({
    required super.key,
    required super.identity,
    required super.occurrence,
    required this.intents,
    required this.scope,
    required this.plan,
    super.choice,
    this.plannedAnswers = const CensusAnswers(),
    this.stated = false,
    this.replaces = false,
    this.restore,
  });

  /// What this plan writes: a hand edit's or an import's delta; on a restore,
  /// the backup's record until a row is answered, then the record assembled
  /// under the answers so far, [restore] holding the two sets the rows choose
  /// between.
  final OccurrenceIntents intents;
  final EditScope scope;
  final SavePlan plan;

  /// The comparison answers the plan was built under.
  final CensusAnswers plannedAnswers;

  /// Whether an import stated this edit: a move onto a day the series produces,
  /// or the device has its own record on, lands with both kept and asks no
  /// collision question. A hand edit asks.
  final bool stated;

  /// Whether the intents replace the record's rather than compose onto them: a
  /// restore writes the backup's record whole.
  final bool replaces;

  /// A restore's rows and the two sets they choose between; null for a
  /// hand edit or an import.
  final RestoreIntents? restore;

  /// The intents to write under [answers]: on a restore, the device's
  /// with the backup's value for every field answered "the backup's";
  /// otherwise [intents].
  OccurrenceIntents intentsUnder(Map<String, ValueAnswer> answers) =>
      switch (restore) {
        null => intents,
        final r => r.under(answers),
      };

  @override
  String get verb => 'Edit';

  @override
  List<Question> get questions => [
    ?choice,
    ...?restore?.rows.map((c) => c.question),
    ...plan.questions,
  ];
}

/// One of a restore's intent rows: the field and its question.
final class IntentChoice {
  const IntentChoice(this.field, this.question);

  final IntentField field;
  final ValueQuestion question;
}

/// A restore's intent rows with the two sets they choose between: the backup's
/// record's intents, the device's, and one row per differing field. Both sets
/// stay whole however often the action is re-planned; the record written is
/// assembled from them under the answers.
final class RestoreIntents {
  const RestoreIntents({
    required this.backup,
    required this.device,
    required this.rows,
  });

  final OccurrenceIntents backup;
  final OccurrenceIntents device;
  final List<IntentChoice> rows;

  /// The device's intents with the backup's value for every field whose
  /// row is answered "the backup's"; the backup's whole set when no row
  /// was asked.
  OccurrenceIntents under(Map<String, ValueAnswer> answers) {
    if (rows.isEmpty) {
      return backup;
    }
    var out = device;
    for (final c in rows) {
      if (answers[c.question.key] == ValueAnswer.after) {
        out = out.taking(c.field, backup);
      }
    }
    return out;
  }
}

/// Contradicting actions on one occurrence: each pair asks which applies.
final class ActionPair {
  const ActionPair({required this.identityKey, required this.options});

  final String identityKey;
  final List<OccurrenceAction> options;

  /// Pairwise: the first option against each later one.
  List<ValueQuestion> get questions => [
    for (var i = 1; i < options.length; i++)
      ValueQuestion(
        key: 'pair:$identityKey:$i',
        subject: options.first.occurrence.title,
        field: QuestionField.action,
        before: options.first.describe,
        after: options[i].describe,
        bothAllowed: false,
      ),
  ];

  /// The keys the answers drop: an option loses when its question is
  /// answered against it; an unanswered question drops nothing.
  Set<String> losers(Map<String, ValueAnswer> values) {
    final out = <String>{};
    for (var i = 1; i < options.length; i++) {
      switch (values['pair:$identityKey:$i']) {
        case ValueAnswer.before:
          out.add(options[i].key);
        case ValueAnswer.after:
          out.add(options.first.key);
        case ValueAnswer.both:
        case null:
          break;
      }
    }
    return out;
  }
}
