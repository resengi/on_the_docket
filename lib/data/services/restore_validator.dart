import '../../core/constants/app_strings.dart';
import '../../domain/definition_edit.dart';
import '../../domain/occurrence/edit_census.dart';
import '../../domain/occurrence/history_diff.dart';
import '../../domain/occurrence/in_force.dart';
import '../../domain/occurrence/label_lifecycle.dart';
import '../../domain/occurrence/occurrence_projector.dart';
import '../../shared/utils/date_utils.dart';
import '../../shared/utils/editor_text.dart';
import '../json_reader.dart';
import '../models/checklist_item.dart';
import '../models/day_note.dart';
import '../models/definition_base.dart';
import '../models/event_definition.dart';
import '../models/occurrence.dart';
import '../models/occurrence_records.dart';
import '../models/occurrence_state.dart';
import '../models/reminder.dart';
import '../models/schedule.dart';
import '../models/series_rule.dart';
import '../models/task_definition.dart';
import '../models/task_label.dart';
import '../models/trash_item.dart';
import '../repositories/docket_repository.dart';
import 'change_set.dart';
import 'docket_import_export_service.dart';
import 'import_validator.dart';
import 'storage_service.dart';

/// A backup compared to the device, as the planned actions the shared path
/// applies: a row the device lacks is a create; an identical row is counted; a
/// row that differs is one decision per field, per interval of days or per
/// fact, each "the device's or the backup's", applied through the same planning
/// the editor and the range import use. A Trash row that differs, or a
/// definition whose schedule kind or origin series differs, is reported as a
/// problem instead. Nothing is written here.
class RestoreValidator {
  RestoreValidator({
    required StorageService storage,
    required DocketRepository repository,
  }) : _storage = storage,
       _repository = repository;

  final StorageService _storage;
  final DocketRepository _repository;

