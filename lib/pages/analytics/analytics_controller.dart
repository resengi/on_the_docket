import 'dart:async';

import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/repositories/docket_repository.dart';
import '../../data/repositories/settings_repository.dart';
import '../../shared/services/ui_clock.dart';
import 'analytics_date_range.dart';
import 'docket_source_catalog.dart';
import 'services/docket_source_provider.dart';

/// Manages the analytics page state.
///
/// A store, not a refresh engine. Owns:
///
/// - the page-level date range and its persistence to user settings
/// - the list of saved analytics widgets, loaded from the repository
/// - widget CRUD: [addWidget], [updateWidget] (edit mode), [removeWidget],
///   [restoreWidget] (undo), [reorderWidgets]
/// - translating the data-change stream into typed `sourceData`
///   [AnalyticsChange]s (via [_onDataChanged]); cards apply their own
///   source-scoped reload policy. While the tab is inactive, changes are
///   coalesced into a single dirty flag and replayed on return.
///
/// The controller exposes a [DocketSourceProvider] reference via the
/// [adapter] getter — used by the builder UI to enumerate sources and
/// look up field metadata. Direct query execution goes through the
/// package `WidgetQueryRunner`, not the adapter.
class AnalyticsController extends ChangeNotifier {
  AnalyticsController({
    required DocketRepository repository,
    required SettingsRepository settingsRepository,
    required DocketSourceProvider adapter,
    required UIClock clock,
    required ValueNotifier<int> activeTabNotifier,
    required int tabIndex,
  }) : _repository = repository,
       _settingsRepository = settingsRepository,
       _adapter = adapter,
       _clock = clock,
       _activeTabNotifier = activeTabNotifier,
       _tabIndex = tabIndex {
    final settings = _settingsRepository.currentSettings;
    _dateRange = AnalyticsDateRange.fromSettings(
      presetName: settings.analyticsRangePreset,
      start: settings.analyticsRangeStart,
      end: settings.analyticsRangeEnd,
    );

    _subscription = _repository.dataChangedStream.listen(_onDataChanged);
    _activeTabNotifier.addListener(_onTabChanged);
    _clock.day.addListener(_onDayChanged);
    // Safe to fire-and-forget: _initialize() absorbs all errors into
    // _initError state; see its internal try/catch.
    _initialize();
  }

  final DocketRepository _repository;
  final SettingsRepository _settingsRepository;
  final DocketSourceProvider _adapter;
  final UIClock _clock;
  final ValueNotifier<int> _activeTabNotifier;
  final int _tabIndex;
  StreamSubscription<DataChangeEvent>? _subscription;

  bool _dirty = false;
  bool get _isActive => _activeTabNotifier.value == _tabIndex;

  /// Most recent typed change. Listeners (the dashboard widget cards,
  /// the source snapshot cache) read this on every notify and
  /// decide whether to act. Carried as a `ValueNotifier` rather than a
  /// stream — see `AnalyticsChange` in `package:analytics_toolkit` for
  /// rationale.
  final ValueNotifier<AnalyticsChange?> lastChange = ValueNotifier(null);

  /// Sets [lastChange] then invokes `notifyListeners()`. Every notification
  /// goes through here but the load's, in [_initialize] and
  /// [retryInitialize], which carries no change.
  void _emit(AnalyticsChange change) {
    lastChange.value = change;
    notifyListeners();
  }

  // ── Date Range ──────────────────────────────────────────────────────────

  late AnalyticsDateRange _dateRange;
  AnalyticsDateRange get dateRange => _dateRange;

  /// The resolved page-level start/end dates.
  (DateTime start, DateTime end) get resolvedDateRange => _dateRange.resolve();

  /// Sets the page range to [preset]; false when the range was not saved.
  Future<bool> setPreset(DateRangePreset preset) {
    _dateRange = _dateRange.copyWith(preset: preset, clearCustom: true);
    return _rangeChanged();
  }

  /// Sets the page range to [start]..[end]; false when it was not saved.
  Future<bool> setCustomRange(DateTime start, DateTime end) {
    _dateRange = AnalyticsDateRange(
      preset: null,
      customStart: start,
      customEnd: end,
    );
    return _rangeChanged();
  }

