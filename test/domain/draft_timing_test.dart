import 'package:docket/domain/draft_timing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final day = DateTime(2026, 3, 10);

  DraftTiming timed(int startMinutes, int durationMinutes) => DraftTiming(
    day: day,
    startMinutes: startMinutes,
    allDay: false,
    durationMinutes: durationMinutes,
  );

  group('switching between all day and timed', () {
    test('a round trip keeps the timed length', () {
      final draft = timed(22 * 60, 180);
      final back = draft.withAllDay(true).withAllDay(false);
      expect(back.allDay, isFalse);
      expect(back.durationMinutes, 180);
    });

    test('to all day, the span is the days the timed draft covered', () {
      final draft = timed(22 * 60, 180).withAllDay(true);
      expect(draft.spanDays, 1);
    });

    test('a span cut back to the start day ends at the closing midnight '
        'when the end clock is before the start clock', () {
      final draft = timed(
        22 * 60,
        180,
      ).withAllDay(true).withEndDay(day).withAllDay(false);
      expect(draft.endDayOffset, 0);
      expect(draft.endMinutes, 24 * 60);
      expect(draft.durationMinutes, 120);
    });

    test('a span cut back to the start day keeps an end clock after the '
        'start clock', () {
      final draft = timed(
        9 * 60,
        24 * 60 + 60,
      ).withAllDay(true).withEndDay(day).withAllDay(false);
      expect(draft.endDayOffset, 0);
      expect(draft.endMinutes, 10 * 60);
    });

    test('a longer span keeps the end clock on the new last day', () {
      final draft = timed(
        9 * 60,
        60,
      ).withAllDay(true).withEndDay(DateTime(2026, 3, 12)).withAllDay(false);
      expect(draft.endDayOffset, 2);
      expect(draft.endMinutes, 10 * 60);
    });
  });
}
