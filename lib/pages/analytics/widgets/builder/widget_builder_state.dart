import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../shared/utils/date_utils.dart';
import '../../docket_source_catalog.dart';
import '../../services/widget_intent.dart';

/// Mutable in-progress state for the analytics widget builder.
///
/// The builder UI walks the user through 8 steps,
/// accumulating choices into this object. When the user hits "save"
/// at step 8, the builder calls [toSpec] to materialize an
/// `AnalyticsWidgetSpec` ready to persist.
///
/// The state is **mutable** — it's a builder, not an immutable record.
/// Each step's UI calls setters and the parent widget's `setState`
/// triggers a rebuild that re-evaluates the next-step gating.
///
/// Validation: [validate] returns the first `AnalyticsError` that would
/// prevent saving, or null when the payload is consistent; the builder's last
/// step gates Save on it.
class WidgetBuilderState {
  WidgetBuilderState();

  /// Edit mode: the spec being edited, or null for fresh widgets.
  ///
  /// When set:
  /// - [loadFromSpec] sets it and populates every in-memory field from
  ///   the spec's persisted JSON via `WidgetPayloadCodec`; the dashboard
  ///   card's edit tap calls it before the builder opens.
  /// - [toSpec] preserves the original `id`, `createdAt`, and
  ///   `sortOrder` from this reference, and bumps `updatedAt`.
  /// - The builder UI's `_save` calls `controller.updateWidget` (rather
  ///   than `addWidget`) when this field is non-null.
  /// - The builder UI's `initState` jumps directly to step 7 (preview)
  ///   when [isComplete] is true, so the user can verify-and-save without
  ///   re-walking the 8-step flow on every edit.
  ///
  /// When null, [toSpec] creates a fresh widget with a new id.
  AnalyticsWidgetSpec? editing;

  /// Step 1: source.
  String? sourceId;

  /// Step 2: measure. Filled out as the user picks Count, Field, or
  /// Streak and (for Field) the field reference and aggregation.
  ///
  /// Private so that every user choice flows through [setMeasure],
  /// which owns the measure-dependent construction rules. The only
  /// raw writes are [resetBelow] (clearing) and [loadFromSpec], where
  /// the persisted spec — not the rules — is the authority.
  Measure? _measure;

  /// The currently selected measure, if any.
  Measure? get measure => _measure;

  /// Records the user's measure choice and applies the
  /// measure-dependent construction rules in one place:
  ///
  /// - Downstream steps reset via [resetBelow] (2): changing the
  ///   measure invalidates filters, grouping, display, and date range.
  /// - Streak additionally seeds `DocketSourceCatalog.liveStreakFilters`, so
  ///   builder-made streak widgets pin live series by default, as
  ///   quick-create's and the overview's streaks do. The seed is ordinary
  ///   filter state: it renders in the
  ///   filters step, and removing it there is a deliberate,
  ///   user-visible act. Because the reset always clears [filters]
  ///   first, re-selecting streak can never seed a duplicate.
  void setMeasure(Measure m) {
    _measure = m;
    resetBelow(2);
    if (m is StreakMeasure) {
      filters.addAll(DocketSourceCatalog.liveStreakFilters);
    }
  }

  /// Step 3: filters. AND-combined.
  final List<Filter> filters = [];

  /// Step 4: groupBy. Optional — leaving null produces a scalar result.
  GroupBy? groupBy;

  /// Optional secondary breakdown. Only valid when [groupBy] is also set.
  GroupBy? secondaryGroupBy;

  /// Step 5: display type as a raw string. The builder gates this
  /// list using `inferResultShape`.
  String? displayType;

  /// Step 6: date range mode. Null until the user makes a choice; a
  /// streak's is `NoDateRange` (the validator rejects every other mode on
  /// streak queries), and the builder skips step 6 — see [isStreak].
  DateRangeMode? get dateRangeMode =>
      isStreak ? const NoDateRange() : _dateRangeMode;
  set dateRangeMode(DateRangeMode? mode) => _dateRangeMode = mode;
  DateRangeMode? _dateRangeMode;

