import 'package:analytics_toolkit/analytics_toolkit.dart';

import '../../../core/constants/app_strings.dart';
import 'widget_intent.dart';

/// Pre-filled [WidgetIntent] values covering the common starting
/// configurations. Users pick a preset, optionally adjust a field or
/// two in simple mode, and save.
///
/// Presets are starting points for simple mode, not a
/// separate code path. They share the same `WidgetIntent` type and
/// the same `IntentCompiler`.
///
/// Each preset has a user-facing [title] and [description] for the
/// gallery UI, plus the [intent] that simple mode pre-fills from.
class WidgetPreset {
  const WidgetPreset({
    required this.title,
    required this.description,
    required this.icon,
    required this.intent,
  });

  final String title;
  final String description;
  final int icon; // Icons codepoint — avoids Flutter import in this file
  final WidgetIntent intent;
}

/// The preset gallery, in the order the quick-create page lists them.
///
/// `final` (not `const`) because the toolkit's `TimeGrain.day` / `.week`
/// are `static final` instances (their `anchor` is a `DateTime`, never
/// const). The list is built once, on first use; no observable behaviour
/// difference from compile-time-frozen.
final presetGallery = <WidgetPreset>[
  // ── Tasks ──────────────────────────────────────────────────────────
  WidgetPreset(
    title: 'Tasks completed over time',
    description: 'Daily count of completed tasks as a bar chart.',
    icon: 0xe26b, // bar_chart
    intent: WidgetIntent(
      domain: InsightDomain.tasks,
      insightKind: InsightKind.countOverTime,
      compareBy: 'completedOn',
      timeGrain: TimeGrain.day,
      dateRange: DateRangePreset.last30Days,
      statusFilter: 'completed',
      chartPreference: 'bar',
    ),
  ),

  const WidgetPreset(
    title: 'Tasks by status',
    description: 'How many tasks are in each status over the last 30 days.',
    icon: 0xe5f2, // pie_chart_outline
    intent: WidgetIntent(
      domain: InsightDomain.tasks,
      insightKind: InsightKind.composition,
      compareBy: 'status',
      dateRange: DateRangePreset.last30Days,
      chartPreference: 'bar',
    ),
  ),

  const WidgetPreset(
    title: 'Completed tasks this week',
    description: 'Number of completed tasks this week.',
    icon: 0xe3e0, // numbers
    intent: WidgetIntent(
      domain: InsightDomain.tasks,
      insightKind: InsightKind.completedCount,
      dateRange: DateRangePreset.thisWeek,
    ),
  ),

  const WidgetPreset(
    title: 'Overdue tasks by label',
    description: 'Which labels have the most overdue tasks.',
    icon: 0xe85a, // label
    intent: WidgetIntent(
      domain: InsightDomain.tasks,
      insightKind: InsightKind.topN,
      compareBy: 'labelName',
      statusFilter: 'overdue',
      dateRange: DateRangePreset.last30Days,
      limit: 10,
    ),
  ),

  const WidgetPreset(
    title: AppStrings.taskStreaks,
    description: 'Current and longest completion streaks per task.',
    icon: 0xef55, // local_fire_department
    intent: WidgetIntent(
      domain: InsightDomain.tasks,
      insightKind: InsightKind.streak,
    ),
  ),

  WidgetPreset(
    title: 'Tasks by day, broken down by status',
    description: 'Daily task counts over the last 14 days, split by status.',
    icon: 0xf1cc, // stacked_bar_chart
    intent: WidgetIntent(
      domain: InsightDomain.tasks,
      insightKind: InsightKind.countOverTime,
      compareBy: 'scheduledDate',
      breakdownBy: 'status',
      timeGrain: TimeGrain.day,
      dateRange: DateRangePreset.last14Days,
      chartPreference: 'stackedBar',
    ),
  ),

  // ── Events ─────────────────────────────────────────────────────────
  WidgetPreset(
    title: 'Events per week',
    description: 'Weekly event count over the last 90 days.',
    icon: 0xe614, // event
    intent: WidgetIntent(
      domain: InsightDomain.events,
      insightKind: InsightKind.countOverTime,
      compareBy: 'startDate',
      timeGrain: TimeGrain.week,
      dateRange: DateRangePreset.last90Days,
      chartPreference: 'line',
    ),
  ),
];
