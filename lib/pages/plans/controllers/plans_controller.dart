import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/constants/app_strings.dart';
import '../../../data/models/definition_base.dart';
import '../../../data/models/event_definition.dart';
import '../../../data/models/occurrence.dart';
import '../../../data/models/series_rule.dart';
import '../../../data/models/task_definition.dart';
import '../../../data/models/task_label.dart';
import '../../../data/models/user_settings.dart';
import '../../../data/repositories/docket_repository.dart';
import '../../../data/services/occurrence_loader.dart';
import '../../../domain/occurrence/in_force.dart';
import '../../../providers/settings_provider.dart';
import '../../../shared/services/ui_clock.dart';
import '../../../shared/utils/date_utils.dart';
import 'label_filter.dart';

enum PlansViewMode { agenda, list }

/// State for the Plans page: the definition lists with search and the
/// remembered sort; the live/prior partition (a definition is live while any
/// viable occurrence, judged by where it lands, is still on or after today);
/// the Agenda's loaded days with content; the overdue candidates; and the
/// label chips, which narrow the lists by the label each item has today and
/// the Agenda and the overdue candidates by the label each occurrence shows. A
/// one-off whose occurrence is cancelled is left out of the lists while the
/// Settings switch "Show Cancelled Occurrences" is off, and listed where it
/// would be if it were not cancelled while it is on; the Archived sections
/// list every archived item.
class PlansController extends ChangeNotifier {
  PlansController({
    required DocketRepository repository,
    required UIClock clock,
    required SettingsProvider settings,
    required ValueNotifier<int> activeTabNotifier,
    required int tabIndex,
  }) : _repository = repository,
       _clock = clock,
       _settings = settings,
       _activeTabNotifier = activeTabNotifier,
       _tabIndex = tabIndex {
    _subscription = _repository.dataChangedStream.listen(_onDataChanged);
    _activeTabNotifier.addListener(_onTabChanged);
    _clock.day.addListener(_onDayChanged);
    _settings.addListener(_onSettingsChanged);
    reload();
  }

  final DocketRepository _repository;
  final UIClock _clock;
  final SettingsProvider _settings;
  final ValueNotifier<int> _activeTabNotifier;
  final int _tabIndex;
  StreamSubscription<DataChangeEvent>? _subscription;
  bool _dirty = false;
  bool _reloading = false;
  bool _reloadPending = false;
  bool get _isActive => _activeTabNotifier.value == _tabIndex;

  /// The failure of the last load, null once a load succeeds; the page shows
  /// it with a retry.
  Object? _loadError;
  Object? get loadError => _loadError;

  List<TaskDefinition> _allTasks = [];
  List<EventDefinition> _allEvents = [];
  Map<String, InForce> _inForceById = {};

  /// Each definition's occurrence nearest to today: the sort key and the
  /// liveness.
  Map<String, NearestOccurrence> _nearest = {};

  /// The date of the one-off each converted series is referenced by, by series
  /// id.
  Map<String, DateTime> _convertedTo = {};

  DateTime? convertedTo(String seriesId) => _convertedTo[seriesId];
  PlansViewMode _mode = PlansViewMode.agenda;
  String _searchQuery = '';

  /// Whether the search finds each definition by its text, by id: asked of
  /// every occurrence the Agenda reads, answered once per definition per load
  /// and per query.
  Map<String, bool> _foundByText = {};

  /// The labels whose names the search finds; none while nothing is searched.
  Set<String> _labelsFound = const {};

  /// The labels the chips are drawn for, and which chips are on. Read
  /// together on every change, so the two always agree.
  late List<TaskLabel> _labels = _repository.getAllLabels();
  LabelFilter _labelFilter = const LabelFilter();
  bool _hideCompletedInPlans = true;

  /// See [DocketRepository.overdueCandidates]; the Agenda's overdue
  /// section shows the ones overdue at the current minute.
  List<TaskOccurrence> _overdueCandidates = [];

  /// Each one-off's own occurrence, by definition id.
  Map<String, Occurrence> _oneOffOccurrences = {};

  void _onDataChanged(DataChangeEvent event) {
    if (event.type == DataChangeType.note) {
      return;
    }
    _readLabels();
    if (event.type == DataChangeType.label) {
      notifyListeners();
      return;
    }
    if (_isActive) {
      reload();
    } else {
      _dirty = true;
    }
  }

