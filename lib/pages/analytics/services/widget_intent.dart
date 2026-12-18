import 'package:analytics_toolkit/analytics_toolkit.dart';

import '../../../core/constants/app_strings.dart';
import '../docket_source_catalog.dart';
import 'time_grain_presentation.dart';

/// User-facing insight domain. Maps to a source ID in the compiler.
enum InsightDomain { tasks, events }

/// The kind of insight the user wants. Each kind implies a measure +
/// groupBy pattern that the compiler resolves without exposing those
/// concepts to the user.
///
/// This enum is intentionally small. If a capability cannot be
/// expressed as one of these kinds, advanced mode is the escape hatch.
enum InsightKind {
  /// "Tasks completed over time" — count grouped by time.
  countOverTime,

  /// "Tasks by status" — count grouped by a categorical field.
  composition,

  /// "Top overdue labels" — count grouped by field, sorted desc, limited.
  topN,

  /// "Completed tasks this week" — the count of completed tasks.
  completedCount,

  /// "Current streaks" — streak measure, table display.
  streak,
}

/// A high-level representation of what the user wants to build.
///
/// The intent model exists to serve simple mode. It is
/// NOT a replacement for the query spec — advanced mode bypasses it.
///
/// A `WidgetIntent` compiles to one [CompiledIntent]: one query spec and
/// one display choice.
class WidgetIntent {
  const WidgetIntent({
    required this.domain,
    required this.insightKind,
    this.compareBy,
    this.breakdownBy,
    this.timeGrain,
    this.dateRange,
    this.chartPreference,
    this.statusFilter,
    this.limit,
  });

  /// What data domain: tasks or events.
  final InsightDomain domain;

  /// What the user wants to know.
  final InsightKind insightKind;

  /// Optional primary dimension to group by (field ID).
  /// For `countOverTime`, this is typically a date field.
  /// For `composition`, this is the categorical field (e.g. 'status').
  final String? compareBy;

  /// Optional secondary breakdown (field ID).
  final String? breakdownBy;

  /// Time grain for time-based insights.
  final TimeGrain? timeGrain;

  /// Date range for the widget. `null` — the default — means the widget
  /// follows the page-level date range selector (`UsePageRange`); a
  /// preset pins a fixed window. Ignored by [InsightKind.streak], which
  /// always evaluates full task history.
  final DateRangePreset? dateRange;

  /// User's preferred chart type. If null, the compiler picks a
  /// sensible default based on the insight kind.
  final String? chartPreference;

  /// Optional status filter (e.g. 'completed', 'overdue').
  final String? statusFilter;

  /// Optional limit for top-N insights.
  final int? limit;
}

/// The output of compiling a `WidgetIntent`. Contains everything
/// needed to create a widget: the query spec, the display type,
/// the date range mode, and a suggested title.
class CompiledIntent {
  const CompiledIntent({
    required this.querySpec,
    required this.displayType,
    required this.dateRangeMode,
    required this.title,
  });

  final AnalyticsQuerySpec querySpec;
  final String displayType;
  final DateRangeMode dateRangeMode;
  final String title;

  /// The widget spec of this query under [id] and [title], at [sortOrder],
  /// created and updated at [now]: the one place a spec is built.
  AnalyticsWidgetSpec toSpec({
    required String id,
    required String title,
    required int sortOrder,
    required DateTime now,
  }) => AnalyticsWidgetSpec(
    id: id,
    title: title,
    queryJson: WidgetPayloadCodec.encodeQueryPayload(
      SingleQuerySpec(query: querySpec),
    ),
    displayJson: WidgetPayloadCodec.encodeDisplaySpec(
      DisplaySpec(displayType: displayType),
    ),
    dateRangeModeJson: WidgetPayloadCodec.encodeDateRangeMode(dateRangeMode),
    sortOrder: sortOrder,
    createdAt: now,
    updatedAt: now,
  );
}

/// Compiles a [WidgetIntent] into a [CompiledIntent].
///
/// This is the seam between the product layer (user-facing concepts)
/// and the engine layer (query specs, measures, filters). Simple mode
/// fills in a `WidgetIntent` progressively; the compiler turns it into
/// engine primitives. Advanced mode bypasses this entirely.
///
/// Always produces one query spec and one display choice; never a paired
/// query.
abstract class IntentCompiler {
  IntentCompiler._();

