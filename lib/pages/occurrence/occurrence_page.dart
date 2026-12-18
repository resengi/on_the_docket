import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/app_typography.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/checklist_item.dart';
import '../../data/models/occurrence.dart';
import '../../data/models/occurrence_checklist_state.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/models/reminder.dart';
import '../../data/models/series_rule.dart';
import '../../data/repositories/docket_repository.dart';
import '../../data/services/change_set.dart';
import '../../domain/draft_timing.dart';
import '../../domain/occurrence/in_force.dart';
import '../../domain/occurrence/resolution.dart';
import '../../domain/occurrence/schedule_chain.dart';
import '../../providers/notification_provider.dart';
import '../../shared/navigation/pending_navigation.dart';
import '../../shared/services/change_flow.dart';
import '../../shared/services/task_action_handler.dart';
import '../../shared/services/ui_clock.dart';
import '../../shared/services/undo_service.dart';
import '../../shared/utils/clock_math.dart';
import '../../shared/utils/date_delta_formatter.dart';
import '../../shared/utils/date_utils.dart';
import '../../shared/utils/dialog_utils.dart';
import '../../shared/utils/editor_messages.dart';
import '../../shared/utils/editor_text.dart';
import '../../shared/utils/event_copy.dart';
import '../../shared/utils/field_change.dart';
import '../../shared/utils/keyboard_utils.dart';
import '../../shared/utils/task_status_utils.dart';
import '../../shared/utils/zone_clock.dart';
import '../../shared/widgets/cancelled_occurrence_banner.dart';
import '../../shared/widgets/cupertino_time_picker.dart';
import '../../shared/widgets/date_picker_field.dart';
import '../../shared/widgets/docket_text_field.dart';
import '../../shared/widgets/inline_link.dart';
import '../../shared/widgets/inline_option_button.dart';
import '../../shared/widgets/label_chip.dart';
import '../../shared/widgets/labelled_value.dart';
import '../../shared/widgets/load_failure.dart';
import '../../shared/widgets/occurrence_checklist.dart';
import '../../shared/widgets/reminder_list_editor.dart';
import '../../shared/widgets/since_line.dart';
import '../../shared/widgets/small_action_button.dart';
import '../../shared/widgets/zone_controls.dart';
import '../editor/definition_editor_page.dart';
import '../labels/label_selector.dart';
import '../tasks/checklist_editor.dart';
import 'occurrence_navigation.dart';

/// One occurrence of a task or an event: the occurrence editor. The page shows
/// the occurrence as it resolves and turns edits
/// into intents relative to that (a moved day is a movement, a changed clock a
/// movement or a timing pin, a changed field a value pin), each saved at the
/// scope the user picks on a series occurrence and for this occurrence alone on
/// a one-off's. The time controls carry the floating/fixed choice and the zone
/// reset. Facts (status, ticks, note) act immediately, and "Cancel occurrence"
/// sits with them. "Edit occurrence" pushes a second instance of this page over
/// the view, already editing: the form without the facts, with one Save and one
/// scope question; back, the edge swipe and the Android back pop it to the
/// view, which re-reads once; the form's "Edit definition" hands over to the
/// view, which opens the parent's editor. The menu opens the definition editor,
/// converts a series day to a one-off or makes a one-off repeat; the bottom
/// link ends the series before this occurrence or deletes the definition. The
/// page follows the repository's change stream. The two kinds supply their own
/// fields and facts.
abstract class OccurrencePage extends StatefulWidget {
  const OccurrencePage({
    required this.repository,
    this.editing = false,
    super.key,
  });

  final DocketRepository repository;

  /// Whether this instance is the form: pushed over the view by "Edit
  /// occurrence", it starts editing and pops when done.
  final bool editing;

  Occurrence get occurrence;
}

class TaskOccurrencePage extends OccurrencePage {
  const TaskOccurrencePage({
    required this.occurrence,
    required super.repository,
    super.editing,
    super.key,
  });

  @override
  final TaskOccurrence occurrence;

  @override
  State<TaskOccurrencePage> createState() => _TaskOccurrencePageState();
}

class EventOccurrencePage extends OccurrencePage {
  const EventOccurrencePage({
    required this.occurrence,
    required super.repository,
    super.editing,
    super.key,
  });

  @override
  final EventOccurrence occurrence;

  @override
  State<EventOccurrencePage> createState() => _EventOccurrencePageState();
}

/// The page's editable components.
enum _Group { when, title, description, label, location, checklist }

/// What the form hands the view as it pops.
sealed class _FormExit {
  const _FormExit();
}

/// The form left after a save or a discard: [occurrence] is the day as it now
/// stands, null once the day is gone, so the view adopts it before its first
/// frame beneath the leaving form.
final class _FormLeft extends _FormExit {
  const _FormLeft(this.occurrence);

  final Occurrence? occurrence;
}

/// The form asks the view to open the definition editor.
final class _EditDefinition extends _FormExit {
  const _EditDefinition();
}

abstract class _OccurrencePageState<
  P extends OccurrencePage,
  O extends Occurrence
