import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/repositories/docket_repository.dart';
import '../../shared/utils/editor_messages.dart';
import '../../shared/utils/keyboard_utils.dart';
import '../../shared/widgets/color_swatch_picker.dart';
import '../../shared/widgets/label_chip.dart';
import 'labels_builder.dart';
import 'labels_page.dart';

/// What the picker sheet returns: a label's id, or none chosen (`id`
/// null). The sheet dismissed returns nothing at all.
typedef LabelPick = ({String? id});

/// A form's label field: the label chosen, or "None", and the picker sheet a
/// tap on it opens. The field shows the label as the repository holds it.
class LabelSelector extends StatelessWidget {
  const LabelSelector({
    required this.repository,
    required this.selectedLabelId,
    required this.onChanged,
    super.key,
  });

  final DocketRepository repository;
  final String? selectedLabelId;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          AppStrings.label,
          style: TextStyle(
            fontSize: UIConstants.fontSizeBody,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: UIConstants.spacingS),
        InkWell(
          onTap: () => _showLabelPicker(context),
          borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: UIConstants.spacingM,
              vertical: UIConstants.spacingSM,
            ),
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.borderSubtle),
              borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
            ),
            child: LabelsBuilder(
              repository: repository,
              builder: (context, _) => _selection(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _selection() {
    final selected = selectedLabelId != null
        ? repository.getLabel(selectedLabelId!)
        : null;
    return Row(
      children: [
        if (selected != null) ...[
          Container(
            width: UIConstants.swatchSizeSmall,
            height: UIConstants.swatchSizeSmall,
            decoration: BoxDecoration(
              color: selected.color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: UIConstants.spacingS),
          Expanded(
            child: Text(
              selected.name,
              style: const TextStyle(
                fontSize: UIConstants.fontSizeBody,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: UIConstants.iconSizeM),
            onPressed: () => onChanged(null),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(
              minWidth: UIConstants.iconButtonTapTarget,
              minHeight: UIConstants.iconButtonTapTarget,
            ),
            color: AppColors.textSecondary,
          ),
        ] else ...[
          const Expanded(
            child: Text(
              AppStrings.none,
              style: TextStyle(
                fontSize: UIConstants.fontSizeBody,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          const Icon(
            Icons.chevron_right,
            size: UIConstants.iconSizeAction,
            color: AppColors.textSecondary,
          ),
        ],
      ],
    );
  }

  Future<void> _showLabelPicker(BuildContext context) async {
    final pick = await showModalBottomSheet<LabelPick>(
      context: context,
      // The sheet sizes itself: it stands above the keyboard while a label is
      // being named.
      isScrollControlled: true,
      builder: (context) => _LabelPickerSheet(
        selectedId: selectedLabelId,
        repository: repository,
      ),
    );
    if (pick != null) {
      onChanged(pick.id);
    }
  }
}

/// The picker: "None" and every label, scrolling when they are many, and
/// below them the two ways to more labels, which stay in view: one names a
/// new label here and picks it, the other opens the Labels page.
class _LabelPickerSheet extends StatefulWidget {
  const _LabelPickerSheet({required this.selectedId, required this.repository});

  final String? selectedId;
  final DocketRepository repository;

  @override
  State<_LabelPickerSheet> createState() => _LabelPickerSheetState();
}

class _LabelPickerSheetState extends State<_LabelPickerSheet> {
  /// The most of the screen's height the sheet takes above the keyboard: what
  /// Material gives a bottom sheet that does not size itself.
  static const _maxHeightFraction = 9 / 16;

  bool _creating = false;
  final _nameController = TextEditingController();
  int _selectedColorValue = AppColors.labelColorOptions.first.toARGB32();

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _createLabel() async {
    final name = _nameController.text.trim();
    if (!EditorMessages.validateLabelName(context, name)) return;

    final label = await widget.repository.createLabel(
      name: name,
      colorValue: _selectedColorValue,
    );
    if (label == null) {
      if (mounted) EditorMessages.showSaveError(context, 'label');
      return;
    }
    if (mounted) Navigator.pop(context, (id: label.id));
  }

  /// The Labels page over the sheet, without delete: the form beneath still
  /// holds its own copy of the task or event.
  Future<void> _manageLabels() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          LabelsPage(repository: widget.repository, canDelete: false),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: media.size.height * _maxHeightFraction,
          ),
          child: Padding(
            padding: const EdgeInsets.all(UIConstants.spacingL),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Select Label',
                  style: TextStyle(
                    fontSize: UIConstants.fontSizeMedium,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: UIConstants.spacingM),
                Flexible(child: _choices()),
                const Divider(),
                if (_creating) ..._newLabelForm() else _moreLabels(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _choices() => LabelsBuilder(
    repository: widget.repository,
    builder: (context, labels) => ListView(
      shrinkWrap: true,
      children: [
        ListTile(
          dense: true,
          title: const Text(AppStrings.none),
          onTap: () => Navigator.pop(context, (id: null)),
          selected: widget.selectedId == null,
        ),
        for (final label in labels)
          ListTile(
            dense: true,
            leading: Container(
              width: UIConstants.swatchSizeMedium,
              height: UIConstants.swatchSizeMedium,
              decoration: BoxDecoration(
                color: label.color,
                shape: BoxShape.circle,
              ),
            ),
            title: Text(label.name),
            selected: label.id == widget.selectedId,
            onTap: () => Navigator.pop(context, (id: label.id)),
          ),
      ],
    ),
  );

  Widget _moreLabels() => SizedBox(
    width: double.infinity,
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      children: [
        TextButton.icon(
          icon: const Icon(Icons.add, size: UIConstants.iconSizeAction),
          label: const Text('Create New Label'),
          onPressed: () => setState(() => _creating = true),
        ),
        TextButton.icon(
          icon: const Icon(Icons.edit, size: UIConstants.iconSizeAction),
          label: const Text('Manage labels'),
          onPressed: _manageLabels,
        ),
      ],
    ),
  );

  List<Widget> _newLabelForm() => [
    TextField(
      controller: _nameController,
      onTapOutside: KeyboardUtils.dismissOnTapOutside,
      autofocus: true,
      textCapitalization: TextCapitalization.sentences,
      decoration: const InputDecoration(
        hintText: AppStrings.labelName,
        isDense: true,
      ),
    ),
    const SizedBox(height: UIConstants.spacingS),
    ColorSwatchPicker(
      selectedColorValue: _selectedColorValue,
      onChanged: (value) => setState(() => _selectedColorValue = value),
    ),
    const SizedBox(height: UIConstants.spacingS),
    Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton(
          onPressed: () => setState(() => _creating = false),
          child: const Text(AppStrings.cancel),
        ),
        const SizedBox(width: UIConstants.spacingS),
        FilledButton(onPressed: _createLabel, child: const Text('Create')),
      ],
    ),
  ];
}
