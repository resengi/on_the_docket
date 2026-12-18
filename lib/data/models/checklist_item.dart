import 'package:uuid/uuid.dart';

import '../json_reader.dart';

class ChecklistItem {
  ChecklistItem({required this.id, required this.text, this.sortOrder = 0});

  factory ChecklistItem.create({required String text, int sortOrder = 0}) {
    return ChecklistItem(
      id: const Uuid().v4(),
      text: text,
      sortOrder: sortOrder,
    );
  }

  factory ChecklistItem.fromJson(
    Map<String, dynamic> json, [
    String path = '',
  ]) => ChecklistItem(
    id: JsonReader.string(json, 'id', path),
    text: JsonReader.string(json, 'text', path),
    sortOrder: JsonReader.optionalInteger(json, 'sortOrder', path) ?? 0,
  );

  final String id;

  final String text;

  final int sortOrder;

  ChecklistItem copyWith({String? id, String? text, int? sortOrder}) {
    return ChecklistItem(
      id: id ?? this.id,
      text: text ?? this.text,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    'sortOrder': sortOrder,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChecklistItem &&
          id == other.id &&
          text == other.text &&
          sortOrder == other.sortOrder;

  @override
  int get hashCode => Object.hash(id, text, sortOrder);
}
