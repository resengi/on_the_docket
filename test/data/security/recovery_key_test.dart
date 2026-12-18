import 'dart:math';

import 'package:docket/data/security/recovery_key.dart';
import 'package:flutter_test/flutter_test.dart';

const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

Matcher _throwsProblem(RecoveryKeyProblem problem) => throwsA(
  isA<RecoveryKeyFormatException>().having(
    (e) => e.problem,
    'problem',
    problem,
  ),
);

/// A generated key whose text contains both a 0 and a 1.
RecoveryKey _keyWithZeroAndOne() {
  final random = Random(7);
  while (true) {
    final key = RecoveryKey.generate(random);
    if (key.passphrase.contains('0') && key.passphrase.contains('1')) {
      return key;
    }
  }
}

void main() {
  final key = RecoveryKey.generate(Random(1));

  group('generate', () {
    test('makes a key of base32 characters', () {
      expect(key.passphrase, hasLength(RecoveryKey.length));
      expect(key.passphrase.split('').every(_alphabet.contains), isTrue);
    });

    test('takes every random character from the source', () {
      expect(RecoveryKey.generate(Random(1)), key);
      expect(RecoveryKey.generate(Random(2)), isNot(key));
    });

    test('makes keys that parse back to themselves', () {
      final random = Random(3);
      for (var i = 0; i < 200; i++) {
        final generated = RecoveryKey.generate(random);
        expect(RecoveryKey.parse(generated.passphrase), generated);
        expect(RecoveryKey.parse(generated.formatted), generated);
      }
    });
  });

  test('formatted shows groups of four joined by dashes', () {
    final groups = key.formatted.split('-');
    expect(groups, hasLength(RecoveryKey.length ~/ RecoveryKey.groupLength));
    expect(groups.every((g) => g.length == RecoveryKey.groupLength), isTrue);
    expect(groups.join(), key.passphrase);
  });

  group('parse', () {
    test('accepts lower case', () {
      expect(RecoveryKey.parse(key.formatted.toLowerCase()), key);
    });

    test('ignores spaces, line breaks and every kind of dash', () {
      final groups = key.formatted.split('-');
      for (final separator in [' ', '\n', '‐', '–', '—', '−']) {
        expect(RecoveryKey.parse(groups.join(separator)), key);
      }
    });

    test('reads O as 0, and I and L as 1', () {
      final key = _keyWithZeroAndOne();
      final confusable = key.passphrase
          .replaceAll('0', 'O')
          .replaceFirst('1', 'I')
          .replaceAll('1', 'l');
      expect(RecoveryKey.parse(confusable), key);
    });

    test('rejects a character outside the alphabet', () {
      expect(
        () => RecoveryKey.parse('U${key.passphrase.substring(1)}'),
        _throwsProblem(RecoveryKeyProblem.invalidCharacter),
      );
      expect(
        () => RecoveryKey.parse('${key.passphrase.substring(1)}*'),
        _throwsProblem(RecoveryKeyProblem.invalidCharacter),
      );
    });

    test('rejects a key with a character missing or added', () {
      expect(
        () => RecoveryKey.parse(key.passphrase.substring(1)),
        _throwsProblem(RecoveryKeyProblem.wrongLength),
      );
      expect(
        () => RecoveryKey.parse('${key.passphrase}0'),
        _throwsProblem(RecoveryKeyProblem.wrongLength),
      );
      expect(
        () => RecoveryKey.parse(''),
        _throwsProblem(RecoveryKeyProblem.wrongLength),
      );
    });

    test('catches every single mistyped character', () {
      final text = key.passphrase;
      for (var i = 0; i < text.length; i++) {
        for (final replacement in _alphabet.split('')) {
          if (replacement == text[i]) continue;
          final mistyped = text.replaceRange(i, i + 1, replacement);
          expect(
            () => RecoveryKey.parse(mistyped),
            _throwsProblem(RecoveryKeyProblem.typo),
            reason: 'position $i typed as $replacement',
          );
        }
      }
    });

    test('catches every swap of two different neighbouring characters', () {
      final random = Random(4);
      for (var n = 0; n < 50; n++) {
        final text = RecoveryKey.generate(random).passphrase;
        for (var i = 0; i < RecoveryKey.dataLength - 1; i++) {
          if (text[i] == text[i + 1]) continue;
          final swapped = text.replaceRange(
            i,
            i + 2,
            '${text[i + 1]}${text[i]}',
          );
          expect(
            () => RecoveryKey.parse(swapped),
            _throwsProblem(RecoveryKeyProblem.typo),
            reason: 'positions $i and ${i + 1} of $text swapped',
          );
        }
      }
    });
  });

  test('keys with the same text are equal', () {
    final same = RecoveryKey.parse(key.formatted);
    expect(same, key);
    expect(same.hashCode, key.hashCode);
  });

  test('toString never shows the key', () {
    expect(key.toString(), isNot(contains(key.passphrase)));
    for (final group in key.formatted.split('-')) {
      expect(key.toString(), isNot(contains(group)));
    }
  });
}
