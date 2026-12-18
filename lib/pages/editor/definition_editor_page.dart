import 'dart:convert';

import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:recurrence_kit/recurrence_kit.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/recurrence_theme.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/archive_state.dart';
import '../../data/models/checklist_item.dart';
import '../../data/models/definition_base.dart';
import '../../data/models/event_definition.dart';
import '../../data/models/occurrence.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/models/pause_window.dart';
import '../../data/models/reminder.dart';
import '../../data/models/schedule.dart';
import '../../data/models/series_rule.dart';
import '../../data/models/task_definition.dart';
import '../../data/repositories/docket_repository.dart';
import '../../domain/definition_edit.dart';
import '../../domain/definition_write.dart';
import '../../domain/draft_timing.dart';
import '../../domain/occurrence/in_force.dart';
import '../../domain/occurrence/schedule_chain.dart';
import '../../providers/notification_provider.dart';
import '../../providers/settings_provider.dart';
import '../../shared/navigation/pending_navigation.dart';
import '../../shared/services/change_flow.dart';
import '../../shared/services/undo_service.dart';
import '../../shared/utils/clock_math.dart';
import '../../shared/utils/date_utils.dart';
import '../../shared/utils/dialog_utils.dart';
import '../../shared/utils/duplicate_check.dart';
import '../../shared/utils/editor_messages.dart';
import '../../shared/utils/editor_text.dart';
import '../../shared/utils/event_copy.dart';
import '../../shared/utils/field_change.dart';
import '../../shared/utils/zone_clock.dart';
import '../../shared/widgets/archive_switches.dart';
import '../../shared/widgets/archived_read_only.dart';
import '../../shared/widgets/autosuggest_text_field.dart';
import '../../shared/widgets/chain_counts_line.dart';
import '../../shared/widgets/cupertino_time_picker.dart';
import '../../shared/widgets/date_picker_field.dart';
import '../../shared/widgets/docket_text_field.dart';
import '../../shared/widgets/inline_link.dart';
import '../../shared/widgets/labelled_value.dart';
import '../../shared/widgets/pause_ranges_editor.dart';
import '../../shared/widgets/reminder_list_editor.dart';
import '../../shared/widgets/since_line.dart';
import '../../shared/widgets/time_picker_button.dart';
import '../../shared/widgets/zone_controls.dart';
import '../labels/label_selector.dart';
import '../occurrence/occurrence_navigation.dart';
import '../tasks/checklist_editor.dart';

// ── The pages ─────────────────────────────────────────────────────────────

/// Creates a definition or edits one: one form for both kinds, the kind
/// supplying its own sections. On a recurring definition the form shows the
/// schedule as it stands today; schedule changes apply forward from today and
/// metadata changes ask their scope on save. The One-Off / Recurring control is
/// shown only when creating; an existing one-off becomes recurring from its
/// occurrence page.
abstract class DefinitionEditorPage extends StatefulWidget {
  const DefinitionEditorPage({required this.repository, super.key});

  final DocketRepository repository;

  DefinitionBase? get existing;
}

/// The task form: a due date (every task has one), a due time or none, and a
/// checklist.
class TaskEditorPage extends DefinitionEditorPage {
  const TaskEditorPage({
    required super.repository,
    this.existingTask,
    this.initialDueDate,
    super.key,
  });

  final TaskDefinition? existingTask;

  /// The day a new task is made for, today when absent; unused for an existing
  /// task.
  final DateTime? initialDueDate;

  @override
  DefinitionBase? get existing => existingTask;

  @override
  State<TaskEditorPage> createState() => _TaskEditorState();
}

/// The event form: a start day, an end day when it spans more than one,
/// a start and an end time, and a location.
class EventEditorPage extends DefinitionEditorPage {
  const EventEditorPage({
    required super.repository,
    this.existingEvent,
    this.date,
    super.key,
  });

  final EventDefinition? existingEvent;

  /// The day a new event is made for, today when absent; unused for an existing
  /// event.
  final DateTime? date;

  @override
  DefinitionBase? get existing => existingEvent;

  @override
  State<EventEditorPage> createState() => _EventEditorState();
}

// ── The base ──────────────────────────────────────────────────────────────

RecurrenceRule _weeklyOn(DateTime day) => RecurrenceRule(
  pattern: Weekly(weekdays: [day.weekday]),
  end: const NeverEnds(),
);

abstract class _DefinitionEditorState<
  P extends DefinitionEditorPage,
  D extends DefinitionBase
