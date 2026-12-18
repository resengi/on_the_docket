import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:hand_drawn_analytics/hand_drawn_analytics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/constants/ui_constants.dart';
import '../../../data/services/storage_exception.dart';
import '../../../shared/utils/date_utils.dart';
import '../../../shared/utils/editor_messages.dart';
import '../../../shared/utils/keyboard_utils.dart';
import '../analytics_controller.dart';
import '../analytics_date_range.dart';
import '../docket_analytics_theme.dart';
import '../services/widget_intent.dart';
import '../services/widget_preset_gallery.dart';
import 'builder/widget_builder_page.dart';

/// Simple mode widget creation.
///
/// A linear, goal-oriented flow: preset gallery → optional adjustments
/// → preview → save. The user never sees "measure," "group by," or
/// "result shape." Each step progressively fills in a [WidgetIntent],
/// which is compiled into engine primitives.
///
/// Simple mode and the advanced builder build the spec through
/// [CompiledIntent.toSpec], save a new widget through
/// `AnalyticsController.addWidget`, and preview on the dashboard's
/// [HandDrawnAnalyticsCard], so the preview shows the data and chart the
/// saved widget will show.
class SimpleModePage extends StatefulWidget {
  const SimpleModePage({
    required this.runner,
    required this.controller,
    super.key,
  });

  final WidgetQueryRunner runner;
  final AnalyticsController controller;

  @override
  State<SimpleModePage> createState() => _SimpleModePageState();
}

class _SimpleModePageState extends State<SimpleModePage> {
  int _step = 0; // 0=gallery, 1=customize/preview

  // The intent being built: null on the gallery, set when the user picks a
  // preset.
  WidgetIntent? _intent;
  CompiledIntent? _compiled;

  /// Persistent title controller. Avoids allocating a new
  /// TextEditingController during build, which can cause cursor jumps.
  late final TextEditingController _titleController;

