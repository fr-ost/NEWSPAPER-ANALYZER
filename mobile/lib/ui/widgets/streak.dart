import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../domain/streak.dart';
import '../theme.dart';
import 'bare_number.dart';
import 'bubble.dart';

/// The reader's days in a row, as they stand; a tap tells how days count.
class StreakBlock extends StatelessWidget {
  const StreakBlock({super.key});

  @override
  Widget build(BuildContext context) {
    final library = context.watch<Library>();
    return StreakStrip(
      streak: library.streak,
      days: library.days,
      first: library.firstDay,
      without: library.withoutEdition.toSet(),
      today: library.today,
      date: library.date,
      zero: streakZero(library),
      onTap: () => unawaited(showStreakRule(context)),
    );
  }
}

/// What the count waits for: a quiz, or a story where there are no questions.
/// One that was read before doesn't count again.
String streakZero(Library library) => switch (library.latest) {
  final e? when e.mcqs.isEmpty && library.nextUnread(e) != null => S.streakZeroRead,
  _ => S.streakZero,
};

Future<void> showStreakRule(BuildContext context) => showDialog<void>(
  context: context,
  barrierLabel: S.btnClose,
  builder: (context) => AlertDialog(
    scrollable: true,
    semanticLabel: S.streakHowTitle,
    title: const Text(S.streakHowTitle),
    content: const Text(S.streakHow),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text(S.btnOk))],
  ),
);

/// The last seven days as bubbles, today at the right.
class StreakStrip extends StatelessWidget {
  const StreakStrip({required this.streak, required this.days, required this.first, required this.without, required this.today, required this.date, this.zero = S.streakZero, this.onTap, super.key});

  final Streak streak;

  /// The days that count, as yyyy-MM-dd.
  final Set<String> days;

  /// The first day that could be done, and the days on which no edition came
  /// out.
  final DateTime first;
  final Set<String> without;

  /// The reader's day, and the date it is: they differ before eight in the
  /// morning (Library.today, Library.date).
  final DateTime today;
  final DateTime date;

  /// What it says before the first day.
  final String zero;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final week = [for (var i = 6; i >= 0; i--) today.subtract(Duration(days: i))];
    final pending = today == date ? S.streakPending : S.streakPendingLate;
    final (strong, rest) = switch (streak) {
      Streak(current: 0) => ('', zero),
      Streak(current: 1, doneToday: true) => ('', S.streakFirst),
      Streak(current: 1) => ('', pending),
      Streak(:final current, doneToday: true) => (S.streakNow(current), ''),
      Streak(:final current) => (S.streakNow(current), pending),
    };
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    return Semantics(
      container: true,
      button: onTap != null,
      label: [S.streakTitle, if (strong.isNotEmpty) strong, if (rest.isNotEmpty) rest].join(', '),
      onTap: onTap,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      if (strong.isNotEmpty)
                        TextSpan(
                          text: strong,
                          style: Type.metaStrong.copyWith(color: p.ink),
                        ),
                      if (strong.isNotEmpty && rest.isNotEmpty) const TextSpan(text: ' · '),
                      if (rest.isNotEmpty) TextSpan(text: rest),
                    ],
                  ),
                  style: Type.meta.copyWith(color: p.ink2),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final d in week)
                      Column(
                        children: [
                          if (days.contains(isoDay(d)))
                            Bubble(bnDigits(d.day), mark: Mark.filled)
                          else if (d == today || wasMissed(d, first: first, without: without))
                            Bubble(bnDigits(d.day))
                          else
                            BareNumber(bnDigits(d.day), size: Bubble.scaled(context, 28), color: p.ink3),
                          const SizedBox(height: 4),
                          Text(
                            d == date ? S.tabToday : bnWeekdayShort(d),
                            textScaler: scaler,
                            style: Type.meta.copyWith(color: d == today ? p.ink : p.ink3),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