  void _onTabChanged() {
    if (_isActive) {
      _hideCompletedInPlans = true;
      if (_dirty) {
        _dirty = false;
        reload();
      } else {
        _hiddenRowsChanged();
      }
    }
  }

  /// The day changed: the values in force, the live/prior partition and the
  /// Agenda's "Today" move with it. Handled as a data change: reloaded now
  /// while the tab is shown, on return otherwise.
  void _onDayChanged() {
    if (_isActive) {
      reload();
    } else {
      _dirty = true;
    }
  }

  /// A setting was saved, whichever it was: the views are told, so the lists
  /// re-sort on their next read, and the Agenda pages on where the switch for
  /// cancelled occurrences hides every day it has loaded.
  void _onSettingsChanged() => _hiddenRowsChanged();

  /// What a switch hides may have changed: the views are told, and where
  /// none of the Agenda's loaded days is listed any more it pages on, as
  /// after a load, while a page could bring one.
  void _hiddenRowsChanged() {
    notifyListeners();
    if (_agendaRangeStart != null && !_agendaLoading && _pagesOn) {
      unawaited(_whileLoading(() async {}));
    }
  }

  // ── Agenda ──────────────────────────────────────────────────────────

  Map<DateTime, DayData> _agendaDays = {};
  DateTime? _agendaRangeStart;
  DateTime? _agendaRangeEnd;
  late DateTime _agendaCenterDate = _clock.day.value;
  bool _agendaLoading = false;

  /// The load asked for while one was in flight, run when it ends: the
  /// latest centring, else a refresh. A load reads the query, the chips and
  /// the range as it goes, so one that overlapped a change is finished and
  /// then run again under the change, never alongside.
  Future<void> Function()? _agendaFollowUp;

  PlansViewMode get mode => _mode;
  String get searchQuery => _searchQuery;
  List<TaskLabel> get labels => _labels;
  LabelFilter get labelFilter => _labelFilter;

  Iterable<String> get _labelIds => _labels.map((label) => label.id);

  /// Why a list is empty when the chips or the search are what empties it;
  /// null when neither narrows it.
  String? get narrowedEmptyMessage {
    if (_labelFilter.allOff(_labelIds)) {
      return 'No labels selected';
    }
    return _searchQuery.isNotEmpty || !_labelFilter.allOn(_labelIds)
        ? AppStrings.noMatchingItems
        : null;
  }

  /// The list's order, remembered across launches.
  PlansSort get sort => _settings.settings.plansSort;
  bool get hideCompletedInPlans => _hideCompletedInPlans;

  /// Whether the lists leave out the completed and the past: the toggle, while
  /// nothing is searched. A search shows every match.
  bool get hidesCompleted => _hideCompletedInPlans && _searchQuery.isEmpty;
  DocketRepository get repository => _repository;
  bool get agendaLoading => _agendaLoading;
  Map<DateTime, DayData> get agendaDays => _agendaDays;
  DateTime get agendaCenterDate => _agendaCenterDate;

  /// The Agenda's overdue section follows the search and the label chips as
  /// its days do: each occurrence by the label it shows.
  List<TaskOccurrence> get overdueCandidates => [
    for (final t in _overdueCandidates)
      if (_lists(t.definition, t.labelId)) t,
  ];

  /// The loaded days as the Agenda lists them: without the completed tasks
  /// the toggle hides and the cancelled occurrences the Settings switch
  /// hides, and without a day that leaves empty.
  Map<DateTime, DayData> get filteredAgendaDays {
    final result = <DateTime, DayData>{};
    for (final entry in _agendaDays.entries) {
      var dayData = entry.value;
      if (hidesCompleted) {
        dayData = _filterCompletedFromDay(dayData);
      }
      if (!_settings.showCancelledOccurrences) {
        dayData = dayData.withoutCancelled;
      }
      if (!dayData.isEmpty) {
        result[entry.key] = dayData;
      }
    }
    return result;
  }

  // ── Lists ───────────────────────────────────────────────────────────

  List<TaskDefinition> get filteredTasks =>
      _allTasks.where((t) => _listed(t, archived: false)).toList()
        ..sort(_compare);