  /// Title — the user enters this in the save step.
  String title = '';

  // ── Builder logic ─────────────────────────────────────────────────────

  /// Returns true if the current state has enough decisions to
  /// produce a valid spec.
  bool get isComplete {
    return sourceId != null &&
        measure != null &&
        displayType != null &&
        dateRangeMode != null &&
        title.trim().isNotEmpty;
  }

  /// Returns true when the spec has enough to render a preview, even
  /// if the user hasn't entered a title yet. The advanced builder
  /// shows the preview at step 7 (before the save step at 8 where the
  /// user names the widget), so gating preview on a non-empty title
  /// would block the preview at the very step it's meant to populate.
  /// All other fields needed by `runner.runSingle` must still be set.
  bool get canPreview {
    return sourceId != null &&
        measure != null &&
        displayType != null &&
        dateRangeMode != null;
  }

  /// Convenience for the streak path: when measure is StreakMeasure,
  /// the date range is forced to NoDateRange and the group-by is
  /// forced to null. This getter centralizes the rule so step UIs
  /// can test it without duplication.
  bool get isStreak => measure is StreakMeasure;

  /// Resets state below [step] when the user steps back and changes
  /// something. Prevents stale invalid choices from haunting later
  /// steps. Step indices match the 8-step flow:
  ///
  ///   1: source         → reset measure, filters, groupBy,
  ///                       secondaryGroupBy, display, dateRange
  ///   2: measure        → reset filters, groupBy, secondaryGroupBy,
  ///                       display, dateRange
  ///   3: filters        → reset secondaryGroupBy, display (group-by
  ///                       is independent)
  ///   4: groupBy        → reset secondaryGroupBy, display
  ///
  /// Steps 5 (display), 6 (date range), 7 (preview), 8 (save) don't
  /// invalidate downstream choices.
  void resetBelow(int step) {
    if (step <= 1) {
      _measure = null;
      filters.clear();
      groupBy = null;
      secondaryGroupBy = null;
      displayType = null;
      dateRangeMode = null;
    } else if (step <= 2) {
      filters.clear();
      groupBy = null;
      secondaryGroupBy = null;
      displayType = null;
      dateRangeMode = null;
    } else if (step <= 4) {
      secondaryGroupBy = null;
      displayType = null;
    }
  }

  /// Builds the underlying `AnalyticsQuerySpec` from the current state.
  /// Throws `StateError` while the source or the measure is unset.
  AnalyticsQuerySpec buildQuerySpec() {
    if (sourceId == null || measure == null) {
      throw StateError(
        'WidgetBuilderState.buildQuerySpec called before source/measure set',
      );
    }
    return AnalyticsQuerySpec(
      source: sourceId!,
      measures: [measure!],
      filters: List.unmodifiable(filters),
      groupBys: [?groupBy, ?secondaryGroupBy],
    );
  }

  /// [buildQuerySpec] as a `SingleQuerySpec`: the payload [validate]
  /// checks, the shape `CompiledIntent.toSpec` stores.
  QueryPayload buildPayload() {
    return SingleQuerySpec(query: buildQuerySpec());
  }

  /// Validates the current state by running it through
  /// `QueryValidator.validateWidgetPayload`. Returns the first
  /// `AnalyticsError` encountered, or null when the state is valid or
  /// not [isComplete].
  AnalyticsError? validate({required List<SourceDef> sources}) {
    if (!isComplete) return null;
    final result = QueryValidator.validateWidgetPayload(
      payload: buildPayload(),
      dateRangeMode: dateRangeMode!,
      sources: sources,
    );
    return result.errOrNull;
  }

