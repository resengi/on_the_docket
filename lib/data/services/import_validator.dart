import 'dart:convert';

import '../../core/constants/app_strings.dart';
import '../../domain/definition_edit.dart';
import '../../domain/occurrence/history_diff.dart';
import '../../domain/occurrence/in_force.dart';
import '../../domain/occurrence/occurrence_projector.dart';
import '../../shared/utils/date_utils.dart';
import '../json_reader.dart';
import '../models/day_note.dart';
import '../models/definition_base.dart';
import '../models/occurrence.dart';
import '../models/occurrence_checklist_custom_item.dart';
import '../models/occurrence_checklist_state.dart';
import '../models/occurrence_records.dart';
import '../models/occurrence_state.dart';
import '../models/task_definition.dart';
import '../models/task_label.dart';
import '../repositories/docket_repository.dart';
import 'change_set.dart';
import 'docket_import_export_service.dart';
import 'storage_service.dart';

/// Builds a change set from a document without writing anything.
///
/// A range import is a list of actions. Each is parsed and resolved against the
/// device; two actions that disagree on one target become a question; anything
/// invalid becomes a problem and its action is skipped.
class ImportValidator {
  ImportValidator({
    required DocketRepository repository,
    required StorageService storage,
  }) : _repository = repository,
       _storage = storage;

  final DocketRepository _repository;
  final StorageService _storage;

  // ── Envelope ────────────────────────────────────────────────────────

  /// Problems with the document itself; empty when the envelope is valid
  /// for [expectedKind].
  static List<String> envelopeProblems(
    Map<String, dynamic> data,
    String expectedKind,
  ) {
    final problems = <String>[];
    if (data['app'] != DocketImportExportService.appId) {
      problems.add(
        'This is not an On the Docket document (missing "app": "docket").',
      );
    }
    if (data['kind'] != expectedKind) {
      problems.add(
        'Expected a "$expectedKind" document, found "${data['kind']}".',
      );
    }
    final version = data['version'];
    if (version != DocketImportExportService.exportVersion) {
      problems.add(
        'Unsupported document version "$version" (this app reads '
        '${DocketImportExportService.exportVersion}).',
      );
    }
    return problems;
  }

  // ── Range import ────────────────────────────────────────────────────

