import 'dart:math';

/// What is wrong with text that was meant to be a recovery key.
enum RecoveryKeyProblem {
  /// A character that never appears in a recovery key.
  invalidCharacter,

  /// Too few or too many characters.
  wrongLength,

  /// Every character is valid but the key's check characters don't match:
  /// at least one character was mistyped.
  typo,
}

/// Text that cannot be read as a recovery key.
class RecoveryKeyFormatException extends FormatException {
  RecoveryKeyFormatException(this.problem) : super(problem.name);

  final RecoveryKeyProblem problem;
}

/// The key that opens the planner's database and its encrypted backups.
///
/// A key is [dataLength] random characters (130 bits) followed by
/// [checkLength] check characters, written in Crockford's base32 alphabet
/// and shown in groups of [groupLength], for example
/// `K7QF-2M9X-PL4D-…`. The check characters catch any single mistyped
/// character, and any swap of two neighbouring random characters.
///
/// [parse] accepts a key with or without the dashes, in any letter case,
/// and reads the easily confused letters O, I and L as 0, 1 and 1.
///
/// The key is held as its canonical text, which is the passphrase the
/// encryption library derives its key from. [toString] never shows it.
final class RecoveryKey {
  RecoveryKey._(this.passphrase);

  /// A new key made of characters from [random], which must be a
  /// cryptographically secure source such as [Random.secure].
  factory RecoveryKey.generate(Random random) {
    final values = [
      for (var i = 0; i < dataLength; i++) random.nextInt(_alphabet.length),
    ];
    final check = _checkValue(values);
    values
      ..add(check ~/ _alphabet.length)
      ..add(check % _alphabet.length);
    return RecoveryKey._(values.map((v) => _alphabet[v]).join());
  }

  /// The key [text] spells out.
  ///
  /// Throws a [RecoveryKeyFormatException] naming the problem when [text]
  /// is not a valid key.
  factory RecoveryKey.parse(String text) {
    final values = <int>[];
    for (final rune in text.replaceAll(_separators, '').runes) {
      final value = _valueOf(String.fromCharCode(rune));
      if (value == null) {
        throw RecoveryKeyFormatException(RecoveryKeyProblem.invalidCharacter);
      }
      values.add(value);
    }
    if (values.length != length) {
      throw RecoveryKeyFormatException(RecoveryKeyProblem.wrongLength);
    }
    final check =
        values[dataLength] * _alphabet.length + values[dataLength + 1];
    if (check != _checkValue(values.sublist(0, dataLength))) {
      throw RecoveryKeyFormatException(RecoveryKeyProblem.typo);
    }
    return RecoveryKey._(values.map((v) => _alphabet[v]).join());
  }

  /// The number of random characters: 26 base32 characters, 130 bits.
  static const int dataLength = 26;

  /// The number of check characters after the random ones.
  static const int checkLength = 2;

  /// The number of characters in a key, without the dashes.
  static const int length = dataLength + checkLength;

  /// The number of characters between two dashes in [formatted].
  static const int groupLength = 4;

  /// Crockford's base32 alphabet: digits and capital letters without I, L,
  /// O and U.
  static const String _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

  /// The check value is a weighted sum modulo this prime, which is below
  /// 32 × 32 so it fits in two characters. A substitution changes the sum
  /// by a weight times the difference of two characters, at most 26 × 31,
  /// and a swap of neighbours changes it by their difference: both stay
  /// below the modulus, so neither leaves the check value unchanged.
  static const int _checkModulus = 1021;

  /// Whitespace and the dashes people and text tools put between groups.
  static final RegExp _separators = RegExp(r'[\s\-‐-―−]');

  /// The canonical key: [length] capital letters and digits, no dashes.
  /// The encryption library derives the database key from this text.
  final String passphrase;

  /// The key as it is shown to people: groups of [groupLength] characters
  /// joined by dashes.
  String get formatted => [
    for (var i = 0; i < length; i += groupLength)
      passphrase.substring(i, i + groupLength),
  ].join('-');

  static int _checkValue(List<int> data) {
    var sum = 0;
    for (var i = 0; i < data.length; i++) {
      sum += (i + 1) * data[i];
    }
    return sum % _checkModulus;
  }

  static int? _valueOf(String character) {
    final upper = character.toUpperCase();
    final normalized = switch (upper) {
      'O' => '0',
      'I' || 'L' => '1',
      _ => upper,
    };
    if (normalized.length != 1) return null;
    final value = _alphabet.indexOf(normalized);
    return value < 0 ? null : value;
  }

  @override
  bool operator ==(Object other) =>
      other is RecoveryKey && other.passphrase == passphrase;

  @override
  int get hashCode => passphrase.hashCode;

  @override
  String toString() => 'RecoveryKey(hidden)';
}
