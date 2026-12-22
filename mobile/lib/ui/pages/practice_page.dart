import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/store.dart';
import '../../domain/quiz.dart';
import '../../domain/revision.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/bubble.dart';
import '../widgets/choice.dart';
import '../widgets/day_turn.dart';
import '../widgets/loaded.dart';
import '../widgets/paper.dart';
import '../widgets/quiz_state.dart';

/// Everything to practise with: the days, the weeks, the months.
class PracticePage extends StatefulWidget {
  const PracticePage({super.key});

  @override
  State<PracticePage> createState() => _PracticePageState();
}

class _PracticePageState extends State<PracticePage> with RestorationMixin, DayTurn {
  final _kind = RestorableEnum(QuizKind.daily, values: QuizKind.values);

  @override
  String get restorationId => 'practice';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) => registerForRestoration(_kind, 'kind');

  @override
  void dispose() {
    _kind.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<Library>();
    final days = <EditionInfo>[], weeks = <EditionInfo>[], months = <String, _Month>{};
    for (final e in library.editions) {
      if (e.mcqs > 0) days.add(e);
      if (e.weekly) weeks.add(e);
      final month = e.key.substring(0, 7);
      months.putIfAbsent(month, () => _Month(monthDate(month), library.today)).add(e);
    }
    final left = [
      for (final e in days) quizId(QuizKind.daily, e.key),
      for (final e in weeks)
        if (_asks(e)) quizId(QuizKind.weekly, e.key),
      for (final MapEntry(:key, value: m) in months.entries)
        if (m.over && m.asks) quizId(QuizKind.monthly, key),
    ].where((id) => library.result(id) == null).length;
    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        primary: true,
        restorationId: 'practice list',
        slivers: [
          SliverToBoxAdapter(child: PageTitle(S.tabPractice, note: left == 0 ? '' : S.pracLeft(left))),
          SliverToBoxAdapter(
            child: ChoiceRow(
              options: const [(QuizKind.daily, S.pracDaily), (QuizKind.weekly, S.pracWeekly), (QuizKind.monthly, S.pracMonthly)],
              selected: _kind.value,
              onSelect: (kind) => setState(() => _kind.value = kind),
            ),
          ),
          switch (_kind.value) {
            QuizKind.daily => _list(days, S.pracDailyEmpty, (e) => bnMonthYear(e.date), (e) => _day(library, e)),
            QuizKind.weekly => _list(weeks, S.weeklyEmpty, (e) => bnMonthYear(e.date), (e) => _week(library, e)),
            QuizKind.monthly => _list(months.entries.toList(), S.monthlyQuizWait, (m) => bnDigits(m.value.date.year), (m) => _month(library, m.key, m.value)),
          },
          SliverToBoxAdapter(child: SizedBox(height: pageEnd(context))),
        ],
      ),
    );
  }

  /// The [rows], with the name of their part wherever a new one begins.
  Widget _list<T extends Object>(List<T> rows, String empty, String Function(T) part, Widget Function(T) row) {
    if (rows.isEmpty) return SliverToBoxAdapter(child: EmptyNote(title: empty));
    final lines = <Object>[];
    String? head;
    for (final r in rows) {
      if (part(r) case final name when name != head) lines.add(head = name);
      lines.add(r);
    }
    return SliverList.builder(
      // The rows of another kind are other rows: no bubble of theirs is
      // filled in before the reader's eyes.
      key: ValueKey(_kind.value),
      itemCount: lines.length,
      itemBuilder: (context, i) => switch (lines[i]) {
        final T r => row(r),
        final name => PartHead(name as String),
      },
    );
  }

  Widget _day(Library library, EditionInfo e) {
    final id = quizId(QuizKind.daily, e.key), result = library.result(id);
    return _QuizRow(
      number: e.date.day,
      title: e.key == isoDay(library.date) ? S.quizToday : '${bnWeekday(e.date)}, ${bnDayMonth(e.date)}',
      small: [if (e.extra) S.todayExtra, S.quizMeta(result?.total ?? e.mcqs), if (result == null) quizState(library, id, e.mcqs)].join(' · '),
      result: result,
      onTap: () => Go.of(context).quiz(id),
    );
  }

  /// A Friday's revision takes in the seven days up to its own.
  Widget _week(Library library, EditionInfo e) {
    final id = quizId(QuizKind.weekly, e.key), result = library.result(id), weekly = library.peek(e.key)?.weekly;
    return _QuizRow(
      number: e.date.day,
      title: bnRange(weekly?.from ?? e.date.subtract(const Duration(days: 6)), weekly?.to ?? e.date),
      small: [if (e.weeklyMcqs > 0) S.quizMeta(result?.total ?? e.weeklyMcqs), if (!_asks(e)) S.weeklyRead else if (result == null) quizState(library, id, e.weeklyMcqs)].join(' · '),
      result: result,
      onTap: () => Go.of(context).weekly(e.key),
    );
  }

  Widget _month(Library library, String key, _Month m) {
    final id = quizId(QuizKind.monthly, key), editions = S.editions(m.editions);
    Widget row(String small) => _QuizRow(number: m.date.month, title: bnMonth(m.date.month), small: small, result: library.result(id), onTap: () => Go.of(context).month(key));
    if (!m.over) return row('$editions · ${S.weeklyRead}\n${S.monthlyQuizWait}');
    if (!m.asks || library.result(id) != null) return row(editions);
    if (library.answers(id).isEmpty) return row('$editions · ${S.pracNew}');
    // How many questions a month has is only known once it is put together.
    return QuizLoaded(id, frame: (_, _) => row(editions), builder: (_, quiz) => row('$editions · ${quizState(library, id, quiz.questions.length)}'));
  }

  /// Whether a weekly revision has questions: known once it is on the phone.
  static bool _asks(EditionInfo e) => !e.stored || e.weeklyMcqs > 0;
}

/// A month in the list.
class _Month {
  _Month(this.date, DateTime today) : over = !today.isBefore(DateTime.utc(date.year, date.month + 1));

  /// Its first day.
  final DateTime date;

  /// Its quiz is there from the day after its last.
  final bool over;
  int editions = 0;
  bool asks = false;

  void add(EditionInfo e) {
    editions++;
    asks |= e.mcqs > 0;
  }
}

/// A quiz in a list: its bubble, which is filled once it is done, what it is
/// about, and how it stands.
class _QuizRow extends StatelessWidget {
  const _QuizRow({required this.number, required this.title, required this.small, required this.result, required this.onTap});

  final int number;
  final String title;
  final String small;
  final QuizResult? result;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final r = result;
    return Semantics(
      container: true,
      button: true,
      child: BubbleRow(
        bubble: Bubble(bnDigits(number), size: 30, mark: r == null ? Mark.empty : Mark.filled),
        padding: const EdgeInsets.fromLTRB(gutter, 12, gutter, 14),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // So that the bubble and the title stand on one line.
            const SizedBox(height: 3),
            Text(title, style: Type.headlineSmall.copyWith(color: r == null ? p.ink : p.ink2)),
            const SizedBox(height: 2),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Text(small, style: Type.meta.copyWith(color: p.ink3)),
                ),
                if (r != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Text(
                      '${bnDigits(r.right)}/${bnDigits(r.total)}',
                      semanticsLabel: S.resScore(r.total, r.right),
                      style: Type.metaStrong.copyWith(color: p.ink),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