  Future<ChangeSet> validateRange(Map<String, dynamic> data) async {
    final documentProblems = envelopeProblems(
      data,
      DocketImportExportService.kindRangeImport,
    );
    if (documentProblems.isNotEmpty) {
      return ChangeSet(documentProblems: documentProblems);
    }

    final List<dynamic> labelRows;
    final List<dynamic> taskRows;
    final List<dynamic> eventRows;
    final List<dynamic> occurrenceRows;
    final List<dynamic> noteRows;
    try {
      labelRows = collection(data, 'labels');
      taskRows = collection(data, 'tasks');
      eventRows = collection(data, 'events');
      occurrenceRows = collection(data, 'occurrences');
      noteRows = collection(data, 'dayNotes');
    } on FormatException catch (e) {
      return ChangeSet(documentProblems: [e.message]);
    }

    final problems = <ImportProblem>[];
    final pairs = <ActionPair>[];
    final creates = <DefinitionCreate>[];
    final updates = <DefinitionUpdate>[];
    final deletes = <DefinitionDelete>[];
    final occurrenceActions = <OccurrenceAction>[];
    final notesToCreate = <NoteCreate>[];
    final notesToDelete = <NoteDelete>[];

    // Labels.
    final labelsById = {for (final l in await _storage.getAllLabels()) l.id: l};
    final labelsToCreate = <LabelCreate>[];
    for (final (i, raw) in labelRows.indexed) {
      final key = 'labels[$i]';
      try {
        final label = TaskLabel.fromJson(JsonReader.element(raw, key));
        if (!labelsById.containsKey(label.id)) {
          labelsById[label.id] = label;
          labelsToCreate.add(LabelCreate(key: key, label: label));
        }
      } on FormatException catch (e) {
        problems.add(invalid(key, 'label', e.message));
      }
    }
    final labelName = _repository.labelNamesWith(
      labelsToCreate.map((c) => c.label),
    );

    // Definition actions, grouped by target so meetings become questions.
    final groups = <String, _TargetGroup>{};
    final anonymousCreates = <_RawAction>[];
    for (final (key, isTask, rows) in [
      ('tasks', true, taskRows),
      ('events', false, eventRows),
    ]) {
      for (final (i, raw) in rows.indexed) {
        final actionKey = '$key[$i]';
        final Map<String, dynamic> map;
        final String action;
        final String? id;
        try {
          map = JsonReader.element(raw, actionKey);
          action = JsonReader.optionalString(map, 'action', '') ?? 'create';
          id = JsonReader.optionalString(map, 'id', '');
        } on FormatException catch (e) {
          problems.add(invalid(actionKey, key, e.message));
          continue;
        }
        if (!const {'create', 'update', 'delete'}.contains(action)) {
          problems.add(invalid(actionKey, key, 'Unknown action "$action".'));
          continue;
        }
        final rawAction = _RawAction(
          key: actionKey,
          isTask: isTask,
          action: action,
          map: map,
        );
        if (id == null) {
          if (action == 'create') {
            anonymousCreates.add(rawAction);
          } else {
            problems.add(invalid(actionKey, key, 'An $action needs an id.'));
          }
          continue;
        }
        (groups[id] ??= _TargetGroup(id)).actions.add(rawAction);
      }
    }

    // Occurrence actions parsed first so they can join their target's group.
    for (final (i, raw) in occurrenceRows.indexed) {
      final actionKey = 'occurrences[$i]';
      final Map<String, dynamic> map;
      final String definitionId;
      try {
        map = JsonReader.element(raw, actionKey);
        definitionId = JsonReader.string(map, 'definitionId', '');
      } on FormatException catch (e) {
        problems.add(invalid(actionKey, 'occurrence action', e.message));
        continue;
      }
      final rawAction = _RawAction(
        key: actionKey,
        isTask: false,
        action: 'occurrence',
        map: map,
      );
      (groups[definitionId] ??= _TargetGroup(
        definitionId,
      )).occurrenceActions.add(rawAction);
    }

    for (final create in anonymousCreates) {
      final built = await _buildCreate(create, labelsById);
      problems.addAll(built.problems);
      if (built.action != null) {
        creates.add(built.action!);
      }
    }

    for (final group in groups.values) {
      final existing = await _definition(group.id);
      final createsHere = group.actions
          .where((a) => a.action == 'create')
          .toList();
      final updatesHere = group.actions
          .where((a) => a.action == 'update')
          .toList();
      final deletesHere = group.actions
          .where((a) => a.action == 'delete')
          .toList();

      // A second create of one id can never apply.
      for (final extra in createsHere.skip(1)) {
        problems.add(
          invalid(extra.key, 'create', 'A second create with the same id.'),
        );
      }
      final create = createsHere.firstOrNull;

      if (create != null && existing != null) {
        problems.add(
          invalid(create.key, 'create', 'An item with this id already exists.'),
        );
      }

      // Updates of an item created in this import fold into the create:
      // later changes layer on earlier ones (an update after a create is
      // an addendum, not a disagreement).
      DefinitionBase? createdDefinition;
      if (create != null && existing == null) {
        DefinitionEdit? folded;
        var failed = false;
        for (final raw in [create, ...updatesHere]) {
          try {
            final parsed = DefinitionEdit.fromPayload(
              raw.map,
              sourceKey: raw.key,
            );
            // Each payload judged against what is folded so far: one stating
            // input the new item cannot take, or an
            // unknown label, is skipped with its reason under its own
            // key, and the rest fold.
            final merged = folded == null
                ? parsed
                : DefinitionEdit({...folded.changes, ...parsed.changes});
            final refused = merged
                .refusedBy(isTask: create.isTask)
                .where((r) => r.key == raw.key)
                .toList();
            if (refused.isNotEmpty) {
              problems.add(
                invalid(raw.key, raw.action, _refusal(raw.key, refused)),
              );
              failed = failed || raw == create;
              continue;
            }
            if (parsed.changes[EditField.labelId] case final c?
                when c.value != null && !labelsById.containsKey(c.value)) {
              problems.add(
                invalid(
                  raw.key,
                  raw.action,
                  'References unknown label "${c.value}".',
                ),
              );
              failed = failed || raw == create;
              continue;
            }
            folded = merged;
          } on FormatException catch (e) {
            problems.add(invalid(raw.key, raw.action, e.message));
            failed = failed || raw == create;
          }
        }
        if (!failed && folded != null) {
          final built = await _finishCreate(
            create.key,
            create.isTask,
            folded,
            labelsById,
          );
          problems.addAll(built.problems);
          if (built.action != null) {
            creates.add(built.action!);
            createdDefinition = built.action!.draft;
          }
        }
      } else if (updatesHere.isNotEmpty) {
        if (existing == null) {
          for (final u in updatesHere) {
            problems.add(
              invalid(u.key, 'update', 'No item with id "${group.id}".'),
            );
          }
        } else {
          final built = await _buildMergedUpdate(
            existing,
            updatesHere,
            labelsById,
            labelName,
          );
          problems.addAll(built.problems);
          if (built.update != null) {
            updates.add(built.update!);
          }
        }
      }

      // Occurrence actions on this target, re-checked against its future.
      final after =
          updates.where((u) => u.existing.id == group.id).firstOrNull?.draft ??
          createdDefinition;
      final actionsHere = <OccurrenceAction>[];
      // Whether each occurrence is cancelled once the document's earlier
      // actions have run, so a fact after a reinstate is accepted and one
      // after a cancel is refused.
      final cancelledNow = <String, bool>{};
      for (final raw in group.occurrenceActions) {
        final built = await _buildOccurrenceAction(
          raw,
          labelsById,
          labelName,
          after: after,
          cancelledNow: cancelledNow,
        );
        problems.addAll(built.problems);
        if (built.action != null) {
          actionsHere.add(built.action!);
        }
      }
      // One occurrence, several actions: an identical repeat is reported and
      // skipped; the rest ask when they contradict.
      final byIdentity = <String, List<OccurrenceAction>>{};
      for (final a in actionsHere) {
        final list = byIdentity[a.identity.key] ??= [];
        final earlier = list.where((b) => b.sameAs(a)).firstOrNull;
        if (earlier != null) {
          problems.add(
            invalid(
              a.key,
              'occurrence action',
              'The same change is stated earlier for this occurrence.',
            ),
          );
          continue;
        }
        list.add(a);
      }
      for (final entry in byIdentity.entries) {
        final list = entry.value;
        final contradictory =
            list.length > 1 &&
            list.any(
              (a) => list.any((b) => !identical(a, b) && !a.composesWith(b)),
            );
        if (contradictory) {
          pairs.add(ActionPair(identityKey: entry.key, options: list));
        }
        occurrenceActions.addAll(list);
      }

      // Deletes: the first applies; a repeat is reported. The question it may
      // raise names the accepted actions only.
      final delete = deletesHere.firstOrNull;
      if (delete != null) {
        if (existing == null && createdDefinition == null) {
          problems.add(
            invalid(delete.key, 'delete', 'No item with id "${group.id}".'),
          );
        } else {
          final target = existing ?? createdDefinition!;
          for (final extra in deletesHere.skip(1)) {
            problems.add(
              invalid(extra.key, 'delete', 'A second delete of the same item.'),
            );
          }
          deletes.add(
            DefinitionDelete(
              key: delete.key,
              subject: InForce.on(target, AppDateUtils.today).title,
              definition: target,
              cascadeCount: existing == null
                  ? 0
                  : await _cascadeCount(existing),
              otherKeys: [
                if (createdDefinition != null && create != null) create.key,
                ...updates
                    .where((u) => u.existing.id == group.id)
                    .expand((u) => u.sourceKeys),
                for (final a in byIdentity.values.expand((l) => l)) a.key,
              ],
            ),
          );
        }
      }
    }

    // Day notes.
    for (final (i, raw) in noteRows.indexed) {
      final key = 'dayNotes[$i]';
      try {
        final map = JsonReader.element(raw, key);
        final action = JsonReader.optionalString(map, 'action', '') ?? 'create';
        switch (action) {
          case 'create':
            final date = JsonReader.date(map, 'date', '');
            final content = JsonReader.text(map, 'content', '');
            notesToCreate.add(
              NoteCreate(
                key: key,
                note: DayNote.create(date: date, content: content),
              ),
            );
          case 'delete':
            final id = JsonReader.string(map, 'id', '');
            final note = await _storage.getDayNote(id);
            if (note == null) {
              throw FormatException('No day note with id "$id".');
            }
            notesToDelete.add(NoteDelete(key: key, note: note));
          default:
            throw FormatException('Unknown action "$action".');
        }
      } on FormatException catch (e) {
        problems.add(invalid(key, 'day note', e.message));
      }
    }

    return ChangeSet(
      actions: [
        ...labelsToCreate,
        ...creates,
        ...updates,
        ...deletes,
        ...occurrenceActions,
        ...notesToCreate,
        ...notesToDelete,
      ],
      pairs: pairs,
      problems: problems,
    );
  }

