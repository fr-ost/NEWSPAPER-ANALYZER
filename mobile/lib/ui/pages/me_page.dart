import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/links.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
import '../../data/store.dart';
import '../../data/sync.dart';
import '../../domain/streak.dart';
import '../../services/outside.dart';
import '../../services/share.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/month_sheet.dart';
import '../widgets/paper.dart';
import '../widgets/part_rule.dart';
import '../widgets/streak.dart';

/// What the reader has done and kept, and the way to the settings.
class MePage extends StatefulWidget {
  const MePage({super.key});

  @override
  State<MePage> createState() => _MePageState();
}

class _MePageState extends State<MePage> {
  late final AppLifecycleListener _life;
  late Timer _eight;
  List<SubjectScore>? _scores;
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    _awaitEight();
    // A timer stands still while the phone sleeps.
    _life = AppLifecycleListener(
      onResume: () {
        _eight.cancel();
        setState(_awaitEight);
      },
    );
  }

  /// The reader's day turns at eight in Bangladesh, also while it is looked
  /// at.
  void _awaitEight() {
    final now = context.read<Library>().now;
    final next = readingDay(now).add(const Duration(days: 1, hours: 8));
    _eight = Timer(next.difference(toDhaka(now)), () => setState(_awaitEight));
  }

  /// Runs again whenever the library changes, and not before the frame after
  /// that: an answer is told of before it is written.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_read(context.watch<Library>()));
  }

  Future<void> _read(Library library) async {
    final turn = ++_turn;
    var scores = const <SubjectScore>[];
    try {
      scores = await library.subjectScores();
    } on Exception catch (e, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: e, stack: stack, context: ErrorDescription('while the scores were read')));
    }
    if (mounted && turn == _turn) setState(() => _scores = scores);
  }

  @override
  void dispose() {
    _life.dispose();
    _eight.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<Library>(), p = context.palette;
    final today = library.today, days = library.days, results = library.results.values, scores = _scores;
    final stories = library.saved.where((s) => s.kind == Saved.story).length, questions = library.saved.length - stories;
    final go = Icon(Icons.arrow_forward, size: 20, color: p.green);
    return SafeArea(
      bottom: false,
      child: ListView(
        primary: true,
        restorationId: 'me',
        padding: EdgeInsets.only(bottom: pageEnd(context)),
        children: [
          const PageTitle(S.tabMe),
          const PartRule(),
          _Run(streak: library.streak, late: today != library.date, zero: streakZero(library)),
          MonthBlock(
            today: today,
            first: firstDayOf(days, firstUse: library.firstDay, today: today, oldest: library.editions.lastOrNull?.date),
            days: days,
            without: library.withoutEdition.toSet(),
          ),
          if (results.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 0),
              child: MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(S.meQuizzes(results.length), style: Type.heading.copyWith(color: p.ink)),
                    Text(S.meRight(results.fold(0, (n, r) => n + r.total), results.fold(0, (n, r) => n + r.right)), style: Type.meta.copyWith(color: p.ink2)),
                  ],
                ),
              ),
            ),
          // All of it at once, a moment later, rather than rows that jump.
          if (scores != null) ...[
            const Padding(padding: EdgeInsets.only(top: 22), child: PartHead(S.meBySubject)),
            _Subjects(scores),
            const PartRule(above: 26),
            ListRow(
              S.meSaved,
              note: library.saved.isEmpty ? S.meSavedEmpty : [if (stories > 0) S.counts(stories, 0), if (questions > 0) S.quizMeta(questions)].join(' · '),
              trailing: go,
              onTap: () => Go.of(context).saved(),
            ),
            ListRow(S.meSettings, trailing: go, onTap: () => Go.of(context).settings()),
            ListRow(
              S.setShareApp,
              trailing: Icon(Icons.share_outlined, size: 20, color: p.green),
              onTap: () => unawaited(shareApp(context.read<Sync>().info)),
            ),
            ListRow(
              S.setChannel,
              note: channelHandle,
              trailing: Icon(Icons.open_in_new, size: 20, color: p.green),
              onTap: () => unawaited(openLink(context, channelUrl, ownApp: true)),
            ),
            ListRow(S.meAbout, trailing: go, onTap: () => Go.of(context).about()),
            ListRow(S.meDeveloper, note: Developer.name, trailing: go, onTap: () => Go.of(context).developer()),
          ],
        ],
      ),
    );
  }
}