  List<EventDefinition> get filteredEvents =>
      _allEvents.where((e) => _listed(e, archived: false)).toList()
        ..sort(_compare);

  /// Whether the List shows [d]: in its live sections, or with [archived] in
  /// the Archived ones, which list every archived item; the live sections
  /// leave out a one-off whose cancelled occurrence the switch hides. The
  /// search and the label chips narrow both, by the label [d] has today.
  bool _listed(DefinitionBase d, {required bool archived}) =>
      d.isArchived == archived &&
      (archived || !_hidesCancelled(d)) &&
      _lists(d, _inForce(d).labelId);

  /// The order under [sort]: by the item's occurrence nearest to today, then
  /// its title in force; an item with no occurrence after every item with one,
  /// by title. Latest first is Next up reversed.
  int _compare(DefinitionBase a, DefinitionBase b) {
    int byName() => _inForce(a).title.compareTo(_inForce(b).title);
    int byNearest() {
      final na = _nearestOf(a)?.start;
      final nb = _nearestOf(b)?.start;
      if (na == null || nb == null) {
        return na == nb ? byName() : (na == null ? 1 : -1);
      }
      final byStart = na.compareTo(nb);
      return byStart != 0 ? byStart : byName();
    }

    return switch (sort) {
      PlansSort.nextUp => byNearest(),
      PlansSort.latestFirst => -byNearest(),
      PlansSort.nameAsc => byName(),
      PlansSort.nameDesc => -byName(),
    };
  }

  bool _isLive(DefinitionBase d) => _nearestOf(d)?.isLive ?? false;

  /// Whether [d] is a one-off whose occurrence is cancelled while the
  /// switch hides cancelled occurrences.
  bool _hidesCancelled(DefinitionBase d) =>
      !_settings.showCancelledOccurrences &&
      (_oneOffOccurrences[d.id]?.isCancelled ?? false);

  /// [d]'s occurrence nearest to today; a one-off whose occurrence is cancelled
  /// is placed as if it were not: by that occurrence, live while it lands on or
  /// after today.
  NearestOccurrence? _nearestOf(DefinitionBase d) {
    if (_oneOffOccurrences[d.id] case final o? when o.isCancelled) {
      return (
        start: o.placement.startInstant,
        isLive: o.placement.landsOnOrAfter(today),
      );
    }
    return _nearest[d.id];
  }

  /// Upcoming events keep a viable occurrence at or after today; prior
  /// events have none left.
  ({List<EventDefinition> upcoming, List<EventDefinition> prior})
  partitionEvents() {
    final upcoming = <EventDefinition>[];
    final prior = <EventDefinition>[];
    for (final e in filteredEvents) {
      (_isLive(e) ? upcoming : prior).add(e);
    }
    return (upcoming: upcoming, prior: prior);
  }

  /// Active recurring tasks keep a viable occurrence at or after today;
  /// ended ones have none left.
  ({List<TaskDefinition> active, List<TaskDefinition> ended})
  partitionRecurringTasks() {
    final active = <TaskDefinition>[];
    final ended = <TaskDefinition>[];
    for (final t in filteredTasks) {
      if (!t.isRecurring) {
        continue;
      }
      (_isLive(t) ? active : ended).add(t);
    }
    return (active: active, ended: ended);
  }

  List<TaskDefinition> get filteredOneOffTasks => filteredTasks.where((t) {
    if (!t.isOneOff) {
      return false;
    }
    if (hidesCompleted) {
      if (getOneOffTaskOccurrence(t)?.isHandled ?? false) {
        return false;
      }
    }
    return true;
  }).toList();

  /// The one-off's occurrence the list loaded; null for a series, or for an
  /// archived one-off whose day the archive hides.
  TaskOccurrence? getOneOffTaskOccurrence(TaskDefinition task) =>
      switch (_oneOffOccurrences[task.id]) {
        final TaskOccurrence o => o,
        _ => null,
      };

  /// The one-off's occurrence the list loaded; null for a series, or for an
  /// archived one-off whose day the archive hides.
  EventOccurrence? getOneOffEventOccurrence(EventDefinition event) =>
      switch (_oneOffOccurrences[event.id]) {
        final EventOccurrence o => o,
        _ => null,
      };

  List<TaskDefinition> get archivedTasks =>
      _allTasks.where((t) => _listed(t, archived: true)).toList();

