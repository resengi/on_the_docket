/// The vocabulary of occurrence state shared by definitions, series rules,
/// occurrence records, and the projector: the time
/// mode of an occurrence ([OccurrenceTiming]), the fields an occurrence
/// resolves ([OccurrenceFields]), and the intents a user can express about
/// one occurrence or about a series from an anchor forward
/// ([OccurrenceIntents]).
///
/// Pure Dart: no Flutter imports, safe in isolates.
library;

import '../../shared/utils/date_utils.dart';
import '../json_reader.dart';
import 'checklist_item.dart';
import 'reminder.dart';

// ── Timing ────────────────────────────────────────────────────────────────

/// Minutes in a calendar day.
const int minutesPerDay = 1440;

/// The time mode of an occurrence, with the length that belongs to the
/// mode: a timed occurrence has a start clock and a wall-clock duration,
/// zero for a point in time (a task's due time) and free to
/// exceed one day; an all-day occurrence has a calendar-day span (0 =
/// single day). There is no start-only or end-only timed state and no
/// negative duration — the constructor rejects it.
sealed class OccurrenceTiming {
  const OccurrenceTiming();

  /// [path] names the timing in a problem (`timing`).
  factory OccurrenceTiming.fromJson(
    Map<String, dynamic> json, [
    String path = '',
  ]) => JsonReader.guarded(
    path,
    () => switch (JsonReader.string(json, 'mode', path)) {
      'timed' => TimedTiming(
        startMinutes: JsonReader.integer(json, 'startMinutes', path),
        durationMinutes: JsonReader.integer(json, 'durationMinutes', path),
        zone: readZone(json, path),
      ),
      'allDay' => AllDayTiming(
        spanDays: JsonReader.integer(json, 'spanDays', path),
      ),
      _ => throw FormatException(
        '${JsonReader.at(path, 'mode')}: must be timed or allDay',
      ),
    },
  );

  /// A `zone` field: absent for a floating clock, else a name the
  /// time-zone database knows (an unknown name is a problem).
  static String? readZone(Map<String, dynamic> json, String path) {
    final zone = JsonReader.optionalString(json, 'zone', path);
    if (zone != null && !AppDateUtils.isKnownZone(zone)) {
      throw FormatException(
        '${JsonReader.at(path, 'zone')}: "$zone" is not a known time zone',
      );
    }
    return zone;
  }

  bool get isAllDay => this is AllDayTiming;

  /// A point in time: a timed value of zero length, an all-day value of zero
  /// span. A task's time is one.
  bool get isPoint;

  /// Days after the start day on which the occurrence ends: the span for
  /// all-day, and the day the end instant falls on for timed (an end
  /// exactly at midnight belongs to the day it closes).
  int get endDayOffset;

  Map<String, dynamic> toJson();
}

/// A timed occurrence: [startMinutes] since midnight (0–1439) of the day's
/// clock, and a wall-clock [durationMinutes] (0 is a point in time: a task's
/// due time). The clock is read in [zone] (an IANA name, the device's at
/// creation) or, with no zone, in whatever zone the device is in — a floating
/// time. The end is exclusive: an end at midnight closes the start day.
/// Instants are derived from the clock and the zone.
final class TimedTiming extends OccurrenceTiming {
  TimedTiming({
    required this.startMinutes,
    required this.durationMinutes,
    required this.zone,
  }) {
    if (startMinutes < 0 || startMinutes >= minutesPerDay) {
      throw ArgumentError.value(startMinutes, 'startMinutes', 'must be 0-1439');
    }
    if (durationMinutes < 0) {
      throw ArgumentError.value(
        durationMinutes,
        'durationMinutes',
        'must be >= 0',
      );
    }
  }

  final int startMinutes;
  final int durationMinutes;

  /// The IANA zone the clock is read in; null for a floating clock.
  final String? zone;

  bool get isFloating => zone == null;

  /// A point in time: the start is the end.
  @override
  bool get isPoint => durationMinutes == 0;

