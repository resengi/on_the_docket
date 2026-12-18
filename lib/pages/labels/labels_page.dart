import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/task_label.dart';
import '../../data/repositories/docket_repository.dart';
import '../../shared/utils/dialog_utils.dart';
import '../../shared/utils/editor_messages.dart';
import '../../shared/utils/keyboard_utils.dart';
import '../../shared/widgets/color_swatch_picker.dart';
import '../../shared/widgets/hand_drawn_action_button.dart';
import '../../shared/widgets/label_chip.dart';
import 'labels_builder.dart';

/// The Labels page: every label in its order, each renamed and recoloured in
/// place or deleted once confirmed, and a new one added below them. Each
/// action is written as it is made.
class LabelsPage extends StatefulWidget {
  const LabelsPage({
    required this.repository,
    this.canDelete = true,
    super.key,
  });

  final DocketRepository repository;

  /// Whether a label can be deleted here. Not from inside an editor: the
  /// editor's own copy of its task or event would still name the deleted
  /// label, and its save would be refused.
  final bool canDelete;

  @override
  State<LabelsPage> createState() => _LabelsPageState();
}

class _LabelsPageState extends State<LabelsPage> {
  bool _creating = false;
  String? _editingId;
  final _nameController = TextEditingController();
  int _selectedColor = AppColors.labelColorOptions.first.toARGB32();

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _startCreate() {
    _nameController.clear();
    _selectedColor = AppColors.labelColorOptions.first.toARGB32();
    setState(() {
      _creating = true;
      _editingId = null;
    });
  }

  void _startEdit(TaskLabel label) {
    _nameController.text = label.name;
    _selectedColor = label.colorValue;
    setState(() {
      _editingId = label.id;
      _creating = false;
    });
  }

  void _closeEditor() {
    _nameController.clear();
    setState(() {
      _creating = false;
      _editingId = null;
    });
  }

  Future<void> _saveLabel() async {
    final name = _nameController.text.trim();
    if (!EditorMessages.validateLabelName(context, name)) return;

    bool success;
    if (_editingId case final id?) {
      final existing = widget.repository.getLabel(id);
      if (existing == null) {
        // The label went while its editor was open; its row went with it.
        _closeEditor();
        return;
      }
      success = await widget.repository.saveLabel(
        existing.copyWith(name: name, colorValue: _selectedColor),
      );
    } else {
      final label = await widget.repository.createLabel(
        name: name,
        colorValue: _selectedColor,
      );
      success = label != null;
    }

    if (!mounted) return;
    if (!success) {
      EditorMessages.showSaveError(context, 'label');
      return;
    }
    _closeEditor();
  }

  Future<void> _deleteLabel(TaskLabel label) async {
    final confirmed = await showConfirmation(
      context,
      title: 'Delete Label',
      message:
          'Delete "${label.name}"? The tasks and events that carry it are kept '
          'without it.',
    );
    if (!confirmed) return;
    final success = await widget.repository.deleteLabel(label.id);
    if (!success && mounted) {
      EditorMessages.showDeleteError(context, 'label');
    }
  }

  /// The name field and the colour swatches, for the label being edited or
  /// the one being added.
  Widget _editor() => _EditRow(
    controller: _nameController,
    selectedColor: _selectedColor,
    onColorChanged: (c) => setState(() => _selectedColor = c),
    onSave: _saveLabel,
    onCancel: _closeEditor,
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.backgroundPrimary,
      appBar: AppBar(
        title: const Text('Labels'),
        backgroundColor: AppColors.backgroundPrimary,
      ),
      body: LabelsBuilder(
        repository: widget.repository,
        builder: (context, labels) => ListView(
          padding: const EdgeInsets.all(UIConstants.spacingL),
          children: [
            for (final label in labels)
              if (label.id == _editingId)
                _editor()
              else
                _LabelRow(
                  label: label,
                  onEdit: () => _startEdit(label),
                  onDelete: widget.canDelete ? () => _deleteLabel(label) : null,
                ),
            if (!widget.canDelete && labels.isNotEmpty)
              const Padding(
                padding: EdgeInsets.only(top: UIConstants.spacingS),
                child: Text(
                  'To delete a label, open Labels from the Tasks tab.',
                  style: TextStyle(
                    fontSize: UIConstants.fontSizeSmall,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            if (_creating)
              _editor()
            else
              Padding(
                padding: const EdgeInsets.only(top: UIConstants.spacingS),
                child: HandDrawnActionButton(
                  label: 'Add Label',
                  icon: Icons.add,
                  onTap: _startCreate,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LabelRow extends StatelessWidget {
  const _LabelRow({
    required this.label,
    required this.onEdit,
    required this.onDelete,
  });

  final TaskLabel label;
  final VoidCallback onEdit;

  /// Null where the page offers no delete.
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: UIConstants.spacingXS),
      child: Row(
        children: [
          Container(
            width: UIConstants.swatchSize,
            height: UIConstants.swatchSize,
            decoration: BoxDecoration(
              color: label.color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: UIConstants.spacingM),
          Expanded(
            child: Text(
              label.name,
              style: const TextStyle(
                fontSize: UIConstants.fontSizeBody,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.edit, size: UIConstants.iconSizeM),
            onPressed: onEdit,
            color: AppColors.textSecondary,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(
              minWidth: UIConstants.iconButtonTapTarget,
              minHeight: UIConstants.iconButtonTapTarget,
            ),
          ),
          if (onDelete != null)
            IconButton(
              icon: const Icon(
                Icons.delete_outline,
                size: UIConstants.iconSizeM,
              ),
              onPressed: onDelete,
              color: AppColors.destructive,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(
                minWidth: UIConstants.iconButtonTapTarget,
                minHeight: UIConstants.iconButtonTapTarget,
              ),
            ),
        ],
      ),
    );
  }
}

class _EditRow extends StatelessWidget {
  const _EditRow({
    required this.controller,
    required this.selectedColor,
    required this.onColorChanged,
    required this.onSave,
    required this.onCancel,
  });

  final TextEditingController controller;
  final int selectedColor;
  final ValueChanged<int> onColorChanged;
  final VoidCallback onSave;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: UIConstants.spacingS),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  onTapOutside: KeyboardUtils.dismissOnTapOutside,
                  autofocus: true,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    hintText: AppStrings.labelName,
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => onSave(),
                ),
              ),
              const SizedBox(width: UIConstants.spacingS),
              IconButton(
                icon: const Icon(Icons.check, size: UIConstants.iconSizeL),
                onPressed: onSave,
                color: AppColors.completed,
              ),
              IconButton(
                icon: const Icon(Icons.close, size: UIConstants.iconSizeL),
                onPressed: onCancel,
                color: AppColors.textSecondary,
              ),
            ],
          ),
          const SizedBox(height: UIConstants.partGap),
          ColorSwatchPicker(
            selectedColorValue: selectedColor,
            onChanged: onColorChanged,
            swatchSize: UIConstants.swatchSizeLarge,
          ),
        ],
      ),
    );
  }
}
