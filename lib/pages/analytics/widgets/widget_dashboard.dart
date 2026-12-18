import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:hand_drawn_analytics/hand_drawn_analytics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/ui_constants.dart';
import '../../../data/services/storage_exception.dart';
import '../../../shared/services/undo_service.dart';
import '../../../shared/utils/editor_messages.dart';
import '../../../shared/widgets/load_failure.dart';
import '../analytics_controller.dart';
import '../docket_analytics_theme.dart';
import 'add_widget_sheet.dart';
import 'builder/widget_builder_page.dart';
import 'builder/widget_builder_state.dart';

/// Reorderable list of analytics widget cards.
///
/// This file is the list shell only — reorderable list, dismissible-
/// with-undo, empty state, and add-widget button. The per-widget
/// rendering and execution lives in `HandDrawnAnalyticsCard` from
/// `hand_drawn_analytics`, configured here with Docket's palette and
/// semantic colour resolver.
///
/// The package card guards against stale writes when the controller
/// fires multiple refreshes in quick succession (e.g. the user changes
/// the date range while a previous load is in flight) via a per-card
/// monotonic request id.
class WidgetDashboard extends StatefulWidget {
  const WidgetDashboard({
    required this.controller,
    required this.runner,
    super.key,
  });

  final AnalyticsController controller;
  final WidgetQueryRunner runner;

  @override
  State<WidgetDashboard> createState() => _WidgetDashboardState();
}

class _WidgetDashboardState extends State<WidgetDashboard> {
  late final _undoService = context.read<UndoService>();

  /// User-dragged table column widths, keyed by widget id and then by
  /// column count, so a saved layout only re-applies to the column
  /// shape it was dragged for (the table view resets widths when the
  /// count changes). Session state only — not persisted to storage.
  final Map<String, Map<int, List<double>>> _tableWidths = {};

  @override
  void initState() {
    super.initState();
    // Every change reaches the cards through a rebuild: the widget list, the
    // page range and the all-time bound a data change may have moved. Each
    // card decides for itself what to refetch.
    widget.controller.lastChange.addListener(_onAnalyticsChange);
  }

  @override
  void dispose() {
    widget.controller.lastChange.removeListener(_onAnalyticsChange);
    super.dispose();
  }

  /// The resizable rendering every table-shaped widget (generic table
  /// and streak leaderboard alike) reaches through the card's table
  /// builder slot: drag a column boundary to resize, with any widths
  /// dragged earlier this session restored for the same column shape.
  Widget _resizableTable(String widgetId, TableMapping mapping) {
    final shape = mapping.columns.length;
    return HandDrawnTableView(
      mapping: mapping,
      chart: docketAnalyticsTableTemplate,
      resizable: true,
      initialColumnWidths: _tableWidths[widgetId]?[shape],
      onColumnWidthsChanged: (widths) =>
          (_tableWidths[widgetId] ??= {})[shape] = widths,
    );
  }

  void _onAnalyticsChange() {
    if (widget.controller.lastChange.value != null && mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final widgets = widget.controller.widgets;

    if (widgets.isEmpty) {
      return _emptyState();
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: UIConstants.spacingL),
      child: Column(
        children: [
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: widgets.length,
            onReorderItem: _reorder,
            proxyDecorator: (child, _, _) => Material(
              elevation: UIConstants.elevationRaised,
              borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
              child: child,
            ),
            itemBuilder: (context, index) {
              final spec = widgets[index];
              return Dismissible(
                key: ValueKey(spec.id),
                direction: DismissDirection.endToStart,
                background: Container(
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: UIConstants.spacingXL),
                  color: AppColors.destructive.withValues(
                    alpha: UIConstants.opacityTint,
                  ),
                  child: const Icon(
                    Icons.delete_outline,
                    color: AppColors.destructive,
                  ),
                ),
                confirmDismiss: (_) => _removeWithUndo(spec, index),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: UIConstants.spacingM),
                  child: HandDrawnAnalyticsCard(
                    key: ValueKey(spec.id),
                    spec: spec,
                    runner: widget.runner,
                    palette: docketAnalyticsPalette,
                    colorResolver: docketSemanticColorResolver,
                    pageRange: widget.controller.resolvedDateRange,
                    earliestDataDate: widget.controller.earliestDataDate,
                    reloadTrigger: widget.controller.lastChange,
                    builders: AnalyticsWidgetBuilders(
                      table: (mapping) => _resizableTable(spec.id, mapping),
                    ),
                    onEdit: () => _edit(spec),
                  ),
                ),
              );
            },
          ),
          _addButton(),
        ],
      ),
    );
  }

  /// Opens the builder on [spec], decoded here first: a stored widget that
  /// cannot be decoded says "Couldn't load the widget" and opens nothing.
  void _edit(AnalyticsWidgetSpec spec) {
    final WidgetBuilderState state;
    try {
      state = WidgetBuilderState()..loadFromSpec(spec);
    } on FormatException catch (_) {
      LoadFailure.say(context, 'the widget');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WidgetBuilderPage(
          controller: widget.controller,
          runner: widget.runner,
          editing: state,
        ),
        fullscreenDialog: true,
      ),
    );
  }

  Widget _emptyState() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        UIConstants.spacingL,
        UIConstants.spacingXXL,
        UIConstants.spacingL,
        0,
      ),
      child: Column(
        children: [
          Icon(
            Icons.add_chart,
            size: UIConstants.iconSizeEmptyState,
            color: AppColors.textSecondary.withValues(
              alpha: UIConstants.opacityDim,
            ),
          ),
          const SizedBox(height: UIConstants.spacingM),
          const Text(
            'Add your first widget',
            style: TextStyle(
              fontSize: UIConstants.fontSizeBodyLarge,
              fontWeight: FontWeight.w500,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: UIConstants.spacingXS),
          const Text(
            'Build a custom dashboard from your task and event data',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: UIConstants.fontSizeCompact,
              color: AppColors.analyticsTextFaint,
            ),
          ),
          const SizedBox(height: UIConstants.spacingL),
          _addButton(),
        ],
      ),
    );
  }

  Widget _addButton() {
    return TextButton.icon(
      onPressed: () => _showAddSheet(context),
      icon: const Icon(Icons.add, size: UIConstants.iconSizeAction),
      label: const Text('Add Widget'),
      style: TextButton.styleFrom(foregroundColor: AppColors.accentPrimary),
    );
  }

  void _showAddSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          AddWidgetSheet(controller: widget.controller, runner: widget.runner),
    );
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    try {
      await widget.controller.reorderWidgets(oldIndex, newIndex);
    } on StorageException catch (_) {
      if (mounted) EditorMessages.showSaveError(context, 'widget');
    }
  }

  /// The delete, run before the row leaves: false keeps the row in place
  /// when the write fails.
  Future<bool> _removeWithUndo(AnalyticsWidgetSpec spec, int index) async {
    try {
      await widget.controller.removeWidget(spec.id);
    } on StorageException catch (_) {
      if (mounted) EditorMessages.showDeleteError(context, 'widget');
      return false;
    }
    if (!mounted) return true;
    _undoService.showUndoSnackbar(
      context,
      UndoAction(
        description: 'Widget removed',
        onUndo: () async {
          try {
            await widget.controller.restoreWidget(spec, index);
          } on StorageException catch (_) {
            if (mounted) EditorMessages.showSaveError(context, 'widget');
          }
        },
      ),
    );
    return true;
  }
}
