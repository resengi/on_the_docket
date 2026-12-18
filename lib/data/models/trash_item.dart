import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../json_reader.dart';
import 'definition_base.dart';
import 'event_definition.dart';
import 'occurrence_records.dart';
import 'occurrence_state.dart';
import 'task_definition.dart';

/// A whole task or event in the Trash: its definition and every record it
/// owned, as one stored bundle, with the bundle's size in bytes; a one-off and
/// the archived series it was made from go together as one row. The row has its
/// own [id]; [itemId] is the first item's, and the same item can be in the
/// Trash more than once.
final class TrashItem {
  const TrashItem({
    required this.id,
    required this.itemId,
    required this.kind,
    required this.title,
    required this.deletedAt,
    required this.sizeBytes,
    required this.payload,
  });

  /// The bundles of [items] (each a definition with its records; the
  /// first is the one the row is listed as), deleted at [deletedAt],
  /// listed under [title] (the title in force when it was deleted): a new row,
  /// or the row [id] written again.
  factory TrashItem.of(
    List<TrashBundle> items, {
    required String title,
    required DateTime deletedAt,
    String? id,
  }) {
    final first = items.first.definition;
    final payload = jsonEncode({
      'items': [
        for (final b in items)
          {
            'definition': b.definition.toJson(),
            'records': [for (final r in b.records) r.toJson()],
          },
      ],
    });
    return TrashItem(
      id: id ?? const Uuid().v4(),
      itemId: first.id,
      kind: switch (first) {
        TaskDefinition() => OccurrenceKind.task,
        EventDefinition() => OccurrenceKind.event,
        _ => throw ArgumentError(
          'unknown definition kind: ${first.runtimeType}',
        ),
      },
      title: title,
      deletedAt: deletedAt,
      sizeBytes: utf8.encode(payload).length,
      payload: payload,
    );
  }

  factory TrashItem.fromJson(Map<String, dynamic> json, [String path = '']) {
    final payload = JsonReader.string(json, 'payload', path);
    return TrashItem(
      id: JsonReader.string(json, 'id', path),
      itemId: JsonReader.string(json, 'itemId', path),
      kind: JsonReader.enumName(json, 'kind', OccurrenceKind.values, path),
      title: OccurrenceFields.readTitle(json, 'title', path),
      deletedAt: JsonReader.instant(json, 'deletedAt', path),
      sizeBytes: utf8.encode(payload).length,
      payload: payload,
    );
  }

  final String id;
  final String itemId;
  final OccurrenceKind kind;
  final String title;
  final DateTime deletedAt;

  /// [payload]'s size in UTF-8 bytes, measured where a row is made from its
  /// payload ([TrashItem.of], [TrashItem.fromJson]) and stored with it.
  final int sizeBytes;

  /// JSON: `{items: [{definition, records}]}` in the full backup's
  /// per-row shapes; every item of the row is of [kind].
  final String payload;

  /// The ids of the stored definitions, read from the payload alone: the move's
  /// own event and undo name them. The rows themselves are decoded on their way
  /// out of the Trash, in the repository.
  Set<String> get definitionIds => {
    for (final (i, b) in _decodeBundles(payload).indexed)
      JsonReader.string(b.definition, 'id', 'payload.items[$i].definition'),
  };

  /// The stored definitions and their records, decoded from the payload; a
  /// problem names its field under `payload`.
  List<TrashBundle> get bundles => [
    for (final (i, b) in _decodeBundles(payload).indexed)
      switch (kind) {
        OccurrenceKind.task => TrashBundle(
          TaskDefinition.fromJson(b.definition, 'payload.items[$i].definition'),
          [
            for (final (j, r) in b.records.indexed)
              TaskOccurrenceRecord.fromJson(r, 'payload.items[$i].records[$j]'),
          ],
        ),
        OccurrenceKind.event => TrashBundle(
          EventDefinition.fromJson(
            b.definition,
            'payload.items[$i].definition',
          ),
          [
            for (final (j, r) in b.records.indexed)
              EventOccurrenceRecord.fromJson(
                r,
                'payload.items[$i].records[$j]',
              ),
          ],
        ),
      },
  ];

  /// Every item's two parts as decoded JSON.
  static List<
    ({Map<String, dynamic> definition, List<Map<String, dynamic>> records})
  >
  _decodeBundles(String payload) {
    final map = JsonReader.element(jsonDecode(payload), 'payload');
    return [
      for (final (i, item) in JsonReader.list(map, 'items', 'payload').indexed)
        () {
          final m = JsonReader.element(item, 'payload.items[$i]');
          return (
            definition: JsonReader.map(m, 'definition', 'payload.items[$i]'),
            records: [
              for (final (j, r) in JsonReader.list(
                m,
                'records',
                'payload.items[$i]',
              ).indexed)
                JsonReader.element(r, 'payload.items[$i].records[$j]'),
            ],
          );
        }(),
    ];
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'itemId': itemId,
    'kind': kind.name,
    'title': title,
    'deletedAt': deletedAt.toIso8601String(),
    'payload': payload,
  };
}

/// One definition with the records it owns, as the Trash stores it.
final class TrashBundle {
  const TrashBundle(this.definition, this.records);

  final DefinitionBase definition;
  final List<OccurrenceRecord> records;
}
