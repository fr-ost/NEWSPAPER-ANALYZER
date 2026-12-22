/// What the front page says while the day's edition is awaited.
library;

import '../core/bn.dart';
import '../core/strings.dart';
import '../data/sync.dart';

/// One line under the date.
class DayNote {
  const DayNote(this.text, {this.retry = false, this.update = false});

  final String text;

  /// Asking the feed again now may help.
  final bool retry;

  /// Only a newer version of the app does.
  final bool update;

  @override
  bool operator ==(Object other) => other is DayNote && other.text == text && other.retry == retry && other.update == update;

  @override
  int get hashCode => Object.hash(text, retry, update);

  @override
  String toString() => 'DayNote($text${retry ? ', retry' : ''}${update ? ', update' : ''})';
}

const _night = 4 * 60, _eight = 8 * 60, _late = 8 * 60 + 30, _over = 22 * 60;

/// The newest day whose edition is due at [now]: today's from eight on.
DateTime newestDue(DateTime now) {
  final dhaka = toDhaka(now);
  return DateTime.utc(dhaka.year, dhaka.month, dhaka.day - (dhaka.hour < _eight ~/ 60 ? 1 : 0));
}

/// Null while there is nothing to say. The morning's edition is due at eight
/// in Bangladesh; until then the one of the day before is the newest there is.
///
/// [latest] is the date of the newest edition on the phone, [report] what the
/// last round of asking the feed brought (null before the first),
/// [full] when that one couldn't store anything, [last] when the feed was
/// last known to be read, and [abroad] when the phone's own clock isn't
/// Bangladesh's.
DayNote? dayNote({required DateTime now, required DateTime? latest, required SyncReport? report, bool running = false, bool full = false, DateTime? last, bool abroad = false}) {
  if (report != null && report.needsUpdate) return const DayNote(S.errSchema, update: true);
  if (report != null && report.clockWrong) return const DayNote(S.errClock, retry: true);
  final dhaka = toDhaka(now), minutes = dhaka.hour * 60 + dhaka.minute;
  final today = DateTime.utc(dhaka.year, dhaka.month, dhaka.day);
  if (latest != null && !latest.isBefore(today)) return null;

  DayNote line(String text, {bool retry = false}) => DayNote(latest == null ? text : '$text ${S.todayShowingOld(bnDayMonthOf(latest))}', retry: retry);
  if (full) return line(S.errSpace, retry: true);
  if (latest == null || latest.isBefore(newestDue(now))) {
    if (running || report == null) return const DayNote(S.todaySyncing);
    if (report.unreachable) return DayNote(last == null ? S.todayOfflineNew : S.todayOffline(S.when(last, now)), retry: true);
    if (minutes >= _eight && minutes < _late) return line(S.todayArriving);
    // An address that is behind doesn't know what has come out since.
    if (!report.current || !report.sure) return line(S.errServer, retry: true);
    if (minutes >= _over) return line(S.todayNone);
    if (minutes >= _late) return line(S.todayLate, retry: true);
    // The feed has none of yesterday either: today's is what comes next.
  }
  return minutes < _night ? null : line(abroad ? S.todayBefore8Dhaka : S.todayBefore8);
}

/// How long from [now] until the clock alone may change that line.
Duration untilNextNote(DateTime now) {
  final dhaka = toDhaka(now);
  final midnight = DateTime.utc(dhaka.year, dhaka.month, dhaka.day);
  final next = [
    for (final m in const [_night, _eight, _late, _over, 24 * 60]) midnight.add(Duration(minutes: m)),
  ].firstWhere((t) => t.isAfter(dhaka));
  return next.difference(dhaka);
}
