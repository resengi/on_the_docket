import 'package:uuid/uuid.dart';

import '../../shared/utils/date_utils.dart';
import '../json_reader.dart';

class TaskLabel {
  TaskLabel({
    required this.id,
    required this.name,
    required this.colorValue,
    required this.createdAt,
    this.sortOrder = 0,
  });

  factory TaskLabel.create({
    required String name,
    required int colorValue,
    int sortOrder = 0,
  }) {
    return TaskLabel(
      id: const Uuid().v4(),
      name: name,
      colorValue: colorValue,
      sortOrder: sortOrder,
      createdAt: AppDateUtils.now(),
    );
  }

  /// The name a document states is trimmed, and refused with [nameProblem]'s
  /// sentence when absent or blank.
  factory TaskLabel.fromJson(Map<String, dynamic> json, [String path = '']) {
    final name = JsonReader.optionalText(json, 'name', path);
    if (nameProblem(name) case final problem?) {
      throw FormatException('${JsonReader.at(path, 'name')}: $problem');
    }
    return TaskLabel(
      id: JsonReader.string(json, 'id', path),
      name: name!,
      colorValue: JsonReader.integer(json, 'colorValue', path),
      sortOrder: JsonReader.optionalInteger(json, 'sortOrder', path) ?? 0,
      createdAt: JsonReader.instant(json, 'createdAt', path),
    );
  }

  /// The name rule: a label has a name. Its sentence when [name] breaks it,
  /// else null. Consulted by the forms that name a label, by the repository
  /// where a label's write is accepted, and by [TaskLabel.fromJson].
  static String? nameProblem(String? name) =>
      name == null || name.trim().isEmpty ? 'A label name is needed' : null;

  final String id;

  final String name;

  /// The ARGB colour, read as a `Color` through `TaskLabelColor.color`.
  final int colorValue;

  final int sortOrder;

  final DateTime createdAt;

  TaskLabel copyWith({
    String? id,
    String? name,
    int? colorValue,
    int? sortOrder,
    DateTime? createdAt,
  }) {
    return TaskLabel(
      id: id ?? this.id,
      name: name ?? this.name,
      colorValue: colorValue ?? this.colorValue,
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'colorValue': colorValue,
    'sortOrder': sortOrder,
    'createdAt': createdAt.toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is TaskLabel && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
