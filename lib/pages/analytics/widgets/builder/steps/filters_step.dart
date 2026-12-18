import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/constants/app_colors.dart';
import '../../../../../core/constants/app_strings.dart';
import '../../../../../core/constants/ui_constants.dart';
import '../../../../../shared/utils/date_utils.dart';
import '../../../../../shared/utils/keyboard_utils.dart';
import '../builder_compatibility.dart';
import '../widget_builder_state.dart';

/// Step 3: add filters.
///
/// All filters are AND-combined. The user can skip
/// this step entirely if they want every record. Each existing filter
/// is shown as a row with a remove button. The "Add filter" button
/// opens a bottom sheet ([_AddFilterSheet]) that walks through field →
/// operator → value selection.
///
/// Internal helpers in this file:
///   - [_FilterRow]: a single filter shown as `field op value` with a
///     remove button.
///   - [_AddFilterSheet] / [_AddFilterSheetState]: the modal that
///     constructs a new [Filter] from user input.

/// Product copy for filter operators. Used by both the operator
/// dropdown in the add-filter sheet and the filter row in the list.
/// Centralized so the two sites can never drift and render the same
/// operator two different ways (e.g. a raw enum name like
/// `lessThanOrEqual` in one place and a math symbol like `≤` in the
/// other).
String filterOperatorLabel(FilterOperator op) {
  switch (op) {
    case FilterOperator.equals:
      return 'equals';
    case FilterOperator.notEquals:
      return 'does not equal';
    case FilterOperator.lessThan:
      return 'is less than';
    case FilterOperator.lessThanOrEqual:
      return 'is at most';
    case FilterOperator.greaterThan:
      return 'is greater than';
    case FilterOperator.greaterThanOrEqual:
      return 'is at least';
    case FilterOperator.inList:
      return 'is one of';
  }
}

/// Product copy for field types: shown beside a field's name in the
/// filters step's field dropdown and under it in the group-by step's
/// secondary breakdown.
String fieldTypeLabel(FieldType t) {
  switch (t) {
    case FieldType.string:
      return 'text';
    case FieldType.integer:
      return 'whole number';
    case FieldType.double:
      return 'number';
    case FieldType.boolean:
      return 'true/false';
    case FieldType.dateTime:
      return 'date';
    case FieldType.duration:
      return 'duration';
    case FieldType.enumeration:
      return 'choice';
  }
}

class FiltersStep extends StatelessWidget {
  const FiltersStep({
    required this.state,
    required this.sources,
    required this.onChanged,
    super.key,
  });

  final WidgetBuilderState state;
  final List<SourceDef> sources;
  final VoidCallback onChanged;

  SourceDef get source =>
      sources.firstWhere((s) => s.sourceId == state.sourceId);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Narrow down which records the widget includes. All filters '
          'are AND-combined. Skip this step if you want every record.',
          style: TextStyle(
            fontSize: UIConstants.fontSizeBody,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: UIConstants.spacingL),
        for (int i = 0; i < state.filters.length; i++)
          _FilterRow(
            filter: state.filters[i],
            source: source,
            onRemove: () {
              state.filters.removeAt(i);
              state.resetBelow(3);
              onChanged();
            },
          ),
        const SizedBox(height: UIConstants.spacingS),
        OutlinedButton.icon(
          onPressed: () => _showAddFilter(context),
          icon: const Icon(Icons.add, size: UIConstants.iconSizeM),
          label: const Text(AppStrings.addFilter),
        ),
      ],
    );
  }

  void _showAddFilter(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _AddFilterSheet(
        source: source,
        onAdd: (filter) {
          state.filters.add(filter);
          state.resetBelow(3);
          onChanged();
        },
      ),
    );
  }
}

class _FilterRow extends StatelessWidget {
  const _FilterRow({
    required this.filter,
    required this.source,
    required this.onRemove,
  });

  final Filter filter;
  final SourceDef source;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final field = source.fieldById(filter.fieldRef.fieldId);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: UIConstants.spacingXS),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${field?.displayName ?? filter.fieldRef.fieldId}  '
              '${filterOperatorLabel(filter.operator)}  '
              '${_valueLabel(filter.value)}',
              style: const TextStyle(fontSize: UIConstants.fontSizeBody),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: UIConstants.iconSizeAction),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }

  String _valueLabel(TypedValue v) => switch (v) {
    DateTimeValue(:final value) => AppDateUtils.formatShortDate(value),
    _ => v.raw?.toString() ?? '—',
  };
}