  List<EventDefinition> get archivedEvents =>
      _allEvents.where((e) => _listed(e, archived: true)).toList();

  /// [d]'s values in force today, which the lists filter and sort on; computed
  /// once per definition per load.
  InForce _inForce(DefinitionBase d) =>
      _inForceById[d.id] ??= InForce.on(d, today);

  /// The current day, from the clock; the Plans cards show their
  /// definitions as they stand on it.
  DateTime get today => _clock.day.value;

  // ── Mutators ────────────────────────────────────────────────────────

  set mode(PlansViewMode value) {
    _mode = value;
    if (value == PlansViewMode.agenda && _agendaDays.isEmpty) {
      loadAgendaCenteredOn(_clock.day.value);
    }
    notifyListeners();
  }

  set searchQuery(String value) {
    if (value == _searchQuery) {
      return;
    }
    _searchQuery = value;
    _foundByText = {};
    _labelsFound = _labelsHoldingQuery();
    // The Agenda's days are the query's: paged again from its centre, once it
    // has been loaded at all.
    if (_agendaRangeStart != null) {
      loadAgendaCenteredOn(_agendaCenterDate);
    }
    notifyListeners();
  }

  void toggleLabel(String labelId) =>
      _setLabelFilter(_labelFilter.toggling(labelId));

  void toggleNoLabel() => _setLabelFilter(_labelFilter.togglingNoLabel());

  /// "All": every chip on; or, when every chip is on, every chip off.
  void toggleAllLabels() =>
      _setLabelFilter(_labelFilter.togglingAll(_labelIds));

  /// Puts the chips as [filter] has them. The Agenda's days are the chips':
  /// paged again from its centre, once it has been loaded at all.
  void _setLabelFilter(LabelFilter filter) {
    _labelFilter = filter;
    if (_agendaRangeStart != null) {
      loadAgendaCenteredOn(_agendaCenterDate);
    }
    notifyListeners();
  }

  /// The labels as they stand, and what follows them: the chips' state among
  /// them (a deleted label's chip goes with what was remembered of it), the
  /// search suggestions, and the labels the search finds by name. The Agenda's
  /// days are the search's: paged again from its centre when the labels found
  /// change, once it has been loaded at all.
  void _readLabels() {
    _labels = _repository.getAllLabels();
    _labelFilter = _labelFilter.among(_labelIds);
    _gatherSuggestions();
    final found = _labelsHoldingQuery();
    if (setEquals(found, _labelsFound)) {
      return;
    }
    _labelsFound = found;
    if (_agendaRangeStart != null) {
      loadAgendaCenteredOn(_agendaCenterDate);
    }
  }

  /// Written through the settings; the lists re-sort when they deliver it.
  set sort(PlansSort value) {
    unawaited(_settings.updateSettings((s) => s.copyWith(plansSort: value)));
  }

  void toggleHideCompleted() {
    _hideCompletedInPlans = !_hideCompletedInPlans;
    _hiddenRowsChanged();
  }

  // ── Agenda paging ──────────────────────────────────────

  /// How many days with content one page adds in either direction. A
  /// paging grain for this scrolling surface only; nothing semantic
  /// depends on it.
  static const _agendaPageDays = 14;

  /// Whether the last page in a direction found nothing more: the Agenda
  /// ends where content ends, not at a distance.
  bool _agendaExhaustedEarlier = false;
  bool _agendaExhaustedLater = false;

  /// Centres the Agenda on [date]: one page of days with content from
  /// [date] on, and one page before it. Asked for while a load is in
  /// flight, it runs once that load ends, in place of any follow-up asked
  /// for before it.
  Future<void> loadAgendaCenteredOn(DateTime date) async {
    if (_agendaLoading) {
      _agendaFollowUp = () => loadAgendaCenteredOn(date);
      return;
    }
    final normalized = AppDateUtils.normalizeDate(date);
    _agendaCenterDate = normalized;
    _agendaDays = {};
    _agendaRangeStart = normalized;
    _agendaRangeEnd = AppDateUtils.addDays(normalized, -1);
    _agendaExhaustedEarlier = false;
    _agendaExhaustedLater = false;
    await _whileLoading(() async {
      await _pageLater();
      await _pageEarlier();
    });
  }