  // ── Definition actions ──────────────────────────────────────────────

  Future<_BuiltCreate> _buildCreate(
    _RawAction raw,
    Map<String, TaskLabel> labels,
  ) async {
    final problems = <ImportProblem>[];
    final DefinitionEdit edit;
    try {
      edit = DefinitionEdit.fromPayload(raw.map, sourceKey: raw.key);
    } on FormatException catch (e) {
      problems.add(invalid(raw.key, 'create', e.message));
      return _BuiltCreate(null, problems);
    }
    return _finishCreate(raw.key, raw.isTask, edit, labels);
  }

  Future<_BuiltCreate> _finishCreate(
    String key,
    bool isTask,
    DefinitionEdit edit,
    Map<String, TaskLabel> labels,
  ) async {
    final problems = <ImportProblem>[];
    final refused = edit.refusedBy(isTask: isTask);
    if (refused.isNotEmpty) {
      problems.add(invalid(key, 'create', _refusal(key, refused)));
      return _BuiltCreate(null, problems);
    }
    final DefinitionBase d;
    try {
      d = edit.create(isTask: isTask, today: AppDateUtils.today);
    } on FormatException catch (e) {
      problems.add(invalid(key, 'create', e.message));
      return _BuiltCreate(null, problems);
    } on ArgumentError catch (e) {
      problems.add(invalid(key, 'create', '${e.name}: ${e.message}.'));
      return _BuiltCreate(null, problems);
    }
    if (d.fields.labelId case final labelId?
        when !labels.containsKey(labelId)) {
      problems.add(
        invalid(key, 'create', 'References unknown label "$labelId".'),
      );
      return _BuiltCreate(null, problems);
    }
    if (d.oneOff?.convertedFromId case final ref?) {
      if (await _definition(ref) == null) {
        problems.add(
          invalid(
            key,
            'create',
            'References a series "$ref" that does not exist.',
          ),
        );
        return _BuiltCreate(null, problems);
      }
    }
    final DefinitionCreate create;
    try {
      create = _repository.planCreate(d, key: key);
    } on FormatException catch (e) {
      problems.add(invalid(key, 'create', e.message));
      return _BuiltCreate(null, problems);
    }
    return _BuiltCreate(create, problems);
  }