/// The days in a row; a tap tells how days count.
class _Run extends StatelessWidget {
  const _Run({required this.streak, required this.late, required this.zero});

  final Streak streak;

  /// It is past midnight, and the day before can still be done.
  final bool late;
  final String zero;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final Streak(:current, :longest, :doneToday) = streak;
    final pending = late ? S.streakPendingLate : S.streakPending;
    // The words are those of StreakStrip.
    final said = switch (current) {
      0 => zero,
      1 => doneToday ? S.streakFirst : pending,
      _ => doneToday ? '' : pending,
    };
    final best = longest > current && longest > 1 ? S.streakBest(longest) : '';
    final small = [if (current > 1) said, best].where((s) => s.isNotEmpty).join(largeText(context) ? '\n' : '\u00a0· ');
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: Pressable(
          onTap: () => unawaited(showStreakRule(context)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(current > 1 ? S.streakNow(current) : said, style: (current > 1 ? Type.title : Type.ui).copyWith(color: p.ink)),
                    ),
                    const SizedBox(width: 12),
                    Icon(Icons.info_outline, size: 20, color: p.green),
                  ],
                ),
                if (small.isNotEmpty) Text(small, style: Type.meta.copyWith(color: p.ink2)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// How the reader's first answers went, by subject, in the syllabus's order.
class _Subjects extends StatelessWidget {
  const _Subjects(this.scores);

  final List<SubjectScore> scores;

  @override
  Widget build(BuildContext context) {
    if (scores.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
        child: Text(S.meBySubjectEmpty, style: Type.excerpt.copyWith(color: context.palette.ink2)),
      );
    }
    final rest = {for (final s in scores) s.subject: s};
    final rows = [
      for (final s in subjects)
        if (rest.remove(s.id) case final score?) (s.name, score.right, score.wrong),
      // What the syllabus doesn't name stands together at the end.
    ];
    if (rest.isNotEmpty) rows.add((Subject.other.name, rest.values.fold(0, (n, s) => n + s.right), rest.values.fold(0, (n, s) => n + s.wrong)));
    final percent = rows.any((r) => r.$2 + r.$3 >= _SubjectRow.enough);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        children: [for (final (name, right, wrong) in rows) _SubjectRow(name, right: right, wrong: wrong, tall: percent)],
      ),
    );
  }
}

class _SubjectRow extends StatelessWidget {
  const _SubjectRow(this.name, {required this.right, required this.wrong, required this.tall});

  final String name;
  final int right;
  final int wrong;

  /// With room for a percentage, because one of the rows has it.
  final bool tall;

  /// So many answers make a percentage worth telling.
  static const enough = 10;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, scaler = MediaQuery.textScalerOf(context);
    final total = right + wrong, share = total == 0 ? 0.0 : right / total;
    final percent = total < enough ? '' : '${bnDigits((share * 100).round())}%';
    final large = largeText(context);
    final bar = Container(
      height: 4,
      color: p.rule,
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: share,
        child: Container(color: p.ink),
      ),
    );
    final title = Text(name, style: Type.ui.copyWith(color: p.ink));
    final numbers = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: bnDigits('$right/$total'),
            style: Type.metaStrong.copyWith(color: p.ink),
          ),
          if (large ? percent.isNotEmpty : tall) TextSpan(text: large ? ' · $percent' : '\n$percent'),
        ],
      ),
      textAlign: large ? TextAlign.start : TextAlign.end,
      style: Type.meta.copyWith(color: p.ink3),
    );
    return Semantics(
      container: true,
      label: [name, S.meRight(total, right), if (percent.isNotEmpty) percent].join(', '),
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 8, gutter, 6),
          child: large
              ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [title, numbers, const SizedBox(height: 5), bar])
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [title, const SizedBox(height: 5), bar]),
                    ),
                    ConstrainedBox(
                      constraints: BoxConstraints(minWidth: scaler.scale(60)),
                      child: numbers,
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