  static CompiledIntent compile(WidgetIntent intent) {
    if (intent.domain == InsightDomain.events &&
        (intent.statusFilter != null ||
            intent.insightKind == InsightKind.completedCount ||
            intent.insightKind == InsightKind.streak ||
            (intent.insightKind == InsightKind.composition &&
                intent.compareBy == null))) {
      throw ArgumentError.value(
        intent,
        'intent',
        'an event has no status: a status filter, a completed count, a '
            'streak and a composition without compareBy belong to tasks',
      );
    }
    final sourceId = _sourceId(intent);
    final compiled = switch (intent.insightKind) {
      InsightKind.countOverTime => _compileCountOverTime(intent, sourceId),
      InsightKind.composition => _compileComposition(intent, sourceId),
      InsightKind.topN => _compileTopN(intent, sourceId),
      InsightKind.completedCount => _compileCompletedCount(intent, sourceId),
      InsightKind.streak => _compileStreak(intent, sourceId),
    };
    if (intent.domain != InsightDomain.events) {
      return compiled;
    }
    return CompiledIntent(
      querySpec: compiled.querySpec.withAdditionalFilters([
        DocketSourceCatalog.eventsTakingPlace,
      ]),
      displayType: compiled.displayType,
      dateRangeMode: compiled.dateRangeMode,
      title: compiled.title,
    );
  }

  /// The source [intent] counts over: a count of completed tasks reads the
  /// completions source, where a range holds the completions recorded in it.
  static String _sourceId(WidgetIntent intent) => switch (intent.domain) {
    InsightDomain.events => DocketSourceCatalog.eventsSourceId,
    InsightDomain.tasks
        when intent.insightKind == InsightKind.completedCount ||
            intent.statusFilter == 'completed' =>
      DocketSourceCatalog.completionsSourceId,
    InsightDomain.tasks => DocketSourceCatalog.tasksSourceId,
  };

  /// `null` (the intent default) follows the page-level selector; a
  /// preset pins a fixed window resolved at fetch time.
  static DateRangeMode _dateRangeMode(DateRangePreset? preset) {
    return preset == null
        ? const UsePageRange()
        : FixedOverride(range: PresetRange(preset: preset));
  }

  static CompiledIntent _compileCountOverTime(
    WidgetIntent intent,
    String sourceId,
  ) {
    // A `compareBy` set by a preset or the quick-create page is passed
    // through as given; otherwise the source's primary date.
    final dateFieldRef = FieldRef(
      sourceId: sourceId,
      fieldId:
          intent.compareBy ??
          DocketSourceCatalog.source(sourceId).primaryDateFieldId!,
    );
    final grain = intent.timeGrain ?? TimeGrain.day;
    final filters = <Filter>[
      if (intent.statusFilter != null)
        Filter(
          fieldRef: FieldRef(
            sourceId: sourceId,
            fieldId: DocketSourceCatalog.statusField.fieldId,
          ),
          operator: FilterOperator.equals,
          value: EnumValue(intent.statusFilter!),
        ),
    ];

    GroupBy? secondaryGroupBy;
    if (intent.breakdownBy != null) {
      secondaryGroupBy = FieldGroupBy(
        fieldRef: FieldRef(sourceId: sourceId, fieldId: intent.breakdownBy!),
      );
    }

    final domainLabel = intent.domain == InsightDomain.tasks
        ? AppStrings.tasks
        : AppStrings.events;
    final subject = switch (intent.statusFilter) {
      null => domainLabel,
      final status => '${_statusWord(status)} ${domainLabel.toLowerCase()}',
    };

    return CompiledIntent(
      querySpec: AnalyticsQuerySpec(
        source: sourceId,
        measures: const [CountMeasure()],
        filters: filters,
        groupBys: [
          TimeGroupBy(dateFieldRef: dateFieldRef, grain: grain),
          ?secondaryGroupBy,
        ],
      ),
      displayType:
          intent.chartPreference ??
          (secondaryGroupBy != null ? 'stackedBar' : 'bar'),
      dateRangeMode: _dateRangeMode(intent.dateRange),
      title: '$subject per ${labelTimeGrain(grain)}',
    );
  }