class _AddFilterSheet extends StatefulWidget {
  const _AddFilterSheet({required this.source, required this.onAdd});

  final SourceDef source;
  final void Function(Filter) onAdd;

  @override
  State<_AddFilterSheet> createState() => _AddFilterSheetState();
}

class _AddFilterSheetState extends State<_AddFilterSheet> {
  FieldDef? _field;
  FilterOperator? _op;

  /// Current value, already in `TypedValue` form. Per-type editors
  /// construct this directly — there is no intermediate string to
  /// parse on Add, and therefore no silent parse failures: field-aware
  /// editors make invalid input impossible to construct.
  TypedValue? _value;

  @override
  Widget build(BuildContext context) {
    final filterableFields = widget.source.fields
        .where((f) => f.filterable)
        .toList();

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          UIConstants.spacingXL,
          UIConstants.spacingL,
          UIConstants.spacingXL,
          MediaQuery.of(context).viewInsets.bottom + UIConstants.spacingXL,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              AppStrings.addFilter,
              style: TextStyle(
                fontSize: UIConstants.fontSizeSheetTitle,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: UIConstants.spacingM),
            DropdownButtonFormField<FieldDef>(
              initialValue: _field,
              decoration: const InputDecoration(labelText: 'Field'),
              items: [
                for (final f in filterableFields)
                  DropdownMenuItem(
                    value: f,
                    child: Text(
                      '${f.displayName}  ·  ${fieldTypeLabel(f.fieldType)}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (f) => setState(() {
                _field = f;
                _op = null;
                _value = null;
              }),
            ),
            const SizedBox(height: UIConstants.spacingM),
            if (_field != null)
              DropdownButtonFormField<FilterOperator>(
                initialValue: _op,
                decoration: const InputDecoration(labelText: 'Operator'),
                items: [
                  for (final op in BuilderCompatibility.filterOperatorsFor(
                    _field!.fieldType,
                  ))
                    DropdownMenuItem(
                      value: op,
                      child: Text(filterOperatorLabel(op)),
                    ),
                ],
                onChanged: (op) => setState(() => _op = op),
              ),
            const SizedBox(height: UIConstants.spacingM),
            if (_field != null && _op != null) _buildValueEditor(_field!),
            const SizedBox(height: UIConstants.spacingL),
            FilledButton(
              onPressed: _canAdd ? _add : null,
              child: const Text(AppStrings.add),
            ),
          ],
        ),
      ),
    );
  }

  /// Single dispatch from `FieldType` to a per-type editor.
  Widget _buildValueEditor(FieldDef field) {
    switch (field.fieldType) {
      case FieldType.string:
        return _StringEditor(
          initial: _stringOf(_value),
          onChanged: (v) => setState(() {
            _value = v.isEmpty ? null : StringValue(v);
          }),
        );
      case FieldType.enumeration:
        // A `FieldDef` lists no values to pick from: an enum's value is
        // typed.
        return _StringEditor(
          initial: _stringOf(_value),
          label: 'Value (exact match)',
          onChanged: (v) => setState(() {
            _value = v.isEmpty ? null : EnumValue(v);
          }),
        );
      case FieldType.integer:
        return _NumericEditor(
          initial: _value is IntValue ? '${(_value as IntValue).value}' : '',
          decimal: false,
          onChanged: (text) => setState(() {
            final n = int.tryParse(text);
            _value = n == null ? null : IntValue(n);
          }),
        );
      case FieldType.double:
        return _NumericEditor(
          initial: _value is DoubleValue
              ? '${(_value as DoubleValue).value}'
              : '',
          decimal: true,
          onChanged: (text) => setState(() {
            final n = double.tryParse(text);
            _value = n == null ? null : DoubleValue(n);
          }),
        );
      case FieldType.boolean:
        return _BooleanEditor(
          value: _value is BoolValue ? (_value as BoolValue).value : null,
          onChanged: (b) => setState(() => _value = BoolValue(b)),
        );
      case FieldType.dateTime:
        return _DateEditor(
          value: _value is DateTimeValue
              ? (_value as DateTimeValue).value
              : null,
          onChanged: (d) => setState(() => _value = DateTimeValue(d)),
        );
      case FieldType.duration:
        return _DurationEditor(
          minutes: _value is DurationValue
              ? (_value as DurationValue).value.inMinutes
              : null,
          onChanged: (mins) => setState(() {
            _value = mins == null
                ? null
                : DurationValue(Duration(minutes: mins));
          }),
        );
    }
  }

  String _stringOf(TypedValue? v) {
    if (v is StringValue) return v.value;
    if (v is EnumValue) return v.value;
    return '';
  }

  bool get _canAdd => _field != null && _op != null && _value != null;

  void _add() {
    widget.onAdd(Filter(fieldRef: _field!.ref, operator: _op!, value: _value!));
    Navigator.of(context).pop();
  }
}

