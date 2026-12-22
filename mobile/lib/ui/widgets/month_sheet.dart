/// The reader's days a month at a time, as an answer sheet: a row to a week,
/// a bubble to a day.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../theme.dart';
import 'bare_number.dart';
import 'bubble.dart';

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

/// The months from the reader's first one to this one, one at a time.
class MonthBlock extends StatefulWidget {
  const MonthBlock({required this.today, required this.first, required this.days, required this.without, super.key});

  /// As for [MonthSheet].
  final DateTime today;
  final DateTime first;
  final Set<String> days;
  final Set<String> without;

  @override
  State<MonthBlock> createState() => _MonthBlockState();
}

class _MonthBlockState extends State<MonthBlock> with RestorationMixin {
  /// yyyy-MM, or null for this month, so that the page turns with it.
  final _month = RestorableStringN(null);

  @override
  String get restorationId => 'month';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) => registerForRestoration(_month, 'month');

  @override
  void dispose() {
    _month.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final newest = DateTime.utc(widget.today.year, widget.today.month), oldest = DateTime.utc(widget.first.year, widget.first.month);
    var month = parseDay('${_month.value}-01') ?? newest;
    if (month.isBefore(oldest)) month = oldest;
    if (month.isAfter(newest)) month = newest;
    Widget arrow(int by, IconData icon, String name) {
      final to = DateTime.utc(month.year, month.month + by);
      final there = !to.isBefore(oldest) && !to.isAfter(newest);
      // One that leads nowhere stays, or TalkBack would lose its place there;
      // but it isn't seen.
      return IconButton(
        onPressed: there ? () => setState(() => _month.value = to == newest ? null : isoDay(to).substring(0, 7)) : null,
        icon: Icon(icon),
        disabledColor: Colors.transparent,
        tooltip: name,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The arrows' own margin is as wide as the page's.
        Row(
          children: [
            arrow(-1, Icons.chevron_left, S.mePrevMonth),
            Expanded(
              child: Semantics(
                header: true,
                liveRegion: true,
                child: Text(
                  bnMonthYear(month),
                  textAlign: TextAlign.center,
                  style: Type.label.copyWith(color: context.palette.ink),
                ),
              ),
            ),
            arrow(1, Icons.chevron_right, S.meNextMonth),
          ],
        ),
        MonthSheet(key: ValueKey(month), month: month, today: widget.today, first: widget.first, days: widget.days, without: widget.without),
      ],
    );
  }
}

/// How a day stands on the sheet.
enum _Day {
  /// It counts.
  done,

  /// It was left out.
  open,

  /// The reader's day, still to be done.
  now,

  /// Nothing could be done on it: before the first use, still to come, or
  /// without an edition.
  none,
}

/// One month. Weeks begin on Saturday, as in Bangladesh and in the app's own
/// weekly revision.
class MonthSheet extends StatelessWidget {
  const MonthSheet({required this.month, required this.today, required this.first, required this.days, required this.without, super.key});

  /// Any day of it.
  final DateTime month;

  /// The reader's day, which turns at eight in the morning (Library.today).
  final DateTime today;

  /// The first day that could be done (see [firstDayOf]).
  final DateTime first;

  /// The days that count and those on which no edition came out, yyyy-MM-dd.
  final Set<String> days;
  final Set<String> without;

  _Day _look(DateTime day) {
    if (day.isAfter(today)) return _Day.none;
    if (days.contains(isoDay(day))) return _Day.done;
    if (day == today) return _Day.now;
    return day.isBefore(first) || without.contains(isoDay(day)) ? _Day.none : _Day.open;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final looks = [for (var d = DateTime.utc(month.year, month.month); d.month == month.month; d = d.add(const Duration(days: 1))) _look(d)];
    final before = (DateTime.utc(month.year, month.month).weekday + 1) % 7;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2);
    // The bubbles are 30 wide, their columns 40: so the first and the last
    // bubble stand in line with the text of the page.
    Widget row(Widget? Function(int column) cell, {double height = 44, bool rule = true}) => Container(
      height: height,
      decoration: BoxDecoration(
        border: rule ? Border(top: BorderSide(color: p.printRule)) : null,
      ),
      padding: const EdgeInsets.symmetric(horizontal: gutter - 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        // On the narrowest screens the columns move closer together.
        children: [
          for (var c = 0; c < 7; c++)
            Flexible(
              child: SizedBox(width: 40, child: Center(child: cell(c))),
            ),
        ],
      ),
    );
    return Semantics(
      container: true,
      label: S.a11yMonth(bnMonthYear(month), looks.where((l) => l != _Day.none).length, looks.where((l) => l == _Day.done).length),
      child: ExcludeSemantics(
        child: Material(
          color: p.sheet,
          shape: Border.symmetric(horizontal: BorderSide(color: p.print)),
          child: Column(
            children: [
              row(
                (c) => FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    // The first of January 2000 was a Saturday.
                    bnWeekdayShort(DateTime.utc(2000, 1, 1 + c)),
                    textScaler: scaler,
                    style: Type.meta.copyWith(color: p.ink3),
                  ),
                ),
                height: scaler.scale(13) * 1.5 + 14,
                rule: false,
              ),
              for (var first = -before; first < looks.length; first += 7)
                row((c) {
                  final i = first + c;
                  return i < 0 || i >= looks.length ? null : _cell(p, bnDigits(i + 1), looks[i]);
                }),
            ],
          ),
        ),
      ),
    );
  }

  static const _size = 30.0;

  Widget _cell(Palette p, String number, _Day look) => switch (look) {
    _Day.done => Bubble(number, size: _size, grows: false, mark: Mark.filled),
    _Day.open => Bubble(number, size: _size, grows: false),
    _Day.now => BareNumber(number, size: _size, color: p.ink, ringed: true),
    _Day.none => BareNumber(number, size: _size, color: p.ink3),
  };
}
