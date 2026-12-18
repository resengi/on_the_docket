import 'package:analytics_toolkit/analytics_toolkit.dart';

import '../../core/constants/app_strings.dart';

/// The analytics sources `tasks`, `completions` and `events`, and their
/// fields.
///
/// `DocketSourceProvider` emits records with these field ids and must
/// populate every field declared `groupable: true` on every record. The
/// preset gallery and the provider also name some fields by their id
/// literals, so renaming a field changes them too.
abstract class DocketSourceCatalog {
  // ── tasks source ──────────────────────────────────────────────────────

  static const tasksSourceId = 'tasks';

  // Identity / display
  static const taskIdField = FieldDef(
    fieldId: 'taskId',
    sourceId: tasksSourceId,
    displayName: 'Task ID',
    fieldType: FieldType.string,
    filterable: true,
    groupable: false,
    aggregatable: false,
    sortable: false,
  );

  static const taskTitleField = FieldDef(
    fieldId: 'taskTitle',
    sourceId: tasksSourceId,
    displayName: 'Task Title',
    fieldType: FieldType.string,
    filterable: true,
    groupable: true,
    aggregatable: false,
    sortable: true,
  );

  // Date fields. `scheduledDate` is the **primary date field**, the one a
  // date range filters on (`primaryDateFieldId`).
  //
  // `scheduledDate` is the day the occurrence lands on after every series
  // and local movement, not its source anchor.
  static const scheduledDateField = FieldDef(
    fieldId: 'scheduledDate',
    sourceId: tasksSourceId,
    displayName: 'Occurrence Date',
    fieldType: FieldType.dateTime,
    filterable: true,
    groupable: true,
    aggregatable: false,
    sortable: true,
  );

  // The calendar day the task was marked done; empty on a day that is not
  // completed. The completions source's primary date, so a range there holds
  // the completions recorded in it, on occurrences shown up to today: the
  // overview's and the quick-create widgets' completed counts read that
  // source. The streak and every count on the tasks source use
  // `scheduledDate`.
  static const completedOnField = FieldDef(
    fieldId: 'completedOn',
    sourceId: tasksSourceId,
    displayName: AppStrings.completedOn,
    fieldType: FieldType.dateTime,
    filterable: true,
    groupable: true,
    aggregatable: false,
    sortable: true,
  );

  // Status — enum-typed; values are `completed`, `skipped`, `overdue`,
  // `pending`, `cancelled`. Filterable and groupable. The streak measure
  // compares against the value `"completed"`.
  static const statusField = FieldDef(
    fieldId: 'status',
    sourceId: tasksSourceId,
    displayName: AppStrings.status,
    fieldType: FieldType.enumeration,
    filterable: true,
    groupable: true,
    aggregatable: false,
    sortable: false,
  );

  // Label — nullable string.
  //
  // Label identity is split into two fields.
  //   • `labelId` is the **internal key**, stable across renames.
  //     Kept for persistence and filter equality, but NOT groupable
  //     — users should never see a UUID-like id in a chart legend.
  //   • `labelName` is the **customer-facing display dimension**,
  //     resolved at extraction time via the `labelsById` map passed
  //     by `DocketSourceProvider`. Use this one for grouping.
  static const labelIdField = FieldDef(
    fieldId: 'labelId',
    sourceId: tasksSourceId,
    displayName: AppStrings.labelId,
    fieldType: FieldType.string,
    filterable: true,
    groupable: false,
    aggregatable: false,
    sortable: false,
  );

  static const labelNameField = FieldDef(
    fieldId: 'labelName',
    sourceId: tasksSourceId,
    displayName: AppStrings.label,
    fieldType: FieldType.string,
    filterable: true,
    groupable: true,
    aggregatable: false,
    sortable: false,
  );

  static const isRecurringField = FieldDef(
    fieldId: 'isRecurring',
    sourceId: tasksSourceId,
    displayName: AppStrings.recurring,
    fieldType: FieldType.boolean,
    filterable: true,
    groupable: true,
    aggregatable: false,
    sortable: false,
  );

