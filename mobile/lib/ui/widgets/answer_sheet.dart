import 'package:material_ui/material_ui.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/models.dart';
import '../../domain/quiz.dart';
import '../theme.dart';
import 'bubble.dart';

/// A quiz as its answer sheet: one row to a question, with what was chosen
/// and, once a question is answered, what was right.
class AnswerSheet extends StatelessWidget {
  const AnswerSheet({required this.questions, required this.answers, this.onTap, super.key});

  final List<Mcq> questions;
  final Answers answers;

  /// Opens a question.
  final void Function(int index)? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final started = questions.any((q) => answers.containsKey(q.id));
    return Material(
      color: p.sheet,
      shape: Border.symmetric(horizontal: BorderSide(color: p.print)),
      child: Column(
        children: [
          for (final (i, q) in questions.indexed) _AnswerRow(number: i + 1, question: q, choice: answers[q.id], band: !started && i.isOdd, rule: i > 0, onTap: onTap == null ? null : () => onTap!(i)),
        ],
      ),
    );
  }
}

/// The same in a page's own scroll view, each row made as it comes into
/// sight: a month asks a hundred questions.
class SliverAnswerSheet extends StatelessWidget {
  const SliverAnswerSheet({required this.questions, required this.answers, this.onTap, super.key});

  final List<Mcq> questions;
  final Answers answers;

  /// Opens a question.
  final void Function(int index)? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final started = questions.any((q) => answers.containsKey(q.id)), edge = BorderSide(color: p.print);
    return SliverList.builder(
      itemCount: questions.length,
      itemBuilder: (_, i) => Material(
        color: p.sheet,
        shape: Border(top: i == 0 ? edge : BorderSide.none, bottom: i == questions.length - 1 ? edge : BorderSide.none),
        child: _AnswerRow(number: i + 1, question: questions[i], choice: answers[questions[i].id], band: !started && i.isOdd, rule: i > 0, onTap: onTap == null ? null : () => onTap!(i)),
      ),
    );
  }
}

class _AnswerRow extends StatelessWidget {
  const _AnswerRow({required this.number, required this.question, required this.choice, required this.band, required this.rule, required this.onTap});

  final int number;
  final Mcq question;
  final int? choice;
  final bool band;
  final bool rule;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final q = question;
    final (said, color, icon, mark) = switch (choice) {
      null => (S.quizOpen, p.ink3, null, ''),
      blank => (S.quizWasBlank, p.ink3, null, '০'),
      final c when c == q.answer => (S.quizOptionRight, p.green, Icons.check, '+১'),
      _ => (S.quizOptionWrong, p.red, Icons.close, '−০.৫'),
    };
    return MergeSemantics(
      child: Semantics(
        label: 'প্রশ্ন ${bnDigits(number)}: $said',
        button: onTap != null,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            decoration: BoxDecoration(
              color: band ? p.printTint : null,
              border: rule ? Border(top: BorderSide(color: p.printRule)) : null,
            ),
            padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 6),
            child: ExcludeSemantics(
              child: Row(
                children: [
                  SizedBox(
                    width: bubbleColumn,
                    child: Text(
                      bnDigits(number.toString().padLeft(2, '0')),
                      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                      style: Type.button.copyWith(color: p.ink, height: 1),
                    ),
                  ),
                  Expanded(
                    child: Wrap(
                      spacing: 14,
                      runSpacing: 6,
                      children: [
                        for (var i = 0; i < q.options.length; i++)
                          Bubble(
                            optionLetters[i],
                            grows: false,
                            mark: i == choice
                                ? Mark.filled
                                : choice != null && i == q.answer
                                ? Mark.right
                                : Mark.empty,
                          ),
                      ],
                    ),
                  ),
                  if (icon != null) Icon(icon, size: 18, color: color),
                  if (mark.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 3),
                      child: Text(
                        mark,
                        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                        style: Type.meta.copyWith(color: color),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
