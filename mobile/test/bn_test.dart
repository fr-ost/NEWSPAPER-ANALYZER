import 'package:bcs_daily_news/core/bn.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('digits and marks', () {
    expect(bnDigits(2026), '২০২৬');
    expect(bnDigits('4.7%'), '৪.৭%');
    expect(bnMark(2), '২');
    expect(bnMark(1.5), '১.৫');
    expect(bnMark(-0.5), '−০.৫');
    expect(bnMark(0), '০');
  });

  test('Gregorian dates', () {
    final d = DateTime.utc(2026, 12, 22);
    expect(bnDate(d), '২২ ডিসেম্বর ২০২৬');
    expect(bnWeekday(d), 'মঙ্গলবার');
    expect(bnRange(DateTime.utc(2026, 12, 12), DateTime.utc(2026, 12, 18)), '১২–১৮ ডিসেম্বর');
    expect(bnRange(DateTime.utc(2026, 11, 28), DateTime.utc(2026, 12, 4)), '২৮ নভেম্বর–৪ ডিসেম্বর');
  });

  test('the Bangla calendar keeps the national days on their dates', () {
    expect(banglaDate(DateTime.utc(2026, 12, 22)), '৭ পৌষ ১৪৩৩');
    expect(banglaDate(DateTime.utc(2026, 4, 14)), '১ বৈশাখ ১৪৩৩');
    expect(banglaDate(DateTime.utc(2026, 4, 13)), '৩০ চৈত্র ১৪৩২');
    for (final y in [2026, 2027, 2028, 2032]) {
      expect(banglaCalendar(DateTime.utc(y, 2, 21)), (day: 8, month: 11, year: y - 594));
      expect(banglaCalendar(DateTime.utc(y, 3, 26)), (day: 12, month: 12, year: y - 594));
      expect(banglaCalendar(DateTime.utc(y, 12, 16)), (day: 1, month: 9, year: y - 593));
    }
  });

  test('the clock', () {
    expect(bnClock(DateTime.utc(2026, 1, 1, 8, 2)), 'সকাল ৮:০২');
    expect(bnClock(DateTime.utc(2026, 1, 1, 0, 5)), 'রাত ১২:০৫');
    expect(bnClock(DateTime.utc(2026, 1, 1, 21)), 'রাত ৯:০০');
    expect(toDhaka(DateTime.utc(2026, 12, 22, 2, 0, 12)).hour, 8);
  });

  test('days', () {
    expect(parseDay('2026-12-22'), DateTime.utc(2026, 12, 22));
    expect(parseDay('2026-02-30'), isNull);
    expect(parseDay('22-12-2026'), isNull);
    expect(parseDay(20261222), isNull);
  });
}