  /// Several payload updates to one existing definition become one typed edit;
  /// same-field disagreements are questions. Each update is judged on its own
  /// first: one stating input the item cannot take, or an unknown label, is
  /// skipped with its reason and the rest merge, so no side of a disagreement
  /// carries a refused value; the merged edit is judged again for what only the
  /// combination shows.
  Future<_BuiltUpdate> _buildMergedUpdate(
    DefinitionBase existing,
    List<_RawAction> raws,
    Map<String, TaskLabel> labels,
    LabelName labelName,
  ) async {
    final problems = <ImportProblem>[];
    DefinitionEdit? merged;
    String? firstMergedKey;
    final disagreements = <Disagreement>[];
    for (final raw in raws) {
      final DefinitionEdit edit;
      try {
        edit = DefinitionEdit.fromPayload(raw.map, sourceKey: raw.key);
      } on FormatException catch (e) {
        problems.add(invalid(raw.key, 'update', e.message));
        continue;
      }
      final refused = edit.refusedBy(
        isTask: existing is TaskDefinition,
        existing: existing,
      );
      if (refused.isNotEmpty) {
        problems.add(invalid(raw.key, 'update', _refusal(raw.key, refused)));
        continue;
      }
      if (edit.changes[EditField.labelId] case final c?
          when c.value != null && !labels.containsKey(c.value)) {
        problems.add(
          invalid(raw.key, 'update', 'References unknown label "${c.value}".'),
        );
        continue;
      }
      if (merged == null) {
        merged = edit;
        firstMergedKey = raw.key;
      } else {
        final result = merged.merge(edit);
        merged = result.edit;
        // Each later change that differs is one pair against the change
        // kept so far, so every contributing change is offered.
        disagreements.addAll(result.disagreements);
      }
    }
    if (merged == null) {
      return _BuiltUpdate(null, problems);
    }
    return _BuiltUpdate(
      await _buildUpdate(
        existing,
        merged,
        disagreements,
        problems,
        labelName,
        fallbackKey: firstMergedKey!,
      ),
      problems,
    );
  }

