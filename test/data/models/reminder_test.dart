import 'package:docket/data/models/reminder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('a relative reminder is labelled with its whole lead time', () {
    for (final (minutes, label) in [
      (0, 'At time of event'),
      (1440, '1 day'),
      (45, '45 min'),
      (180, '3 hours'),
      (90, '1h 30m'),
      (2880, '2 days'),
      (1500, '1d 1h'),
      (1470, '1d 30m'),
      (3030, '2d 2h 30m'),
    ]) {
      test('$minutes minutes: $label', () {
        expect(Reminder.relativeLabel(minutes), label);
      });
    }
  });
}