// ── Per-type value editors ─────────────────────────────────────────────
//
// Each editor is intentionally tiny and purpose-built. They share no
// abstract base because there's nothing meaningful to share — the
// signature shape is not enough surface to justify a base class. The
// dispatch in `_buildValueEditor` is the only place that knows about
// all of them.

class _StringEditor extends StatefulWidget {
  const _StringEditor({
    required this.initial,
    required this.onChanged,
    this.label = AppStrings.value,
  });
  final String initial;
  final String label;
  final ValueChanged<String> onChanged;

  @override
  State<_StringEditor> createState() => _StringEditorState();
}

class _StringEditorState extends State<_StringEditor> {
  late final TextEditingController _controller;
  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      onTapOutside: KeyboardUtils.dismissOnTapOutside,
      decoration: InputDecoration(labelText: widget.label),
      onChanged: widget.onChanged,
    );
  }
}

class _NumericEditor extends StatefulWidget {
  const _NumericEditor({
    required this.initial,
    required this.decimal,
    required this.onChanged,
  });
  final String initial;
  final bool decimal;
  final ValueChanged<String> onChanged;

  @override
  State<_NumericEditor> createState() => _NumericEditorState();
}

class _NumericEditorState extends State<_NumericEditor> {
  late final TextEditingController _controller;
  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      onTapOutside: KeyboardUtils.dismissOnTapOutside,
      decoration: const InputDecoration(labelText: AppStrings.value),
      keyboardType: TextInputType.numberWithOptions(
        decimal: widget.decimal,
        signed: true,
      ),
      onChanged: widget.onChanged,
    );
  }
}

class _BooleanEditor extends StatelessWidget {
  const _BooleanEditor({required this.value, required this.onChanged});
  final bool? value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: UIConstants.spacingS,
      children: [
        ChoiceChip(
          label: const Text('True'),
          selected: value == true,
          onSelected: (_) => onChanged(true),
        ),
        ChoiceChip(
          label: const Text('False'),
          selected: value == false,
          onSelected: (_) => onChanged(false),
        ),
      ],
    );
  }
}

class _DateEditor extends StatelessWidget {
  const _DateEditor({required this.value, required this.onChanged});
  final DateTime? value;
  final ValueChanged<DateTime> onChanged;

  @override
  Widget build(BuildContext context) {
    final label = value == null
        ? 'Pick a date'
        : AppDateUtils.formatShortDate(value!);
    return OutlinedButton.icon(
      icon: const Icon(Icons.calendar_today, size: UIConstants.iconSizeM),
      label: Text(label),
      onPressed: () async {
        final bounds = AppDateUtils.pickerBounds();
        final picked = await showDatePicker(
          context: context,
          initialDate: value ?? AppDateUtils.today,
          firstDate: bounds.first,
          lastDate: bounds.last,
        );
        if (picked != null) onChanged(picked);
      },
    );
  }
}

class _DurationEditor extends StatefulWidget {
  const _DurationEditor({required this.minutes, required this.onChanged});
  final int? minutes;
  final ValueChanged<int?> onChanged;

  @override
  State<_DurationEditor> createState() => _DurationEditorState();
}

class _DurationEditorState extends State<_DurationEditor> {
  late final TextEditingController _controller;
  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.minutes?.toString() ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      onTapOutside: KeyboardUtils.dismissOnTapOutside,
      decoration: const InputDecoration(
        labelText: 'Minutes',
        helperText: 'Enter duration in whole minutes',
      ),
      keyboardType: TextInputType.number,
      onChanged: (text) {
        final n = int.tryParse(text);
        widget.onChanged(n);
      },
    );
  }
}