  // Whether the occurrence was cancelled: a filterable fact, never an
  // expectation. The streak's filters pin `isCancelled == false`
  // (`liveStreakFilters`); `status` carries `cancelled` for these rows, so a
  // count or a chart by status keeps them apart.
  static const isCancelledField = FieldDef(
    fieldId: 'isCancelled',
    sourceId: tasksSourceId,
    displayName: AppStrings.cancelled,
    fieldType: FieldType.boolean,
    filterable: true,
    groupable: true,
    aggregatable: false,
    sortable: false,
  );

  // `isOneOff` is the negation of `isRecurring`.
  static const isOneOffField = FieldDef(
    fieldId: 'isOneOff',
    sourceId: tasksSourceId,
    displayName: AppStrings.oneOff,
    fieldType: FieldType.boolean,
    filterable: true,
    groupable: true,
    aggregatable: false,
    sortable: false,
  );

  // Whether the task is live: not archived, with a viable occurrence on or
  // after today (`DocketSourceProvider.seriesActiveById`, from
  // `OccurrenceLoader.liveDefinitionIds`, the one liveness rule). A
  // filter-purpose field — the streak queries pin `seriesActive == true` so
  // ended tasks don't hold stale "current" streaks — so it's not
  // groupable: activity describes the
  // task's present state, not its historical occurrences, and grouping
  // history by it would read as meaningful when it isn't.
  static const seriesActiveField = FieldDef(
    fieldId: 'seriesActive',
    sourceId: tasksSourceId,
    displayName: 'Series Active',
    fieldType: FieldType.boolean,
    filterable: true,
    groupable: false,
    aggregatable: false,
    sortable: false,
  );

  static final tasksSource = SourceDef(
    sourceId: tasksSourceId,
    displayName: AppStrings.tasks,
    fields: [
      taskIdField,
      taskTitleField,
      scheduledDateField,
      completedOnField,
      statusField,
      labelIdField,
      labelNameField,
      isRecurringField,
      isOneOffField,
      isCancelledField,
      seriesActiveField,
    ],
    primaryDateFieldId: 'scheduledDate',
  );

  /// A task's streak: its completed scheduled days, per task, under its
  /// title; a leaderboard caps the rows at [topN].
  static StreakMeasure taskStreak({int? topN}) => StreakMeasure(
    entityIdField: taskIdField.ref,
    entityLabelField: taskTitleField.ref,
    scheduledDateField: scheduledDateField.ref,
    statusField: statusField.ref,
    completedStatusValue: 'completed',
    topN: topN,
  );

  /// The occurrences a current streak is read over: a live series' (an ended
  /// task would hold its final run as "current" forever, the calculator
  /// breaking a run only on a missed scheduled day), the cancelled left out.
  static final liveStreakFilters = List<Filter>.unmodifiable([
    Filter(
      fieldRef: seriesActiveField.ref,
      operator: FilterOperator.equals,
      value: const BoolValue(true),
    ),
    Filter(
      fieldRef: isCancelledField.ref,
      operator: FilterOperator.equals,
      value: const BoolValue(false),
    ),
  ]);

  // ── completions source ────────────────────────────────────────────────

  static const completionsSourceId = 'completions';

  /// The tasks' fields with `completedOn` as the date a range filters on: a
  /// range holds the completions recorded in it, on occurrences shown up to
  /// today, whatever day each was shown on.
  static final completionsSource = SourceDef(
    sourceId: completionsSourceId,
    displayName: 'Completed tasks',
    fields: [
      for (final f in tasksSource.fields)
        FieldDef(
          fieldId: f.fieldId,
          sourceId: completionsSourceId,
          displayName: f.displayName,
          fieldType: f.fieldType,
          filterable: f.filterable,
          groupable: f.groupable,
          aggregatable: f.aggregatable,
          sortable: f.sortable,
        ),
    ],
    primaryDateFieldId: completedOnField.fieldId,
  );

  // ── events source ─────────────────────────────────────────────────────

  static const eventsSourceId = 'events';

  static const eventIdField = FieldDef(
    fieldId: 'eventId',
    sourceId: eventsSourceId,
    displayName: 'Event ID',
    fieldType: FieldType.string,
    filterable: true,
    groupable: false,
    aggregatable: false,
    sortable: false,
  );

  static const eventTitleField = FieldDef(
    fieldId: 'eventTitle',
    sourceId: eventsSourceId,
    displayName: 'Event Title',
    fieldType: FieldType.string,
    filterable: true,
    groupable: true,
    aggregatable: false,
    sortable: true,
  );