>
    extends State<P> {
  late O occurrence;
  late final _undoService = context.read<UndoService>();
  late final _clock = context.read<UIClock>();
  late final _requests = context.read<PendingNavigations>();
  late final StreamSubscription<DataChangeEvent> _dataChanges;

  /// The pending navigation a dialog of this page is asking about: run on by
  /// whichever close comes first, the user's or the stream's.
  PendingNavigation? _pendingAsked;

  /// What ending the series before this occurrence comes to: the bottom
  /// link; null until first read.
  EndingBefore? _ending;

  // ── The draft (the shared fields) ───────────────────────────────────
  final titleController = TextEditingController();
  final descriptionController = TextEditingController();
  String? labelId;

  /// The timing as the form states it: a start, a length and the mode, every
  /// end derived and after the start.
  late DraftTiming draft;
  DateTime get startDay => draft.day;
  bool get isAllDay => draft.allDay;
  int get startMinutes => draft.startMinutes;

  /// "Same time across all time zones": the clock floats.
  late bool floating;

  /// The zone the clock is fixed to: the occurrence's resolved zone, the
  /// phone's after a reset, null while floating.
  late String? zone;

  /// The occurrence's reminders as edited: saved as a pin on this occurrence
  /// alone.
  late List<Reminder> reminders;

  /// Whether this instance is the form, fixed for its life.
  bool get editMode => widget.editing;

  /// Whether the form's draft differs from the occurrence: the delta the save
  /// would write, never latched, so a change typed and undone, or whitespace
  /// alone, leaves nothing to save.
  bool get hasChanges => editMode && !delta.isEmpty;

  /// The series as it stands at this occurrence's anchor, for the line
  /// under a field whose value comes from a dated rule and holds here.
  late InForce series;

  DocketRepository get repository => widget.repository;
  Placement get placement => occurrence.placement;
  bool get isRecurring => occurrence.definition.isRecurring;

  /// The reminders this page shows and edits: the occurrence's own; on a
  /// one-off also the definition's absolute ones, since a one-off's
  /// reminders are its one occurrence's and are written back whole.
  List<Reminder> get shownReminders => isRecurring
      ? occurrence.reminders
      : [
          ...occurrence.reminders,
          ...occurrence.definition.reminders.whereType<AbsoluteReminder>(),
        ];

  /// The zone a new clock reminder takes, as in the definition editors.
  String? get reminderZone => isAllDay
      ? AppDateUtils.deviceZone
      : floating
      ? null
      : zone ?? AppDateUtils.deviceZone;

  // ── Kind hooks ──────────────────────────────────────────────────────
  String get entity;

  /// This page again as the form over the view.
  OccurrencePage formPage();
  String get pageTitle;
  String get editDefinitionLabel;
  Widget definitionEditor();
  OccurrenceFields draftFields();

  /// The timing the form describes, in the phone's clock.
  OccurrenceTiming draftDeviceTiming();
  void resetKindDraft();
  List<FieldChange> kindChanges();

  /// The kind's own components, in page order after the description.
  List<_Group> get kindGroups;

  /// The kind's own editors for a group (location; the checklist).
  List<Widget> kindEditors(_Group group, StateSetter refresh);

  /// The kind's own view line for a group, null when it has nothing to
  /// show.
  Widget? kindViewLine(_Group group);

  /// The day's facts, acting immediately: a task's status, ticks and
  /// note, then Cancel; Cancel alone on an event.
  List<Widget> factsBlock();
  List<Widget> kindActions();

  /// The kind's own state after a refresh.
  void onRefreshed();

  @override
  void initState() {
    super.initState();
    _adopt(widget.occurrence as O);
    _resetDraft();
    titleController.addListener(_onTextChanged);
    descriptionController.addListener(_onTextChanged);
    _dataChanges = repository.dataChangedStream.listen((_) => _refresh());
    _refresh();
  }

  @override
  void dispose() {
    _dataChanges.cancel();
    titleController.dispose();
    descriptionController.dispose();
    super.dispose();
  }

  /// The draft's text changed: the pop guard and Save follow the delta.
  void _onTextChanged() => setState(() {});

  String? _textOrNull(TextEditingController c) {
    final text = c.text.trim();
    return text.isEmpty ? null : text;
  }

  void _adopt(O fresh) {
    occurrence = fresh;
    series = InForce.on(fresh.definition, fresh.anchorDate);
  }

  /// The draft back to the occurrence as it resolves.
  void _resetDraft() {
    titleController.text = occurrence.title;
    descriptionController.text = occurrence.description ?? '';
    labelId = occurrence.labelId;
    draft = DraftTiming.of(placement);
    final timing = occurrence.resolved.timing;
    floating = timing is TimedTiming && timing.zone == null;
    zone = timing is TimedTiming ? timing.zone : null;
    reminders = shownReminders;
    resetKindDraft();
  }

  /// Re-reads the occurrence and its bottom link, at load and on every data
  /// change; the page closes when the day is gone. The form keeps its draft,
  /// and the kind keeps its own unsaved work.
  Future<void> _refresh() async {
    final (Occurrence?, EndingBefore?) read;
    try {
      final current = await _current();
      read = (
        current,
        current is O ? await repository.endingBefore(current.identity) : null,
      );
    } on Exception {
      if (mounted) LoadFailure.say(context, 'this occurrence');
      return;
    }
    final (fresh, ending) = read;
    if (!mounted) {
      return;
    }
    if (fresh is! O) {
      _close();
      return;
    }
    setState(() {
      _adopt(fresh);
      _ending = ending;
      if (!editMode) {
        _resetDraft();
      }
      onRefreshed();
    });
  }

  Widget? since(RuleField field, {required bool holds}) {
    final rule = holds ? series.since(field) : null;
    return rule == null
        ? null
        : SinceLine.forRule(
            field,
            rule,
            labelName: (id) => repository.getLabel(id)?.name,
          );
  }

  // ── The edit as intents ─────────────────────────────────────────────

  /// The draft carried into the occurrence's own clock: a clock kept in its
  /// zone is carried there so a move is the same wall-clock movement the series
  /// applies; a floating clock, or one reset to the phone's zone, is stored as
  /// shown.
  Placement _draftPlacement() {
    final timing = draftDeviceTiming();
    final device = Placement(startDay: startDay, timing: timing);
    if (timing is! TimedTiming || floating) {
      return device;
    }
    final target = zone;
    if (target == null || target == AppDateUtils.deviceZone) {
      return device;
    }
    return device.inZone(target);
  }

  OccurrenceIntents get delta {
    final placed = _draftPlacement();
    final fields = describeEdit(
      current: occurrence.resolved,
      draftStartDay: placed.startDay,
      draftTiming: placed.timing,
      draftFields: draftFields(),
    );
    // The list as it will read under the draft's timing, against the
    // shown list read the same way: a zone change alone pins nothing.
    final draftReminders = Reminder.following(reminders, placed.timing);
    return Reminder.sameList(
          draftReminders,
          Reminder.following(shownReminders, placed.timing),
        )
        ? fields
        : fields.withPin(PinField.reminders, draftReminders);
  }

  /// A timed clock's zone in words: floating when [zone] is null.
  String _zoneSuffix(String? zone) => zone == null
      ? AppStrings.sameTimeAcrossZones.toLowerCase()
      : ZoneClock.displayName(zone);

  /// The draft's timing in words, the zone the save would fix it to.
  String _describeDraftTiming() {
    final timing = draftDeviceTiming();
    final text = EditorText.describeTiming(timing);
    return timing is TimedTiming
        ? '$text, ${_zoneSuffix(floating ? null : zone ?? AppDateUtils.deviceZone)}'
        : text;
  }

  /// The occurrence's timing in words, its stored zone.
  String _describeCurrentTiming() {
    final timing = occurrence.resolved.timing;
    final text = EditorText.describeTiming(placement.timing);
    return timing is TimedTiming ? '$text, ${_zoneSuffix(timing.zone)}' : text;
  }

  /// Every change on the form, for the unsaved-work dialog.
  List<FieldChange> _changes() => [
    ..._fieldChanges(),
    if (!Reminder.sameList(reminders, shownReminders))
      ValueChange(
        QuestionField.reminders.heading,
        before: _remindersText(shownReminders),
        after: _remindersText(reminders),
      ),
  ];

  /// The changes the scope question is about: everything but the reminders,
  /// which are this occurrence's alone.
  List<FieldChange> _fieldChanges() {
    final changes = <FieldChange>[];
    void value(String field, String? before, String? after) {
      if (before != after) {
        changes.add(ValueChange(field, before: before, after: after));
      }
    }

    value(
      QuestionField.date.heading,
      AppDateUtils.formatShortDate(placement.startDay),
      AppDateUtils.formatShortDate(startDay),
    );
    value(
      QuestionField.timing.heading,
      _describeCurrentTiming(),
      _describeDraftTiming(),
    );
    value(
      QuestionField.title.heading,
      occurrence.title,
      titleController.text.trim(),
    );
    value(
      QuestionField.description.heading,
      occurrence.description,
      _textOrNull(descriptionController),
    );
    value(
      QuestionField.label.heading,
      occurrence.labelId == null
          ? null
          : repository.getLabel(occurrence.labelId!)?.name,
      labelId == null ? null : repository.getLabel(labelId!)?.name,
    );
    changes.addAll(kindChanges());
    return changes;
  }

  // ── Save and cancel ─────────────────────────────────────────────────

  /// Saves the draft at the scope asked on a series occurrence. The result is
  /// whether it saved: true when the changes were applied, or when nothing
  /// differed; false on every refusal and cancellation. The caller closes the
  /// form; the view beneath re-reads once as it returns.
  Future<bool> save() async {
    if (EditorMessages.refuseArchived(context, occurrence.definition)) {
      return false;
    }
    if (!EditorMessages.validateTitle(context, titleController.text.trim())) {
      return false;
    }
    final delta = this.delta;
    if (delta.isEmpty) {
      return true;
    }
    // A one-off's whole delta is one write: its reminders are its one
    // occurrence's, and a date change moves the record the write keys.
    if (!isRecurring) {
      return _applyEdit(delta, EditScope.thisOccurrence);
    }
    // A series: the fields at the scope asked; the reminders, when they
    // changed, as their own action on this occurrence alone.
    final fields = delta.copyWith(pins: delta.fieldPins);
    final remindersPin = delta.remindersPin;
    if (!fields.isEmpty) {
      final scope = await showSeriesEditScopePicker(
        context,
        title: AppStrings.saveChanges,
        message:
            'Apply these changes to only this occurrence, or to this occurrence and all future ones?',
        changes: _fieldChanges(),
      );
      if (scope == null || !mounted) {
        return false;
      }
      if (!await _applyEdit(fields, scope)) {
        return false;
      }
    }
    if (remindersPin != null) {
      // Against the occurrence as the fields' save left it.
      final fresh = fields.isEmpty
          ? occurrence
          : await repository.getOccurrence(occurrence.identity);
      if (!mounted) {
        return false;
      }
      if (fresh == null ||
          !await _applyEdit(
            OccurrenceIntents(pins: {PinField.reminders: remindersPin}),
            EditScope.thisOccurrence,
            on: fresh,
          )) {
        return false;
      }
    }
    return true;
  }

  /// The form's Save: closes it once saved, the day as it now stands handed to
  /// the view.
  Future<void> _saveAndClose() async {
    if (await save() && _isOpen) {
      _close(result: _FormLeft(await _current()));
    }
  }

  /// The occurrence as it now stands, null once gone: a one-off followed
  /// through its definition, which a save may have moved.
  Future<Occurrence?> _current() =>
      repository.followOccurrence(occurrence.identity);

  /// Plans and applies [intents] on [on] (this occurrence by default) at
  /// [scope]; false when the plan was refused, declined or failed.
  Future<bool> _applyEdit(
    OccurrenceIntents intents,
    EditScope scope, {
    Occurrence? on,
  }) => ChangeFlow.planAndApply(
    context,
    repository,
    plan: () =>
        repository.planOccurrenceEdit(on ?? occurrence, intents, scope: scope),
    entityType: entity,
  );

  /// "Edit occurrence": pushes the form over this view. On its return the view
  /// adopts the day the form hands back before its first frame, re-reads once,
  /// and, when the form asked, opens the definition editor through its own
  /// unsaved-work guard.
  Future<void> _openForm() async {
    if (EditorMessages.refuseArchived(context, occurrence.definition)) {
      return;
    }
    final exit = await Navigator.of(
      context,
    ).push<_FormExit>(MaterialPageRoute(builder: (_) => formPage()));
    if (!_isOpen) {
      return;
    }
    if (exit case _FormLeft(occurrence: final O fresh)) {
      setState(() {
        _adopt(fresh);
        _resetDraft();
        onRefreshed();
      });
    }
    await _refresh();
    if (exit is _EditDefinition && _isOpen) {
      await _editDefinition();
    }
  }

  /// Unsaved work beyond the form's draft: a task's note being written;
  /// [saveExtra] says whether it was saved.
  bool get extraDirty => false;
  List<FieldChange> extraChanges() => const [];
  Future<bool> saveExtra() async => true;

  /// Unsaved work resolved in one place: nothing to resolve, or the
  /// unsaved-work dialog with the full change list — the form's draft on the
  /// form, a note being written on the view. "Save changes" saves the note,
  /// then the form, and goes ahead only when both went through; "Discard" goes
  /// ahead; "Keep editing" stops. True to go ahead; each caller keeps only its
  /// own continuation.
  Future<bool> _resolveUnsavedWork() async {
    if (!hasChanges && !extraDirty) {
      return true;
    }
    final choice = await showUnsavedWorkDialog(
      context,
      changes: [...extraChanges(), if (hasChanges) ..._changes()],
    );
    if (!mounted) {
      return false;
    }
    switch (choice) {
      case UnsavedWorkChoice.save:
        if (!await saveExtra() || !mounted) {
          return false;
        }
        return !hasChanges || await save();
      case UnsavedWorkChoice.discard:
        return true;
      case UnsavedWorkChoice.keepEditing:
        return false;
    }
  }

  /// Back, the edge swipe or the Android back with unsaved work, or a pending
  /// navigation from anywhere: leaves the page once the work is resolved, and
  /// runs [pending] on once gone; kept work drops it. On the form, leaving is
  /// returning to the view with the day as it now stands. A close from the
  /// stream meanwhile takes the request with it.
  Future<void> _confirmClose({PendingNavigation? pending}) async {
    _pendingAsked = pending;
    final leave = await _resolveUnsavedWork();
    final asked = _pendingAsked;
    _pendingAsked = null;
    if (!leave || !_isOpen) {
      return;
    }
    _close(
      pending: asked,
      result: editMode ? _FormLeft(await _current()) : null,
    );
  }

  /// Whether the page's route is on the navigator and not closing.
  bool get _isOpen => mounted && context.routeIsOpen;

  /// Closes the page and stops following the change stream, once: a refresh, a
  /// Save and the back arrow can each reach it, and only the first closes.
  /// Whatever is open above the page — a dialog, a sheet, the form — goes with
  /// it, so a page closed from the stream is gone. A [pending] navigation, or
  /// the one a dialog of this page was asking about, carries on from the page
  /// beneath; the form pops with [result] for the view.
  void _close({PendingNavigation? pending, _FormExit? result}) {
    if (!_isOpen) {
      return;
    }
    _dataChanges.cancel();
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context)!;
    navigator.popUntil((r) => identical(r, route));
    navigator.pop(result);
    final carried = pending ?? _pendingAsked;
    _pendingAsked = null;
    unawaited(carried?.run(navigator, _requests));
  }

  // ── Actions ─────────────────────────────────────────────────────────

  /// "Edit definition": once unsaved work is resolved, the parent's editor
  /// opens over the view, which follows the change stream beneath it; from the
  /// form, the form pops and the view opens it.
  Future<void> _editDefinition() async {
    if (!await _resolveUnsavedWork() || !_isOpen) {
      return;
    }
    if (editMode) {
      _close(result: const _EditDefinition());
      return;
    }
    await _openDefinitionEditor();
  }

  Future<void> _openDefinitionEditor() => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => definitionEditor()));

  // The page's actions leave it open: the change stream shows their result, and
  // closes the page when the occurrence is gone.

  Future<void> _convertToOneOff() => OccurrenceNavigation.convertToOneOff(
    context,
    occurrence: occurrence,
    repository: repository,
  );

  Future<void> _makeItRepeat() => OccurrenceNavigation.makeItRepeat(
    context,
    occurrence: occurrence,
    repository: repository,
  );

  Future<void> _cancel() => OccurrenceNavigation.cancelOccurrence(
    context,
    occurrence: occurrence,
    repository: repository,
    undoService: _undoService,
  );

  Future<void> reinstate() async {
    if (EditorMessages.refuseArchived(context, occurrence.definition)) {
      return;
    }
    final ok = await repository.reinstateOccurrence(occurrence.identity);
    if (!ok && mounted) {
      _couldNot('reinstate');
    }
  }

  /// A refused or failed write of [verb] on this occurrence, said as the
  /// cancel's is.
  void _couldNot(String verb) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('Could not $verb "${occurrence.title}"')),
  );

  Future<void> _endSeries(SeriesEnd plan) => OccurrenceNavigation.endSeries(
    context,
    plan: plan,
    repository: repository,
  );

  Future<void> _deleteDefinition() => OccurrenceNavigation.deleteDefinition(
    context,
    repository: repository,
    definition: occurrence.definition,
    undoService: _undoService,
  );

  Future<void> reset() async {
    if (EditorMessages.refuseArchived(context, occurrence.definition)) {
      return;
    }
    final confirmed = await showConfirmation(
      context,
      title: 'Reset Occurrence',
      message:
          'Return this occurrence to exactly what its definition says? Status, note, checklist state and edits are cleared.',
      confirmLabel: AppStrings.reset,
    );
    if (!confirmed || !mounted) {
      return;
    }
    final ok = await repository.resetOccurrence(occurrence);
    if (!ok && mounted) {
      _couldNot('reset');
    }
  }

  // ── Pickers (shared) ────────────────────────────────────────────────

  /// A series day is picked among the days the series shows: up to its end,
  /// outside its pauses. A completed day shows wherever it is, so it is
  /// picked freely, as a one-off is.
  Future<void> pickStartDay(StateSetter refresh) async {
    final bounds = AppDateUtils.pickerBounds();
    final o = occurrence;
    final series = o.definition.recurring;
    final bounded = series != null && !(o is TaskOccurrence && o.isCompleted);
    final end = bounded ? ScheduleChain.endOf(series) : null;
    final picked = await showDatePicker(
      context: context,
      initialDate: startDay,
      firstDate: bounds.first,
      lastDate: end != null && end.isBefore(bounds.last) ? end : bounds.last,
      selectableDayPredicate: bounded ? (day) => !series.isPausedOn(day) : null,
    );
    if (picked == null) {
      return;
    }
    refresh(() => draft = draft.withDay(picked));
  }

  Future<void> pickStartTime(StateSetter refresh) async {
    final picked = await showCupertinoTimePicker(
      context,
      initialTime: ClockMath.minutesToTimeOfDay(startMinutes),
    );
    if (picked == null) {
      return;
    }
    refresh(
      () =>
          draft = draft.withStartMinutes(ClockMath.timeOfDayToMinutes(picked)),
    );
  }

  /// Floating on stores no zone; off fixes the shown clock to the occurrence's
  /// zone when it has one, else the phone's.
  void setFloating(bool value, StateSetter refresh) {
    final stored = occurrence.resolved.timing;
    refresh(() {
      floating = value;
      zone = value
          ? null
          : (stored is TimedTiming ? stored.zone : null) ??
                AppDateUtils.deviceZone;
    });
  }

  // ── Editors (shared) ────────────────────────────────────────────────

  Widget sectionHeader(String title) => Text(
    title,
    style: const TextStyle(
      fontSize: UIConstants.fontSizeBody,
      fontWeight: FontWeight.w600,
      color: AppColors.textPrimary,
    ),
  );

  Widget textField(
    TextEditingController controller,
    String hint, {
    int maxLines = 1,
  }) => TextField(
    controller: controller,
    onTapOutside: KeyboardUtils.dismissOnTapOutside,
    maxLines: maxLines,
    textCapitalization: TextCapitalization.sentences,
    decoration: InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(
        fontSize: UIConstants.fontSizeSmall,
        color: AppColors.textSecondary,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(UIConstants.radiusTile),
        borderSide: const BorderSide(color: AppColors.borderSubtle),
      ),
      contentPadding: const EdgeInsets.all(UIConstants.spacingS),
      isDense: true,
    ),
    style: const TextStyle(
      fontSize: UIConstants.fontSizeBody,
      color: AppColors.textPrimary,
    ),
  );

  /// The start day row's label: "Date", or "Starts" when the kind spans days.
  String get dayLabel => AppStrings.date;

  /// The date and time block: the date, a line
  /// of tappable times with "Make all-day" beside it (or "All Day" with "Add
  /// time"), then the floating/fixed choice and the zone line, then the kind's
  /// own rows (an event's end day).
  List<Widget> whenEditors(StateSetter refresh) => [
    DatePickerField(
      label: dayLabel,
      date: startDay,
      onTap: () => pickStartDay(refresh),
    ),
    if (startDay != occurrence.anchorDate)
      Padding(
        padding: const EdgeInsets.only(
          left: UIConstants.spacingS,
          top: UIConstants.spacingXS,
        ),
        child: Text(
          '(${formatDateDelta(occurrence.anchorDate, startDay)})',
          style: const TextStyle(
            fontSize: UIConstants.fontSizeXS,
            color: AppColors.textSecondary,
            fontStyle: FontStyle.italic,
          ),
        ),
      ),
    const SizedBox(height: UIConstants.spacingS),
    if (!isAllDay) ...[
      Row(
        children: [
          ...timeFields(refresh),
          const Spacer(),
          TextButton(
            onPressed: () {
              refresh(() => draft = draft.withAllDay(true));
            },
            child: const Text('Make all-day'),
          ),
        ],
      ),
      SameTimeEverywhereSwitch(
        value: floating,
        onChanged: (v) => setFloating(v, refresh),
      ),
      ResetZoneButton(
        zone: zone,
        floating: floating,
        onPressed: () {
          refresh(() => zone = AppDateUtils.deviceZone);
        },
      ),
    ] else
      Row(
        children: [
          const Text(
            AppStrings.allDay,
            style: TextStyle(
              fontSize: UIConstants.fontSizeBody,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(width: UIConstants.spacingM),
          TextButton(
            onPressed: () {
              refresh(() => draft = draft.withAllDay(false));
            },
            child: const Text('Add time'),
          ),
        ],
      ),
    ...kindEditors(_Group.when, refresh),
  ];

  /// A time on the line: its label and the tappable clock.
  List<Widget> timeField(
    String label,
    int minutes,
    VoidCallback onTap, {
    double labelWidth = UIConstants.shortLabelWidth,
  }) => [
    SizedBox(
      width: labelWidth,
      child: Text(
        label,
        style: const TextStyle(
          fontSize: UIConstants.fontSizeBody,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
        ),
      ),
    ),
    GestureDetector(
      onTap: onTap,
      child: Text(
        AppDateUtils.formatTime(minutes),
        style: const TextStyle(
          fontSize: UIConstants.fontSizeBody,
          color: AppColors.accentPrimary,
        ),
      ),
    ),
  ];

  /// The kind's times on the line: a task's due time, an event's start
  /// and end.
  List<Widget> timeFields(StateSetter refresh);

  List<Widget> editorsFor(_Group group, StateSetter refresh) => switch (group) {
    _Group.when => whenEditors(refresh),
    _Group.title => [
      textField(titleController, 'Title for this occurrence...'),
    ],
    _Group.description => [
      textField(
        descriptionController,
        'Description for this occurrence...',
        maxLines: 3,
      ),
    ],
    _Group.label => [
      LabelSelector(
        repository: repository,
        selectedLabelId: labelId,
        onChanged: (id) {
          refresh(() => labelId = id);
        },
      ),
    ],
    _Group.location || _Group.checklist => kindEditors(group, refresh),
  };

  /// The label selector and the checklist editor carry their own header.
  bool hasOwnHeader(_Group group) =>
      group == _Group.label || group == _Group.checklist;

  String groupTitle(_Group group) => switch (group) {
    _Group.when => 'Date & Time',
    _Group.title => AppStrings.title,
    _Group.description => AppStrings.description,
    _Group.label => AppStrings.label,
    _Group.location => AppStrings.location,
    _Group.checklist => AppStrings.checklist,
  };

  // ── The view ────────────────────────────────────────────────────────

  /// "Cancel occurrence": outlined and full width, below a task's Complete
  /// and Skip and in the same place on an event.
  Widget cancelButton() => SizedBox(
    width: double.infinity,
    child: OutlinedButton.icon(
      onPressed: _cancel,
      icon: const Icon(Icons.block, size: UIConstants.iconSizeAction),
      label: const Text(AppStrings.cancelOccurrence),
      style: OutlinedButton.styleFrom(foregroundColor: AppColors.textSecondary),
    ),
  );

  /// The bottom link: the series ended before this occurrence, or the
  /// definition deleted, as the repository's check answers; none when no end
  /// can be written here.
  Widget? _endingLink() => switch (_ending) {
    EndingPlanned(:final plan) => _bottomLink(
      'End series before this one',
      () => _endSeries(plan),
    ),
    EndingDeletesDefinition() => _bottomLink(
      'Delete $entity definition',
      _deleteDefinition,
    ),
    EndingUnavailable() || null => null,
  };

  Widget _bottomLink(String label, VoidCallback onPressed) => Center(
    child: TextButton(
      onPressed: onPressed,
      child: Text(
        label,
        style: TextStyle(
          fontSize: UIConstants.fontSizeSmall,
          color: AppColors.destructive.withValues(
            alpha: UIConstants.opacityStrong,
          ),
        ),
      ),
    ),
  );

  String get whenText {
    final day = AppDateUtils.formatFullDate(placement.startDay);
    return placement.isAllDay ? day : '$day · ${_describeCurrentTiming()}';
  }

  String get remindersText => _remindersText(shownReminders);

  static String _remindersText(List<Reminder> list) =>
      list.isEmpty ? AppStrings.none : list.map((r) => r.label).join(', ');

  /// The title as the view shows it, greyed and struck once cancelled; the
  /// task kind wraps it in the minute clock, since its colour follows the due
  /// time.
  Widget titleRow() => titleDisplay(AppColors.textPrimary);

  Widget titleDisplay(Color color) => Text(
    occurrence.title,
    style: AppTypography.title(
      fontSize: UIConstants.fontSizeDisplay,
      fontWeight: FontWeight.w700,
      color: color,
      struck: titleStruck,
    ),
  );

  bool get titleStruck => occurrence.isCancelled;

  Widget bodyText(String text, {Color color = AppColors.textPrimary}) => Text(
    text,
    style: TextStyle(fontSize: UIConstants.fontSizeBody, color: color),
  );

  Widget seriesLine() => Row(
    children: [
      Icon(
        isRecurring ? Icons.repeat : Icons.calendar_today,
        size: UIConstants.iconSizeS,
        color: AppColors.textSecondary,
      ),
      const SizedBox(width: UIConstants.spacingXS),
      Expanded(
        child: Text(
          isRecurring
              ? 'Series occurrence: ${AppDateUtils.formatFullDate(occurrence.anchorDate)}'
              : AppStrings.oneOff,
          style: const TextStyle(
            fontSize: UIConstants.fontSizeSmall,
            color: AppColors.textSecondary,
          ),
        ),
      ),
    ],
  );

  Widget whenView() {
    final moved = placement.startDay != occurrence.anchorDate;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: UIConstants.iconOpticalNudge),
              child: Icon(
                Icons.calendar_today,
                size: UIConstants.iconSizeS,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(width: UIConstants.spacingXS),
            Expanded(
              child: Text(
                whenText,
                style: const TextStyle(
                  fontSize: UIConstants.fontSizeCompact,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        if (moved)
          Padding(
            padding: const EdgeInsets.only(left: UIConstants.spacingL),
            child: Text(
              '(${formatDateDelta(occurrence.anchorDate, placement.startDay)})',
              style: const TextStyle(
                fontSize: UIConstants.fontSizeXS,
                color: AppColors.textSecondary,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        ?since(RuleField.shiftDays, holds: true),
        ?since(
          RuleField.timing,
          holds: occurrence.resolved.timing == series.timing,
        ),
      ],
    );
  }

  Widget? labelView() {
    final label = occurrence.labelId == null
        ? null
        : repository.getLabel(occurrence.labelId!);
    if (label == null) {
      return null;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LabelChip(name: label.name, color: label.color),
        ?since(RuleField.labelId, holds: occurrence.labelId == series.labelId),
      ],
    );
  }

  Widget? descriptionView() {
    final description = occurrence.description;
    if (description == null || description.isEmpty) {
      return null;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        bodyText(description, color: AppColors.textSecondary),
        ?since(RuleField.description, holds: description == series.description),
      ],
    );
  }

  List<Widget> viewLayout() => [
    if (occurrence.isCancelled)
      CancelledOccurrenceBanner(onReinstate: reinstate),
    titleRow(),
    ?since(RuleField.title, holds: occurrence.title == series.title),
    seriesLine(),
    const SizedBox(height: UIConstants.spacingXS),
    whenView(),
    const SizedBox(height: UIConstants.spacingXS),
    ?labelView(),
    const SizedBox(height: UIConstants.spacingS),
    ?descriptionView(),
    for (final g in kindGroups)
      if (kindViewLine(g) case final line?) ...[
        const SizedBox(height: UIConstants.spacingS),
        line,
      ],
    const SizedBox(height: UIConstants.spacingL),
    ...factsBlock(),
    Row(
      children: [
        sectionHeader(AppStrings.reminders),
        const SizedBox(width: UIConstants.spacingS),
        Expanded(
          child: bodyText(remindersText, color: AppColors.textSecondary),
        ),
      ],
    ),
    const SizedBox(height: UIConstants.spacingXL),
  ];

  /// The whole occurrence as a form: the fields without the facts, one Save and
  /// one scope question.
  List<Widget> editLayout() => [
    seriesLine(),
    const SizedBox(height: UIConstants.spacingL),
    for (final g in [
      _Group.title,
      _Group.when,
      _Group.description,
      _Group.label,
      ...kindGroups,
    ]) ...[
      if (!hasOwnHeader(g)) ...[
        sectionHeader(groupTitle(g)),
        const SizedBox(height: UIConstants.spacingS),
      ],
      ...editorsFor(g, setState),
      const SizedBox(height: UIConstants.spacingL),
    ],
    ReminderListEditor(
      reminders: reminders,
      onChanged: (list) {
        final wasEmpty = reminders.isEmpty;
        setState(() => reminders = list);
        if (wasEmpty && list.isNotEmpty) {
          EditorMessages.requestNotificationPermissions(
            context,
            context.read<NotificationProvider>(),
          );
        }
      },
      hasStartTime: !isAllDay,
      entityDate: startDay,
      zone: reminderZone,
    ),
    const SizedBox(height: UIConstants.spacingXL),
    Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton(onPressed: _close, child: const Text(AppStrings.cancel)),
        const SizedBox(width: UIConstants.spacingS),
        FilledButton(
          onPressed: _saveAndClose,
          child: const Text(AppStrings.saveChanges),
        ),
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) => PopScope(
    // The route is held only while there is something to lose, so the edge
    // swipe works on an unchanged form.
    canPop: !hasChanges && !extraDirty,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) {
        _confirmClose(pending: _requests.take());
      }
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(pageTitle),
        actions: [
          if (editMode)
            TextButton.icon(
              onPressed: _editDefinition,
              icon: const Icon(Icons.edit, size: UIConstants.iconSizeM),
              label: const Text('Edit definition'),
            )
          else
            TextButton.icon(
              onPressed: _openForm,
              icon: const Icon(Icons.edit, size: UIConstants.iconSizeM),
              label: const Text('Edit occurrence'),
            ),
          if (!editMode)
            PopupMenuButton<_OccurrenceMenu>(
              onSelected: (choice) => switch (choice) {
                _OccurrenceMenu.editDefinition => _editDefinition(),
                _OccurrenceMenu.convertToOneOff => _convertToOneOff(),
                _OccurrenceMenu.makeItRepeat => _makeItRepeat(),
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: _OccurrenceMenu.editDefinition,
                  child: Text(editDefinitionLabel),
                ),
                if (isRecurring)
                  const PopupMenuItem(
                    value: _OccurrenceMenu.convertToOneOff,
                    child: Text(AppStrings.convertToOneOff),
                  )
                else
                  const PopupMenuItem(
                    value: _OccurrenceMenu.makeItRepeat,
                    child: Text(AppStrings.makeItRepeat),
                  ),
              ],
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(UIConstants.spacingL),
        children: [
          ...(editMode ? editLayout() : viewLayout()),
          if (!editMode) ...[
            ...kindActions(),
            Center(
              child: TextButton(
                onPressed: reset,
                child: const Text(
                  'Reset to defaults',
                  style: TextStyle(
                    fontSize: UIConstants.fontSizeSmall,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ),
            ?_endingLink(),
          ],
        ],
      ),
    ),
  );
}

// ── Task ──────────────────────────────────────────────────────────────

class _TaskOccurrencePageState
    extends _OccurrencePageState<TaskOccurrencePage, TaskOccurrence> {
  late TaskActionHandler _handler = _newHandler();
  final _noteController = TextEditingController();
  final _addChecklistItemController = TextEditingController();
  bool _editingNote = false;
  bool _statusOptionsOpen = false;
  late List<ChecklistItem> _checklist;

  TaskActionHandler _newHandler() => TaskActionHandler(
    occurrence: occurrence,
    repository: repository,
    onChanged: () {
      if (mounted) setState(() {});
    },
    onRefused: () => EditorMessages.refuseLocked(context, occurrence),
  );

  @override
  void initState() {
    super.initState();
    _handler.syncNoteController(_noteController);
    _noteController.addListener(() => setState(() {}));
  }

  bool get _noteDraftDirty =>
      _editingNote &&
      TaskActionHandler.noteOf(_noteController.text) != _handler.note;

  @override
  bool get extraDirty => _noteDraftDirty;

  @override
  List<FieldChange> extraChanges() => [
    if (_noteDraftDirty)
      ValueChange(
        QuestionField.note.heading,
        before: _handler.hasDisplayableNote ? _handler.note : null,
        after: TaskActionHandler.noteOf(_noteController.text),
      ),
  ];

  @override
  Future<bool> saveExtra() async => !_noteDraftDirty || await _saveNoteEdit();

  @override
  void dispose() {
    _noteController.dispose();
    _addChecklistItemController.dispose();
    super.dispose();
  }

  /// A fresh facts handler; a note being written is kept.
  @override
  void onRefreshed() {
    _handler = _newHandler();
    if (!_editingNote) {
      _handler.syncNoteController(_noteController);
    }
  }

  @override
  String get entity => 'task';

  @override
  OccurrencePage formPage() => TaskOccurrencePage(
    occurrence: occurrence,
    repository: repository,
    editing: true,
  );
  @override
  String get pageTitle => 'Task Occurrence';
  @override
  String get editDefinitionLabel => 'Edit the task definition';
  @override
  List<_Group> get kindGroups => const [_Group.checklist];

  @override
  Widget definitionEditor() => TaskEditorPage(
    repository: repository,
    existingTask: occurrence.definition,
  );

  @override
  void resetKindDraft() => _checklist = List.of(occurrence.fields.checklist);

  @override
  OccurrenceFields draftFields() => TaskFields(
    title: titleController.text.trim(),
    description: _textOrNull(descriptionController),
    labelId: labelId,
    checklist: _checklist,
  );

  /// A task's time is a point: its due time, or none.
  @override
  OccurrenceTiming draftDeviceTiming() => isAllDay
      ? AllDayTiming()
      : TimedTiming(
          startMinutes: startMinutes,
          durationMinutes: 0,
          zone: floating ? null : AppDateUtils.deviceZone,
        );

  @override
  List<FieldChange> kindChanges() => [
    if (!TaskFields.checklistEquals(_checklist, occurrence.fields.checklist))
      ValueChange(
        QuestionField.checklist.heading,
        before: occurrence.fields.checklist.map((c) => c.text).join(', '),
        after: _checklist.map((c) => c.text).join(', '),
      ),
  ];

  @override
  List<Widget> timeFields(StateSetter refresh) =>
      timeField(AppStrings.due, startMinutes, () => pickStartTime(refresh));

  @override
  Widget? kindViewLine(_Group group) => null;

  @override
  List<Widget> kindEditors(_Group group, StateSetter refresh) =>
      switch (group) {
        _Group.checklist => [
          ChecklistEditor(
            items: _checklist,
            onChanged: (items) {
              refresh(() => _checklist = items);
            },
          ),
          ?checklistSince,
        ],
        _ => const [],
      };

  /// The line under the checklist when the series' checklist rule holds
  /// here.
  Widget? get checklistSince => since(
    RuleField.checklist,
    holds: TaskFields.checklistEquals(
      occurrence.fields.checklist,
      series.checklist,
    ),
  );

  @override
  List<Widget> kindActions() => const [];

  @override
  Widget titleRow() => ValueListenableBuilder<DateTime>(
    valueListenable: _clock.minute,
    builder: (_, now, _) => titleDisplay(
      _handler.isActioned
          ? AppColors.textSecondary
          : _handler.isOverdue(now)
          ? AppColors.overdue
          : AppColors.textPrimary,
    ),
  );

  @override
  bool get titleStruck => _handler.isCompleted || occurrence.isCancelled;

  /// "Completed On" with the day, and the clock for a timed task, each a link
  /// to its own picker.
  Widget _completedOnRow(({DateTime day, int minutes}) local) {
    return Padding(
      padding: const EdgeInsets.only(top: UIConstants.spacingXS),
      child: Row(
        children: [
          const Text(
            '${AppStrings.completedOn}: ',
            style: TextStyle(fontSize: UIConstants.fontSizeCompact),
          ),
          InlineLink(
            text: AppDateUtils.formatShortDate(local.day),
            onTap: _pickCompletedDay,
          ),
          if (_handler.completionIsTimed) ...[
            const SizedBox(width: UIConstants.spacingS),
            InlineLink(
              text: AppDateUtils.formatTime(local.minutes),
              onTap: _pickCompletedTime,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _pickCompletedDay() async {
    final local = _handler.completedLocal;
    if (local == null) {
      return;
    }
    final bounds = AppDateUtils.pickerBounds();
    final picked = await showDatePicker(
      context: context,
      initialDate: local.day,
      firstDate: bounds.first,
      lastDate: bounds.last,
    );
    if (picked == null || !mounted) {
      return;
    }
    await _handler.setCompletedDay(picked);
  }

  Future<void> _pickCompletedTime() async {
    final local = _handler.completedLocal;
    if (local == null || !_handler.completionIsTimed) {
      return;
    }
    final picked = await showCupertinoTimePicker(
      context,
      initialTime: ClockMath.minutesToTimeOfDay(local.minutes),
    );
    if (picked == null || !mounted) {
      return;
    }
    await _handler.setCompletedTime(ClockMath.timeOfDayToMinutes(picked));
  }

  Color _statusColor(DateTime now) =>
      TaskStatusColor.of(_handler.status, isOverdue: _handler.isOverdue(now));

  // ── Facts: status, ticks, note ──────────────────────────────────────

  @override
  List<Widget> factsBlock() => [
    if (_handler.isCancellable) ...[
      Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: _handler.complete,
              icon: const Icon(Icons.check, size: UIConstants.iconSizeAction),
              label: const Text(AppStrings.complete),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.completed,
              ),
            ),
          ),
          const SizedBox(width: UIConstants.spacingS),
          Expanded(
            child: FilledButton.icon(
              onPressed: _handler.skip,
              icon: const Icon(Icons.remove, size: UIConstants.iconSizeAction),
              label: const Text(AppStrings.skip),
              style: FilledButton.styleFrom(backgroundColor: AppColors.skipped),
            ),
          ),
        ],
      ),
      const SizedBox(height: UIConstants.spacingS),
      cancelButton(),
    ],
    if (_handler.isActioned) ...[
      Row(
        children: [
          GestureDetector(
            onTap: () =>
                setState(() => _statusOptionsOpen = !_statusOptionsOpen),
            child: ValueListenableBuilder<DateTime>(
              valueListenable: _clock.minute,
              builder: (_, now, _) => Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: UIConstants.spacingS,
                  vertical: UIConstants.spacingXXS,
                ),
                decoration: BoxDecoration(
                  color: _statusColor(
                    now,
                  ).withValues(alpha: UIConstants.opacitySubtle),
                  borderRadius: BorderRadius.circular(UIConstants.radiusSmall),
                ),
                child: Text(
                  _handler.isCompleted
                      ? AppStrings.completed
                      : AppStrings.skipped,
                  style: TextStyle(
                    fontSize: UIConstants.fontSizeCompact,
                    fontWeight: FontWeight.w600,
                    color: _statusColor(now),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      if (_handler.isCompleted && _handler.completedLocal != null)
        _completedOnRow(_handler.completedLocal!),
      if (_statusOptionsOpen)
        Padding(
          padding: const EdgeInsets.only(top: UIConstants.spacingS),
          child: _TaskStatusOptionsRow(
            isCompleted: _handler.isCompleted,
            onUndo: () {
              setState(() => _statusOptionsOpen = false);
              _handler.uncomplete();
            },
            onSwitch: () {
              setState(() => _statusOptionsOpen = false);
              _handler.switchStatus();
            },
          ),
        ),
    ],
    const SizedBox(height: UIConstants.spacingL),
    sectionHeader(AppStrings.checklist),
    ?checklistSince,
    if (_handler.hasResolvedChecklistItems)
      OccurrenceChecklist(
        items: _handler.resolvedChecklist,
        onComplete: _handler.onItemComplete,
        onSkip: _handler.onItemSkip,
        onReset: _handler.onItemReset,
        onDelete: _handler.onItemDelete,
        locked: _handler.isLocked,
        onEdit: _showEditItemDialog,
        showDeleted: true,
      ),
    Row(
      children: [
        const Icon(
          Icons.add,
          size: UIConstants.iconSizeAction,
          color: AppColors.textSecondary,
        ),
        const SizedBox(width: UIConstants.spacingS),
        Expanded(
          child: DocketTextField(
            controller: _addChecklistItemController,
            hintText: 'Add item to this occurrence...',
            onSubmitted: _addChecklistItem,
            seed: 'add_occ_checklist'.hashCode,
          ),
        ),
      ],
    ),
    const SizedBox(height: UIConstants.spacingL),
    _noteSection(),
    const SizedBox(height: UIConstants.spacingL),
  ];

  /// The lock answers before the typed text is spent.
  void _addChecklistItem(String text) {
    if (text.trim().isEmpty) {
      return;
    }
    if (_handler.isLocked) {
      EditorMessages.refuseLocked(context, occurrence);
      return;
    }
    _handler.addChecklistItemToOccurrence(text.trim());
    _addChecklistItemController.clear();
  }

  /// The lock answers before the dialog asks.
  Future<void> _showEditItemDialog(ResolvedChecklistItem item) async {
    if (_handler.isLocked) {
      EditorMessages.refuseLocked(context, occurrence);
      return;
    }
    final controller = TextEditingController(text: item.text);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit Item'),
        content: TextField(
          controller: controller,
          onTapOutside: KeyboardUtils.dismissOnTapOutside,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Item text'),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text(AppStrings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text(AppStrings.save),
          ),
        ],
      ),
    );
    if (result != null &&
        result.trim().isNotEmpty &&
        result.trim() != item.text) {
      await _handler.editOccurrenceChecklistItemText(item.id, result.trim());
    }
    controller.dispose();
  }

  /// Writes the note draft and closes the editor; a refused write keeps the
  /// draft open. Whether it was written.
  Future<bool> _saveNoteEdit() async {
    final ok = await _handler.saveNote(_noteController.text);
    if (ok && mounted) {
      _cancelNoteEdit();
    }
    return ok;
  }

  /// Leaves the note editor with the draft discarded.
  void _cancelNoteEdit() {
    _handler.syncNoteController(_noteController);
    setState(() => _editingNote = false);
  }

  Widget _noteSection() {
    final hasNote = _handler.hasDisplayableNote;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            sectionHeader(AppStrings.note),
            const Spacer(),
            SmallActionButton(
              icon: _editingNote ? Icons.close : Icons.edit,
              color: AppColors.textSecondary,
              onTap: _editingNote
                  ? _cancelNoteEdit
                  : () => setState(() => _editingNote = true),
            ),
          ],
        ),
        const SizedBox(height: UIConstants.spacingS),
        if (_editingNote)
          Column(
            children: [
              DocketTextField(
                controller: _noteController,
                hintText: 'Add a note for this occurrence...',
                seed: occurrence.identity.key.hashCode + 1,
                maxLines: 4,
              ),
              const SizedBox(height: UIConstants.spacingS),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _cancelNoteEdit,
                    child: const Text(AppStrings.cancel),
                  ),
                  const SizedBox(width: UIConstants.spacingS),
                  FilledButton(
                    onPressed: _saveNoteEdit,
                    child: const Text(AppStrings.save),
                  ),
                ],
              ),
            ],
          )
        else if (hasNote)
          Text(
            _handler.note!,
            style: const TextStyle(
              fontSize: UIConstants.fontSizeCompact,
              color: AppColors.textSecondary,
              fontStyle: FontStyle.italic,
            ),
          )
        else
          const Text(
            'No note for this occurrence.',
            style: TextStyle(
              fontSize: UIConstants.fontSizeSmall,
              color: AppColors.textSecondary,
            ),
          ),
      ],
    );
  }
}