  Future<ChangeSet> validateFull(Map<String, dynamic> data) async {
    final today = AppDateUtils.today;
    final documentProblems = ImportValidator.envelopeProblems(
      data,
      DocketImportExportService.kindBackup,
    );
    if (documentProblems.isNotEmpty) {
      return ChangeSet(documentProblems: documentProblems);
    }
    final Map<String, List<dynamic>> rows;
    try {
      rows = {
        for (final key in const [
          'labels',
          'tasks',
          'events',
          'taskOccurrences',
          'eventOccurrences',
          'dayNotes',
          'trash',
        ])
          key: ImportValidator.collection(data, key),
      };
    } on FormatException catch (e) {
      return ChangeSet(documentProblems: [e.message]);
    }
    final problems = <ImportProblem>[];
    final actions = <PlannedAction>[];
    var identical = 0;

    // Device state, by identity.
    final deviceTasks = {
      for (final t in await _storage.getAllTaskDefinitions()) t.id: t,
    };
    final deviceEvents = {
      for (final e in await _storage.getAllEvents()) e.id: e,
    };
    final deviceLabels = {
      for (final l in await _storage.getAllLabels()) l.id: l,
    };
    final deviceNotes = {
      for (final n in await _storage.getAllDayNotes()) n.id: n,
    };
    final deviceTrash = {
      for (final t in await _storage.getTrashItems()) t.id: t,
    };
    final deviceRecords = {
      for (final r in await _storage.getAllRecords()) r.compositeKey: r,
    };
    // The backup's records by key, so a one-off's date question can say that
    // the backup's day comes with its record.
    final backupRecordKeys = <String>{};
    for (final collection in const ['taskOccurrences', 'eventOccurrences']) {
      for (final raw in rows[collection]!) {
        try {
          backupRecordKeys.add(
            OccurrenceRecord.compositeKeyOf(JsonReader.element(raw, '')),
          );
        } on FormatException catch (_) {
          // The row is read again below, where its problem is reported.
        }
      }
    }

    // Backup identities: a rejected definition owns nothing; a label a
    // definition names must exist on the device or in the backup.
    final backupLabels = <String, TaskLabel>{};
    final backupTasks = <String, TaskDefinition>{};
    final backupEvents = <String, EventDefinition>{};
    final rejectedDefinitions = <String, String>{};
    // The date question of a one-off the device holds on another day, by
    // definition id: its backup-only record stands or falls with it.
    final oneOffDateKeys = <String, String>{};
    final seen = <String>{};

    bool labelKnown(String labelId) =>
        deviceLabels.containsKey(labelId) || backupLabels.containsKey(labelId);
    String labelName(String id) =>
        (deviceLabels[id] ?? backupLabels[id])?.name ?? id;
    List<String> labelProblems(Set<String> named) => [
      for (final labelId in named)
        if (!labelKnown(labelId)) 'References unknown label "$labelId".',
    ];

    // A one-off made from a series names it; the series must be in the backup.
    final backupDefinitionIds = {
      for (final collection in const ['tasks', 'events'])
        for (final raw in rows[collection]!)
          if (raw case {'id': final String id}) id,
    };
    List<String> referenceProblems(DefinitionBase d) => [
      if (d.oneOff?.convertedFromId case final ref?
          when !backupDefinitionIds.contains(ref))
        'References a series "$ref" that is not in the backup.',
    ];

    /// Each row of [collection] parsed and checked; [onRow] gets the ones
    /// that pass, with their key.
    Future<void> classify<T>({
      required String collection,
      required T Function(Map<String, dynamic>, String path) parse,
      required String Function(T) identity,
      required Future<void> Function(String key, T parsed) onRow,
      List<String> Function(T)? check,
      void Function(String key, T parsed)? rejected,
    }) async {
      for (final (i, raw) in rows[collection]!.indexed) {
        final key = '$collection[$i]';
        final T parsed;
        try {
          parsed = parse(JsonReader.element(raw, key), key);
        } on FormatException catch (e) {
          problems.add(ImportValidator.invalid(key, collection, e.message));
          continue;
        }
        final id = identity(parsed);
        if (!seen.add('$collection:$id')) {
          problems.add(
            ImportValidator.invalid(
              key,
              collection,
              'Duplicate identity "$id" in the backup.',
            ),
          );
          continue;
        }
        final checkProblems = check?.call(parsed) ?? const [];
        if (checkProblems.isNotEmpty) {
          problems.add(
            ImportValidator.invalid(key, collection, checkProblems.join(' ')),
          );
          rejected?.call(key, parsed);
          continue;
        }
        await onRow(key, parsed);
      }
    }

    // ── Labels: a field each.
    await classify<TaskLabel>(
      collection: 'labels',
      parse: (m, p) {
        final l = TaskLabel.fromJson(m, p);
        backupLabels[l.id] = l;
        return l;
      },
      identity: (l) => l.id,
      onRow: (key, label) async {
        final existing = deviceLabels[label.id];
        if (existing == null) {
          actions.add(LabelCreate(key: key, label: label));
          return;
        }
        var differs = false;
        if (existing.name != label.name) {
          differs = true;
          actions.add(
            LabelUpdate(
              key: '$key:name',
              labelId: label.id,
              subject: existing.name,
              name: label.name,
              choice: _choice(
                key: 'restore:labels:${label.id}:name',
                subject: existing.name,
                field: QuestionField.name,
                device: existing.name,
                backup: label.name,
              ),
            ),
          );
        }
        if (existing.colorValue != label.colorValue) {
          differs = true;
          actions.add(
            LabelUpdate(
              key: '$key:colour',
              labelId: label.id,
              subject: existing.name,
              colorValue: label.colorValue,
              choice: _choice(
                key: 'restore:labels:${label.id}:colour',
                subject: existing.name,
                field: QuestionField.colour,
                device: '',
                backup: '',
                beforeColour: existing.colorValue,
                afterColour: label.colorValue,
              ),
            ),
          );
        }
        if (!differs) {
          identical++;
        }
      },
    );

    // ── Definitions: a create, or one decision per differing field and
    // interval, planned as an edit of the device's.
    Future<void> definitionRow(
      String key,
      DefinitionBase backup,
      DefinitionBase? existing,
    ) async {
      if (existing == null) {
        actions.add(_repository.planCreate(backup, key: key));
        return;
      }
      if (ImportValidator.sameJson(existing.toJson(), backup.toJson())) {
        identical++;
        return;
      }
      final disagreements = <Disagreement>[];
      final windowed = <FieldEdit>[];
      final changes = <EditField, FieldEdit>{};
      void row(
        EditField field,
        FieldEdit change, {
        required String device,
        required String backupText,
        DateTime? from,
        DateTime? until,
        FieldEdit? both,
      }) {
        if (change.isWindowed) {
          windowed.add(change);
        } else {
          changes[field] = change;
        }
        disagreements.add(
          Disagreement(
            field,
            kept: DefinitionEdit.none,
            other: DefinitionEdit(changes, windowed: windowed),
            change: change,
            deviceOrBackup: true,
            definitionId: existing.id,
            before: device,
            after: backupText,
            bothAllowed: both != null,
            both: both,
            from: from,
            until: until,
          ),
        );
        if (field == EditField.date) {
          oneOffDateKeys[existing.id] = disagreements.last.key;
        }
      }

      switch ((existing.schedule, backup.schedule)) {
        case (final RecurringSchedule a, final RecurringSchedule b):
          // A differing start date is a row like any other: the backup's moves
          // the anchor as the editor does.
          if (a.startDate != b.startDate) {
            row(
              EditField.startDate,
              FieldEdit(
                EditField.startDate,
                b.startDate,
                sourceKey: '$key:startDate',
              ),
              device: AppDateUtils.formatShortDate(a.startDate),
              backupText: AppDateUtils.formatShortDate(b.startDate),
            );
          }
          for (final c in HistoryDiff.of(existing, backup)) {
            final field = EditField.values.firstWhere(
              (e) => e.historyField == c.field,
            );
            final change = FieldEdit(
              field,
              c.backup,
              sourceKey:
                  '$key:${c.field.name}:${AppDateUtils.formatDay(c.from)}',
              from: c.from,
              until: c.until,
            );
            FieldEdit? both;
            if (c.field == HistoryField.checklist) {
              both = FieldEdit(
                field,
                _unionChecklist(
                  c.device as List<ChecklistItem>,
                  c.backup as List<ChecklistItem>,
                ),
                sourceKey: '${change.sourceKey}:both',
                from: c.from,
                until: c.until,
              );
            }
            row(
              field,
              change,
              device: c.field.describe(c.device, labelName: labelName),
              backupText: c.field.describe(c.backup, labelName: labelName),
              from: c.from,
              until: c.until,
              both: both,
            );
          }
        case (final OneOffSchedule a, final OneOffSchedule b):
          // A differing origin series refuses the row and its records: a
          // restore does not change what a one-off was made from.
          if (a.convertedFromId != b.convertedFromId) {
            problems.add(
              ImportValidator.invalid(
                key,
                'restore',
                'The series this one-off was made from differs in the backup.',
              ),
            );
            rejectedDefinitions[existing.id] = key;
            return;
          }
          void oneOff(EditField field, Object? dv, Object? bv) {
            if (ImportValidator.sameJson(_json(dv), _json(bv))) {
              return;
            }
            row(
              field,
              FieldEdit(field, bv, sourceKey: '$key:${field.name}'),
              device: FieldEdit.describe(field, dv, labelName: labelName),
              backupText: FieldEdit.describe(field, bv, labelName: labelName),
            );
          }

          final af = existing.fields;
          final bf = backup.fields;
          oneOff(EditField.title, af.title, bf.title);
          oneOff(EditField.description, af.description, bf.description);
          oneOff(EditField.labelId, af.labelId, bf.labelId);
          if (af is EventFields && bf is EventFields) {
            oneOff(EditField.location, af.location, bf.location);
          }
          if (af is TaskFields && bf is TaskFields) {
            oneOff(EditField.checklist, af.checklist, bf.checklist);
          }
          oneOff(EditField.timing, existing.timing, backup.timing);
          if (a.date != b.date) {
            // The backup's day comes whole: its record, when the backup holds
            // one, rides the date answer, and the label says so.
            final rides = backupRecordKeys.contains(
              OccurrenceRecord.buildCompositeKey(existing.id, b.date),
            );
            row(
              EditField.date,
              FieldEdit(EditField.date, b.date, sourceKey: '$key:date'),
              device: AppDateUtils.formatShortDate(a.date),
              backupText:
                  '${AppDateUtils.formatShortDate(b.date)}'
                  '${rides ? ", with the backup's record for that day" : ''}',
            );
          }
        // A differing schedule kind refuses the row and its records: a restore
        // does not convert.
        case (RecurringSchedule(), OneOffSchedule()):
          problems.add(
            ImportValidator.invalid(
              key,
              'restore',
              'It is recurring on the device and a one-off in the backup.',
            ),
          );
          rejectedDefinitions[existing.id] = key;
          return;
        case (OneOffSchedule(), RecurringSchedule()):
          problems.add(
            ImportValidator.invalid(
              key,
              'restore',
              'It is a one-off on the device and recurring in the backup.',
            ),
          );
          rejectedDefinitions[existing.id] = key;
          return;
      }
      // Single-valued policies (reminders may be both).
      if (!ImportValidator.sameJson(
        existing.reminders.map((r) => r.toJson()).toList(),
        backup.reminders.map((r) => r.toJson()).toList(),
      )) {
        row(
          EditField.reminders,
          FieldEdit(
            EditField.reminders,
            backup.reminders,
            sourceKey: '$key:reminders',
          ),
          device: FieldEdit.describe(EditField.reminders, existing.reminders),
          backupText: FieldEdit.describe(EditField.reminders, backup.reminders),
          both: FieldEdit(
            EditField.reminders,
            _unionReminders(existing.reminders, backup.reminders),
            sourceKey: '$key:reminders:both',
          ),
        );
      }
      if (!ImportValidator.sameJson(
        existing.archive?.toJson(),
        backup.archive?.toJson(),
      )) {
        row(
          EditField.archive,
          FieldEdit(
            EditField.archive,
            backup.archive,
            sourceKey: '$key:archive',
          ),
          device: _archive(existing.archive),
          backupText: _archive(backup.archive),
        );
      }
      if (disagreements.isEmpty) {
        // Differs only in what no decision covers, such as its timestamps.
        identical++;
        return;
      }
      try {
        actions.add(
          await _repository.planEdit(
            existing,
            DefinitionEdit.none,
            key: key,
            disagreements: disagreements,
          ),
        );
      } on FormatException catch (e) {
        problems.add(ImportValidator.invalid(key, 'restore', e.message));
      }
    }

    await classify<TaskDefinition>(
      collection: 'tasks',
      parse: (m, p) {
        final t = TaskDefinition.fromJson(m, p);
        backupTasks[t.id] = t;
        return t;
      },
      identity: (t) => t.id,
      check: (t) => [
        if (deviceEvents.containsKey(t.id) || backupEvents.containsKey(t.id))
          'Id "${t.id}" is also an event.',
        ..._seriesProblems(t),
        ...labelProblems(LabelLifecycle.labelsNamedBy(t)),
        ...referenceProblems(t),
      ],
      rejected: (key, t) => rejectedDefinitions[t.id] = key,
      onRow: (key, t) => definitionRow(key, t, deviceTasks[t.id]),
    );
    await classify<EventDefinition>(
      collection: 'events',
      parse: (m, p) {
        final e = EventDefinition.fromJson(m, p);
        backupEvents[e.id] = e;
        return e;
      },
      identity: (e) => e.id,
      check: (e) => [
        if (deviceTasks.containsKey(e.id) || backupTasks.containsKey(e.id))
          'Id "${e.id}" is also a task.',
        ..._seriesProblems(e),
        ...labelProblems(LabelLifecycle.labelsNamedBy(e)),
        ...referenceProblems(e),
      ],
      rejected: (key, e) => rejectedDefinitions[e.id] = key,
      onRow: (key, e) => definitionRow(key, e, deviceEvents[e.id]),
    );

    // ── Records: the actions that take the device's day to the backup's, one
    // decision each.
    DefinitionBase? ownerOf(String id) =>
        deviceTasks[id] ??
        deviceEvents[id] ??
        backupTasks[id] ??
        backupEvents[id];
    String ownerProblem(
      String definitionId,
      String kind,
    ) => switch (rejectedDefinitions[definitionId]) {
      final key? => 'Owner $key was not restored.',
      null =>
        'Owner "$definitionId" is not ${kind == 'task' ? 'a task' : 'an event'}.',
    };
    bool ownedTask(String id) =>
        !rejectedDefinitions.containsKey(id) &&
        (deviceTasks.containsKey(id) || backupTasks.containsKey(id));
    bool ownedEvent(String id) =>
        !rejectedDefinitions.containsKey(id) &&
        (deviceEvents.containsKey(id) || backupEvents.containsKey(id));
    // What a record must be, whichever row of the backup holds it: a
    // completion in one of the app's two shapes, no pin its kind cannot hold (a
    // title pin is judged where it is read) and, on a one-off, the one-off's
    // day with no change of its own, as the app's editors change the one-off
    // itself. [owner] is given for a record in a Trash row; a record's own row
    // is judged by the backup's definition where the backup holds it, since its
    // records are written with its day.
    List<String> recordProblems(OccurrenceRecord r, [DefinitionBase? owner]) {
      final isTask = r is TaskOccurrenceRecord;
      owner ??=
          backupTasks[r.definitionId] ??
          backupEvents[r.definitionId] ??
          ownerOf(r.definitionId);
      return [
        if (r case TaskOccurrenceRecord(facts: TaskFacts(:final completedOn?)))
          ?TaskFacts.completionShapeProblem(completedOn),
        for (final field in r.intents.fieldPins.keys)
          if (!OccurrenceFields.kindHolds(field, isTask: isTask))
            'A ${field.name} pin does not apply to '
                '${isTask ? 'a task' : 'an event'}.',
        if (owner?.oneOff case final oneOff?)
          if (oneOff.date != r.anchorDate)
            'A one-off holds a record on its own day only.'
          else if (!r.intents.isEmpty)
            'A one-off is changed on the one-off itself, not on the record of '
                'its day.',
      ];
    }

    Future<void> recordRow(String key, OccurrenceRecord backup) async {
      final definition = ownerOf(backup.definitionId)!;
      final device = deviceRecords[backup.compositeKey];
      if (device == null) {
        // A record only in the backup is written as its row: the app keeps a
        // record whether or not its day shows, and there is no device value to
        // choose against. On a one-off the device holds on another day, the row
        // is written only if the backup's day is taken.
        actions.add(
          RecordCreate(
            key: key,
            record: backup,
            subject: InForce.on(definition, today).title,
            onlyIfTaken: oneOffDateKeys[backup.definitionId],
          ),
        );
        return;
      }
      if (ImportValidator.sameJson(device.toJson(), backup.toJson())) {
        identical++;
        return;
      }
      // A record both sides hold: the actions that take the device's day to the
      // backup's, one decision each. The day is projected as the device shows
      // it, or as the backup's definition would, since the restore may take
      // that definition and un-hide the day; the apply re-resolves each action
      // against what the earlier ones left.
      final occurrence =
          OccurrenceProjector.occurrenceAt(
            definition,
            anchor: backup.anchorDate,
            record: device,
            zone: AppDateUtils.deviceZone,
          ) ??
          OccurrenceProjector.occurrenceAt(
            backupTasks[backup.definitionId] ??
                backupEvents[backup.definitionId] ??
                definition,
            anchor: backup.anchorDate,
            record: backup,
            zone: AppDateUtils.deviceZone,
          );
      if (occurrence == null) {
        problems.add(
          ImportValidator.invalid(
            key,
            'record',
            'No occurrence of "${InForce.on(definition, today).title}" on ${AppDateUtils.formatShortDate(backup.anchorDate)}.',
          ),
        );
        return;
      }
      final identity = OccurrenceIdentity(
        definitionId: backup.definitionId,
        anchorDate: backup.anchorDate,
      );
      final subject = occurrence.title;
      final base = 'restore:${backup.compositeKey}';
      ValueQuestion choice(
        String fact,
        QuestionField field,
        String dv,
        String bv,
      ) => _choice(
        key: '$base:$fact',
        subject: subject,
        field: field,
        device: dv,
        backup: bv,
        definitionId: backup.definitionId,
        day: backup.anchorDate,
      );

      // The actions in the order that reaches the backup's state: a reinstate
      // first, so the facts are written on a live record; the facts; a cancel
      // after them; the edits last, re-planned at apply against the state the
      // earlier actions left.
      final facts = <PlannedAction>[];
      final deviceCancelled = device.isCancelled;
      final cancelledDiffers = deviceCancelled != backup.isCancelled;
      ValueQuestion? standing;
      if (backup is TaskOccurrenceRecord) {
        final df = device is TaskOccurrenceRecord
            ? device.facts
            : TaskFacts.none;
        final bf = backup.facts;
        final statusDiffers = df.status != bf.status;
        final dayDiffers =
            !statusDiffers &&
            bf.status == TaskStatus.completed &&
            df.completedOn != bf.completedOn;
        final noteDiffers = df.note != bf.note;
        final ticksDiffer =
            !ImportValidator.sameJson(
              df.checklistState.map((s) => s.toJson()).toList(),
              bf.checklistState.map((s) => s.toJson()).toList(),
            ) ||
            !ImportValidator.sameJson(
              df.occurrenceChecklistItems.map((s) => s.toJson()).toList(),
              bf.occurrenceChecklistItems.map((s) => s.toJson()).toList(),
            );
        if (deviceCancelled &&
            !cancelledDiffers &&
            (statusDiffers || dayDiffers || noteDiffers || ticksDiffer)) {
          // A cancelled occurrence takes no fact: a record cancelled on both
          // sides keeps the device's facts, and the row says so.
          problems.add(
            ImportValidator.invalid(
              key,
              'record',
              AppStrings.reinstateToChange,
            ),
          );
        } else {
          // A task's status and its cancelled flag are one standing: when
          // both differ they are one question, so a kept completion is never
          // paired with a taken cancel. A cancelled device record's note and
          // ticks ride the same question: a fact lands only once the record
          // is reinstated, so taking the backup's state takes them with it.
          final rides = deviceCancelled && (noteDiffers || ticksDiffer);
          String standingOf(TaskFacts f, bool isCancelled) => [
            EditCensus.describeStatus(f),
            if (rides && noteDiffers) 'note ${_text(f.note)}',
            if (rides && ticksDiffer) 'ticks ${EditCensus.describeTicks(f)}',
            isCancelled ? 'cancelled' : 'not cancelled',
          ].join(', ');
          if (cancelledDiffers && (statusDiffers || dayDiffers || rides)) {
            standing = choice(
              'standing',
              QuestionField.status,
              standingOf(df, deviceCancelled),
              standingOf(bf, backup.isCancelled),
            );
          }
          final ridden = rides ? standing : null;
          if (statusDiffers || dayDiffers) {
            facts.add(
              FactAction(
                key: '$key:status',
                identity: identity,
                occurrence: occurrence,
                fact: switch (bf.status) {
                  TaskStatus.completed => CompleteFact(
                    completedOn: bf.completedOn,
                  ),
                  TaskStatus.skipped => const SkipFact(),
                  TaskStatus.pending => const UncompleteFact(),
                },
                choice:
                    standing ??
                    choice(
                      dayDiffers ? 'completedOn' : 'status',
                      dayDiffers
                          ? QuestionField.completion
                          : QuestionField.status,
                      dayDiffers
                          ? EditCensus.describeDay(df.completedOn)
                          : EditCensus.describeStatus(df),
                      dayDiffers
                          ? EditCensus.describeDay(bf.completedOn)
                          : EditCensus.describeStatus(bf),
                    ),
              ),
            );
          }
          if (noteDiffers) {
            facts.add(
              FactAction(
                key: '$key:note',
                identity: identity,
                occurrence: occurrence,
                fact: SetNoteFact(bf.note),
                choice:
                    ridden ??
                    choice(
                      'note',
                      QuestionField.note,
                      _text(df.note),
                      _text(bf.note),
                    ),
              ),
            );
          }
          if (ticksDiffer) {
            facts.add(
              FactAction(
                key: '$key:checklist',
                identity: identity,
                occurrence: occurrence,
                fact: SetChecklistFact(
                  checklistState: bf.checklistState,
                  occurrenceChecklistItems: bf.occurrenceChecklistItems,
                ),
                choice:
                    ridden ??
                    choice(
                      'checklist',
                      QuestionField.checklistState,
                      EditCensus.describeTicks(df),
                      EditCensus.describeTicks(bf),
                    ),
              ),
            );
          }
        }
      }
      final cancelled = !cancelledDiffers
          ? null
          : StateAction(
              key: '$key:cancelled',
              identity: identity,
              occurrence: occurrence,
              kind: backup.isCancelled ? StateKind.cancel : StateKind.reinstate,
              choice:
                  standing ??
                  choice(
                    'cancelled',
                    QuestionField.cancelled,
                    deviceCancelled ? 'cancelled' : 'not cancelled',
                    backup.isCancelled ? 'cancelled' : 'not cancelled',
                  ),
            );
      if (cancelled != null && !backup.isCancelled) {
        actions.add(cancelled);
      }
      actions.addAll(facts);
      if (cancelled != null && backup.isCancelled) {
        actions.add(cancelled);
      }
      // One decision per differing intent field; the chosen fields assemble the
      // record's intents, written whole.
      final deviceIntents = device.intents;
      final differing = [
        for (final f in IntentField.values)
          if (!deviceIntents.sameField(f, backup.intents)) f,
      ];
      if (differing.isNotEmpty) {
        actions.add(
          await _repository.planOccurrenceEdit(
            occurrence,
            backup.intents,
            scope: EditScope.thisOccurrence,
            key: '$key:intents',
            definition: definition,
            stated: true,
            replaces: true,
            restore: RestoreIntents(
              backup: backup.intents,
              device: deviceIntents,
              rows: [
                for (final f in differing)
                  IntentChoice(
                    f,
                    choice(
                      'intents:${f.name}',
                      _intentField(f),
                      _intentValue(f, deviceIntents, labelName),
                      _intentValue(f, backup.intents, labelName),
                    ),
                  ),
              ],
            ),
          ),
        );
      }
    }

    await classify<TaskOccurrenceRecord>(
      collection: 'taskOccurrences',
      parse: TaskOccurrenceRecord.fromJson,
      identity: (r) => r.compositeKey,
      check: (r) => [
        if (!ownedTask(r.definitionId)) ownerProblem(r.definitionId, 'task'),
        ...recordProblems(r),
        ...labelProblems(LabelLifecycle.labelsPinnedBy([r])),
      ],
      onRow: recordRow,
    );
    await classify<EventOccurrenceRecord>(
      collection: 'eventOccurrences',
      parse: EventOccurrenceRecord.fromJson,
      identity: (r) => r.compositeKey,
      check: (r) => [
        if (!ownedEvent(r.definitionId)) ownerProblem(r.definitionId, 'event'),
        ...recordProblems(r),
        ...labelProblems(LabelLifecycle.labelsPinnedBy([r])),
      ],
      onRow: recordRow,
    );

    // ── Day notes: keep, take, or both.
    await classify<DayNote>(
      collection: 'dayNotes',
      parse: DayNote.fromJson,
      identity: (n) => n.id,
      onRow: (key, note) async {
        final existing = deviceNotes[note.id];
        if (existing == null) {
          actions.add(NoteCreate(key: key, note: note));
          return;
        }
        if (existing.content == note.content && existing.date == note.date) {
          identical++;
          return;
        }
        actions.add(
          NoteUpdate(
            key: key,
            note: note,
            choice: _choice(
              key: 'restore:dayNotes:${note.id}',
              subject: 'Day note',
              field: QuestionField.content,
              device: existing.content,
              backup: note.content,
              bothAllowed: true,
              day: note.date,
            ),
          ),
        );
      },
    );

    // ── Trash rows: added, or a problem when they differ. Each definition in
    // a row and each record with it is held to what the backup's own rows of
    // them are; the records are their definition's, and a one-off has its
    // series in the same row. A label one names that is not stored is not a
    // problem: it is cleared when the item leaves the Trash.
    final trashBundles = <String, List<TrashBundle>>{};
    await classify<TrashItem>(
      collection: 'trash',
      parse: (m, p) {
        final item = TrashItem.fromJson(m, p);
        trashBundles[item.id] = item.bundles;
        return item;
      },
      identity: (t) => t.id,
      check: (item) => [
        for (final b in trashBundles[item.id]!) ...[
          if (b.definition.oneOff?.convertedFromId case final ref?
              when !trashBundles[item.id]!.any((o) => o.definition.id == ref))
            'References a series "$ref" that is not in the same Trash row.',
          ..._seriesProblems(b.definition),
          for (final r in b.records) ...[
            if (r.definitionId != b.definition.id)
              'Holds a record of "${r.definitionId}", which is not its item.',
            ...recordProblems(r, b.definition),
          ],
        ],
      ],
      onRow: (key, item) async {
        final existing = deviceTrash[item.id];
        if (existing == null) {
          actions.add(TrashCreate(key: key, item: item));
        } else if (ImportValidator.sameJson(existing.toJson(), item.toJson())) {
          identical++;
        } else {
          problems.add(
            ImportValidator.invalid(
              key,
              'trash',
              "Trash row \"${item.title}\" differs from the device's; not restored.",
            ),
          );
        }
      },
    );

    return ChangeSet(
      actions: actions,
      problems: problems,
      notes: [
        if (identical > 0)
          '${AppStrings.plural(identical, 'row')} already identical',
      ],
      fromBackup: true,
    );
  }