>
    extends State<P> {
  final titleController = TextEditingController();
  final descriptionController = TextEditingController();

  bool isRecurring = false;
  late RecurrenceRule recurrence;

  /// The timing as the form states it: a start day, a start clock, the all-day
  /// flag and a length, in the phone's clock and carried into its own zone on
  /// save. Its day is a new definition's one day; on an existing series it is
  /// the day for the clocks, the start being [seriesStart]. A task is a point
  /// and builds a zero length from it.
  late DraftTiming draft;

  bool get isAllDay => draft.allDay;
  set isAllDay(bool value) => draft = draft.withAllDay(value);

  /// The start clock as the time picker shows it.
  TimeOfDay get startTimeOfDay =>
      ClockMath.minutesToTimeOfDay(draft.startMinutes);

  /// The day the timing block shows as its start: the series' start on an
  /// existing series, else the draft's day.
  DateTime get shownStartDay =>
      existingSeries != null ? seriesStartDate : draft.day;

  /// The stored timing's zone; a new timed definition takes the device's.
  String? zone;

  /// "Same time across all time zones": the clock floats, no zone.
  bool floating = false;

  /// An existing series' start date as the form states it: the stored one until
  /// the user picks another. Null on a new definition, whose one day is the
  /// form's own.
  DateTime? seriesStart;

  /// The start-as-occurrence switch: on, the series' start day is occurrence
  /// one even when the pattern misses it. On by default; an existing series
  /// shows its base rule's flag.
  bool includeStart = true;

  /// The day a changed pattern applies from; null means today.
  DateTime? patternFrom;
  String? labelId;
  List<Reminder> reminders = [];
  List<PauseWindow> pausedRanges = const [];
  // The archive the save states: fixed at today when switched on, with the two
  // checkboxes, both on by default.
  bool archive = false;

  /// Whether a one-off references this archived series: the Archived switch is
  /// then locked.
  bool referencedByOneOff = false;
  bool hideFromCalendar = true;
  bool hideFromAnalytics = true;
  late final Map<String, FieldState> _baselineFieldStates;
  late final List<(String, List<FieldItem>)> _baselineFieldItems;

  Set<String> existingTitles = const {};

  // ── Kind hooks ──────────────────────────────────────────────────────

  D? get existing => widget.existing as D?;
  bool get isTask;

  /// 'task' or 'event', for messages.
  String get entity;
  String get editTitle;
  String get newTitle;
  String get titleHint;
  int get titleSeed;
  String get deleteLabel;

  /// The kind's fields as seeded from the stored state and from a new
  /// form's arguments.
  void initKind(D? existing, OccurrenceFields? fields);

  /// Sets the form's day(s) and time(s) from the stored [day] and [timing],
  /// carried into the phone's clock.
  void applyStored(DateTime day, OccurrenceTiming timing);

  /// The day and timing the form describes, carried into the definition's own
  /// zone. A form always describes one: a timed form holds a clock from the
  /// moment it is timed.
  Placement draftPlacement();

  /// The day a new series starts on when none is picked: the form's day.
  DateTime get newSeriesDay => draft.day;

  /// The day a new clock reminder's picker opens on.
  DateTime get reminderEntityDate;

  /// The kind's own fields for the edit.
  String? get editLocation => null;
  List<ChecklistItem>? get editChecklist => null;

  Map<String, FieldState> kindFieldStates();
  List<(String, List<FieldItem>)> kindFieldItems();

  Future<Iterable<DefinitionBase>> allDefinitions();

  /// The form's body, in the kind's order, inside the read-only guard.
  List<Widget> sections(BuildContext context);

  /// Anything after the archive switches and before Delete.
  List<Widget> kindActions() => const [];

  // ── Shared state ────────────────────────────────────────────────────

  bool get isEditing => existing != null;

  DateTime get today => AppDateUtils.today;

  /// The definition as stored today, for the line under a field whose value
  /// comes from a dated rule.
  late final InForce? stored = existing == null
      ? null
      : InForce.on(existing!, today);

  Widget? since(RuleField field) {
    final rule = stored?.since(field);
    return rule == null
        ? null
        : SinceLine.forRule(
            field,
            rule,
            labelName: (id) => widget.repository.getLabel(id)?.name,
          );
  }

  RecurringSchedule? get existingSeries => existing?.recurring;

  /// The series' start date as the form states it, else the day a new
  /// series would start on.
  DateTime get seriesStartDate => seriesStart ?? newSeriesDay;

  /// The pattern the series' start day is judged against: an existing
  /// series' base rule (a pattern change is a dated rule), else the
  /// form's.
  RecurrenceRule get _patternAtStart =>
      (existingSeries?.recurrence ?? recurrence).copyWith(
        includeStartDate: false,
      );

  /// Whether the series' start day misses its pattern, when the
  /// start-as-occurrence switch is shown and its flag written.
  bool get startMissesPattern =>
      isRecurring &&
      !ScheduleChain.startOnPattern(_patternAtStart, seriesStartDate);

  /// Choosing a new definition's shape: recurring seeds a weekly pattern on the
  /// form's day, so the suggested weekday follows the day chosen while one-off;
  /// the series starts on that day.
  void setRecurring(bool value) => setState(() {
    isRecurring = value;
    if (value) {
      recurrence = _weeklyOn(newSeriesDay);
    }
  });

  @override
  void initState() {
    super.initState();
    _loadExistingTitles();
    titleController.addListener(_onDraftChanged);
    descriptionController.addListener(_onDraftChanged);

    final d = existing;
    if (d != null) {
      isRecurring = d.isRecurring;
      // The form mirrors the schedule as the user sees it today.
      final state = ScheduleChain.seriesStateOn(d, today);
      final fields = state.fields;
      titleController.text = fields.title;
      descriptionController.text = fields.description ?? '';
      labelId = fields.labelId;
      final series = d.recurring;
      applyStored(d.oneOff?.date ?? series!.startDate, state.timing);
      seriesStart = series?.startDate;
      includeStart = series?.recurrence.includeStartDate ?? true;
      pausedRanges = List.of(series?.pausedRanges ?? const []);
      reminders = List.of(d.reminders);
      archive = d.isArchived;
      hideFromCalendar = d.archive?.hideFromCalendar ?? true;
      hideFromAnalytics = d.archive?.hideFromAnalytics ?? true;
      initKind(d, fields);
      // The form holds the pattern alone; the flag is the switch's.
      recurrence = series == null
          ? _weeklyOn(newSeriesDay)
          : ScheduleChain.effectiveRecurrenceOn(
              series,
              today,
            ).copyWith(includeStartDate: false);
      if (d.isArchived) {
        _loadReference(d);
      }
    } else {
      initKind(null, null);
      recurrence = _weeklyOn(seriesStartDate);
    }
    _baselineFieldStates = _draftFieldStates();
    _baselineFieldItems = _draftFieldItems();
  }

  @override
  void dispose() {
    titleController.removeListener(_onDraftChanged);
    titleController.dispose();
    descriptionController.removeListener(_onDraftChanged);
    descriptionController.dispose();
    super.dispose();
  }

  void _onDraftChanged() => setState(() {});

  /// The zone a new clock reminder takes: the definition's, the phone's for
  /// a date-only one.
  String? get reminderZone => isAllDay
      ? AppDateUtils.deviceZone
      : floating
      ? null
      : zone ?? AppDateUtils.deviceZone;

  /// The zone of the stored timing before it was carried into the
  /// phone's clock, and the floating state it implies.
  void takeStoredZone(OccurrenceTiming timing) {
    zone = timing is TimedTiming ? timing.zone : null;
    floating = zone == null;
  }

  Future<void> _loadExistingTitles() async {
    final all = await allDefinitions();
    if (!mounted) {
      return;
    }
    setState(
      () => existingTitles = all.map((d) => InForce.on(d, today).title).toSet(),
    );
  }

  Future<void> requestNotificationPermissions() async {
    final np = context.read<NotificationProvider>();
    if (mounted) {
      await EditorMessages.requestNotificationPermissions(context, np);
    }
  }

  Future<void> _loadReference(DefinitionBase d) async {
    final referenced = (await widget.repository.oneOffsConvertedFrom(
      d.id,
    )).isNotEmpty;
    if (mounted && referenced != referencedByOneOff) {
      setState(() => referencedByOneOff = referenced);
    }
  }

  String? textOrNull(TextEditingController c) {
    final text = c.text.trim();
    return text.isEmpty ? null : text;
  }

  // ── Pickers (shared) ────────────────────────────────────────────────

  /// The day a changed pattern applies from: today unless chosen, never
  /// before the series started.
  Future<void> pickPatternFrom() async {
    final bounds = AppDateUtils.pickerBounds();
    final start = seriesStartDate;
    final day = today;
    final first = start.isAfter(bounds.first) ? start : bounds.first;
    final initial = patternFrom ?? (start.isAfter(day) ? start : day);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(first) ? first : initial,
      firstDate: first,
      lastDate: bounds.last,
    );
    if (picked != null) {
      setState(() => patternFrom = AppDateUtils.normalizeDate(picked));
    }
  }

  Future<DateTime?> pickDay(DateTime current) async {
    final bounds = AppDateUtils.pickerBounds();
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: bounds.first,
      lastDate: bounds.last,
    );
    return picked == null ? null : AppDateUtils.normalizeDate(picked);
  }

  Future<void> pickSeriesStart() async {
    final picked = await pickDay(seriesStart ?? today);
    if (picked != null) {
      setState(() => seriesStart = picked);
    }
  }

  Future<void> pickStartDay() async {
    final picked = await pickDay(draft.day);
    if (picked != null) {
      setState(() => draft = draft.withDay(picked));
    }
  }

  Future<void> pickStartTime() async {
    final picked = await showCupertinoTimePicker(
      context,
      initialTime: startTimeOfDay,
    );
    if (picked != null) {
      setState(
        () => draft = draft.withStartMinutes(
          ClockMath.timeOfDayToMinutes(picked),
        ),
      );
    }
  }

  /// The timing block's start-day row: the series' start on an existing
  /// series, else the form's own day, under the kind's label.
  Widget dayField({
    required String label,
    DatePickerLayout layout = DatePickerLayout.stacked,
  }) => DatePickerField(
    label: label,
    date: shownStartDay,
    onTap: existingSeries != null ? pickSeriesStart : pickStartDay,
    layout: layout,
    labelWidth: UIConstants.fieldLabelWidth,
  );

  /// The start clock's button, under the kind's label.
  Widget startTimeButton(String label) => TimePickerButton(
    label: label,
    time: startTimeOfDay,
    onTap: pickStartTime,
  );

  // ── Draft ───────────────────────────────────────────────────────────

  /// The edit this form describes: every field it controls, as it stands,
  /// with the day and timing in the definition's own zone ([stored]).
  DefinitionEdit buildEdit(String title, Placement stored) =>
      DefinitionEdit.fromForm(
        isTask: isTask,
        title: title,
        description: textOrNull(descriptionController),
        labelId: labelId,
        location: editLocation,
        checklist: editChecklist,
        timing: stored.timing,
        recurrence: isRecurring ? recurrence : null,
        includeStartDate: isRecurring
            ? startMissesPattern && includeStart
            : null,
        // A new series starts on the form's day in the definition's zone;
        // an existing one on the picked date, a day of the series' own.
        startDate: !isRecurring
            ? null
            : existingSeries == null
            ? stored.startDay
            : seriesStart,
        patternFrom: isRecurring && existingSeries != null ? patternFrom : null,
        pausedRanges: isRecurring ? pausedRanges : null,
        date: isRecurring ? null : stored.startDay,
        reminders: Reminder.following(reminders, stored.timing),
        archive: archiveChoice,
      );

  /// The archive the form states: kept on its stored day once archived,
  /// fixed at today by the save that archives, none when switched off.
  ArchiveState? get archiveChoice => archive
      ? ArchiveState(
          archivedOn: existing?.archive?.archivedOn ?? today,
          hideFromCalendar: hideFromCalendar,
          hideFromAnalytics: hideFromAnalytics,
        )
      : null;

  /// The series the form currently describes, for the live count line and the
  /// pause editor. Throws the write's own [FormatException] for a pattern that
  /// would place no occurrence; the callers show it in the count line's place.
  RecurringSchedule previewSeries() {
    final edit = buildEdit(titleController.text.trim(), draftPlacement());
    final d = existing;
    final preview = d == null
        ? edit.create(isTask: isTask, today: today)
        : DefinitionWrite.derive(existing: d, edit: edit, today: today).after;
    return preview.recurring!;
  }

  // ── Dirty tracking ──────────────────────────────────────────────────

  FieldState plainState(String? value) => (
    display: (value == null || value.isEmpty) ? null : value,
    signature: value ?? '',
  );

  FieldState timeState(TimeOfDay t) => (
    display: AppDateUtils.formatTime(ClockMath.timeOfDayToMinutes(t)),
    signature: '${t.hour}:${t.minute}',
  );

  FieldState yesNo(bool value) =>
      plainState(value ? AppStrings.yes : AppStrings.no);

  Map<String, FieldState> _draftFieldStates() {
    final labelNames = {
      for (final l in widget.repository.getAllLabels()) l.id: l.name,
    };
    return {
      AppStrings.title: plainState(titleController.text.trim()),
      AppStrings.description: plainState(descriptionController.text.trim()),
      ...kindFieldStates(),
      AppStrings.allDay: yesNo(isAllDay),
      if (!isAllDay) AppStrings.sameTimeAcrossZones: yesNo(floating),
      if (!isAllDay && !floating)
        'Time Zone': plainState(zone ?? AppDateUtils.deviceZone),
      if (isRecurring)
        'Recurrence': (
          display: EditorText.describeRecurrence(recurrence),
          signature: json.encode(recurrence.toJson()),
        ),
      if (startMissesPattern) 'Also on the Start Day': yesNo(includeStart),
      if (isRecurring && existingSeries != null) ...{
        AppStrings.startDate: EditorText.dateFieldState(seriesStart),
        AppStrings.patternFrom: EditorText.dateFieldState(patternFrom),
      },
      AppStrings.label: (
        display: labelId == null ? null : labelNames[labelId],
        signature: labelId ?? '',
      ),
      AppStrings.archived: yesNo(archive),
      if (archive) ...{
        AppStrings.hideCompletedDaysFromCalendar: yesNo(hideFromCalendar),
        AppStrings.hideFromAnalytics: yesNo(hideFromAnalytics),
      },
    };
  }

  List<(String, List<FieldItem>)> _draftFieldItems() => [
    (
      AppStrings.reminder,
      [
        for (final r in reminders)
          (
            identity: json.encode(r.toJson()),
            label: r.label,
            signature: json.encode(r.toJson()),
          ),
      ],
    ),
    ...kindFieldItems(),
    (
      'Pause Range',
      [
        for (final w in pausedRanges)
          (
            identity: json.encode(w.toJson()),
            label: AppDateUtils.describeInterval(w.start, w.end)!,
            signature: json.encode(w.toJson()),
          ),
      ],
    ),
  ];

  List<FieldChange> _buildFieldChanges() {
    final changes = <FieldChange>[
      ...diffFieldStates(_baselineFieldStates, _draftFieldStates()),
    ];
    final baselineItems = Map.fromEntries(
      _baselineFieldItems.map((e) => MapEntry(e.$1, e.$2)),
    );
    for (final (field, items) in _draftFieldItems()) {
      final change = diffFieldItems(field, baselineItems[field] ?? [], items);
      if (change != null) {
        changes.add(change);
      }
    }
    return changes;
  }

  bool get _isDirty => _buildFieldChanges().isNotEmpty;

  /// Back with unsaved work, or a pending navigation from anywhere: the
  /// unsaved-work dialog, then the page closes on "Save changes" (through the
  /// save) or "Discard" and resumes [pending]; "Keep editing" stays and drops
  /// it.
  Future<void> _confirmClose([PendingNavigation? pending]) async {
    final requests = context.read<PendingNavigations>();
    final choice = await showUnsavedWorkDialog(
      context,
      changes: _buildFieldChanges(),
    );
    if (!mounted) {
      return;
    }
    final navigator = Navigator.of(context);
    switch (choice) {
      case UnsavedWorkChoice.save:
        await _save();
      case UnsavedWorkChoice.discard:
        navigator.pop();
      case UnsavedWorkChoice.keepEditing:
        break;
    }
    final closed = mounted && !context.routeIsOpen;
    if (pending != null && closed) {
      await pending.run(navigator, requests);
    }
  }

  // ── Save / delete ───────────────────────────────────────────────────

  Future<void> _save() async {
    final title = titleController.text.trim();
    if (!EditorMessages.validateTitle(context, title)) {
      return;
    }
    final stored = draftPlacement();
    final targetDate = isRecurring ? seriesStartDate : stored.startDay;
    final shouldContinue = await DuplicateCheck.confirmNoDuplicateOnDay(
      context,
      widget.repository,
      isTask: isTask,
      title: title,
      targetDate: targetDate,
      excludeId: existing?.id,
    );
    if (!shouldContinue || !mounted) {
      return;
    }
    final saved = await ChangeFlow.saveDefinition(
      context,
      widget.repository,
      edit: buildEdit(title, stored),
      existing: existing,
      isTask: isTask,
      entityType: entity,
      today: today,
    );
    if (saved && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _delete() async {
    final deleted = await OccurrenceNavigation.deleteDefinition(
      context,
      repository: widget.repository,
      definition: existing!,
      undoService: context.read<UndoService>(),
    );
    if (deleted && mounted) {
      Navigator.of(context).pop();
    }
  }

  // ── Shared sections ─────────────────────────────────────────────────

  Widget divider() => const HandDrawnDivider(color: AppColors.borderSubtle);

  /// A section's heading, in the inline label's clothes.
  Widget sectionHeading(String text) => Text(
    text,
    style: const TextStyle(
      fontSize: UIConstants.fontSizeBody,
      fontWeight: FontWeight.w600,
      color: AppColors.textPrimary,
    ),
  );

  Widget titleField() => AutosuggestTextField(
    controller: titleController,
    names: existingTitles,
    hintText: titleHint,
    autofocus: !isEditing,
    seed: titleSeed,
  );

  Widget descriptionField(int seed) => DocketTextField(
    controller: descriptionController,
    hintText: 'Description (optional)',
    maxLines: 3,
    seed: seed,
  );

  Widget allDayRow() => Row(
    children: [
      const Text(
        AppStrings.allDay,
        style: TextStyle(fontSize: UIConstants.fontSizeBody),
      ),
      const Spacer(),
      Switch(
        value: isAllDay,
        onChanged: (val) => setState(() => isAllDay = val),
      ),
    ],
  );

  List<Widget> zoneControls() => [
    SameTimeEverywhereSwitch(
      value: floating,
      onChanged: (v) => setState(() => floating = v),
    ),
    ResetZoneButton(
      zone: zone,
      floating: floating,
      onPressed: () => setState(() => zone = AppDateUtils.deviceZone),
    ),
  ];

  /// The pattern and its "since" lines.
  List<Widget> recurrenceBlock(BuildContext context) => [
    RecurrencePicker(
      rule: recurrence,
      onChanged: (r) => setState(() => recurrence = r),
      startDate: seriesStartDate,
      firstDayOfWeek: context.watch<SettingsProvider>().firstDayOfWeek,
      theme: buildRecurrenceTheme(),
    ),
    ?since(RuleField.recurrence),
    ?since(RuleField.shiftDays),
  ];

  /// The count line, or the write's refusal where it would stand.
  Widget countsLine() {
    try {
      return ChainCountsLine(series: previewSeries());
    } on FormatException catch (e) {
      return Text(
        e.message,
        style: const TextStyle(
          fontSize: UIConstants.fontSizeCompact,
          color: AppColors.error,
        ),
      );
    }
  }

  /// The start-as-occurrence switch, shown only when the series' start day
  /// misses its pattern: on, that day is occurrence one and the pattern
  /// follows; off, the pattern's first day is, named under the switch.
  List<Widget> includeStartSwitch() {
    if (!startMissesPattern) {
      return const [];
    }
    final start = seriesStartDate;
    final first = ScheduleChain.patternFirstDay(_patternAtStart, start);
    return [
      const SizedBox(height: UIConstants.spacingS),
      Row(
        children: [
          Expanded(
            child: Text(
              'Also on ${AppDateUtils.formatWeekdayDate(start)}, then '
              '${EditorText.describeRecurrence(_patternAtStart)}',
              style: const TextStyle(fontSize: UIConstants.fontSizeBody),
            ),
          ),
          Switch(
            value: includeStart,
            onChanged: (v) => setState(() => includeStart = v),
          ),
        ],
      ),
      if (!includeStart && first != null)
        Text(
          'First occurrence: ${AppDateUtils.formatWeekdayDate(first)}',
          style: const TextStyle(
            fontSize: UIConstants.fontSizeSmall,
            fontStyle: FontStyle.italic,
            color: AppColors.textSecondary,
          ),
        ),
    ];
  }

  /// An existing series' start date, the user may move it.
  Widget seriesStartField() => DatePickerField(
    label: AppStrings.startDate,
    date: seriesStart,
    onTap: pickSeriesStart,
  );

  Widget patternFromField({
    DatePickerLayout layout = DatePickerLayout.stacked,
  }) => DatePickerField(
    label: AppStrings.patternFrom,
    date: patternFrom,
    placeholder: AppStrings.today,
    onTap: pickPatternFrom,
    onClear: patternFrom == null
        ? null
        : () => setState(() => patternFrom = null),
    layout: layout,
  );

  Widget remindersEditor() => ReminderListEditor(
    reminders: reminders,
    onChanged: (list) {
      final wasEmpty = reminders.isEmpty;
      setState(() => reminders = list);
      if (wasEmpty && list.isNotEmpty) {
        requestNotificationPermissions();
      }
    },
    hasStartTime: !isAllDay,
    entityDate: reminderEntityDate,
    zone: reminderZone,
  );

  List<Widget> pausesEditor() => [
    if (isRecurring && isEditing) ...[
      const SizedBox(height: UIConstants.spacingL),
      PauseRangesEditor(
        ranges: pausedRanges,
        onChanged: (ranges) => setState(() => pausedRanges = ranges),
        countOccurrencesInRange: (start, end) {
          try {
            return EditorText.countScheduledAnchors(
              previewSeries(),
              start,
              end,
            );
          } on FormatException {
            // A pattern that places nothing; the count line says why.
            return 0;
          }
        },
        scheduleSignature: json.encode(recurrence.toJson()),
      ),
    ],
  ];

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_isDirty,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) {
        _confirmClose(context.read<PendingNavigations>().take());
      }
    },
    child: Scaffold(
      backgroundColor: AppColors.backgroundPrimary,
      appBar: AppBar(
        title: Text(
          isEditing
              ? editTitle
              : (titleController.text.trim().isEmpty
                    ? newTitle
                    : titleController.text.trim()),
        ),
        backgroundColor: AppColors.backgroundPrimary,
        actions: [
          TextButton(
            onPressed: _save,
            child: const Text(
              AppStrings.save,
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(UIConstants.spacingL),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ArchivedReadOnly(
              definition: existing,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: sections(context),
              ),
            ),
            if (isEditing) ...[
              const SizedBox(height: UIConstants.spacingS),
              ArchiveSwitches(
                archive: archive,
                hideFromCalendar: hideFromCalendar,
                hideFromAnalytics: hideFromAnalytics,
                lockedMessage: referencedByOneOff
                    ? 'This series was converted to a one-off. To bring it back, make that '
                          'one-off repeat again.'
                    : null,
                onChanged: (archive, calendar, analytics) => setState(() {
                  this.archive = archive;
                  hideFromCalendar = calendar;
                  hideFromAnalytics = analytics;
                }),
              ),
              ...kindActions(),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: _delete,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.destructive,
                  ),
                  child: Text(deleteLabel),
                ),
              ),
            ],
            const SizedBox(height: UIConstants.spacingSection),
          ],
        ),
      ),
    ),
  );
}