  /// A planned save for [edit] on [existing]; input the item cannot take, an
  /// edit that changes nothing and a value the domain refuses are reported
  /// against [problems] and nothing is planned.
  Future<DefinitionUpdate?> _buildUpdate(
    DefinitionBase existing,
    DefinitionEdit edit,
    List<Disagreement> disagreements,
    List<ImportProblem> problems,
    LabelName labelName, {
    String fallbackKey = 'update',
  }) async {
    final key = edit.sourceKeys.firstOrNull ?? fallbackKey;
    final refused = edit.refusedBy(
      isTask: existing is TaskDefinition,
      existing: existing,
    );
    if (refused.isNotEmpty) {
      problems.add(invalid(key, 'update', _refusal(key, refused)));
      return null;
    }
    if (!edit.changesAnything(existing, AppDateUtils.today)) {
      problems.add(invalid(key, 'update', 'This update changes nothing.'));
      return null;
    }
    final DefinitionUpdate save;
    try {
      save = await _repository.planEdit(
        existing,
        edit,
        key: key,
        disagreements: disagreements,
        labelName: labelName,
      );
    } on FormatException catch (e) {
      problems.add(invalid(key, 'update', e.message));
      return null;
    } on ArgumentError catch (e) {
      // A value the domain refuses (a zero-length event): the document's.
      problems.add(invalid(key, 'update', '${e.name}: ${e.message}.'));
      return null;
    }
    return save;
  }

  /// The reasons an action is refused, joined; one stated by another
  /// payload action (an update folded into a create, a merged update) is
  /// named with its key.
  static String _refusal(
    String key,
    List<({String key, String message})> refused,
  ) => [
    for (final r in refused)
      r.key == key ? r.message : '${r.key}: ${r.message}',
  ].join(' ');

  Future<int> _cascadeCount(DefinitionBase d) async =>
      (await _storage.getRecordsForDefinition(d.id)).length;

  // ── Occurrence actions ──────────────────────────────────────────────