  /// The typed title, trimmed; empty, the compiled title stands in.
  String get _title => _titleController.text.trim();

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController();
    _titleController.addListener(_onTitleChanged);
  }

  @override
  void dispose() {
    _titleController.removeListener(_onTitleChanged);
    _titleController.dispose();
    super.dispose();
  }

  void _onTitleChanged() {
    // The preview card uses the title in its transient spec. TextField
    // edits do not rebuild the parent automatically, so rebuild here to
    // keep the preview and app bar in sync with the saved-widget path.
    if (mounted && _step > 0) {
      setState(() {});
    }
  }

  void _pickPreset(WidgetPreset preset) {
    setState(() {
      _intent = preset.intent;
      _titleController.text = preset.title;
      _compiled = IntentCompiler.compile(preset.intent);
      _step = 1;
    });
  }

  void _updateIntent(WidgetIntent updated) {
    setState(() {
      _intent = updated;
      _compiled = IntentCompiler.compile(updated);
    });
  }

  Future<void> _save() async {
    final compiled = _compiled;
    if (compiled == null) return;

    final spec = compiled.toSpec(
      id: const Uuid().v4(),
      title: _title.isEmpty ? compiled.title : _title,
      sortOrder: widget.controller.widgets.length,
      now: AppDateUtils.now(),
    );

    try {
      await widget.controller.addWidget(spec);
      if (mounted) Navigator.of(context).pop();
    } on StorageException catch (_) {
      if (mounted) EditorMessages.showSaveError(context, 'widget');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_step == 0 ? 'New Widget' : _title),
        actions: [
          if (_step > 0)
            TextButton(onPressed: _save, child: const Text(AppStrings.save)),
        ],
      ),
      body: AnimatedSwitcher(
        duration: AnimationConstants.stepSwitchDuration,
        child: _step == 0 ? _buildGallery() : _buildCustomizeAndPreview(),
      ),
    );
  }

  // ── Step 0: Preset gallery ────────────────────────────────────────

  Widget _buildGallery() {
    return ListView(
      padding: const EdgeInsets.all(UIConstants.spacingL),
      children: [
        const Text(
          'What do you want to track?',
          style: TextStyle(
            fontSize: UIConstants.fontSizeTitle,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: UIConstants.spacingXS),
        const Text(
          'Pick a starting point, then adjust if needed.',
          style: TextStyle(
            fontSize: UIConstants.fontSizeBody,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: UIConstants.spacingL),
        for (final preset in presetGallery)
          Padding(
            padding: const EdgeInsets.only(bottom: UIConstants.spacingS),
            child: _PresetCard(
              preset: preset,
              onTap: () => _pickPreset(preset),
            ),
          ),
        const SizedBox(height: UIConstants.spacingL),
        OutlinedButton.icon(
          icon: const Icon(Icons.tune, size: UIConstants.iconSizeAction),
          label: const Text('Build from scratch (advanced)'),
          // The builder in this page's place; the sheet that opened this page
          // is already gone.
          onPressed: () => Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(
              builder: (_) => WidgetBuilderPage(
                controller: widget.controller,
                runner: widget.runner,
              ),
              fullscreenDialog: true,
            ),
          ),
        ),
      ],
    );
  }

  // ── Step 1: Customize + dashboard-accurate live preview ───────────

  Widget _buildCustomizeAndPreview() {
    return ListView(
      padding: const EdgeInsets.all(UIConstants.spacingL),
      children: [
        // Title editor
        TextField(
          controller: _titleController,
          onTapOutside: KeyboardUtils.dismissOnTapOutside,
          decoration: const InputDecoration(
            labelText: AppStrings.widgetTitle,
            hintText: 'e.g. Tasks completed this week',
          ),
        ),
        const SizedBox(height: UIConstants.spacingL),

        // Date range selector. Hidden for streak intents — streaks
        // always evaluate full task history, so no range applies.
        if (_intent?.insightKind == InsightKind.streak) ...[
          const Text(
            'Streaks use your full task history, so no time range applies.',
            style: TextStyle(
              fontSize: UIConstants.fontSizeCompact,
              color: AppColors.textSecondary,
            ),
          ),
        ] else ...[
          const Text(
            'Time range',
            style: TextStyle(
              fontSize: UIConstants.fontSizeCompact,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: UIConstants.spacingS),
          Wrap(
            spacing: UIConstants.spacingS,
            runSpacing: UIConstants.spacingS,
            children: [
              // Follows the dashboard's page-level selector (a null
              // `dateRange`).
              ChoiceChip(
                label: const Text('Page range'),
                selected: _intent?.dateRange == null,
                onSelected: (_) => _setDateRange(null),
              ),
              for (final preset in const [
                DateRangePreset.thisWeek,
                DateRangePreset.last7Days,
                DateRangePreset.last14Days,
                DateRangePreset.last30Days,
                DateRangePreset.last90Days,
                DateRangePreset.thisMonth,
                DateRangePreset.allTime,
              ])
                ChoiceChip(
                  label: Text(dateRangePresetLabel(preset)),
                  selected: _intent?.dateRange == preset,
                  onSelected: (_) => _setDateRange(preset),
                ),
            ],
          ),
        ],
        const SizedBox(height: UIConstants.spacingXL),

        // Live preview
        const Text(
          AppStrings.preview,
          style: TextStyle(
            fontSize: UIConstants.fontSizeCompact,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: UIConstants.spacingS),
        _buildPreviewCard(),
      ],
    );
  }

  Widget _buildPreviewCard() {
    final compiled = _compiled;
    if (compiled == null) {
      return const Center(child: Text(AppStrings.noPreviewAvailable));
    }

    final spec = compiled.toSpec(
      id: 'simple-preview',
      title: _title.isEmpty ? compiled.title : _title,
      sortOrder: widget.controller.widgets.length,
      now: AppDateUtils.now(),
    );

    // The preview is the card the dashboard renders a saved widget
    // with. The package card's `didUpdateWidget` compares
    // the spec's JSON payloads and reloads on change, so no key-juggling
    // is needed to react to simple-mode adjustments.
    return HandDrawnAnalyticsCard(
      spec: spec,
      runner: widget.runner,
      palette: docketAnalyticsPalette,
      colorResolver: docketSemanticColorResolver,
      tableTemplate: docketAnalyticsTableTemplate,
      pageRange: widget.controller.resolvedDateRange,
      earliestDataDate: widget.controller.earliestDataDate,
      reloadTrigger: widget.controller.lastChange,
    );
  }

  /// Rebuilds the intent with [preset] as its date range (`null` =
  /// follow the page-level selector) and recompiles the preview.
  void _setDateRange(DateRangePreset? preset) {
    final intent = _intent;
    if (intent == null) return;
    _updateIntent(
      WidgetIntent(
        domain: intent.domain,
        insightKind: intent.insightKind,
        compareBy: intent.compareBy,
        breakdownBy: intent.breakdownBy,
        timeGrain: intent.timeGrain,
        dateRange: preset,
        chartPreference: intent.chartPreference,
        statusFilter: intent.statusFilter,
        limit: intent.limit,
      ),
    );
  }
}

// ── Preset card ─────────────────────────────────────────────────────────

/// Maps preset icon codepoints to const `IconData` instances.
///
/// `WidgetPreset.icon` is an `int` codepoint to keep
/// `widget_preset_gallery.dart` Flutter-free (a data file of
/// [WidgetIntent]s). Flutter's `IconData` constructor requires a const
/// `codePoint` for icon-font tree-shaking, so the codepoint → IconData
/// resolution lives here, in the UI layer, where the Flutter import is
/// already paid for.
///
/// Keys must stay in sync with the codepoints used in
/// `widget_preset_gallery.dart`: a preset whose codepoint is missing
/// shows `Icons.help_outline`.
const Map<int, IconData> _presetIcons = {
  0xe26b: Icons.bar_chart,
  0xe5f2: Icons.pie_chart_outline,
  0xe3e0: Icons.numbers,
  0xe85a: Icons.label,
  0xef55: Icons.local_fire_department,
  0xf1cc: Icons.stacked_bar_chart,
  0xe614: Icons.event,
};

class _PresetCard extends StatelessWidget {
  const _PresetCard({required this.preset, required this.onTap});

  final WidgetPreset preset;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
      child: Container(
        padding: const EdgeInsets.all(UIConstants.spacingML),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.borderSubtle),
          borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
        ),
        child: Row(
          children: [
            Icon(
              _presetIcons[preset.icon] ?? Icons.help_outline,
              size: UIConstants.iconSizePreset,
              color: AppColors.seriesPrimary,
            ),
            const SizedBox(width: UIConstants.spacingML),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    preset.title,
                    style: const TextStyle(
                      fontSize: UIConstants.fontSizeBodyLarge,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: UIConstants.spacingXXS),
                  Text(
                    preset.description,
                    style: const TextStyle(
                      fontSize: UIConstants.fontSizeCompact,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: AppColors.textSecondary),
          ],
        ),
      ),
    );
  }
}