  /// Adds the next page of days with content before the loaded range.
  Future<void> loadEarlierAgendaDays() async {
    if (_agendaLoading ||
        _agendaExhaustedEarlier ||
        _agendaRangeStart == null) {
      return;
    }
    await _whileLoading(_pageEarlier);
  }

  /// Adds the next page of days with content after the loaded range.
  Future<void> loadLaterAgendaDays() async {
    if (_agendaLoading || _agendaExhaustedLater || _agendaRangeEnd == null) {
      return;
    }
    await _whileLoading(_pageLater);
  }

  /// Runs [load] with the loading flag raised from before its first await
  /// to after its last, so no second page starts in between, and pages on
  /// while a page could bring a listed day. A failed read is recorded as
  /// [loadError]. The follow-up asked for meanwhile runs after it.
  Future<void> _whileLoading(Future<void> Function() load) async {
    _agendaLoading = true;
    notifyListeners();
    try {
      await load();
      await _pageUntilListed();
    } on Exception catch (e) {
      _loadError = e;
    } finally {
      _agendaLoading = false;
      notifyListeners();
    }
    final next = _agendaFollowUp;
    if (next != null) {
      _agendaFollowUp = null;
      await next();
    }
  }

  /// Whether a page could bring a day the Agenda lists: the loaded days hold
  /// none (none at all, or every one a day a switch hides) and a direction is
  /// left to page in.
  bool get _pagesOn =>
      filteredAgendaDays.isEmpty &&
      !(_agendaExhaustedLater && _agendaExhaustedEarlier);

  /// Pages on while a page could bring a listed day, later first, so the
  /// Agenda ends where listed content ends, not at the window it happened to
  /// load.
  Future<void> _pageUntilListed() async {
    while (_pagesOn) {
      await (_agendaExhaustedLater ? _pageEarlier() : _pageLater());
    }
  }

  Future<void> _pageEarlier() async {
    final days = await _repository.previousAgendaDaysBefore(
      _agendaRangeStart!,
      _agendaPageDays,
      lists: _lists,
    );
    if (days.length < _agendaPageDays) {
      _agendaExhaustedEarlier = true;
    }
    if (days.isEmpty) {
      return;
    }
    await _addAgendaRange(
      days.last,
      AppDateUtils.addDays(_agendaRangeStart!, -1),
    );
  }

  Future<void> _pageLater() async {
    final days = await _repository.nextAgendaDaysAfter(
      _agendaRangeEnd!,
      _agendaPageDays,
      lists: _lists,
    );
    if (days.length < _agendaPageDays) {
      _agendaExhaustedLater = true;
    }
    if (days.isEmpty) {
      return;
    }
    await _addAgendaRange(AppDateUtils.addDays(_agendaRangeEnd!, 1), days.last);
  }

  /// Loads every day with content in `[start, end]` into the Agenda and
  /// widens the loaded range to cover it.
  Future<void> _addAgendaRange(DateTime start, DateTime end) async {
    final days = await _repository.loadAgendaRange(start, end, lists: _lists);
    _agendaDays = {..._agendaDays, ...days};
    if (_agendaRangeStart == null || start.isBefore(_agendaRangeStart!)) {
      _agendaRangeStart = start;
    }
    if (_agendaRangeEnd == null || end.isAfter(_agendaRangeEnd!)) {
      _agendaRangeEnd = end;
    }
  }

  /// After a data change: the loaded range reloaded, or, when nothing was
  /// loaded yet (the Agenda was centred before any content existed), the
  /// centre paged again, so the first content to appear is shown without
  /// a scroll.
  Future<void> _refreshAgendaData() async {
    if (_agendaRangeStart == null || _agendaRangeEnd == null) {
      return loadAgendaCenteredOn(_clock.day.value);
    }
    if (_agendaLoading) {
      _agendaFollowUp ??= _refreshAgendaData;
      return;
    }
    _agendaExhaustedEarlier = false;
    _agendaExhaustedLater = false;
    if (_agendaRangeEnd!.isBefore(_agendaRangeStart!)) {
      await _whileLoading(() async {
        await _pageLater();
        await _pageEarlier();
      });
      return;
    }
    await _whileLoading(() async {
      _agendaDays = await _repository.loadAgendaRange(
        _agendaRangeStart!,
        _agendaRangeEnd!,
        lists: _lists,
      );
    });
  }

