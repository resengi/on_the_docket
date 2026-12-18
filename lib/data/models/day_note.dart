import 'package:uuid/uuid.dart';

import '../../shared/utils/date_utils.dart';
import '../json_reader.dart';

class DayNote {
  DayNote({
    required this.id,
    required this.date,
    required this.content,
    required this.timestamp,
  });

  factory DayNote.create({required DateTime date, required String content}) {
    return DayNote(
      id: const Uuid().v4(),
      date: AppDateUtils.normalizeDate(date),
      content: content,
      timestamp: AppDateUtils.now(),
    );
  }

  factory DayNote.fromJson(Map<String, dynamic> json, [String path = '']) =>
      DayNote(
        id: JsonReader.string(json, 'id', path),
        date: JsonReader.date(json, 'date', path),
        content: JsonReader.text(json, 'content', path),
        timestamp: JsonReader.instant(json, 'timestamp', path),
      );

  final String id;

  /// The calendar date this note belongs to (normalized to midnight).
  final DateTime date;

  final String content;

  final DateTime timestamp;

  DayNote copyWith({
    String? id,
    DateTime? date,
    String? content,
    DateTime? timestamp,
  }) {
    return DayNote(
      id: id ?? this.id,
      date: date ?? this.date,
      content: content ?? this.content,
      timestamp: timestamp ?? this.timestamp,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'date': AppDateUtils.formatDay(date),
    'content': content,
    'timestamp': timestamp.toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is DayNote && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
