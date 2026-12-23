import 'dart:convert';

import 'package:bcs_daily_news/core/bn.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/sync.dart';
import 'package:bcs_daily_news/domain/day_note.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/domain/revision.dart';
import 'package:bcs_daily_news/domain/streak.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/data.dart';

List<Edition> seed() => [for (final t in seedTexts) Edition.fromJson(jsonDecode(t))];

void main() {
  final today = DateTime(2026, 12, 22, 9);
  DateTime dhaka(int day, int h, int m) => DateTime.utc(2026, 12, day, h - 6, m);

  group('streak', () {
    test('counts to today, or to yesterday while today is open', () {
      expect(Streak.of(['2026-12-20', '2026-12-21', '2026-12-22'], today).current, 3);
      final open = Streak.of(['2026-12-20', '2026-12-21'], today);
      expect((open.current, open.doneToday), (2, false));
      expect(Streak.of(['2026-12-20'], today).current, 0);
    });

    test('longest and total survive a break, a month end and a leap day', () {
      final s = Streak.of(['2028-02-28', '2028-02-29', '2028-03-01', '2028-03-03'], DateTime(2028, 3, 3));
      expect((s.current, s.longest, s.total), (1, 3, 4));
    });

    test('ignores broken and future days', () {
      final s = Streak.of(['nonsense', '2027-01-05', '2026-12-22'], today);
      expect((s.current, s.longest, s.total, s.doneToday), (1, 1, 1, true));
      expect(Streak.of([], today).current, 0);
    });
  });

  group('a day without an edition', () {
    Streak of(List<String> done, List<String> without) => Streak.of(done, today, without: without);

    test('neither counts nor breaks the run', () {
      expect(of(['2026-12-19', '2026-12-20'], ['2026-12-21']).current, 2);
      expect(of(['2026-12-19', '2026-12-21'], ['2026-12-20']).current, 2);
      expect(of(['2026-12-19', '2026-12-20'], []).current, 0);
    });

    test('counts when the reader worked all the same', () {
      expect(of(['2026-12-19', '2026-12-20', '2026-12-21'], ['2026-12-20']).current, 3);
    });
  });

  test('the reading day runs from one edition to the next', () {
    for (final (h, m, day) in [(0, 30, '2026-12-21'), (7, 59, '2026-12-21'), (8, 0, '2026-12-22'), (23, 30, '2026-12-22')]) {
      expect(isoDay(readingDay(dhaka(22, h, m))), day, reason: '$h:$m');
    }
    // The 22nd's quiz at seven on the 23rd, and the 23rd's in the evening.
    final days = [
      for (final t in [dhaka(21, 21, 0), dhaka(23, 7, 0), dhaka(23, 21, 0)]) isoDay(readingDay(t)),
    ];
    expect(Streak.of(days, readingDay(dhaka(23, 21, 5))).current, 3);
  });

  group('what the front page says', () {
    const current = SyncReport(answered: true, current: true), stale = SyncReport(answered: true), none = SyncReport();
    final day21 = DateTime.utc(2026, 12, 21), day22 = DateTime.utc(2026, 12, 22), day20 = DateTime.utc(2026, 12, 20);
    String? says(int h, int m, {DateTime? latest, SyncReport? report = current, bool running = false, bool abroad = false}) =>
        dayNote(now: dhaka(22, h, m), latest: latest ?? day21, report: report, running: running, last: dhaka(22, h, m).subtract(const Duration(minutes: 5)), abroad: abroad)?.text;
    final old = S.todayShowingOld('২১ ডিসেম্বরের');

    test('the hours of the day', () {
      for (final (h, m, line) in [
        (3, 59, null),
        (4, 0, S.todayBefore8),
        (7, 59, S.todayBefore8),
        (8, 0, S.todayArriving),
        (8, 29, S.todayArriving),
        (8, 30, S.todayLate),
        (21, 59, S.todayLate),
        (22, 0, S.todayNone),
        (23, 59, S.todayNone),
      ]) {
        expect(says(h, m), line == null ? null : '$line $old', reason: '$h:$m');
        expect(says(h, m, latest: day22), isNull, reason: '$h:$m');
        expect(untilNextNote(dhaka(22, h, m)), greaterThan(Duration.zero));
      }
      expect(untilNextNote(dhaka(22, 7, 59)), const Duration(minutes: 1));
      expect(untilNextNote(dhaka(22, 8, 0)), const Duration(minutes: 30));
      expect(untilNextNote(dhaka(22, 23, 0)), const Duration(hours: 1));
      expect(says(6, 0, abroad: true), startsWith(S.todayBefore8Dhaka));
    });

    test('the edition that is due', () {
      for (final (now, day) in [
        (dhaka(22, 8, 0), DateTime.utc(2026, 12, 22)),
        (dhaka(22, 23, 59), DateTime.utc(2026, 12, 22)),
        (dhaka(22, 7, 59), DateTime.utc(2026, 12, 21)),
        (dhaka(1, 0, 0), DateTime.utc(2026, 11, 30)),
      ]) {
        expect(newestDue(now), day, reason: '$now');
      }
    });

    test('offline only when something is missing and no host answered', () {
      expect(says(9, 0, report: none), S.todayOffline(S.timeMin(5)));
      expect(says(9, 0, report: none, latest: day22), isNull);
      // At six the edition of the 21st is all there can be.
      expect(says(6, 0, report: none), '${S.todayBefore8} $old');
      expect(says(6, 0, report: none, latest: day20), S.todayOffline(S.timeMin(5)));
      expect(dayNote(now: dhaka(22, 9, 0), latest: day21, report: none), const DayNote(S.todayOfflineNew, retry: true));
    });

    test('hosts that answer, but not with a current list', () {
      expect(says(9, 0, report: stale), '${S.errServer} $old');
      expect(says(8, 10, report: stale), '${S.todayArriving} $old');
      expect(says(23, 0, report: stale), '${S.errServer} $old');
    });

    test('nothing new, said by an address that may be behind', () {
      const behind = SyncReport(answered: true, current: true, sure: false);
      expect(says(9, 0, report: behind), '${S.errServer} $old');
      expect(says(22, 5, report: behind), '${S.errServer} $old');
      expect(says(8, 10, report: behind), '${S.todayArriving} $old');
      expect(says(9, 0, report: behind, latest: day22), isNull);
    });

    test('while asking, and before the first answer', () {
      expect(says(9, 0, running: true), S.todaySyncing);
      expect(says(9, 0, report: null), S.todaySyncing);
      expect(says(6, 0, running: true), '${S.todayBefore8} $old');
      expect(dayNote(now: dhaka(22, 9, 0), latest: null, report: current)!.text, S.todayLate);
    });

    test('a phone without room, also while it tries again', () {
      DayNote? says(int h, {DateTime? latest, bool running = false}) => dayNote(now: dhaka(22, h, 0), latest: latest, report: null, full: true, running: running);
      expect(says(9), const DayNote(S.errSpace, retry: true));
      expect(says(9, latest: day21, running: true), DayNote('${S.errSpace} $old', retry: true));
      expect(says(9, latest: day22), isNull, reason: 'nothing is missing');
    });

    test('what only the reader can mend comes first', () {
      expect(says(9, 0, latest: day22, report: const SyncReport(answered: true, needsUpdate: true)), S.errSchema);
      expect(says(9, 0, report: const SyncReport(clockWrong: true)), S.errClock);
    });

    test('a day the feed skipped', () => expect(says(6, 0, latest: day20), '${S.todayBefore8} ${S.todayShowingOld('২০ ডিসেম্বরের')}'));
  });

  test('how long ago', () {
    final now = DateTime(2026, 12, 22, 14, 30);
    String at(DateTime t) => S.when(t, now);
    expect(at(now), S.timeNow);
    expect(at(now.add(const Duration(hours: 1))), S.timeNow);
    expect(at(DateTime(2026, 12, 22, 14, 1)), '২৯ মিনিট আগে');
    expect(at(DateTime(2026, 12, 22, 11, 31)), '২ ঘণ্টা আগে');
    expect(at(DateTime(2026, 12, 22, 8, 5)), 'আজ সকাল ৮:০৫');
    expect(at(DateTime(2026, 12, 21, 23, 5)), 'গতকাল রাত ১১:০৫');
    expect(at(DateTime(2026, 12, 19, 8)), '১৯ ডিসেম্বর');
  });

  test('the names of quizzes', () {
    expect(quizName('daily:2026-12-22'), (QuizKind.daily, '2026-12-22'));
    expect(quizName('daily:2026-12-22-m1'), (QuizKind.daily, '2026-12-22-m1'));
    expect(quizName('monthly:2026-12'), (QuizKind.monthly, '2026-12'));
    for (final bad in ['', 'daily', 'daily:', 'yearly:2026', 'monthly:2026-13', 'weekly:../x', 'daily:2026-02-30']) {
      expect(quizName(bad), isNull, reason: bad);
    }
  });

  group('marking', () {
    final questions = [for (final e in seed()) ...e.mcqs].take(4).toList();

    test('one for right, half off for wrong, nothing for blank', () {
      final wrong = (questions[1].answer + 1) % 4;
      final s = Score.of(questions, {questions[0].id: questions[0].answer, questions[1].id: wrong, questions[2].id: blank, questions[3].id: questions[3].answer});
      expect((s.right, s.wrong, s.left, s.mark, s.finished), (2, 1, 1, 1.5, true));
    });

    test('an open question leaves the sheet unfinished', () {
      final s = Score.of(questions, {questions[0].id: blank});
      expect((s.finished, s.answered, s.mark), (false, 1, 0.0));
    });
  });

  test('a month\'s revision from the real editions', () {
    final editions = seed();
    final r = MonthRevision.of('2026-12', editions);
    expect(r.editions, editions.length);
    expect(r.questions.map((q) => q.id).toSet().length, r.questions.length);
    // One is left out only where general knowledge with the same answer was
    // asked for before.
    final asked = r.questions.map((q) => q.id).toSet();
    for (final q in editions.expand((e) => e.mcqs).where((q) => !asked.contains(q.id))) {
      expect(q.generalKnowledge && r.questions.any((x) => x.generalKnowledge && x.options[x.answer] == q.options[q.answer]), isTrue, reason: q.question);
    }
    expect(r.factCount, greaterThan(20));
    final order = [for (final s in r.stories.keys) subjects.indexWhere((x) => x.id == s.id)];
    expect(order, [...order]..sort());
    expect(MonthRevision.of('2026-11', editions).quiz(), isNull);
    expect((r.overOn(DateTime.utc(2026, 12, 31)), r.overOn(DateTime.utc(2027))), (false, true));
    final q = r.questions.first;
    expect(r.quiz()!.editionOf(q), editions.firstWhere((e) => e.mcqs.any((x) => x.id == q.id)).key);
    // As begun: in that order, without those that are gone.
    expect(r.quiz(only: [r.questions[1].id, 'gone', q.id])!.questions, [r.questions[1], q]);
  });
}