  /// Materializes a final `AnalyticsWidgetSpec` ready to persist.
  /// Throws if the state is incomplete; gate with [isComplete].
  AnalyticsWidgetSpec toSpec({required int sortOrder, required DateTime now}) {
    if (!isComplete) {
      throw StateError('WidgetBuilderState.toSpec called before complete');
    }
    return _materialize(
      id: editing?.id ?? const Uuid().v4(),
      titleOverride: null,
      sortOrder: sortOrder,
      now: now,
    );
  }

  /// Materializes a transient `AnalyticsWidgetSpec` for the builder's
  /// preview step. Unlike [toSpec], this does NOT require a non-empty
  /// title — the title is collected on step 8 (Save), but the preview
  /// renders at step 7, before the user has typed one. Falls back to
  /// `"Preview"` when [title] is empty.
  ///
  /// Throws if [canPreview] is false; gate accordingly.
  AnalyticsWidgetSpec toPreviewSpec() {
    if (!canPreview) {
      throw StateError(
        'WidgetBuilderState.toPreviewSpec called before canPreview',
      );
    }
    final now = AppDateUtils.now();
    return _materialize(
      id: 'preview',
      titleOverride: title.trim().isEmpty ? AppStrings.preview : null,
      sortOrder: 0,
      now: now,
    );
  }

  AnalyticsWidgetSpec _materialize({
    required String id,
    required String? titleOverride,
    required int sortOrder,
    required DateTime now,
  }) {
    final spec =
        CompiledIntent(
          querySpec: buildQuerySpec(),
          displayType: displayType!,
          dateRangeMode: dateRangeMode!,
          title: title.trim(),
        ).toSpec(
          id: id,
          title: titleOverride ?? title.trim(),
          sortOrder: sortOrder,
          now: now,
        );
    final original = editing;
    if (original != null && titleOverride == null) {
      // Edit path — preserve id, createdAt, sortOrder.
      return spec.copyWith(
        id: original.id,
        sortOrder: original.sortOrder,
        createdAt: original.createdAt,
      );
    }
    return spec;
  }

  /// Populates the in-memory builder fields from a persisted spec.
  ///
  /// The dashboard card's edit tap calls it before the builder opens. Decodes
  /// the three persisted JSON blobs (`queryJson`, `displayJson`,
  /// `dateRangeModeJson`) via `WidgetPayloadCodec` and writes the
  /// extracted values into the corresponding fields; a malformed one throws
  /// the codec's `FormatException`.
  ///
  /// A paired payload leaves the source/measure/filters/groupBy fields at
  /// their defaults; the builder UI's `_canAdvance` gating then keeps the
  /// user from saving until they pick a source.
  void loadFromSpec(AnalyticsWidgetSpec spec) {
    editing = spec;
    title = spec.title;

    final payload = WidgetPayloadCodec.decodeQueryPayload(spec.queryJson);
    if (payload is SingleQuerySpec) {
      final q = payload.query;
      sourceId = q.source;
      // The builder constructs single-measure queries only, so a
      // persisted SingleQuerySpec always carries exactly one measure.
      // Raw write, deliberately not [setMeasure]: restoration must
      // reproduce the saved spec verbatim — no downstream reset, no
      // seeded filter (the spec's own filter list follows below).
      _measure = q.measures.isNotEmpty ? q.measures.first : null;
      filters
        ..clear()
        ..addAll(q.filters);
      // The builder models grouping as "primary + optional secondary
      // breakdown", which maps to a 0-2 element groupBys list by
      // position.
      groupBy = q.groupBys.isNotEmpty ? q.groupBys[0] : null;
      secondaryGroupBy = q.groupBys.length > 1 ? q.groupBys[1] : null;
    }
    // Paired: leave fields at defaults. The builder is single-only.

    displayType = WidgetPayloadCodec.decodeDisplaySpec(
      spec.displayJson,
    ).displayType;
    dateRangeMode = WidgetPayloadCodec.decodeDateRangeMode(
      spec.dateRangeModeJson,
    );
  }
}