  // ── Loading ─────────────────────────────────────────────────────────

  Future<void> _loadCoreData() async {
    _allTasks = await _repository.getAllTaskDefinitions();
    _allEvents = await _repository.getAllEvents();
    _gatherSuggestions();
    // After the replacement: a read during the loads above memoised the
    // definitions it saw, under ids the new ones share.
    _inForceById = {};
    _foundByText = {};
    _overdueCandidates = await _repository.overdueCandidates(
      _clock.minute.value,
    );
    _oneOffOccurrences = await _repository.getOneOffOccurrences([
      ..._allTasks,
      ..._allEvents,
    ]);
    _nearest = await _repository.nearestOccurrences();
    _convertedTo = {
      for (final d in [..._allTasks, ..._allEvents])
        if (d.oneOff case final o? when o.convertedFromId != null)
          o.convertedFromId!: o.date,
    };
  }

  /// Loads everything from the repository, the Agenda centred on today the
  /// first time and refreshed after. One load runs at a time; one asked for
  /// during it runs after it. A failure is recorded as [loadError], cleared
  /// by the next load that succeeds; an `Error` is a programming error and
  /// propagates. Listeners are told either way.
  Future<void> reload() async {
    if (_reloading) {
      _reloadPending = true;
      return;
    }
    _reloading = true;
    try {
      await _loadCoreData();
      _loadError = null;
      await _refreshAgendaData();
    } on Exception catch (e) {
      _loadError = e;
    } finally {
      _reloading = false;
    }
    notifyListeners();
    if (_reloadPending) {
      _reloadPending = false;
      return reload();
    }
  }

  static DayData _filterCompletedFromDay(DayData day) =>
      day.copyWith(tasks: day.tasks.where((t) => t.isPending).toList());

  /// Every title a definition has had: its base title and each title a
  /// forward rule window carries (the one in force among them), so a
  /// renamed series is still found by its earlier name.
  static Iterable<String> titlesOf(DefinitionBase d) sync* {
    yield d.fields.title;
    for (final r in d.recurring?.rules ?? const <SeriesRule>[]) {
      if (r.field == RuleField.title) {
        yield r.value as String;
      }
    }
  }

  /// Suggestions for the search field: every current and historical title,
  /// and every label's name. One set until the titles or the labels change.
  Set<String> get searchSuggestions => _searchSuggestions;
  Set<String> _searchSuggestions = const {};

  void _gatherSuggestions() {
    final gathered = {
      for (final d in [..._allTasks, ..._allEvents]) ...titlesOf(d),
      for (final label in _labels) label.name,
    };
    if (!setEquals(gathered, _searchSuggestions)) {
      _searchSuggestions = gathered;
    }
  }

  // ── What is listed ──────────────────────────────────────────────────

  /// Whether a row of [d] that shows [labelId], or no label when null, is
  /// listed: the chip for the label is on, and a search finds the row. A
  /// title [d] has had or its description finds every row of [d]; a label's
  /// name finds the rows that show the label.
  bool _lists(DefinitionBase d, String? labelId) =>
      _labelFilter.passes(labelId) &&
      (_searchQuery.isEmpty ||
          _isFoundByText(d) ||
          _labelsFound.contains(labelId));

  /// Whether the search finds [d] by a title it has had or by its description
  /// in force.
  bool _isFoundByText(DefinitionBase d) => _foundByText[d.id] ??=
      titlesOf(d).any(_holdsQuery) ||
      switch (_inForce(d).description) {
        final description? => _holdsQuery(description),
        null => false,
      };

  /// The labels whose names the search finds.
  Set<String> _labelsHoldingQuery() => _searchQuery.isEmpty
      ? const {}
      : {
          for (final label in _labels)
            if (_holdsQuery(label.name)) label.id,
        };

  /// Whether [text] holds the search's words anywhere, whatever the case.
  bool _holdsQuery(String text) =>
      text.toLowerCase().contains(_searchQuery.toLowerCase());

  @override
  void dispose() {
    _subscription?.cancel();
    _activeTabNotifier.removeListener(_onTabChanged);
    _clock.day.removeListener(_onDayChanged);
    _settings.removeListener(_onSettingsChanged);
    super.dispose();
  }
}