  // `startDate` is the **primary date field** for events. Multi-day
  // events emit one record per day; each record's `startDate` is set
  // to the day the record represents (so date-range projection works
  // naturally).
  static const eventStartDateField = FieldDef(
    fieldId: 'startDate',
    sourceId: eventsSourceId,
    displayName: AppStrings.startDate,
    fieldType: FieldType.dateTime,
    filterable: true,
    groupable: true,
    aggregatable: false,
    sortable: true,
  );

  static const eventEndDateField = FieldDef(
    fieldId: 'endDate',
    sourceId: eventsSourceId,
    displayName: 'End Date',
    fieldType: FieldType.dateTime,
    filterable: true,
    groupable: true,
    aggregatable: false,
    sortable: true,
  );

  // See the `labelIdField` / `labelNameField` split on the
  // tasks source. Same rationale here: `eventLabelIdField` is the
  // internal key (not groupable), `eventLabelNameField` is the
  // customer-facing dimension resolved at extraction.
  static const eventLabelIdField = FieldDef(
    fieldId: 'labelId',
    sourceId: eventsSourceId,
    displayName: AppStrings.labelId,
    fieldType: FieldType.string,
    filterable: true,
    groupable: false,
    aggregatable: false,
    sortable: false,
  );

  static const eventLabelNameField = FieldDef(
    fieldId: 'labelName',
    sourceId: eventsSourceId,
    displayName: AppStrings.label,
    fieldType: FieldType.string,
    filterable: true,
    groupable: true,
    aggregatable: false,
    sortable: false,
  );

  static const eventIsCancelledField = FieldDef(
    fieldId: 'isCancelled',
    sourceId: eventsSourceId,
    displayName: AppStrings.cancelled,
    fieldType: FieldType.boolean,
    filterable: true,
    groupable: true,
    aggregatable: false,
    sortable: false,
  );

  /// The events that take place: the cancelled ones left out, as the overview's
  /// Events count and every quick-create events chart count them.
  static final eventsTakingPlace = Filter(
    fieldRef: eventIsCancelledField.ref,
    operator: FilterOperator.equals,
    value: const BoolValue(false),
  );

  static const eventIsRecurringField = FieldDef(
    fieldId: 'isRecurring',
    sourceId: eventsSourceId,
    displayName: AppStrings.recurring,
    fieldType: FieldType.boolean,
    filterable: true,
    groupable: true,
    aggregatable: false,
    sortable: false,
  );

  // Duration — canonical unit is **minutes** across the full stack
  // (extraction, aggregation, display).
  //   • timed event: true elapsed wall-clock minutes from
  //     (startDate at startTimeMinutes) to (endDate at endTimeMinutes),
  //     as the occurrence resolves, every movement and length pin applied.
  //   • all-day event: 0 minutes (all-day is an attendance fact, not
  //     a duration fact).
  //   • multi-day timed event: every per-day record carries the
  //     **total** elapsed duration, not a per-day slice.
  static const durationMinutesField = FieldDef(
    fieldId: 'durationMinutes',
    sourceId: eventsSourceId,
    displayName: AppStrings.duration,
    fieldType: FieldType.duration,
    filterable: true,
    groupable: false,
    aggregatable: true,
    sortable: true,
  );

  static final eventsSource = SourceDef(
    sourceId: eventsSourceId,
    displayName: AppStrings.events,
    fields: [
      eventIdField,
      eventTitleField,
      eventStartDateField,
      eventEndDateField,
      eventLabelIdField,
      eventLabelNameField,
      eventIsRecurringField,
      eventIsCancelledField,
      durationMinutesField,
    ],
    primaryDateFieldId: 'startDate',
  );

  // ── Catalog ───────────────────────────────────────────────────────────

  /// All sources. Returned by `DocketSourceProvider.listSources()`.
  static final catalog = <SourceDef>[
    tasksSource,
    completionsSource,
    eventsSource,
  ];

  /// The source declared under [sourceId].
  static SourceDef source(String sourceId) =>
      catalog.firstWhere((s) => s.sourceId == sourceId);

  /// The display name of [fieldId] on [sourceId], as the builder and a
  /// compiled title show it.
  static String fieldName(String sourceId, String fieldId) =>
      source(sourceId).fieldById(fieldId)!.displayName;
}