  /// A task status as a title says it.
  static String _statusWord(String status) => switch (status) {
    'completed' => AppStrings.completed,
    'skipped' => AppStrings.skipped,
    'overdue' => 'Overdue',
    'pending' => 'Pending',
    'cancelled' => AppStrings.cancelled,
    _ => throw ArgumentError.value(status, 'status', 'not a task status'),
  };

  static CompiledIntent _compileComposition(
    WidgetIntent intent,
    String sourceId,
  ) {
    // Default to the catalog's status field for tasks; `compile` refuses an
    // events intent without `compareBy`.
    final fieldRef = intent.compareBy != null
        ? FieldRef(sourceId: sourceId, fieldId: intent.compareBy!)
        : DocketSourceCatalog.statusField.ref;
    final fieldId = intent.compareBy ?? DocketSourceCatalog.statusField.fieldId;
    final domainLabel = intent.domain == InsightDomain.tasks
        ? AppStrings.tasks
        : AppStrings.events;

    return CompiledIntent(
      querySpec: AnalyticsQuerySpec(
        source: sourceId,
        measures: const [CountMeasure()],
        groupBys: [FieldGroupBy(fieldRef: fieldRef)],
      ),
      displayType: intent.chartPreference ?? 'bar',
      dateRangeMode: _dateRangeMode(intent.dateRange),
      title:
          '$domainLabel by ${DocketSourceCatalog.fieldName(sourceId, fieldId)}',
    );
  }

  static CompiledIntent _compileTopN(WidgetIntent intent, String sourceId) {
    final fieldId =
        intent.compareBy ?? DocketSourceCatalog.labelNameField.fieldId;
    final n = intent.limit ?? 10;
    final filters = <Filter>[
      if (intent.statusFilter != null)
        Filter(
          fieldRef: FieldRef(
            sourceId: sourceId,
            fieldId: DocketSourceCatalog.statusField.fieldId,
          ),
          operator: FilterOperator.equals,
          value: EnumValue(intent.statusFilter!),
        ),
    ];

    return CompiledIntent(
      querySpec: AnalyticsQuerySpec(
        source: sourceId,
        measures: const [CountMeasure()],
        filters: filters,
        groupBys: [
          FieldGroupBy(
            fieldRef: FieldRef(sourceId: sourceId, fieldId: fieldId),
          ),
        ],
        sort: const Sort(
          target: MeasureValueSort(),
          direction: SortDirection.descending,
        ),
        limit: n,
      ),
      displayType: intent.chartPreference ?? 'bar',
      dateRangeMode: _dateRangeMode(intent.dateRange),
      title: 'Top $n by ${DocketSourceCatalog.fieldName(sourceId, fieldId)}',
    );
  }

  static CompiledIntent _compileCompletedCount(
    WidgetIntent intent,
    String sourceId,
  ) {
    return CompiledIntent(
      querySpec: AnalyticsQuerySpec(
        source: sourceId,
        measures: const [CountMeasure()],
        filters: [
          Filter(
            fieldRef: FieldRef(
              sourceId: sourceId,
              fieldId: DocketSourceCatalog.statusField.fieldId,
            ),
            operator: FilterOperator.equals,
            value: const EnumValue('completed'),
          ),
        ],
      ),
      displayType: intent.chartPreference ?? 'bigNumber',
      dateRangeMode: _dateRangeMode(intent.dateRange),
      title: 'Completed tasks',
    );
  }

  static CompiledIntent _compileStreak(WidgetIntent intent, String sourceId) {
    return CompiledIntent(
      querySpec: AnalyticsQuerySpec(
        source: sourceId,
        // Quick-create renders a leaderboard-sized table: with many tasks,
        // hand-drawn-table render cost dominates, so the rows are capped at
        // 10. The number left out is kept as `truncatedCount`, which the
        // table shows as "+N more"; a builder-made streak widget has no
        // `topN` and lists every task.
        measures: [DocketSourceCatalog.taskStreak(topN: 10)],
        filters: DocketSourceCatalog.liveStreakFilters,
      ),
      displayType: 'streakLeaderboard',
      dateRangeMode: const NoDateRange(),
      title: AppStrings.taskStreaks,
    );
  }
}