  // ── Rows ────────────────────────────────────────────────────────────

  static ValueQuestion _choice({
    required String key,
    required String subject,
    required QuestionField field,
    required String device,
    required String backup,
    bool bothAllowed = false,
    String? definitionId,
    DateTime? day,
    int? beforeColour,
    int? afterColour,
  }) => ValueQuestion(
    key: key,
    subject: subject,
    field: field,
    before: device,
    after: backup,
    bothAllowed: bothAllowed,
    beforeColour: beforeColour,
    afterColour: afterColour,
    deviceOrBackup: true,
    definitionId: definitionId,
    day: day,
  );

  static String _text(Object? v) => switch (v) {
    null => '(none)',
    String s when s.isEmpty => '(none)',
    final x => '$x',
  };

  static QuestionField _intentField(IntentField f) => switch (f) {
    IntentField.timing => QuestionField.timing,
    IntentField.duration || IntentField.span => QuestionField.duration,
    IntentField.move => QuestionField.move,
    IntentField.title => QuestionField.title,
    IntentField.description => QuestionField.description,
    IntentField.labelId => QuestionField.label,
    IntentField.location => QuestionField.location,
    IntentField.checklist => QuestionField.checklist,
    IntentField.reminders => QuestionField.reminders,
  };

  /// A record's value for one intent field as a restore row shows it: an
  /// absent pin is the series' own value.
  static String _intentValue(
    IntentField f,
    OccurrenceIntents i,
    LabelName labelName,
  ) => switch (f) {
    IntentField.timing =>
      i.timingPin == null
          ? "(the series')"
          : EditorText.describeTiming(i.timingPin!),
    IntentField.move =>
      !i.hasMovement
          ? 'no move'
          : [
              if (i.dayDelta != 0) _signed(i.dayDelta, 'day'),
              if (i.minuteDelta != 0) _signed(i.minuteDelta, 'minute'),
            ].join(', '),
    IntentField.duration =>
      i.timedDurationMinutes == null
          ? "(the series')"
          : FieldEdit.describe(
              EditField.timedDurationMinutes,
              i.timedDurationMinutes,
            ),
    IntentField.span =>
      i.allDaySpanDays == null
          ? "(the series')"
          : FieldEdit.describe(EditField.allDaySpanDays, i.allDaySpanDays),
    _ =>
      !i.pins.containsKey(f.pin)
          ? "(the series')"
          : FieldEdit.describe(
              EditField.ofPin(f.pin!),
              i.pins[f.pin],
              labelName: labelName,
            ),
  };