  /// Minutes from the start day's midnight to the end; may exceed
  /// [minutesPerDay].
  int get endTotalMinutes => startMinutes + durationMinutes;

  @override
  int get endDayOffset => isPoint ? 0 : (endTotalMinutes - 1) ~/ minutesPerDay;

  /// The end clock on its own day, in (0, 1440]: an end at midnight is
  /// 1440, the close of the day it belongs to; a point's end is its start.
  int get endMinutes =>
      isPoint ? startMinutes : (endTotalMinutes - 1) % minutesPerDay + 1;

  TimedTiming copyWith({
    int? startMinutes,
    int? durationMinutes,
    String? zone,
  }) => TimedTiming(
    startMinutes: startMinutes ?? this.startMinutes,
    durationMinutes: durationMinutes ?? this.durationMinutes,
    zone: zone ?? this.zone,
  );

  @override
  Map<String, dynamic> toJson() => {
    'mode': 'timed',
    'startMinutes': startMinutes,
    'durationMinutes': durationMinutes,
    if (zone != null) 'zone': zone,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimedTiming &&
          startMinutes == other.startMinutes &&
          durationMinutes == other.durationMinutes &&
          zone == other.zone;

  @override
  int get hashCode =>
      Object.hash(TimedTiming, startMinutes, durationMinutes, zone);

  @override
  String toString() =>
      'TimedTiming($startMinutes, $durationMinutes min, ${zone ?? 'floating'})';
}

/// An all-day occurrence spanning [spanDays] days after its start day
/// (0 = a single day).
final class AllDayTiming extends OccurrenceTiming {
  AllDayTiming({this.spanDays = 0}) {
    if (spanDays < 0) {
      throw ArgumentError.value(spanDays, 'spanDays', 'must be >= 0');
    }
  }

  final int spanDays;

  @override
  bool get isPoint => spanDays == 0;

  @override
  int get endDayOffset => spanDays;

  @override
  Map<String, dynamic> toJson() => {'mode': 'allDay', 'spanDays': spanDays};

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AllDayTiming && spanDays == other.spanDays;

  @override
  int get hashCode => Object.hash(AllDayTiming, spanDays);

  @override
  String toString() => 'AllDayTiming($spanDays days)';
}

// ── Fields ────────────────────────────────────────────────────────────────

/// A field an occurrence resolves and a user can pin — at one anchor or from an
/// anchor forward. [location] exists on events only; [checklist] on tasks only;
/// the rest on both kinds ([OccurrenceFields.kindHolds]). [reminders] is pinned
/// at one anchor only, never from an anchor forward, and is resolved beside
/// the fields, not in them: its value is the occurrence's whole reminder list.
enum PinField { title, description, labelId, location, checklist, reminders }

/// The resolved, non-temporal fields of an occurrence. Kind subtypes add
/// the field that belongs to their kind and reject pins for the other
/// kind's field.
abstract class OccurrenceFields {
  const OccurrenceFields({
    required this.title,
    required this.description,
    required this.labelId,
  });

  final String title;
  final String? description;

  /// The assigned label's identity, never a copy of its name or color.
  final String? labelId;

  /// This field set with [pins] applied: a present key sets the field, a
  /// present key with a null value clears it, an absent key leaves it
  /// alone. Throws [ArgumentError] for a field this kind does not carry,
  /// for a reminders pin (resolved beside the fields, see
  /// [OccurrenceIntents.fieldPins]) or a value of the wrong type.
  OccurrenceFields withPins(Map<PinField, Object?> pins);

  /// The problem with [title] as an item's title, or null: a title is
  /// required, blank is none. The one statement, read wherever a title is
  /// taken: the plan's create and edit, the form's validation and
  /// [readTitle].
  static String? titleProblem(String? title) =>
      title == null || title.trim().isEmpty ? 'A title is needed' : null;

