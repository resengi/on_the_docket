import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:hand_drawn_analytics/hand_drawn_analytics.dart'
    show WidgetQueryRunner;
import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../data/services/storage_exception.dart';
import '../../../../shared/utils/date_utils.dart';
import '../../../../shared/utils/editor_messages.dart';
import '../../analytics_controller.dart';
import 'steps/date_range_step.dart';
import 'steps/display_step.dart';
import 'steps/filters_step.dart';
import 'steps/group_by_step.dart';
import 'steps/measure_step.dart';
import 'steps/preview_step.dart';
import 'steps/save_step.dart';
import 'steps/source_step.dart';
import 'widget_builder_state.dart';

/// The 8-step analytics widget builder.
///
/// Steps:
///   1. Source
///   2. Measure
///   3. Filters
///   4. Group by
///   5. Display
///   6. Date range mode (skipped for streak)
///   7. Preview
///   8. Save (title + persist)
///
/// Each step is a separate widget under `steps/`. This file is just
/// the main scaffold: page state, navigation between steps, the
/// progress header, and the save flow. The step widgets themselves
/// are dumb — they take the shared [WidgetBuilderState] and, where they
/// edit it, an `onChanged` callback that triggers a `setState` here.
///
/// The builder is hosted in a full-screen `Scaffold` because the
/// 8-step flow needs more vertical room than a bottom sheet allows.
/// `AddWidgetSheet`'s "Advanced builder" opens it for a new widget, a
/// dashboard card's edit icon for a stored one.
class WidgetBuilderPage extends StatefulWidget {
  const WidgetBuilderPage({
    required this.controller,
    required this.runner,
    this.editing,
    super.key,
  });

  final AnalyticsController controller;
  final WidgetQueryRunner runner;

  /// Optional widget being edited, already loaded from its stored spec
  /// (`WidgetBuilderState.loadFromSpec`) by the dashboard card's edit icon;
  /// `_save` then updates rather than creates.
  final WidgetBuilderState? editing;

  @override
  State<WidgetBuilderPage> createState() => _WidgetBuilderPageState();
}

class _WidgetBuilderPageState extends State<WidgetBuilderPage> {
  late final _state = widget.editing ?? WidgetBuilderState();
  int _step = 1;

  // Loaded asynchronously from initState; null until then.
  List<SourceDef>? _sources;

  @override
  void initState() {
    super.initState();
    // A stored widget complete enough that the user could go straight to
    // preview opens on step 7; otherwise the user walks through from step 1.
    // The sources load after this and serve validation, not the fields.
    if (_state.isComplete) {
      _step = 7;
    }
    _loadSources();
  }

  Future<void> _loadSources() async {
    final sources = await widget.controller.adapter.listSources();
    if (!mounted) return;
    setState(() => _sources = sources);
  }

  // ── Step navigation ───────────────────────────────────────────────────

  void _next() {
    // Step 6 (date range) is skipped for streak measures.
    var next = _step + 1;
    if (next == 6 && _state.isStreak) next = 7;
    if (next > 8) return;
    setState(() => _step = next);
  }

  void _back() {
    var prev = _step - 1;
    if (prev == 6 && _state.isStreak) prev = 5;
    if (prev < 1) return;
    setState(() => _step = prev);
  }

  bool get _canAdvance {
    switch (_step) {
      case 1:
        return _state.sourceId != null;
      case 2:
        return _state.measure != null;
      case 3:
      case 4:
        return true; // filters and groupBy are both optional
      case 5:
        return _state.displayType != null;
      case 6:
        return _state.dateRangeMode != null;
      case 7:
        return true;
      case 8:
        return _state.title.trim().isNotEmpty &&
            _state.isComplete &&
            _validationError == null;
      default:
        return true;
    }
  }

  AnalyticsError? get _validationError {
    final sources = _sources;
    if (sources == null || !_state.isComplete) return null;
    return _state.validate(sources: sources);
  }

  Future<void> _save() async {
    final sources = _sources;
    if (sources == null || !_state.isComplete) return;

    final original = _state.editing;
    final spec = _state.toSpec(
      sortOrder: original?.sortOrder ?? widget.controller.widgets.length,
      now: AppDateUtils.now(),
    );
    try {
      if (original != null) {
        await widget.controller.updateWidget(spec);
      } else {
        await widget.controller.addWidget(spec);
      }
      if (!mounted) return;
      Navigator.of(context).pop();
    } on StorageException catch (_) {
      if (mounted) EditorMessages.showSaveError(context, 'widget');
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_stepTitle()),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: _sources == null
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  _stepHeader(),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(UIConstants.spacingXL),
                      child: _stepBody(),
                    ),
                  ),
                  _navBar(),
                ],
              ),
      ),
    );
  }

  String _stepTitle() {
    switch (_step) {
      case 1:
        return 'Choose Source';
      case 2:
        return 'Choose Measure';
      case 3:
        return 'Filters';
      case 4:
        return 'Group By';
      case 5:
        return 'Display';
      case 6:
        return 'Date Range';
      case 7:
        return AppStrings.preview;
      case 8:
        return 'Save Widget';
      default:
        return '';
    }
  }

  Widget _stepHeader() {
    // A streak skips the date range (step 6).
    final visibleSteps = _state.isStreak ? 7 : 8;
    final currentVisible = _state.isStreak && _step > 6 ? _step - 1 : _step;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        UIConstants.spacingXL,
        UIConstants.spacingM,
        UIConstants.spacingXL,
        0,
      ),
      child: LinearProgressIndicator(
        value: currentVisible / visibleSteps,
        backgroundColor: AppColors.borderSubtle,
      ),
    );
  }

  Widget _stepBody() {
    switch (_step) {
      case 1:
        return SourceStep(
          state: _state,
          sources: _sources!,
          onChanged: () => setState(() {}),
        );
      case 2:
        return MeasureStep(
          state: _state,
          sources: _sources!,
          onChanged: () => setState(() {}),
        );
      case 3:
        return FiltersStep(
          state: _state,
          sources: _sources!,
          onChanged: () => setState(() {}),
        );
      case 4:
        return GroupByStep(
          state: _state,
          sources: _sources!,
          onChanged: () => setState(() {}),
        );
      case 5:
        return DisplayStep(state: _state, onChanged: () => setState(() {}));
      case 6:
        return DateRangeStep(state: _state, onChanged: () => setState(() {}));
      case 7:
        return PreviewStep(
          state: _state,
          runner: widget.runner,
          controller: widget.controller,
        );
      case 8:
        return SaveStep(
          state: _state,
          validationError: _validationError,
          onChanged: () => setState(() {}),
        );
      default:
        return const SizedBox();
    }
  }

  Widget _navBar() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(UIConstants.spacingL),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            TextButton.icon(
              onPressed: _step > 1 ? _back : null,
              icon: const Icon(Icons.arrow_back, size: UIConstants.iconSizeM),
              label: const Text(AppStrings.back),
            ),
            if (_step < 8)
              FilledButton.icon(
                onPressed: _canAdvance ? _next : null,
                icon: const Icon(
                  Icons.arrow_forward,
                  size: UIConstants.iconSizeM,
                ),
                label: const Text('Next'),
              )
            else
              FilledButton.icon(
                onPressed: _canAdvance ? _save : null,
                icon: const Icon(Icons.check, size: UIConstants.iconSizeM),
                label: const Text(AppStrings.save),
              ),
          ],
        ),
      ),
    );
  }
}
