/// The run of days on which the reader did the day's work.
library;

import '../core/bn.dart';

/// The first day the reader could have done: that of the first use, or a day
/// before it that counts all the same. A phone that lost its time starts in
/// 1970 or 2015 or runs ahead, so nothing before the [oldest] edition or after
/// [today] is taken for the first use, and no day from before there was an app.
DateTime firstDayOf(Set<String> days, {required DateTime firstUse, required DateTime today, DateTime? oldest}) {
  var first = oldest != null && firstUse.isBefore(oldest) ? oldest : firstUse;
  for (final day in days) {
    final d = parseDay(day);
    if (d != null && d.year >= 2026 && d.isBefore(first)) first = d;
  }
  return first.isAfter(today) ? today : first;
}

/// Whether a past [day] that doesn't count was left out: nobody can do one
/// before the [first] or one [without] an edition.
bool wasMissed(DateTime day, {required DateTime first, required Set<String> without}) => !day.isBefore(first) && !without.contains(isoDay(day));

class Streak {
  const Streak({required this.current, required this.longest, required this.doneToday, required this.total});

  /// Days in a row up to today, or up to yesterday while today is still open.
  final int current;
  final int longest;
  final bool doneToday;

  /// All days ever done.
  final int total;

  static const none = Streak(current: 0, longest: 0, doneToday: false, total: 0);

  /// From the [done] days (yyyy-MM-dd, see readingDay). A day in [without],
  /// on which no edition came out, neither counts nor breaks the run. Days
  /// after [today], from a clock that was wrong for a while, are left out.
  factory Streak.of(Iterable<String> done, DateTime today, {Iterable<String> without = const []}) {
    final t = _number(DateTime.utc(today.year, today.month, today.day));
    Set<int> numbers(Iterable<String> days) => {
      for (final d in days)
        if (parseDay(d) case final p? when _number(p) <= t) _number(p),
    };
    final days = numbers(done);
    if (days.isEmpty) return none;
    final free = numbers(without).difference(days);
    int runTo(int end) {
      var n = 0;
      for (var d = end; days.contains(d) || free.contains(d); d--) {
        if (days.contains(d)) n++;
      }
      return n;
    }

    var longest = 0;
    for (final d in days) {
      // Only from the last day of each run.
      if (days.contains(d + 1)) continue;
      final run = runTo(d);
      if (run > longest) longest = run;
    }
    return Streak(current: runTo(days.contains(t) ? t : t - 1), longest: longest, doneToday: days.contains(t), total: days.length);
  }

  static int _number(DateTime utcDay) => utcDay.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
}