  /// [json]'s [key] as a title: trimmed, refused with [titleProblem]'s
  /// sentence when absent or blank. The one reader of every title a document
  /// states: a definition's, a rule's value, a Trash row's, an edit's
  /// `title.value` and a title pin's.
  static String readTitle(Map<String, dynamic> json, String key, String path) {
    final value = JsonReader.optionalText(json, key, path);
    if (titleProblem(value) case final problem?) {
      throw FormatException('${JsonReader.at(path, key)}: $problem');
    }
    return value!;
  }

  /// Whether a kind holds [field]: [PinField.location] is an event's,
  /// [PinField.checklist] a task's, the rest both kinds'. The one statement of
  /// it, consulted by [withPins], the range import's pin loop, the restore's
  /// record and rule checks and a revived one-off's pins.
  static bool kindHolds(PinField field, {required bool isTask}) =>
      switch (field) {
        PinField.location => !isTask,
        PinField.checklist => isTask,
        _ => true,
      };

  /// Type-checks a pin value for [field]; returns it for chaining.
  static Object? checkPin(PinField field, Object? value) {
    final ok = switch (field) {
      PinField.title => value is String,
      PinField.description ||
      PinField.labelId ||
      PinField.location => value == null || value is String,
      PinField.checklist => value is List<ChecklistItem>,
      PinField.reminders => value is List<Reminder>,
    };
    if (!ok) {
      throw ArgumentError.value(value, field.name, 'wrong type for this pin');
    }
    return value;
  }
}

void _rejectReminders(Map<PinField, Object?> pins) {
  if (pins.containsKey(PinField.reminders)) {
    throw ArgumentError('reminders are resolved beside the fields');
  }
}

/// Throws for a pin of the other kind's field.
void _rejectForeign(Map<PinField, Object?> pins, {required bool isTask}) {
  for (final field in pins.keys) {
    if (!OccurrenceFields.kindHolds(field, isTask: isTask)) {
      throw ArgumentError(
        '${field.name} is not ${isTask ? 'a task' : 'an event'} field',
      );
    }
  }
}

/// Event fields: the shared three plus [location].
final class EventFields extends OccurrenceFields {
  const EventFields({
    required super.title,
    required super.description,
    required super.labelId,
    required this.location,
  });

  final String? location;

  @override
  EventFields withPins(Map<PinField, Object?> pins) {
    _rejectReminders(pins);
    _rejectForeign(pins, isTask: false);
    for (final entry in pins.entries) {
      OccurrenceFields.checkPin(entry.key, entry.value);
    }
    return EventFields(
      title: pins.containsKey(PinField.title)
          ? pins[PinField.title]! as String
          : title,
      description: pins.containsKey(PinField.description)
          ? pins[PinField.description] as String?
          : description,
      labelId: pins.containsKey(PinField.labelId)
          ? pins[PinField.labelId] as String?
          : labelId,
      location: pins.containsKey(PinField.location)
          ? pins[PinField.location] as String?
          : location,
    );
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    'description': description,
    'labelId': labelId,
    'location': location,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EventFields &&
          title == other.title &&
          description == other.description &&
          labelId == other.labelId &&
          location == other.location;

  @override
  int get hashCode => Object.hash(title, description, labelId, location);
}

/// Task fields: the shared three plus the checklist template. Template
/// items carry stable ids preserved across edits and import.
final class TaskFields extends OccurrenceFields {
  TaskFields({
    required super.title,
    required super.description,
    required super.labelId,
    required List<ChecklistItem> checklist,
  }) : checklist = List.unmodifiable(checklist);

  final List<ChecklistItem> checklist;

