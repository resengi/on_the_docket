import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/checklist_item.dart';
import '../../shared/widgets/docket_text_field.dart';

class ChecklistEditor extends StatefulWidget {
  const ChecklistEditor({
    required this.items,
    required this.onChanged,
    super.key,
  });

  final List<ChecklistItem> items;
  final ValueChanged<List<ChecklistItem>> onChanged;

  @override
  State<ChecklistEditor> createState() => _ChecklistEditorState();
}

class _ChecklistEditorState extends State<ChecklistEditor> {
  late List<ChecklistItem> _items;
  final _addController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _items = List.from(widget.items);
  }

  @override
  void didUpdateWidget(ChecklistEditor old) {
    super.didUpdateWidget(old);
    if (old.items != widget.items) _items = List.from(widget.items);
  }

  void _addItem(String text) {
    if (text.trim().isEmpty) return;
    setState(() {
      _items.add(
        ChecklistItem(
          id: const Uuid().v4(),
          text: text.trim(),
          sortOrder: _items.length,
        ),
      );
    });
    _addController.clear();
    widget.onChanged(_items);
  }

  void _removeItem(int index) {
    setState(() => _items.removeAt(index));
    widget.onChanged(_items);
  }

  void _reorder(int oldIndex, int newIndex) {
    // `onReorderItem` gives newIndex in the list without the moved item.
    setState(() {
      final item = _items.removeAt(oldIndex);
      _items.insert(newIndex, item);
      for (int i = 0; i < _items.length; i++) {
        _items[i] = _items[i].copyWith(sortOrder: i);
      }
    });
    widget.onChanged(_items);
  }

  @override
  void dispose() {
    _addController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text(
              AppStrings.checklist,
              style: TextStyle(
                fontSize: UIConstants.fontSizeBody,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            const Spacer(),
            Text(
              AppStrings.plural(_items.length, 'item'),
              style: const TextStyle(
                fontSize: UIConstants.fontSizeSmall,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
        const SizedBox(height: UIConstants.spacingS),

        // Existing items.
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: _items.length,
          onReorderItem: _reorder,
          proxyDecorator: (child, index, animation) {
            return Material(
              elevation: UIConstants.elevationRaised,
              color: Colors.transparent,
              child: child,
            );
          },
          itemBuilder: (context, index) {
            final item = _items[index];
            return _ChecklistEditorItem(
              key: ValueKey(item.id),
              item: item,
              index: index,
              onDelete: () => _removeItem(index),
            );
          },
        ),

        // Add new item.
        Row(
          children: [
            const Icon(
              Icons.add,
              size: UIConstants.iconSizeAction,
              color: AppColors.textSecondary,
            ),
            const SizedBox(width: UIConstants.spacingS),
            Expanded(
              child: DocketTextField(
                controller: _addController,
                hintText: 'Add checklist item...',
                onSubmitted: _addItem,
                seed: 'add_checklist'.hashCode,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ChecklistEditorItem extends StatelessWidget {
  const _ChecklistEditorItem({
    required this.item,
    required this.index,
    required this.onDelete,
    super.key,
  });

  final ChecklistItem item;
  final int index;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: UIConstants.spacingXXS),
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: index,
            child: const Icon(
              Icons.drag_handle,
              size: UIConstants.iconSizeAction,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(width: UIConstants.iconTextGap),
          Expanded(
            child: Text(
              item.text,
              style: const TextStyle(
                fontSize: UIConstants.fontSizeBody,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(
              Icons.close,
              size: UIConstants.iconSizeM,
              color: AppColors.textSecondary,
            ),
            onPressed: onDelete,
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
