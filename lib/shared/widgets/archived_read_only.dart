import 'package:material_ui/material_ui.dart';

import '../../core/constants/ui_constants.dart';
import '../../data/models/definition_base.dart';
import '../utils/editor_messages.dart';

/// The editor's fields while the definition is archived: greyed and
/// unresponsive, and a tap on them shows the rule's message. Live otherwise.
/// The archive section sits outside this shell.
class ArchivedReadOnly extends StatelessWidget {
  const ArchivedReadOnly({
    required this.definition,
    required this.child,
    super.key,
  });

  /// The stored definition being edited; null while creating.
  final DefinitionBase? definition;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final d = definition;
    if (d == null || !d.isArchived) {
      return child;
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => EditorMessages.refuseArchived(context, d),
      child: IgnorePointer(
        child: Opacity(
          opacity: UIConstants.opacityInactiveSection,
          child: child,
        ),
      ),
    );
  }
}