  /// [after] is the definition as it will be once this import's definition
  /// action on the same item has applied (null when there is none); the
  /// occurrence is re-checked against it.
  Future<_BuiltOccurrence> _buildOccurrenceAction(
    _RawAction raw,
    Map<String, TaskLabel> labels,
    LabelName labelName, {
    required DefinitionBase? after,
    required Map<String, bool> cancelledNow,
  }) async {
    final map = raw.map;
    final key = raw.key;
    final problems = <ImportProblem>[];
    final definitionId = JsonReader.string(map, 'definitionId', key);
    final definition = after ?? await _definition(definitionId);
    if (definition == null) {
      problems.add(
        invalid(key, 'occurrence action', 'No item with id "$definitionId".'),
      );
      return _BuiltOccurrence(null, problems);
    }

    final DateTime anchor;
    final String? actionName;
    try {
      anchor = JsonReader.date(map, 'anchorDate', '');
      actionName = JsonReader.optionalString(map, 'action', '');
    } on FormatException catch (e) {
      problems.add(invalid(key, 'occurrence action', e.message));
      return _BuiltOccurrence(null, problems);
    }
    final identity = OccurrenceIdentity(
      definitionId: definitionId,
      anchorDate: anchor,
    );
    final record = await _storage.getRecord(definition.id, anchor);
    final occurrence = OccurrenceProjector.occurrenceAt(
      definition,
      anchor: anchor,
      record: record,
      zone: AppDateUtils.deviceZone,
    );
    if (occurrence == null) {
      problems.add(
        invalid(
          key,
          'occurrence action',
          after != null
              ? 'This occurrence will not exist once the item\'s update in this import applies.'
              : 'No occurrence at ${identity.key}.',
        ),
      );
      return _BuiltOccurrence(null, problems);
    }

    final isTask = occurrence is TaskOccurrence;
    final OccurrenceAction action;
    final stated = _StatedFacts(map);
    final Fact? fact;
    try {
      fact = switch (actionName) {
        'complete' => CompleteFact(
          completedOn: stated.completedOn,
          note: stated.note,
          clearsNote: stated.clearsNote,
          checklistState: stated.checklistState,
        ),
        'skip' => SkipFact(note: stated.note, clearsNote: stated.clearsNote),
        'uncomplete' => const UncompleteFact(),
        'setNote' => SetNoteFact(stated.note),
        'setChecklist' => SetChecklistFact(
          checklistState: stated.checklistState,
          occurrenceChecklistItems: stated.occurrenceChecklistItems,
        ),
        _ => null,
      };
    } on FormatException catch (e) {
      problems.add(invalid(key, 'occurrence action', e.message));
      return _BuiltOccurrence(null, problems);
    }
    final stateKind = StateKind.values
        .where((k) => k.name == actionName)
        .firstOrNull;
    // A fact field the verb does not read refuses the action; a verb the
    // document does not know is reported below.
    if (fact != null || stateKind != null || actionName == 'edit') {
      final unused = stated.unread;
      if (unused.isNotEmpty) {
        problems.add(
          invalid(
            key,
            'occurrence action',
            unused.map((f) => '$f: not used by $actionName.').join(' '),
          ),
        );
        return _BuiltOccurrence(null, problems);
      }
    }
    if (fact != null) {
      if (!isTask) {
        problems.add(
          invalid(
            key,
            'occurrence action',
            '$actionName applies to tasks only.',
          ),
        );
        return _BuiltOccurrence(null, problems);
      }
      if (cancelledNow[identity.key] ?? occurrence.isCancelled) {
        problems.add(
          invalid(key, 'occurrence action', AppStrings.reinstateToChange),
        );
        return _BuiltOccurrence(null, problems);
      }
      if (fact case SetChecklistFact(
        checklistState: null,
        occurrenceChecklistItems: null,
      )) {
        problems.add(
          invalid(
            key,
            'occurrence action',
            'setChecklist needs checklistState or occurrenceChecklistItems.',
          ),
        );
        return _BuiltOccurrence(null, problems);
      }
      // A completion day of the wrong shape refuses the action.
      if (fact case CompleteFact(:final completedOn?)) {
        final shape = TaskFacts.completionShapeProblem(completedOn);
        if (shape != null) {
          problems.add(invalid(key, 'occurrence action', '$shape.'));
          return _BuiltOccurrence(null, problems);
        }
      }
      action = FactAction(
        key: key,
        identity: identity,
        occurrence: occurrence,
        fact: fact,
      );
    } else if (stateKind != null) {
      final isCancelled = cancelledNow[identity.key] ?? occurrence.isCancelled;
      switch (stateKind) {
        case StateKind.cancel:
          if (cancelledNow.containsKey(identity.key)
              ? isCancelled
              : !occurrence.isCancellable) {
            problems.add(
              invalid(
                key,
                'occurrence action',
                'Cancel applies to a pending occurrence.',
              ),
            );
            return _BuiltOccurrence(null, problems);
          }
        case StateKind.reinstate:
          if (!isCancelled) {
            problems.add(
              invalid(
                key,
                'occurrence action',
                'The occurrence is not cancelled.',
              ),
            );
            return _BuiltOccurrence(null, problems);
          }
        case StateKind.reset:
          break;
      }
      action = StateAction(
        key: key,
        identity: identity,
        occurrence: occurrence,
        kind: stateKind,
      );
      cancelledNow[identity.key] = stateKind == StateKind.cancel;
    } else if (actionName == 'edit') {
      final OccurrenceIntents intents;
      var scope = EditScope.thisOccurrence;
      try {
        switch (JsonReader.optionalString(map, 'scope', '')) {
          case 'thisAndFuture':
            scope = EditScope.thisAndFuture;
          case 'thisOccurrence':
          case null:
            break;
          case final other:
            throw FormatException(
              'scope: "$other" is not "thisOccurrence" or "thisAndFuture".',
            );
        }
        intents = _editIntents(map, occurrence, labels);
      } on FormatException catch (e) {
        problems.add(invalid(key, 'occurrence action', e.message));
        return _BuiltOccurrence(null, problems);
      }
      try {
        action = await _repository.planOccurrenceEdit(
          occurrence,
          intents,
          scope: scope,
          key: key,
          definition: definition,
          stated: true,
          labelName: labelName,
        );
      } on FormatException catch (e) {
        problems.add(invalid(key, 'occurrence action', e.message));
        return _BuiltOccurrence(null, problems);
      } on ArgumentError catch (e) {
        problems.add(
          invalid(key, 'occurrence action', '${e.name}: ${e.message}.'),
        );
        return _BuiltOccurrence(null, problems);
      }
    } else {
      problems.add(
        invalid(key, 'occurrence action', 'Unknown action "$actionName".'),
      );
      return _BuiltOccurrence(null, problems);
    }
    return _BuiltOccurrence(action, problems);
  }