// ── The task kind ─────────────────────────────────────────────────────────

class _TaskEditorState
    extends _DefinitionEditorState<TaskEditorPage, TaskDefinition> {
  /// The day a series' start date falls on for the phone: the form's
  /// basis for a series' clock (the start date itself stays stored).
  DateTime? _seriesStartLocalDay;

  List<ChecklistItem> _checklist = [];

  @override
  bool get isTask => true;
  @override
  String get entity => 'task';
  @override
  String get editTitle => 'Edit Task';
  @override
  String get newTitle => 'New Task';
  @override
  String get titleHint => 'Task title';
  @override
  int get titleSeed => 200;
  @override
  String get deleteLabel => AppStrings.deleteTaskDefinition;

  /// The one day's label: a due date while one-off, a start date while
  /// recurring.
  String get _dayLabel => isRecurring ? AppStrings.startDate : 'Due Date';

  @override
  DateTime get reminderEntityDate => isRecurring ? seriesStartDate : draft.day;

  @override
  List<ChecklistItem>? get editChecklist => _checklist;

  /// The day the form's placement starts on, in the phone's clock: the
  /// start date's local day for a series (the start date itself before
  /// one is known), the due date for a one-off.
  DateTime get _formStartDay =>
      isRecurring ? (_seriesStartLocalDay ?? seriesStartDate) : draft.day;

  @override
  void initKind(TaskDefinition? existing, OccurrenceFields? fields) {
    if (existing != null) {
      _checklist = List.of((fields! as TaskFields).checklist);
    } else {
      // Every task has a due date: the day the form was opened for, else today;
      // a point at the default clock once timed.
      draft = DraftTiming.allDayOn(widget.initialDueDate ?? today);
    }
  }

  @override
  void applyStored(DateTime day, OccurrenceTiming timing) {
    final local = Placement(
      startDay: day,
      timing: timing,
    ).inZone(AppDateUtils.deviceZone);
    draft = DraftTiming.of(local);
    if (existing?.isRecurring ?? false) {
      _seriesStartLocalDay = local.startDay;
      draft = draft.withDay(today);
    }
    if (timing is TimedTiming) {
      takeStoredZone(timing);
    }
  }

  /// The due date and its point in time for a one-off, the start date's
  /// local day and the point for a series.
  @override
  Placement draftPlacement() {
    final day = _formStartDay;
    if (isAllDay) {
      return Placement(startDay: day, timing: AllDayTiming());
    }
    final local = Placement(
      startDay: day,
      timing: TimedTiming(
        startMinutes: draft.startMinutes,
        durationMinutes: 0,
        zone: floating ? null : AppDateUtils.deviceZone,
      ),
    );
    return floating ? local : local.inZone(zone ?? AppDateUtils.deviceZone);
  }

  @override
  Map<String, FieldState> kindFieldStates() => {
    'Type': plainState(isRecurring ? AppStrings.recurring : AppStrings.oneOff),
    // An existing series' start is the base's row; the form's own day is the
    // task's, under the label the form shows for it.
    if (existingSeries == null) _dayLabel: EditorText.dateFieldState(draft.day),
    if (!isAllDay) 'Due Time': timeState(startTimeOfDay),
  };

  @override
  List<(String, List<FieldItem>)> kindFieldItems() => [
    (
      'Checklist Item',
      [
        for (final item in _checklist)
          (
            identity: item.id,
            label: DuplicateCheck.truncatePreview(item.text) ?? item.text,
            signature: json.encode(item.toJson()),
          ),
      ],
    ),
  ];

  @override
  Future<Iterable<DefinitionBase>> allDefinitions() =>
      widget.repository.getAllTaskDefinitions();

  @override
  List<Widget> sections(BuildContext context) => [
    titleField(),
    ?since(RuleField.title),
    const SizedBox(height: UIConstants.spacingL),
    descriptionField(201),
    ?since(RuleField.description),
    const SizedBox(height: UIConstants.spacingXL),

    const Text(
      'Task Type',
      style: TextStyle(
        fontSize: UIConstants.fontSizeBody,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
      ),
    ),
    const SizedBox(height: UIConstants.spacingS),
    if (isEditing)
      Text(
        isRecurring ? AppStrings.recurring : AppStrings.oneOff,
        style: const TextStyle(
          fontSize: UIConstants.fontSizeBody,
          color: AppColors.textSecondary,
        ),
      )
    else
      SegmentedButton<bool>(
        segments: const [
          ButtonSegment(value: false, label: Text('One-Off')),
          ButtonSegment(value: true, label: Text(AppStrings.recurring)),
        ],
        selected: {isRecurring},
        onSelectionChanged: (set) => setRecurring(set.first),
      ),
    const SizedBox(height: UIConstants.spacingXL),
    divider(),
    const SizedBox(height: UIConstants.spacingL),

    if (isRecurring) ...[
      ...recurrenceBlock(context),
      const SizedBox(height: UIConstants.spacingS),
      countsLine(),
      const SizedBox(height: UIConstants.spacingL),
    ],
    // One day for a new task or a one-off, labelled by its type; an existing
    // series shows its stored start and the pattern-from day.
    if (isRecurring && existingSeries != null) ...[
      seriesStartField(),
      const SizedBox(height: UIConstants.spacingS),
      patternFromField(),
    ] else
      dayField(label: _dayLabel),
    ...includeStartSwitch(),
    const SizedBox(height: UIConstants.spacingL),
    allDayRow(),
    if (!isAllDay) ...[
      const SizedBox(height: UIConstants.spacingS),
      ...zoneControls(),
      const SizedBox(height: UIConstants.spacingS),
      Row(children: [startTimeButton(AppStrings.due)]),
    ],

    const SizedBox(height: UIConstants.spacingXL),
    divider(),
    const SizedBox(height: UIConstants.spacingL),

    ChecklistEditor(
      items: _checklist,
      onChanged: (items) => setState(() => _checklist = items),
    ),
    ?since(RuleField.checklist),

    const SizedBox(height: UIConstants.spacingXL),
    divider(),
    const SizedBox(height: UIConstants.spacingL),

    LabelSelector(
      repository: widget.repository,
      selectedLabelId: labelId,
      onChanged: (id) => setState(() => labelId = id),
    ),
    ?since(RuleField.labelId),
    const SizedBox(height: UIConstants.spacingL),

    remindersEditor(),
    ...pausesEditor(),
  ];

  @override
  List<Widget> kindActions() => const [SizedBox(height: UIConstants.spacingL)];
}