// ── Event ─────────────────────────────────────────────────────────────

class _EventOccurrencePageState
    extends _OccurrencePageState<EventOccurrencePage, EventOccurrence> {
  final _locationController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _locationController.addListener(_onLocationChanged);
  }

  @override
  void dispose() {
    _locationController.dispose();
    super.dispose();
  }

  void _onLocationChanged() => setState(() {});

  @override
  void onRefreshed() {}

  @override
  String get entity => 'event';

  @override
  OccurrencePage formPage() => EventOccurrencePage(
    occurrence: occurrence,
    repository: repository,
    editing: true,
  );
  @override
  String get pageTitle => 'Event Occurrence';
  @override
  String get editDefinitionLabel => 'Edit the event definition';
  @override
  List<_Group> get kindGroups => const [_Group.location];

  @override
  Widget definitionEditor() => EventEditorPage(
    repository: repository,
    existingEvent: occurrence.definition,
  );

  @override
  void resetKindDraft() => _locationController.text = occurrence.location ?? '';

  @override
  OccurrenceFields draftFields() => EventFields(
    title: titleController.text.trim(),
    description: _textOrNull(descriptionController),
    labelId: labelId,
    location: _textOrNull(_locationController),
  );

  @override
  OccurrenceTiming draftDeviceTiming() =>
      draft.timing(zone: floating ? null : AppDateUtils.deviceZone);

  @override
  List<FieldChange> kindChanges() => [
    if (occurrence.location != _textOrNull(_locationController))
      ValueChange(
        QuestionField.location.heading,
        before: occurrence.location,
        after: _textOrNull(_locationController),
      ),
  ];

  Future<void> _pickEndTime(StateSetter refresh) async {
    final picked = await showCupertinoTimePicker(
      context,
      initialTime: ClockMath.minutesToTimeOfDay(draft.endMinutes),
    );
    if (picked == null) {
      return;
    }
    refresh(
      () => draft = draft.withEndMinutes(ClockMath.timeOfDayToMinutes(picked)),
    );
  }

  Future<void> _pickEndDay(StateSetter refresh) async {
    final next = await pickEndDay(context, draft, shownStart: startDay);
    if (next == null) {
      return;
    }
    refresh(() => draft = next);
  }

  @override
  String get dayLabel => draft.spans ? AppStrings.starts : AppStrings.date;

  @override
  List<Widget> timeFields(StateSetter refresh) => [
    ...timeField(
      AppStrings.starts,
      startMinutes,
      () => pickStartTime(refresh),
      labelWidth: UIConstants.clockLabelWidth,
    ),
    const SizedBox(width: UIConstants.spacingL),
    ...timeField(
      AppStrings.ends,
      draft.endMinutes,
      () => _pickEndTime(refresh),
      labelWidth: UIConstants.clockLabelWidth,
    ),
  ];

  @override
  List<Widget> kindEditors(_Group group, StateSetter refresh) =>
      switch (group) {
        // The event's rows: the end day only while the occurrence spans days
        // (the start day picked there collapses it), the length, and the way to
        // a later end day.
        _Group.when => [
          if (draft.spans) ...[
            const SizedBox(height: UIConstants.spacingS),
            DatePickerField(
              label: AppStrings.ends,
              date: draft.endDay,
              layout: DatePickerLayout.inline,
              labelWidth: UIConstants.fieldLabelWidth,
              onTap: () => _pickEndDay(refresh),
            ),
          ],
          const SizedBox(height: UIConstants.spacingS),
          LabelledValue(
            label: AppStrings.duration,
            value: EditorText.describeLength(draft),
          ),
          if (!draft.spans)
            Padding(
              padding: const EdgeInsets.only(left: UIConstants.fieldLabelWidth),
              child: InlineLink(
                text: AppStrings.endsOnAnotherDay,
                onTap: () => _pickEndDay(refresh),
              ),
            ),
        ],
        _Group.location => [
          textField(_locationController, 'Location for this occurrence...'),
          ?since(
            RuleField.location,
            holds: occurrence.location == series.location,
          ),
        ],
        _ => const [],
      };

  @override
  Widget? kindViewLine(_Group group) {
    final location = occurrence.location;
    if (group != _Group.location || location == null || location.isEmpty) {
      return null;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(
              Icons.place_outlined,
              size: UIConstants.iconSizeS,
              color: AppColors.textSecondary,
            ),
            const SizedBox(width: UIConstants.spacingXS),
            Expanded(child: bodyText(location)),
          ],
        ),
        ?since(
          RuleField.location,
          holds: occurrence.location == series.location,
        ),
      ],
    );
  }

  @override
  List<Widget> factsBlock() => [
    if (occurrence.isCancellable) ...[
      cancelButton(),
      const SizedBox(height: UIConstants.spacingL),
    ],
  ];

  @override
  List<Widget> kindActions() => [
    Center(
      child: TextButton(
        onPressed: _copyToAnotherDay,
        child: const Text(AppStrings.copyToAnotherDay),
      ),
    ),
  ];

  Future<void> _copyToAnotherDay() => EventCopy.runCopyEventFlow(
    context,
    repository,
    fields: occurrence.fields,
    timing: placement.timing,
    sourceStartDay: placement.startDay,
    reminders: shownReminders,
  );
}

class _TaskStatusOptionsRow extends StatelessWidget {
  const _TaskStatusOptionsRow({
    required this.isCompleted,
    required this.onUndo,
    required this.onSwitch,
  });

  final bool isCompleted;
  final VoidCallback onUndo;
  final VoidCallback onSwitch;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      InlineOptionButton(
        label: AppStrings.undo,
        icon: Icons.undo_rounded,
        color: AppColors.textSecondary,
        onTap: onUndo,
      ),
      const SizedBox(width: UIConstants.spacingSM),
      InlineOptionButton(
        label: isCompleted ? 'Mark as Skipped' : 'Mark as Completed',
        icon: isCompleted ? Icons.remove : Icons.check,
        color: isCompleted ? AppColors.skipped : AppColors.completed,
        onTap: onSwitch,
      ),
    ],
  );
}

/// The occurrence page's overflow menu.
enum _OccurrenceMenu { editDefinition, convertToOneOff, makeItRepeat }
