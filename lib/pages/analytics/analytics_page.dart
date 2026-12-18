import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:hand_drawn_analytics/hand_drawn_analytics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/repositories/docket_repository.dart';
import '../../data/repositories/settings_repository.dart';
import '../../shared/services/ui_clock.dart';
import '../../shared/widgets/load_failure.dart';
import 'analytics_controller.dart';
import 'docket_source_catalog.dart';
import 'services/docket_source_provider.dart';
import 'services/isolate_entry_points.dart';
import 'widgets/date_range_selector.dart';
import 'widgets/overview_card.dart';
import 'widgets/widget_dashboard.dart';

class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({
    required this.repository,
    required this.sourceProvider,
    required this.settingsRepository,
    required this.activeTabNotifier,
    required this.tabIndex,
    super.key,
  });

  final DocketRepository repository;
  final DocketSourceProvider sourceProvider;
  final SettingsRepository settingsRepository;
  final ValueNotifier<int> activeTabNotifier;
  final int tabIndex;

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage> {
  late final AnalyticsController _controller;
  late final WidgetQueryRunner _runner;
  late final SourceSnapshotCache _cache;

  // Tracks the controller's `loading` flag so we only call `setState`
  // when it actually flips. The page itself only consumes `loading` at
  // build time; the reactive sections (overview, dashboard, date range
  // selector) manage their own listeners.
  bool _wasLoading = true;

  @override
  void initState() {
    super.initState();
    // Per-page record cache, bounded to the analytics tab; cleared below.
    _cache = SourceSnapshotCache(fetcher: widget.sourceProvider.fetchRecords);
    // One runner for every card on the page, with query execution moved
    // off the main isolate via `executeQueryOffIsolate` (the runner's
    // `ExecuteQueryFn` seam accepts sync or async functions and awaits
    // either). Fetches read through the cache; the completions source is
    // read whole whatever the bound, so it is cached once, unbounded.
    _runner = WidgetQueryRunner(
      listSources: () => DocketSourceCatalog.catalog,
      fetchRecords: (sourceId, {dateBound}) => _cache.getOrFetch(
        sourceId,
        dateBound: sourceId == DocketSourceCatalog.completionsSourceId
            ? null
            : dateBound,
      ),
      executeQuery: executeQueryOffIsolate,
    );
    _controller =
        AnalyticsController(
            repository: widget.repository,
            settingsRepository: widget.settingsRepository,
            adapter: widget.sourceProvider,
            clock: context.read<UIClock>(),
            activeTabNotifier: widget.activeTabNotifier,
            tabIndex: widget.tabIndex,
          )
          ..addListener(_onControllerChanged)
          ..lastChange.addListener(_onAnalyticsChange);
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final isLoading = _controller.loading;
    if (isLoading != _wasLoading) {
      setState(() => _wasLoading = isLoading);
    }
  }

  /// Drops stale cached records when underlying data changes so the cards'
  /// reloads (driven by `reloadTrigger`) refetch fresh records. Only
  /// `sourceData` events mutate records — page-range, widget CRUD, and
  /// reorder leave them untouched, so the cache stays warm across them.
  void _onAnalyticsChange() {
    final change = _controller.lastChange.value;
    if (change == null) return;
    if (change.kind == AnalyticsChangeKind.sourceData) {
      _cache.invalidate(sourceIds: change.sourceIds);
    }
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onControllerChanged)
      ..lastChange.removeListener(_onAnalyticsChange)
      ..dispose();
    _cache.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: CustomScrollView(
        slivers: [
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                UIConstants.spacingXL,
                UIConstants.spacingL,
                UIConstants.spacingXL,
                0,
              ),
              child: Text(
                AppStrings.analytics,
                style: TextStyle(
                  fontSize: UIConstants.fontSizeDisplay,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ),
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                UIConstants.spacingXL,
                UIConstants.spacingXL,
                UIConstants.spacingXL,
                UIConstants.headingGap,
              ),
              child: _SectionLabel('OVERVIEW'),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                UIConstants.spacingL,
                0,
                UIConstants.spacingL,
                0,
              ),
              child: OverviewCard(runner: _runner, controller: _controller),
            ),
          ),
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                UIConstants.spacingXL,
                UIConstants.spacingXL,
                UIConstants.spacingXL,
                UIConstants.headingGap,
              ),
              child: _SectionLabel('DATE RANGE'),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                UIConstants.spacingL,
                0,
                UIConstants.spacingL,
                0,
              ),
              child: DateRangeSelector(controller: _controller),
            ),
          ),
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                UIConstants.spacingXL,
                UIConstants.spacingXL,
                UIConstants.spacingXL,
                UIConstants.headingGap,
              ),
              child: _SectionLabel('YOUR WIDGETS'),
            ),
          ),
          if (_controller.loading)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  vertical: UIConstants.spacingHuge,
                ),
                child: Center(child: CircularProgressIndicator()),
              ),
            )
          else if (_controller.initError != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: UIConstants.spacingHuge,
                  horizontal: UIConstants.spacingL,
                ),
                child: LoadFailure(
                  what: 'analytics',
                  onRetry: _controller.retryInitialize,
                ),
              ),
            )
          else
            SliverToBoxAdapter(
              child: WidgetDashboard(controller: _controller, runner: _runner),
            ),
          const SliverToBoxAdapter(
            child: SizedBox(height: UIConstants.spacingXXXL),
          ),
        ],
      ),
    );
  }
}

/// Small uppercase label demarcating the three page sections.
class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: UIConstants.fontSizeXS,
        fontWeight: FontWeight.w600,
        letterSpacing: UIConstants.letterSpacingLabel,
        color: AppColors.analyticsTextFaint,
      ),
    );
  }
}