// ── The event kind ────────────────────────────────────────────────────────

class _EventEditorState
    extends _DefinitionEditorState<EventEditorPage, EventDefinition> {
  final _locationController = TextEditingController();

  DateTime get _shownEnd =>
      AppDateUtils.addDays(shownStartDay, draft.endDayOffset);
  TimeOfDay get _endTimeOfDay => ClockMath.minutesToTimeOfDay(draft.endMinutes);

  @override
  bool get isTask => false;
  @override
  String get entity => 'event';
  @override
  String get editTitle => 'Edit Event';
  @override
  String get newTitle => 'New Event';
  @override
  String get titleHint => 'Event title';
  @override
  int get titleSeed => 100;
  @override
  String get deleteLabel => AppStrings.deleteEventDefinition;

  @override
  DateTime get reminderEntityDate => draft.day;

  @override
  String? get editLocation => textOrNull(_locationController);

  @override
  void initState() {
    super.initState();
    _locationController.addListener(_onDraftChanged);
  }

  @override
  void dispose() {
    _locationController.removeListener(_onDraftChanged);
    _locationController.dispose();
    super.dispose();
  }

  @override
  void initKind(EventDefinition? existing, OccurrenceFields? fields) {
    if (existing != null) {
      _locationController.text = (fields! as EventFields).location ?? '';
    } else {
      draft = DraftTiming.allDayOn(widget.date ?? today);
    }
  }

  @override
  void applyStored(DateTime day, OccurrenceTiming timing) {
    final local = Placement(
      startDay: day,
      timing: timing,
    ).inZone(AppDateUtils.deviceZone);
    draft = DraftTiming.of(local);
    if (timing is TimedTiming) {
      takeStoredZone(timing);
    }
  }

  /// The draft in the phone's clock, carried into its zone when timed and
  /// fixed; a new timed event's zone is the phone's.
  @override
  Placement draftPlacement() {
    final local = Placement(
      startDay: draft.day,
      timing: draft.timing(zone: floating ? null : AppDateUtils.deviceZone),
    );
    return isAllDay || floating
        ? local
        : local.inZone(zone ?? AppDateUtils.deviceZone);
  }

  // ── Pickers ─────────────────────────────────────────────────────────

  Future<void> _pickEndTime() async {
    final picked = await showCupertinoTimePicker(
      context,
      initialTime: _endTimeOfDay,
    );
    if (picked == null) {
      return;
    }
    setState(
      () => draft = draft.withEndMinutes(ClockMath.timeOfDayToMinutes(picked)),
    );
  }

  Future<void> _pickEndDate() async {
    final next = await pickEndDay(context, draft, shownStart: shownStartDay);
    if (next != null) {
      setState(() => draft = next);
    }
  }

  @override
  Map<String, FieldState> kindFieldStates() => {
    AppStrings.location: plainState(_locationController.text.trim()),
    AppStrings.starts: EditorText.dateFieldState(draft.day),
    AppStrings.ends: EditorText.dateFieldState(
      draft.spans ? draft.endDay : null,
    ),
    if (!isAllDay) 'Start Time': timeState(startTimeOfDay),
    if (!isAllDay) 'End Time': timeState(_endTimeOfDay),
    AppStrings.repeats: yesNo(isRecurring),
  };

  @override
  List<(String, List<FieldItem>)> kindFieldItems() => const [];

  @override
  Future<Iterable<DefinitionBase>> allDefinitions() =>
      widget.repository.getAllEvents();

  Future<void> _copyToAnotherDay() {
    final source = existing!;
    return EventCopy.runCopyEventFlow(
      context,
      widget.repository,
      fields: source.fields,
      timing: source.timing,
      sourceStartDay: source.oneOff!.date,
      reminders: source.reminders,
    );
  }

  @override
  List<Widget> sections(BuildContext context) {
    return [
      titleField(),
      ?since(RuleField.title),
      const SizedBox(height: UIConstants.spacingL),
      descriptionField(102),
      ?since(RuleField.description),
      const SizedBox(height: UIConstants.spacingL),
      DocketTextField(
        controller: _locationController,
        hintText: 'Location (optional)',
        seed: 101,
      ),
      ?since(RuleField.location),
      const SizedBox(height: UIConstants.spacingXL),
      divider(),
      const SizedBox(height: UIConstants.spacingL),
      Row(
        children: [
          const Text(
            AppStrings.repeats,
            style: TextStyle(fontSize: UIConstants.fontSizeBody),
          ),
          const Spacer(),
          if (isEditing)
            Text(
              isRecurring ? AppStrings.yes : AppStrings.no,
              style: const TextStyle(
                fontSize: UIConstants.fontSizeBody,
                color: AppColors.textSecondary,
              ),
            )
          else
            Switch(value: isRecurring, onChanged: setRecurring),
        ],
      ),
      if (isRecurring) ...[
        const SizedBox(height: UIConstants.spacingS),
        ...recurrenceBlock(context),
        // The pattern and its dates are in the event's own zone; a time is
        // shown in the phone's.
        if (zone case final z? when z != AppDateUtils.deviceZone)
          Padding(
            padding: const EdgeInsets.only(top: UIConstants.spacingXS),
            child: Text(
              'Pattern and dates in ${ZoneClock.displayName(z)} time',
              style: const TextStyle(
                fontSize: UIConstants.fontSizeXS,
                fontStyle: FontStyle.italic,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        if (existingSeries != null) ...[
          const SizedBox(height: UIConstants.spacingS),
          patternFromField(layout: DatePickerLayout.inline),
        ],
        const SizedBox(height: UIConstants.spacingS),
        countsLine(),
      ],
      const SizedBox(height: UIConstants.spacingL),
      divider(),
      const SizedBox(height: UIConstants.spacingL),
      // The timing block: in a series it is the first occurrence's, whose day
      // is the series' start.
      if (isRecurring) ...[
        sectionHeading('First occurrence'),
        const SizedBox(height: UIConstants.spacingS),
      ],
      allDayRow(),
      ?since(RuleField.timing),
      const SizedBox(height: UIConstants.spacingS),
      dayField(
        label: draft.spans ? AppStrings.starts : AppStrings.date,
        layout: DatePickerLayout.inline,
      ),
      if (draft.spans) ...[
        const SizedBox(height: UIConstants.spacingS),
        DatePickerField(
          label: AppStrings.ends,
          date: _shownEnd,
          onTap: _pickEndDate,
          layout: DatePickerLayout.inline,
          labelWidth: UIConstants.fieldLabelWidth,
        ),
      ],
      if (!isAllDay) ...[
        const SizedBox(height: UIConstants.spacingS),
        Padding(
          padding: const EdgeInsets.only(left: UIConstants.fieldLabelWidth),
          child: Row(
            children: [
              startTimeButton(AppStrings.starts),
              const SizedBox(width: UIConstants.spacingL),
              TimePickerButton(
                label: AppStrings.ends,
                time: _endTimeOfDay,
                onTap: _pickEndTime,
              ),
            ],
          ),
        ),
        const SizedBox(height: UIConstants.spacingS),
        ...zoneControls(),
      ],
      const SizedBox(height: UIConstants.spacingM),
      LabelledValue(
        label: AppStrings.duration,
        value: EditorText.describeLength(draft),
      ),
      if (!draft.spans)
        Padding(
          padding: const EdgeInsets.only(left: UIConstants.fieldLabelWidth),
          child: InlineLink(
            text: AppStrings.endsOnAnotherDay,
            onTap: _pickEndDate,
          ),
        ),
      ...includeStartSwitch(),
      const SizedBox(height: UIConstants.spacingL),
      divider(),
      const SizedBox(height: UIConstants.spacingL),
      LabelSelector(
        repository: widget.repository,
        selectedLabelId: labelId,
        onChanged: (id) => setState(() => labelId = id),
      ),
      ?since(RuleField.labelId),
      const SizedBox(height: UIConstants.spacingL),
      divider(),
      const SizedBox(height: UIConstants.spacingL),
      remindersEditor(),
      ...pausesEditor(),
      if (isEditing && existing!.isOneOff && !isRecurring) ...[
        const SizedBox(height: UIConstants.spacingL),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: _copyToAnotherDay,
            child: const Text(AppStrings.copyToAnotherDay),
          ),
        ),
      ],
    ];
  }

  @override
  List<Widget> kindActions() => [
    const SizedBox(height: UIConstants.spacingXXL),
    divider(),
    const SizedBox(height: UIConstants.spacingL),
  ];
}