  @override
  TaskFields withPins(Map<PinField, Object?> pins) {
    _rejectReminders(pins);
    _rejectForeign(pins, isTask: true);
    for (final entry in pins.entries) {
      OccurrenceFields.checkPin(entry.key, entry.value);
    }
    return TaskFields(
      title: pins.containsKey(PinField.title)
          ? pins[PinField.title]! as String
          : title,
      description: pins.containsKey(PinField.description)
          ? pins[PinField.description] as String?
          : description,
      labelId: pins.containsKey(PinField.labelId)
          ? pins[PinField.labelId] as String?
          : labelId,
      checklist: pins.containsKey(PinField.checklist)
          ? pins[PinField.checklist]! as List<ChecklistItem>
          : checklist,
    );
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    'description': description,
    'labelId': labelId,
    'checklist': checklist.map((c) => c.toJson()).toList(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TaskFields &&
          title == other.title &&
          description == other.description &&
          labelId == other.labelId &&
          checklistEquals(checklist, other.checklist);

  @override
  int get hashCode =>
      Object.hash(title, description, labelId, Object.hashAll(checklist));

  /// Element-wise value equality of two checklist templates.
  static bool checklistEquals(List<ChecklistItem> a, List<ChecklistItem> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
}

// ── Intents ───────────────────────────────────────────────────────────────

/// The fields of an intent set, one per decision a restore asks when the
/// device's record and the backup's differ: the four scalar fields and one per
/// pin key.
enum IntentField {
  timing,
  move,
  duration,
  span,
  title(PinField.title),
  description(PinField.description),
  labelId(PinField.labelId),
  location(PinField.location),
  checklist(PinField.checklist),
  reminders(PinField.reminders);

  const IntentField([this.pin]);

  /// The pin key this field is; null for a scalar field.
  final PinField? pin;
}

/// What a user expressed about an occurrence, never a copy of the values
/// that resulted. One [OccurrenceIntents] describes either a single anchor
/// (stored on its occurrence record) or a series
/// from an anchor forward (derived from the rules active at an anchor);
/// both resolve by the same algebra in `domain/occurrence/resolution.dart`.
///
/// - [timingPin] establishes the time mode and the length that belongs to
///   it; symmetric in both directions.
/// - [dayDelta] and [minuteDelta] are one cumulative start movement,
///   decomposed at authoring into the calendar days crossed and the change
///   in clock time. Repeated movements compose by adding. The day component
///   always applies; the minute component applies only while the resolved
///   occurrence is timed.
/// - [timedDurationMinutes] and [allDaySpanDays] are the mode-specific
///   length pins; each applies only while the occurrence is in its mode.
/// - [pins] are value pins keyed by field: a present key with a null value
///   is an explicit clear, distinct from an absent key.
final class OccurrenceIntents {
  OccurrenceIntents({
    this.timingPin,
    this.dayDelta = 0,
    this.minuteDelta = 0,
    this.timedDurationMinutes,
    this.allDaySpanDays,
    Map<PinField, Object?> pins = const {},
  }) : pins = Map.unmodifiable(pins) {
    if (timedDurationMinutes != null && timedDurationMinutes! < 1) {
      throw ArgumentError.value(
        timedDurationMinutes,
        'timedDurationMinutes',
        'must be >= 1',
      );
    }
    if (allDaySpanDays != null && allDaySpanDays! < 0) {
      throw ArgumentError.value(
        allDaySpanDays,
        'allDaySpanDays',
        'must be >= 0',
      );
    }
    for (final entry in pins.entries) {
      OccurrenceFields.checkPin(entry.key, entry.value);
    }
  }
  factory OccurrenceIntents.fromJson(
    Map<String, dynamic> json, [
    String path = '',
  ]) => JsonReader.guarded(path, () => _fromJson(json, path));

  static OccurrenceIntents _fromJson(Map<String, dynamic> json, String path) {
    final rawPins = JsonReader.optionalMap(json, 'pins', path) ?? const {};
    final pinsPath = JsonReader.at(path, 'pins');
    final pins = <PinField, Object?>{};
    for (final key in rawPins.keys) {
      final field = PinField.values.where((f) => f.name == key).firstOrNull;
      if (field == null) {
        throw FormatException(
          '${JsonReader.at(pinsPath, key)}: must be one of '
          '${PinField.values.map((f) => f.name).join(', ')}',
        );
      }
      pins[field] = switch (field) {
        PinField.title => OccurrenceFields.readTitle(rawPins, key, pinsPath),
        PinField.description ||
        PinField.location => JsonReader.optionalText(rawPins, key, pinsPath),
        PinField.labelId => JsonReader.optionalString(rawPins, key, pinsPath),
        PinField.checklist => JsonReader.objects(
          rawPins,
          key,
          pinsPath,
          ChecklistItem.fromJson,
        ),
        PinField.reminders => JsonReader.objects(
          rawPins,
          key,
          pinsPath,
          Reminder.fromJson,
        ),
      };
    }
    return OccurrenceIntents(
      timingPin: switch (JsonReader.optionalMap(json, 'timingPin', path)) {
        null => null,
        final m => OccurrenceTiming.fromJson(
          m,
          JsonReader.at(path, 'timingPin'),
        ),
      },
      dayDelta: JsonReader.optionalInteger(json, 'dayDelta', path) ?? 0,
      minuteDelta: JsonReader.optionalInteger(json, 'minuteDelta', path) ?? 0,
      timedDurationMinutes: JsonReader.optionalInteger(
        json,
        'timedDurationMinutes',
        path,
      ),
      allDaySpanDays: JsonReader.optionalInteger(json, 'allDaySpanDays', path),
      pins: pins,
    );
  }

  static final OccurrenceIntents none = OccurrenceIntents();

  final OccurrenceTiming? timingPin;
  final int dayDelta;
  final int minuteDelta;
  final int? timedDurationMinutes;
  final int? allDaySpanDays;
  final Map<PinField, Object?> pins;

  bool get hasMovement => dayDelta != 0 || minuteDelta != 0;

  /// Whether these intents place the occurrence themselves: a movement, or a
  /// timing, a duration or a span of its own. Its day and its length are then
  /// not the ones its series gives its anchor, so a read takes its record
  /// whatever the anchor and orders it by where it lands.
  bool get hasOwnPlacement =>
      hasMovement ||
      timingPin != null ||
      timedDurationMinutes != null ||
      allDaySpanDays != null;

  /// The pins the fields resolve: every pin but reminders.
  Map<PinField, Object?> get fieldPins => {
    for (final e in pins.entries)
      if (e.key != PinField.reminders) e.key: e.value,
  };

  /// The reminder list pinned on this occurrence, null when none is.
  List<Reminder>? get remindersPin =>
      pins[PinField.reminders] as List<Reminder>?;

  bool get isEmpty =>
      timingPin == null &&
      !hasMovement &&
      timedDurationMinutes == null &&
      allDaySpanDays == null &&
      pins.isEmpty;

  /// Pins [field] to [value]; null is an explicit clear.
  OccurrenceIntents withPin(PinField field, Object? value) =>
      copyWith(pins: {...pins, field: value});

  /// Whether [field] reads the same here and in [other]: a pin absent on
  /// both or present on both with equal values; a move's two deltas
  /// together.
  bool sameField(IntentField field, OccurrenceIntents other) => switch (field) {
    IntentField.timing => timingPin == other.timingPin,
    IntentField.move =>
      dayDelta == other.dayDelta && minuteDelta == other.minuteDelta,
    IntentField.duration => timedDurationMinutes == other.timedDurationMinutes,
    IntentField.span => allDaySpanDays == other.allDaySpanDays,
    _ =>
      pins.containsKey(field.pin) == other.pins.containsKey(field.pin) &&
          pinValueEqual(field.pin!, pins[field.pin], other.pins[field.pin]),
  };

  /// This set with [field] as [other] has it, an absent value included.
  OccurrenceIntents taking(IntentField field, OccurrenceIntents other) =>
      switch (field) {
        IntentField.timing => copyWith(
          timingPin: other.timingPin,
          clearModePin: other.timingPin == null,
        ),
        IntentField.move => copyWith(
          dayDelta: other.dayDelta,
          minuteDelta: other.minuteDelta,
        ),
        IntentField.duration => copyWith(
          timedDurationMinutes: other.timedDurationMinutes,
          clearTimedDuration: other.timedDurationMinutes == null,
        ),
        IntentField.span => copyWith(
          allDaySpanDays: other.allDaySpanDays,
          clearAllDaySpan: other.allDaySpanDays == null,
        ),
        _ => copyWith(
          pins: {
            for (final e in pins.entries)
              if (e.key != field.pin) e.key: e.value,
            if (other.pins.containsKey(field.pin))
              field.pin!: other.pins[field.pin],
          },
        ),
      };

  OccurrenceIntents copyWith({
    OccurrenceTiming? timingPin,
    int? dayDelta,
    int? minuteDelta,
    int? timedDurationMinutes,
    int? allDaySpanDays,
    Map<PinField, Object?>? pins,
    bool clearModePin = false,
    bool clearTimedDuration = false,
    bool clearAllDaySpan = false,
  }) => OccurrenceIntents(
    timingPin: clearModePin ? null : (timingPin ?? this.timingPin),
    dayDelta: dayDelta ?? this.dayDelta,
    minuteDelta: minuteDelta ?? this.minuteDelta,
    timedDurationMinutes: clearTimedDuration
        ? null
        : (timedDurationMinutes ?? this.timedDurationMinutes),
    allDaySpanDays: clearAllDaySpan
        ? null
        : (allDaySpanDays ?? this.allDaySpanDays),
    pins: pins ?? this.pins,
  );

  Map<String, dynamic> toJson() => {
    if (timingPin != null) 'timingPin': timingPin!.toJson(),
    if (dayDelta != 0) 'dayDelta': dayDelta,
    if (minuteDelta != 0) 'minuteDelta': minuteDelta,
    if (timedDurationMinutes != null)
      'timedDurationMinutes': timedDurationMinutes,
    if (allDaySpanDays != null) 'allDaySpanDays': allDaySpanDays,
    if (pins.isNotEmpty)
      'pins': {
        for (final entry in pins.entries)
          entry.key.name: switch (entry.key) {
            PinField.checklist =>
              (entry.value as List<ChecklistItem>)
                  .map((c) => c.toJson())
                  .toList(),
            PinField.reminders =>
              (entry.value as List<Reminder>).map((r) => r.toJson()).toList(),
            _ => entry.value,
          },
      },
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OccurrenceIntents &&
          timingPin == other.timingPin &&
          dayDelta == other.dayDelta &&
          minuteDelta == other.minuteDelta &&
          timedDurationMinutes == other.timedDurationMinutes &&
          allDaySpanDays == other.allDaySpanDays &&
          pinsEqual(pins, other.pins);

  @override
  int get hashCode => Object.hash(
    timingPin,
    dayDelta,
    minuteDelta,
    timedDurationMinutes,
    allDaySpanDays,
    Object.hashAll(pins.keys),
  );

  /// Key-and-value equality of two pin maps, with checklist and reminders
  /// pins compared element-wise.
  static bool pinsEqual(Map<PinField, Object?> a, Map<PinField, Object?> b) {
    if (a.length != b.length) {
      return false;
    }
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key)) {
        return false;
      }
      if (!pinValueEqual(entry.key, entry.value, b[entry.key])) {
        return false;
      }
    }
    return true;
  }

  /// Equality of two values of [field]: list fields element-wise.
  static bool pinValueEqual(PinField field, Object? a, Object? b) =>
      switch (field) {
        PinField.checklist => TaskFields.checklistEquals(
          a as List<ChecklistItem>? ?? const [],
          b as List<ChecklistItem>? ?? const [],
        ),
        PinField.reminders => Reminder.sameList(
          a as List<Reminder>? ?? const [],
          b as List<Reminder>? ?? const [],
        ),
        _ => a == b,
      };
}