  /// An edit payload as intents relative to the occurrence's current resolved
  /// state. A wrong-typed field, an empty edit, an unknown pin field or label,
  /// and a pin or a length the kind cannot hold throw [FormatException].
  OccurrenceIntents _editIntents(
    Map<String, dynamic> map,
    Occurrence occurrence,
    Map<String, TaskLabel> labels,
  ) {
    final isTask = occurrence is TaskOccurrence;
    final pins = <PinField, Object?>{};
    final rawPins = JsonReader.optionalMap(map, 'pins', '') ?? const {};
    for (final name in rawPins.keys) {
      final field = PinField.values.where((f) => f.name == name).firstOrNull;
      if (field == null) {
        throw FormatException('pins.$name: unknown field.');
      }
      if (!OccurrenceFields.kindHolds(field, isTask: isTask)) {
        throw FormatException(
          'pins.$name: does not apply to ${isTask ? 'a task' : 'an event'}.',
        );
      }
      final Object? value = switch (field) {
        PinField.title => OccurrenceFields.readTitle(rawPins, name, 'pins'),
        PinField.description ||
        PinField.location => JsonReader.optionalText(rawPins, name, 'pins'),
        PinField.labelId => JsonReader.optionalString(rawPins, name, 'pins'),
        PinField.checklist => DefinitionEdit.fromPayload({
          'checklist': {'value': rawPins[name]},
        }, sourceKey: 'pin').valueOf(EditField.checklist),
        PinField.reminders => DefinitionEdit.fromPayload({
          'reminders': {'value': rawPins[name]},
        }, sourceKey: 'pin').valueOf(EditField.reminders),
      };
      if (field == PinField.labelId &&
          value != null &&
          !labels.containsKey(value)) {
        throw FormatException('pins.labelId: unknown label "$value".');
      }
      pins[field] = value;
    }
    final timingPin = switch (JsonReader.optionalMap(map, 'timing', '')) {
      null => null,
      final m => OccurrenceTiming.fromJson(m, 'timing'),
    };
    if (isTask) {
      // A task's time is a point: an end, a duration or a span is refused.
      if (timingPin case final pin? when !pin.isPoint) {
        throw const FormatException(
          'timing: end time does not apply to a task.',
        );
      }
      for (final key in const ['durationMinutes', 'spanDays']) {
        if (map.containsKey(key)) {
          throw FormatException('$key: does not apply to a task.');
        }
      }
    }
    final intents = JsonReader.guarded(
      '',
      () => OccurrenceIntents(
        timingPin: timingPin,
        dayDelta: JsonReader.optionalInteger(map, 'moveDays', '') ?? 0,
        minuteDelta: JsonReader.optionalInteger(map, 'moveMinutes', '') ?? 0,
        timedDurationMinutes: JsonReader.optionalInteger(
          map,
          'durationMinutes',
          '',
        ),
        allDaySpanDays: JsonReader.optionalInteger(map, 'spanDays', ''),
        pins: pins,
      ),
    );
    if (intents.isEmpty) {
      throw const FormatException('The edit changes nothing.');
    }
    return intents;
  }