  /// Saves the range and tells the cards; a refused save leaves the range in
  /// force for the session and is reported as false.
  Future<bool> _rangeChanged() {
    final current = _settingsRepository.currentSettings;
    final saved = _settingsRepository.saveSettings(
      current.copyWith(
        analyticsRangePreset: _dateRange.presetName,
        analyticsRangeStart: _dateRange.customStart,
        analyticsRangeEnd: _dateRange.customEnd,
        clearAnalyticsRangeStart: _dateRange.customStart == null,
        clearAnalyticsRangeEnd: _dateRange.customEnd == null,
      ),
    );
    _emit(AnalyticsChange(kind: AnalyticsChangeKind.dateRange));
    return saved;
  }

  // ── Earliest Data Date ──────────────────────────────────────────────────

  DateTime? _earliestDataDate;
  DateTime? get earliestDataDate => _earliestDataDate;

  // ── Widget Specs ────────────────────────────────────────────────────────

  List<AnalyticsWidgetSpec> _widgets = [];
  List<AnalyticsWidgetSpec> get widgets => List.unmodifiable(_widgets);

  bool _loading = true;
  bool get loading => _loading;

  /// Holds the error from the last [_initialize] attempt, or null if
  /// the initial load succeeded. When non-null, the page renders a
  /// typed failure state with a retry affordance bound to
  /// [retryInitialize].
  Object? _initError;
  Object? get initError => _initError;

  /// Source provider reference. Used by the builder UI to enumerate
  /// sources and look up field metadata. Direct query execution goes
  /// through `WidgetQueryRunner` instead; nothing fetches records through
  /// `adapter` outside of the runner.
  DocketSourceProvider get adapter => _adapter;

  Future<void> _initialize() async {
    try {
      await loadWidgets();
      _initError = null;
    } catch (e) {
      _initError = e;
    }
    _loading = false;
    // Bootstrap signal: only the page's loading-flip listener cares. Not
    // through `_emit`: the cache is empty, there is no change to describe,
    // and `lastChange` stays null until a real change.
    notifyListeners();
  }

  /// Retries a failed initialization. Safe to call when [initError] is
  /// null (no-op). Bound to the page's failed-state retry button.
  Future<void> retryInitialize() async {
    if (_initError == null) return;
    if (_loading) return;
    _loading = true;
    _initError = null;
    notifyListeners();
    await _initialize();
  }

  Future<void> loadWidgets() async {
    _widgets = await _repository.getAnalyticsWidgets();
    _earliestDataDate = await _adapter.getEarliestDataDate();
  }

  /// Persists a new widget. The caller (the builder UI) is responsible
  /// for constructing the full spec — including id, sortOrder, and
  /// timestamps — before calling this method.
  Future<void> addWidget(AnalyticsWidgetSpec spec) async {
    await _repository.saveAnalyticsWidget(spec);
    _widgets = [..._widgets, spec];
    _emit(
      AnalyticsChange(kind: AnalyticsChangeKind.widgetSet, widgetId: spec.id),
    );
  }

  /// Replaces an existing widget by id. The caller (the builder UI in
  /// edit mode) is expected to construct a spec with the same id and
  /// createdAt as the original — see `WidgetBuilderState.toSpec`. Falls
  /// back to a no-op if no widget with the matching id is found.
  Future<void> updateWidget(AnalyticsWidgetSpec spec) async {
    final index = _widgets.indexWhere((w) => w.id == spec.id);
    if (index == -1) return;
    await _repository.saveAnalyticsWidget(spec);
    final list = [..._widgets];
    list[index] = spec;
    _widgets = list;
    _emit(
      AnalyticsChange(kind: AnalyticsChangeKind.widgetSet, widgetId: spec.id),
    );
  }

  /// Removes a widget and renumbers the rest in the same transaction, so the
  /// list's length is the next free sort order.
  Future<void> removeWidget(String id) async {
    await _repository.deleteAnalyticsWidget(id, [
      for (final w in _widgets)
        if (w.id != id) w.id,
    ]);
    _widgets = _numbered(_widgets.where((w) => w.id != id).toList());
    _emit(AnalyticsChange(kind: AnalyticsChangeKind.widgetSet, widgetId: id));
  }

  /// Re-inserts a removed widget at the given index (undo), in one
  /// transaction with the renumbering.
  Future<void> restoreWidget(AnalyticsWidgetSpec spec, int index) async {
    final list = [..._widgets];
    final clampedIndex = index.clamp(0, list.length);
    list.insert(clampedIndex, spec);
    await _repository.saveAnalyticsWidgetAt(spec, [for (final w in list) w.id]);
    _widgets = _numbered(list);
    _emit(
      AnalyticsChange(kind: AnalyticsChangeKind.restore, widgetId: spec.id),
    );
  }

