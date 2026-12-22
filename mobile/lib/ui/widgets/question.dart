import 'package:material_ui/material_ui.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/models.dart';
import '../../domain/quiz.dart';
import '../theme.dart';
import 'bubble.dart';
import 'paper.dart';
import 'story.dart';

/// One question with its options, before and after it is answered: in a quiz,
/// in the look back at one, and among the saved questions.
///
/// Only what the reader chose is ever filled in, in ink: two filled bubbles
/// would cost the mark on a real sheet. Right and wrong are said in words as
/// well as in colour.
class QuestionView extends StatelessWidget {
  const QuestionView({
    required this.question,
    this.number,
    this.choice,
    this.solved = false,
    this.onPick,
    this.hint = '',
    this.from = '',
    this.onStory,
    this.head,
    this.rightKey,
    this.why,
    this.first,
    super.key,
  });

  final Mcq question;

  /// Its place on the sheet, from 1.
  final int? number;

  /// The option the reader chose, or [blank]; null if there is none to show.
  final int? choice;

  /// The right answer and the reason are shown.
  final bool solved;

  /// Told of the option that is pressed; null when none can be any more.
  final ValueChanged<int>? onPick;

  /// A line over the options.
  final String hint;

  /// Where the question is from, over it.
  final String from;

  /// Leads to the story the question is about.
  final VoidCallback? onStory;

  /// On the question itself, on the row of the right option and on the reason,
  /// for a page that leads there.
  final GlobalKey? head, rightKey, why;

  /// The focus of the first option, for who goes by keys.
  final FocusNode? first;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final q = question, reason = q.explanation, source = q.source;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Said(
          key: head,
          padding: const EdgeInsets.fromLTRB(gutter, 20, gutter, 18),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (number != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: bubbleColumn),
                  child: Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Text(
                      bnDigits(number.toString().padLeft(2, '0')),
                      semanticsLabel: '${S.meSavedQuestions} ${bnDigits(number!)}',
                      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                      style: Type.question.copyWith(color: p.green),
                    ),
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (from.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(from, style: Type.meta.copyWith(color: p.ink3)),
                      ),
                    Text(setHeadline(context, q.question), style: Type.question.copyWith(color: p.ink)),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (hint.isNotEmpty)
          Said(
            padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 14),
            child: Text(hint, style: Type.meta.copyWith(color: p.ink2)),
          ),
        Material(
          color: p.sheet,
          shape: Border.symmetric(horizontal: BorderSide(color: p.print)),
          child: Column(
            children: [
              for (final (i, text) in q.options.indexed)
                _Option(
                  key: i == q.answer ? rightKey : null,
                  number: i,
                  text: text,
                  choice: choice,
                  right: solved ? q.answer : null,
                  focus: i == 0 ? first : null,
                  onTap: onPick == null ? null : () => onPick!(i),
                ),
            ],
          ),
        ),
        if (solved) ...[
          if (choice == blank)
            Said(
              padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
              child: Text(S.quizWasBlank, style: Type.button.copyWith(color: p.ink2)),
            ),
          if (reason != null)
            Said(
              key: why,
              padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SectionHead(S.quizExplanation, note: q.generalKnowledge ? S.quizFromGk : S.noteReport),
                  Text(setText(context, reason), style: Type.body.copyWith(color: p.ink)),
                ],
              ),
            )
          else
            Said(
              key: why,
              padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
              child: Text(q.generalKnowledge ? S.quizFromGk : S.quizFromReport, style: Type.meta.copyWith(color: p.ink3)),
            ),
          const SizedBox(height: 10),
          // General knowledge isn't in the report: the link only says what
          // the question came from.
          if (source != null) LinkRow(source, note: q.generalKnowledge ? S.quizContext : S.secSources, rule: onStory != null),
          if (onStory != null) ToStory(onStory!),
        ],
      ],
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({required this.number, required this.text, required this.choice, required this.right, required this.focus, required this.onTap, super.key});

  final int number;
  final String text;
  final int? choice;

  /// The right option, once it may be shown.
  final int? right;
  final FocusNode? focus;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final chosen = number == choice, shown = right != null, isRight = number == right;
    final wrong = shown && chosen && !isRight;
    final said = isRight
        ? S.quizOptionRight
        : wrong
        ? S.quizOptionWrong
        : null;
    final still = MediaQuery.disableAnimationsOf(context), large = largeText(context);
    final verdict = said == null ? null : _Verdict(said, right: isRight);
    return MergeSemantics(
      child: Semantics(
        button: onTap != null,
        selected: chosen,
        label: [S.a11yOption(optionLetters[number], text), if (chosen) S.a11yChosen, ?said].join(', '),
        child: InkWell(
          onTap: onTap,
          focusNode: focus,
          child: AnimatedContainer(
            duration: still ? Duration.zero : const Duration(milliseconds: 220),
            constraints: const BoxConstraints(minHeight: 60),
            decoration: BoxDecoration(
              color: isRight
                  ? p.okTint
                  : wrong
                  ? p.badTint
                  : !shown && number.isOdd
                  ? p.printTint
                  : p.sheet.withValues(alpha: 0),
              border: number == 0 ? null : Border(top: BorderSide(color: p.printRule)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 10),
            child: ExcludeSemantics(
              child: Row(
                children: [
                  Bubble(
                    optionLetters[number],
                    size: 32,
                    mark: chosen
                        ? Mark.filled
                        : isRight
                        ? Mark.right
                        : Mark.empty,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(text, style: Type.option.copyWith(color: !shown || chosen || isRight ? p.ink : p.ink3)),
                        // Beside large text it would break the option's words.
                        if (large) ?verdict,
                      ],
                    ),
                  ),
                  // Its place is free from the start, or an option that is just
                  // as wide would grow by a line when it is marked.
                  if (!large)
                    Padding(
                      padding: const EdgeInsets.only(left: 10),
                      child: Stack(
                        alignment: Alignment.centerRight,
                        children: [
                          const Visibility.maintain(visible: false, child: _Verdict(S.quizOptionRight, right: true)),
                          ?verdict,
                        ],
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

/// What an option turned out to be, in a word and a sign.
class _Verdict extends StatelessWidget {
  const _Verdict(this.word, {required this.right});

  final String word;
  final bool right;

  @override
  Widget build(BuildContext context) {
    final color = right ? context.palette.green : context.palette.red;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(right ? Icons.check : Icons.close, size: 18, color: color),
        const SizedBox(width: 3),
        Text(
          word,
          textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
          style: Type.metaStrong.copyWith(color: color),
        ),
      ],
    );
  }
}