  // ── Parsing helpers ─────────────────────────────────────────────────

  Future<DefinitionBase?> _definition(String id) async =>
      await _storage.getTaskDefinition(id) ?? await _storage.getEvent(id);

  static ImportProblem invalid(String key, String what, String message) =>
      ImportProblem(actionKey: key, describe: '$what ($key)', message: message);

  /// A document's collection under [key]: absent is empty, anything but a
  /// list is a document problem.
  static List<dynamic> collection(Map<String, dynamic> data, String key) =>
      JsonReader.optionalList(data, key, '') ?? const [];

  static bool sameJson(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

  /// A value's JSON text, as a set member for de-duplication.
  static String sameJsonKey(Object? a) => jsonEncode(a);
}

/// The fact fields an occurrence action states, each read when its verb's
/// fact asks for it: the fields a verb reads are the ones it uses, and
/// [unread] names the others the action states.
final class _StatedFacts {
  _StatedFacts(this._map);

  /// The fact fields' keys, in the order a refusal names them.
  static const _keys = [
    'completedOn',
    'note',
    'checklistState',
    'occurrenceChecklistItems',
  ];

  final Map<String, dynamic> _map;
  final _read = <String>{};

  /// Reads [key] with [read] and records it as read.
  T _take<T>(String key, T Function(String key) read) {
    _read.add(key);
    return read(key);
  }

  DateTime? get completedOn =>
      _take('completedOn', (k) => JsonReader.optionalInstant(_map, k, ''));

  String? get note =>
      _take('note', (k) => JsonReader.optionalText(_map, k, ''));

  /// Whether the note is stated null or blank, which a complete or a skip
  /// reads as clearing it; an absent note is kept.
  bool get clearsNote => note == null && _map.containsKey('note');

  List<OccurrenceChecklistItemState>? get checklistState => _take(
    'checklistState',
    (k) => JsonReader.optionalObjects(
      _map,
      k,
      '',
      OccurrenceChecklistItemState.fromJson,
    ),
  );

  List<OccurrenceChecklistCustomItem>? get occurrenceChecklistItems => _take(
    'occurrenceChecklistItems',
    (k) => JsonReader.optionalObjects(
      _map,
      k,
      '',
      OccurrenceChecklistCustomItem.fromJson,
    ),
  );

  /// The fact fields stated that no read asked for.
  List<String> get unread => [
    for (final k in _keys)
      if (_map.containsKey(k) && !_read.contains(k)) k,
  ];
}

class _RawAction {
  const _RawAction({
    required this.key,
    required this.isTask,
    required this.action,
    required this.map,
  });

  final String key;
  final bool isTask;
  final String action;
  final Map<String, dynamic> map;
}

class _TargetGroup {
  _TargetGroup(this.id);

  final String id;
  final List<_RawAction> actions = [];
  final List<_RawAction> occurrenceActions = [];
}

class _BuiltCreate {
  const _BuiltCreate(this.action, this.problems);

  final DefinitionCreate? action;
  final List<ImportProblem> problems;
}

class _BuiltUpdate {
  const _BuiltUpdate(this.update, this.problems);

  final DefinitionUpdate? update;
  final List<ImportProblem> problems;
}

class _BuiltOccurrence {
  const _BuiltOccurrence(this.action, this.problems);

  final OccurrenceAction? action;
  final List<ImportProblem> problems;
}