  Future<void> reorderWidgets(int oldIndex, int newIndex) async {
    // `onReorderItem` gives newIndex in the list without the moved item.
    final list = [..._widgets];
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);

    await _repository.reorderAnalyticsWidgets([for (final w in list) w.id]);
    _widgets = _numbered(list);
    _emit(AnalyticsChange(kind: AnalyticsChangeKind.widgetOrder));
  }

  /// [list] with each widget's sort order set to its position.
  static List<AnalyticsWidgetSpec> _numbered(List<AnalyticsWidgetSpec> list) =>
      [for (int i = 0; i < list.length; i++) list[i].copyWith(sortOrder: i)];

  // ── Data-Change Translation / Tab Activation ────────────────────────────

  /// Translates a Docket [DataChangeEvent] into a typed `sourceData`
  /// [AnalyticsChange] for the source ids it touches, so cards can apply
  /// their own (source-scoped) reload policy. `null` means "unknown / all
  /// sources" — invalidate conservatively. The filter is
  /// inclusion-by-default: a spurious refresh costs milliseconds, a stale
  /// dashboard misleads.
  ///
  /// Mapping rules:
  /// - `task` / `taskOccurrence` → the `tasks` and `completions` sources.
  /// - `event` / `eventOccurrence` → `events` source only.
  /// - `label` → every source: `labelId` is a filter field on each, and a
  ///   label's rename or recolour changes what its filters show.
  /// - `bulk` → null (broadest).
  /// - `note` → dropped (no analytics field depends on notes).
  /// - `trash` → no source (an empty set: no live row changed).
  ///
  /// While the analytics tab is inactive we don't emit (offscreen cards
  /// would refetch needlessly); we just mark the page dirty and, on
  /// return, emit one broad `sourceData` change to refresh everything.
  void _onDataChanged(DataChangeEvent event) {
    final Set<String>? sourceIds;
    switch (event.type) {
      case DataChangeType.note:
        return;
      case DataChangeType.task:
      case DataChangeType.taskOccurrence:
        sourceIds = {
          DocketSourceCatalog.tasksSourceId,
          DocketSourceCatalog.completionsSourceId,
        };
      case DataChangeType.event:
      case DataChangeType.eventOccurrence:
        sourceIds = {DocketSourceCatalog.eventsSourceId};
      case DataChangeType.label:
        sourceIds = {
          DocketSourceCatalog.tasksSourceId,
          DocketSourceCatalog.completionsSourceId,
          DocketSourceCatalog.eventsSourceId,
        };
      case DataChangeType.bulk:
        sourceIds = null;
      case DataChangeType.trash:
        sourceIds = const {};
    }
    if (_isActive) {
      _sourceDataChanged(sourceIds: sourceIds);
    } else {
      _dirty = true;
    }
  }

  void _onTabChanged() {
    if (_isActive && _dirty) {
      _dirty = false;
      // Broad refresh: while offscreen we didn't track which sources
      // changed, so refresh all. (`sourceIds: null` = all sources.)
      _sourceDataChanged();
    }
  }

  /// The day changed: a preset range ("last 7 days") and "today" move with it.
  /// One broad refresh while the tab is shown, as a return after a write; the
  /// page is marked dirty otherwise.
  void _onDayChanged() {
    if (_isActive) {
      _sourceDataChanged();
    } else {
      _dirty = true;
    }
  }

  /// The source data changed, in [sourceIds] or everywhere: the all-time bound
  /// is re-read first, so the cards that then reload see the data's current
  /// extent.
  Future<void> _sourceDataChanged({Set<String>? sourceIds}) async {
    final earliest = await _adapter.getEarliestDataDate();
    if (_disposed) {
      return;
    }
    _earliestDataDate = earliest;
    _emit(
      AnalyticsChange(
        kind: AnalyticsChangeKind.sourceData,
        sourceIds: sourceIds,
      ),
    );
  }

  // ── Disposal ────────────────────────────────────────────────────────────

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    _activeTabNotifier.removeListener(_onTabChanged);
    _clock.day.removeListener(_onDayChanged);
    lastChange.dispose();
    super.dispose();
  }
}