  static String _signed(int n, String unit) =>
      '${n > 0 ? '+' : ''}${AppStrings.plural(n, unit)}';

  static String _archive(Object? a) =>
      a == null ? 'not archived' : FieldEdit.describe(EditField.archive, a);

  static Object? _json(Object? v) => switch (v) {
    OccurrenceTiming t => t.toJson(),
    List<ChecklistItem> c => c.map((i) => i.toJson()).toList(),
    DateTime d => d.toIso8601String(),
    _ => v,
  };

  static List<ChecklistItem> _unionChecklist(
    List<ChecklistItem> device,
    List<ChecklistItem> backup,
  ) => [
    ...device,
    for (final b in backup)
      if (!device.any((d) => d.id == b.id)) b,
  ];

  static List<Reminder> _unionReminders(
    List<Reminder> device,
    List<Reminder> backup,
  ) {
    final seen = {
      for (final r in device) ImportValidator.sameJsonKey(r.toJson()),
    };
    return [
      ...device,
      for (final b in backup)
        if (seen.add(ImportValidator.sameJsonKey(b.toJson()))) b,
    ];
  }

  // ── Checks ──────────────────────────────────────────────────────────

  /// What a definition's series cannot be: a rule on a field its kind does not
  /// hold, two rules of one field over the same days or, its rules being
  /// valid, no occurrence at all. The projector walks the rules, so a bad one
  /// is reported, not walked.
  static List<String> _seriesProblems(DefinitionBase d) {
    final out = <String>[];
    final rules = d.recurring?.rules ?? const <SeriesRule>[];
    for (final r in rules) {
      // A task's timing rules are the model's: `TaskDefinition` refuses a
      // timing rule with an end and any duration or span rule, so such a row
      // never parses.
      if (r.field.pinField case final pin?
          when !OccurrenceFields.kindHolds(pin, isTask: d is TaskDefinition)) {
        out.add(
          'A ${r.field.name} rule does not apply to a ${d is TaskDefinition ? 'task' : 'event'}.',
        );
      }
    }
    final byField = <RuleField, List<SeriesRule>>{};
    for (final r in rules) {
      (byField[r.field] ??= []).add(r);
    }
    for (final entry in byField.entries) {
      final sorted = List.of(entry.value)
        ..sort((a, b) => a.startDate.compareTo(b.startDate));
      for (var i = 1; i < sorted.length; i++) {
        final prevEnd = sorted[i - 1].endDate;
        if (prevEnd == null || !prevEnd.isBefore(sorted[i].startDate)) {
          out.add(
            'Two ${entry.key.name} rules overlap at ${AppDateUtils.formatShortDate(sorted[i].startDate)}.',
          );
        }
      }
    }
    return out.isEmpty ? [?OccurrenceProjector.emptySeriesProblem(d)] : out;
  }
}
