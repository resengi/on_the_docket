import 'dart:ui' show Color;

import 'package:analytics_toolkit/analytics_toolkit.dart'
    show BucketKey, EnumBucketKey, StringBucketKey;
import 'package:hand_drawn_analytics/hand_drawn_analytics.dart'
    show BridgePalette, SemanticColorResolver;
import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart'
    show HandDrawnTable, TableDividerStyle;

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';

/// Docket's bindings for the `hand_drawn_analytics` styling hooks.
///
/// The bridge is generic: it takes a [BridgePalette] for positional series
/// colouring, an optional [SemanticColorResolver] consulted ahead of the
/// palette, and per-kind styling templates. This file supplies Docket's
/// palette, its `SemanticStatus` resolver, and the shared table template;
/// every bridge card receives them explicitly.

/// Resolves a chart colour from Docket's `SemanticStatus` vocabulary, or
/// `null` to defer to the palette.
///
/// Two-tier lookup:
/// 1. An explicit `semanticTag` on the series (e.g. `'completed'`) is the
///    authoritative signal.
/// 2. Otherwise a `StringBucketKey` / `EnumBucketKey` whose value names a
///    status (multi-series charts grouped by status name their series after
///    the bucket value) is used as a fallback.
///
/// Status colours route exclusively through here — the palette carries no
/// tag pins, since the resolver is consulted first and already covers every
/// status tag a pin could.
Color? docketSemanticColorResolver(String? semanticTag, BucketKey? key) {
  if (semanticTag != null) {
    final taggedStatus = SemanticStatus.fromName(semanticTag);
    if (taggedStatus != null) return statusColor(taggedStatus);
  }

  final keyName = switch (key) {
    StringBucketKey(value: final v) => v,
    EnumBucketKey(value: final v) => v,
    _ => null,
  };
  if (keyName != null) {
    final keyedStatus = SemanticStatus.fromName(keyName);
    if (keyedStatus != null) return statusColor(keyedStatus);
  }

  return null;
}

/// Docket's positional series palette for buckets with no semantic meaning.
const BridgePalette docketAnalyticsPalette = BridgePalette(
  colors: AppColors.seriesPalette,
);

/// Table styling shared by every analytics table: sketchy row and column
/// dividers so the grid reads as a table, and so column boundaries are
/// visible to drag where the table is resizable (the dashboard).
const HandDrawnTable docketAnalyticsTableTemplate = HandDrawnTable(
  columns: [],
  rows: [],
  rowDividers: TableDividerStyle(
    irregularity: UIConstants.tableDividerIrregularity,
  ),
  columnDividers: TableDividerStyle(
    irregularity: UIConstants.tableDividerIrregularity,
  ),
);
