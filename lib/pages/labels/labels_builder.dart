import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/models/task_label.dart';
import '../../data/repositories/docket_repository.dart';

/// Builds with the repository's labels in their order, and again whenever a
/// label is added, changed or deleted: by this app's own writes, a restore or
/// a reset.
class LabelsBuilder extends StatefulWidget {
  const LabelsBuilder({
    required this.repository,
    required this.builder,
    super.key,
  });

  final DocketRepository repository;
  final Widget Function(BuildContext context, List<TaskLabel> labels) builder;

  @override
  State<LabelsBuilder> createState() => _LabelsBuilderState();
}

class _LabelsBuilderState extends State<LabelsBuilder> {
  late final StreamSubscription<DataChangeEvent> _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = widget.repository.dataChangedStream.listen((event) {
      if (event.type == DataChangeType.label ||
          event.type == DataChangeType.bulk) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, widget.repository.getAllLabels());
}
