import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';
import '../utils/field_change.dart';

/// Renders [FieldChange] rows: scalar rows as `field: before → after`
/// with the old value struck through, list rows as add/remove/edit item
/// deltas — inline for a single delta, grouped under the field name for
/// several.
///
/// Caller owns any container/card decoration. This widget is a plain
/// column of rows so it can be embedded anywhere — inside an
/// [AlertDialog] content area, a card, etc.
class FieldChangeList extends StatelessWidget {
  const FieldChangeList({required this.changes, super.key});

  final List<FieldChange> changes;

  static const _rowStyle = TextStyle(
    fontSize: UIConstants.fontSizeSmall,
    color: AppColors.textPrimary,
  );
  static const _fieldStyle = TextStyle(
    fontWeight: FontWeight.w600,
    color: AppColors.textSecondary,
  );
  static const _removedStyle = TextStyle(
    decoration: TextDecoration.lineThrough,
    color: AppColors.textSecondary,
  );
  static const _noneStyle = TextStyle(
    fontStyle: FontStyle.italic,
    color: AppColors.textSecondary,
  );

  @override
  Widget build(BuildContext context) {
    if (changes.isEmpty) {
      return const Text(
        'No visible field changes',
        style: TextStyle(
          fontSize: UIConstants.fontSizeSmall,
          color: AppColors.textSecondary,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [for (final change in changes) ..._buildChange(change)],
    );
  }

  List<Widget> _buildChange(FieldChange change) {
    switch (change) {
      case ValueChange():
        return [
          _row([
            TextSpan(text: '${change.field}: ', style: _fieldStyle),
            _endSpan(change.before, removed: true),
            const TextSpan(text: ' → '),
            _endSpan(change.after, removed: false),
          ]),
        ];
      case ListChange(deltas: [final only]):
        return [
          _row([
            TextSpan(text: '${change.field}: ', style: _fieldStyle),
            ..._deltaSpans(only),
          ]),
        ];
      case ListChange():
        return [
          _row([TextSpan(text: change.field, style: _fieldStyle)]),
          for (final delta in change.deltas)
            _row(_deltaSpans(delta), indent: UIConstants.spacingM),
        ];
    }
  }

  /// Spans for one end of a scalar change: a styled "none" placeholder
  /// when the value is null, otherwise the value (struck through on the
  /// removed side).
  TextSpan _endSpan(String? value, {required bool removed}) {
    if (value == null) return const TextSpan(text: 'none', style: _noneStyle);
    return TextSpan(text: value, style: removed ? _removedStyle : null);
  }

  List<TextSpan> _deltaSpans(ItemDelta delta) {
    switch (delta) {
      case ItemAdded(:final label):
        return [TextSpan(text: '+ $label')];
      case ItemRemoved(:final label):
        return [
          const TextSpan(text: '− '),
          TextSpan(text: label, style: _removedStyle),
        ];
      case ItemEdited(:final before, :final after):
        return [
          TextSpan(text: before, style: _removedStyle),
          const TextSpan(text: ' → '),
          TextSpan(text: after),
        ];
    }
  }

  Widget _row(List<TextSpan> spans, {double indent = 0}) {
    return Padding(
      padding: EdgeInsets.only(bottom: UIConstants.spacingXS, left: indent),
      child: Text.rich(TextSpan(style: _rowStyle, children: spans)),
    );
  }
}
