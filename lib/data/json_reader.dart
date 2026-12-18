import '../shared/utils/date_utils.dart';

/// The way a field is read out of decoded JSON: a document at a boundary, a
/// stored JSON column, the Trash bundle. Each reader returns the typed value or
/// throws a [FormatException] whose message names the field by its dotted path
/// and says what it must be, so the first bad field of a row is the row's
/// problem. No defaults stand in for a wrong value: a required field that is
/// missing or null fails the same way, an optional one is null, and nothing is
/// coerced from another JSON type ("5" is not 5).
abstract final class JsonReader {
  static String string(Map<String, dynamic> json, String key, String path) {
    final value = json[key];
    if (value is String) {
      return value;
    }
    throw FormatException('${at(path, key)}: must be text');
  }

  static String? optionalString(
    Map<String, dynamic> json,
    String key,
    String path,
  ) => json[key] == null ? null : string(json, key, path);

  /// Required text a person wrote (a day note's content): trimmed, and blank
  /// refused, blank text being no text. A title is read by
  /// `OccurrenceFields.readTitle`, which judges it by the title rule.
  static String text(Map<String, dynamic> json, String key, String path) {
    final value = string(json, key, path).trim();
    if (value.isEmpty) {
      throw FormatException('${at(path, key)}: must not be blank');
    }
    return value;
  }

  /// [text] when the key is present and not blank; null for an absent key, a
  /// null or a blank: blank text is no text.
  static String? optionalText(
    Map<String, dynamic> json,
    String key,
    String path,
  ) {
    final value = optionalString(json, key, path)?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  /// A whole number, written `2` or `2.0`; `2.5` is not a whole number.
  static int integer(Map<String, dynamic> json, String key, String path) {
    final value = json[key];
    if (value is int) {
      return value;
    }
    if (value is double && value.isFinite && value == value.truncate()) {
      return value.toInt();
    }
    throw FormatException('${at(path, key)}: must be a whole number');
  }

  static int? optionalInteger(
    Map<String, dynamic> json,
    String key,
    String path,
  ) => json[key] == null ? null : integer(json, key, path);

  static bool boolean(Map<String, dynamic> json, String key, String path) {
    final value = json[key];
    if (value is bool) {
      return value;
    }
    throw FormatException('${at(path, key)}: must be true or false');
  }

  static List<dynamic> list(
    Map<String, dynamic> json,
    String key,
    String path,
  ) {
    final value = json[key];
    if (value is List) {
      return value;
    }
    throw FormatException('${at(path, key)}: must be a list');
  }

  static List<dynamic>? optionalList(
    Map<String, dynamic> json,
    String key,
    String path,
  ) => json[key] == null ? null : list(json, key, path);

  /// The list at [key], each element an object that [read] reads under the
  /// element's path (`checklist[2]`).
  static List<T> objects<T>(
    Map<String, dynamic> json,
    String key,
    String path,
    T Function(Map<String, dynamic> json, String path) read,
  ) => [
    for (final (i, e) in list(json, key, path).indexed)
      read(element(e, '${at(path, key)}[$i]'), '${at(path, key)}[$i]'),
  ];

  static List<T>? optionalObjects<T>(
    Map<String, dynamic> json,
    String key,
    String path,
    T Function(Map<String, dynamic> json, String path) read,
  ) => json[key] == null ? null : objects(json, key, path, read);

  static Map<String, dynamic> map(
    Map<String, dynamic> json,
    String key,
    String path,
  ) {
    final value = json[key];
    if (value is Map<String, dynamic>) {
      return value;
    }
    throw FormatException('${at(path, key)}: must be an object');
  }

  static Map<String, dynamic>? optionalMap(
    Map<String, dynamic> json,
    String key,
    String path,
  ) => json[key] == null ? null : map(json, key, path);

  /// An element of a list that must be an object; [path] names the
  /// element (`checklist[2]`).
  static Map<String, dynamic> element(Object? value, String path) {
    if (value is Map<String, dynamic>) {
      return value;
    }
    throw FormatException('$path: must be an object');
  }

  /// A calendar day, `yyyy-mm-dd`, read back as local midnight. The app writes
  /// days as days: a day-and-time is a problem.
  static DateTime date(Map<String, dynamic> json, String key, String path) {
    final value = json[key];
    if (value is String) {
      try {
        return AppDateUtils.parseDay(value);
      } on FormatException {
        // Reported below with the field's path.
      }
    }
    throw FormatException('${at(path, key)}: must be a date (yyyy-mm-dd)');
  }

  static DateTime? optionalDate(
    Map<String, dynamic> json,
    String key,
    String path,
  ) => json[key] == null ? null : date(json, key, path);

  /// An instant in ISO 8601 form, with or without a zone, as
  /// [DateTime.parse] reads it.
  static DateTime instant(Map<String, dynamic> json, String key, String path) {
    final value = json[key];
    if (value is String) {
      try {
        return DateTime.parse(value);
      } on FormatException {
        // Reported below with the field's path.
      }
    }
    throw FormatException('${at(path, key)}: must be a date and time');
  }

  static DateTime? optionalInstant(
    Map<String, dynamic> json,
    String key,
    String path,
  ) => json[key] == null ? null : instant(json, key, path);

  /// The member of [values] whose name the field holds.
  static T enumName<T extends Enum>(
    Map<String, dynamic> json,
    String key,
    List<T> values,
    String path,
  ) {
    final value = json[key];
    for (final v in values) {
      if (v.name == value) {
        return v;
      }
    }
    throw FormatException(
      '${at(path, key)}: must be one of ${values.map((v) => v.name).join(', ')}',
    );
  }

  /// A number, whole or not, as a double.
  static double number(Map<String, dynamic> json, String key, String path) {
    final value = json[key];
    if (value is num && value.isFinite) {
      return value.toDouble();
    }
    throw FormatException('${at(path, key)}: must be a number');
  }

  /// [build] with a constructor's [ArgumentError] (a value out of range)
  /// reported as a problem naming the field under [path].
  static T guarded<T>(String path, T Function() build) {
    try {
      return build();
    } on ArgumentError catch (e) {
      final name = e.name;
      throw FormatException(
        '${name == null ? path : at(path, name)}: ${e.message}',
      );
    }
  }

  /// The dotted path of [key] under [path] (`tasks[0].series.title`).
  static String at(String path, String key) =>
      path.isEmpty ? key : '$path.$key';
}
