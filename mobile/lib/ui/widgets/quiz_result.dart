import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../domain/quiz.dart';
import '../theme.dart';
import 'answer_sheet.dart';
import 'paper.dart';
import 'streak.dart';

/// What the sheet of a finished quiz is worth. If it lacks an answer, a
/// question has come into the edition since: the result stays what it was.
Score scoreOf(Library library, Quiz quiz) {
  final sheet = Score.of(quiz.questions, library.answers(quiz.id)), first = library.result(quiz.id);
  return sheet.finished || first == null ? sheet : Score(right: first.right, wrong: first.wrong, left: first.left, total: first.total);
}

/// A finished quiz: the mark, the marked sheet, and what to do with them.
class ResultView extends StatelessWidget {
  const ResultView({required this.quiz, required this.onQuestion, required this.onRetake, this.head, this.tries = 0, super.key});

  final Quiz quiz;

  /// On the mark, for a page that leads TalkBack there.
  final GlobalKey? head;

  /// How often the reader has begun again: another result opens at its top.
  final int tries;

  /// Opens a question of the sheet, solved.
  final ValueChanged<int> onQuestion;
  final VoidCallback onRetake;

  static String _word(Score s) => switch (s) {
    Score(:final right, :final total) when right == total => total == 1 ? S.resAllOne : S.resAll,
    Score(right: 0) => S.resNone,
    Score(wrong: 0) => S.resBlank,
    _ => S.resSome,
  };

  @override
  Widget build(BuildContext context) {
    final p = context.palette, library = context.watch<Library>();
    final answers = library.answers(quiz.id), first = library.result(quiz.id);
    final score = scoreOf(library, quiz);
    final changed = quiz.questions.any((q) => !answers.containsKey(q.id));
    final retaken = first != null && library.isRetaken(quiz) && (first.right != score.right || first.wrong != score.wrong);
    // A correction has taken a question out: the lists go on saying how many
    // there were.
    final gone = first == null ? 0 : first.total - score.total;
    final small = Type.meta.copyWith(color: p.ink3);
    return CustomScrollView(
      key: PageStorageKey('result $tries'),
      restorationId: 'result $tries',
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 24, gutter, 20),
            child: MergeSemantics(
              key: head,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Mark(score),
                  const SizedBox(height: 10),
                  Text(S.resRule, style: small),
                ],
              ),
            ),
          ),
        ),
        SliverAnswerSheet(questions: quiz.questions, answers: answers, onTap: onQuestion),
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(gutter, 16, gutter, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_word(score), style: Type.ui.copyWith(color: p.ink)),
                    if (first != null && (retaken || gone > 0))
                      Text(retaken ? S.resFirstWas(first.total, first.right) : S.resFewer(gone, first.total, first.right), style: Type.meta.copyWith(color: p.ink2)),
                    if (changed) Text(S.resChanged, style: Type.meta.copyWith(color: p.ink2)),
                  ],
                ),
              ),
              const StreakBlock(),
              Padding(
                padding: const EdgeInsets.fromLTRB(gutter - 12, 8, gutter, 24),
                child: TextButton.icon(
                  onPressed: onRetake,
                  icon: const Icon(Icons.refresh, size: 20),
                  label: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(S.resRetake),
                      Text(S.resRetakeNote, style: small),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The mark by the exam's rule, huge, and beside it, or under it when there is
/// no room, what it is made of.
class _Mark extends StatelessWidget {
  const _Mark(this.score);

  final Score score;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, mark = bnMark(score.mark);
    return Wrap(
      spacing: 16,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // The font's own minus is a hair beside such figures.
            if (score.mark < 0) Container(width: 24, height: 9, margin: const EdgeInsets.only(right: 7), color: p.ink),
            DefaultTextStyle.merge(
              // The point leaves a hole between the figures.
              style: TextStyle(letterSpacing: mark.contains('.') ? -0.07 * 72 : null),
              child: NumeralBox(mark.replaceFirst('−', ''), semanticLabel: S.resMark(mark)),
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(S.resOf(score.total), style: Type.heading.copyWith(color: p.ink)),
            Text(S.resCounts(score.right, score.wrong, score.left), style: Type.meta.copyWith(color: p.ink2)),
          ],
        ),
      ],
    );
  }
}
