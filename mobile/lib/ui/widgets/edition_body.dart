/// An edition as the front page sets it: its date, its stories, its questions
/// and what can be done with it. The page of an older edition is the same.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../../domain/quiz.dart';
import '../routes.dart';
import '../theme.dart';
import 'answer_sheet.dart';
import 'bubble.dart';
import 'edition_actions.dart';
import 'paper.dart';
import 'story.dart';
import 'streak.dart';

/// Why an edition is shorter than usual, or null if it isn't. A technical
/// fault also explains a small one, so there is never more than one reason.
String? shortNote(Edition e) => e.partial
    ? S.todayPartial
    : e.stories.length <= 2
    ? S.todaySmall
    : null;

/// The slivers of [edition], for a page that scrolls.
class EditionBody extends StatelessWidget {
  const EditionBody(this.edition, {this.lines = const [], super.key});

  final Edition edition;

  /// How things stand, in bands under the date.
  final List<Widget> lines;

  @override
  Widget build(BuildContext context) {
    final library = context.watch<Library>();
    final e = edition, weekly = e.weekly, quiz = Quiz.daily(e);
    final extras = [
      for (final x in library.extras(e))
        if (x.key != e.key) x,
    ];
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: _Dateline(e)),
        _KeepsPlace(child: Column(children: lines)),
        SliverList.list(
          children: [
            for (final (i, s) in e.stories.indexed)
              if (i == 0)
                _Lead(key: ValueKey(s.id), story: s, read: library.isRead(e.key, s.id), onTap: () => Go.of(context).story(e.key, s.id))
              else
                StoryRow(key: ValueKey(s.id), story: s, number: i + 1, read: library.isRead(e.key, s.id), onTap: () => Go.of(context).story(e.key, s.id)),
            if (quiz == null) _NoQuiz(e) else _QuizBlock(quiz, today: e.date == library.date),
            if (weekly != null || extras.isNotEmpty) const Padding(padding: EdgeInsets.only(top: 24), child: Divider()),
            if (weekly != null)
              _Further(
                S.todayWeekly,
                note: weekly.mcqs.isEmpty ? S.todayMetaNoQuiz(weekly.items.length, weekly.minutes) : S.weeklyMeta(weekly.items.length, weekly.mcqs.length, weekly.minutes),
                onTap: () => Go.of(context).weekly(e.key),
              ),
            for (final x in extras) _Further(S.todayExtra, note: S.counts(x.stories, x.mcqs), onTap: () => Go.of(context).edition(x.key)),
            const SizedBox(height: 12),
            // The clock alone can change its days: at eight, and at midnight.
            StreakBlock(key: ValueKey((library.today, library.date))),
            EditionActions(e),
            SizedBox(height: pageEnd(context)),
          ],
        ),
      ],
    );
  }
}

/// The day as a newspaper prints it, and what the edition holds.
class _Dateline extends StatelessWidget {
  const _Dateline(this.edition);

  final Edition edition;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final e = edition, day = bnDigits(e.date.day);
    final minutes = e.minutes(written: context.select((Settings s) => s.writtenOpen));
    final all = e.mcqs.isEmpty ? S.todayMetaNoQuiz(e.stories.length, minutes) : S.todayMeta(e.stories.length, e.mcqs.length, minutes);
    final date = [(bnWeekday(e.date), Type.heading, p.ink), (bnMonthYear(e.date), Type.meta, p.ink2), (banglaDate(e.date), Type.meta, p.ink3)];
    final counts = [S.counts(e.stories.length, 0), if (e.mcqs.isNotEmpty) S.quizMeta(e.mcqs.length), S.todayMinutes(minutes)];
    return Semantics(
      container: true,
      label: [if (e.extra) S.todayExtra, bnWeekday(e.date), bnDate(e.date), banglaDate(e.date), all].join(', '),
      child: ExcludeSemantics(
        child: Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.rule)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 12),
          child: LayoutBuilder(
            builder: (context, box) {
              final needed =
                  _width(context, day, Type.numeral, scaled: false) +
                  _gap +
                  date.map((d) => _width(context, d.$1, d.$2)).reduce(math.max) +
                  _gap +
                  counts.map((c) => _width(context, c, Type.meta)).reduce(math.max);
              final beside = !largeText(context) && needed <= box.maxWidth;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (e.extra)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(S.todayExtra, style: Type.label.copyWith(color: p.green)),
                    ),
                  Row(
                    children: [
                      NumeralBox(day),
                      const SizedBox(width: _gap),
                      Expanded(
                        child: Row(
                          // The last lines of both stand on one line.
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [for (final (text, style, color) in date) Text(text, style: style.copyWith(color: color))],
                                ),
                              ),
                            ),
                            if (beside)
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [for (final text in counts) Text(text, style: Type.meta.copyWith(color: p.ink2))],
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (!beside)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      // A line ends between two counts, not inside one.
                      child: Text(counts.map((c) => c.replaceAll(' ', '\u00A0')).join('\u00A0· '), style: Type.meta.copyWith(color: p.ink2)),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  static const _gap = 14.0;

  /// The width of [text] on one line, as the page sets it.
  static double _width(BuildContext context, String text, TextStyle style, {bool scaled = true}) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: MediaQuery.boldTextOf(context) ? style.copyWith(fontWeight: FontWeight.bold) : style,
      ),
      textScaler: scaled ? MediaQuery.textScalerOf(context) : TextScaler.noScaling,
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }
}

/// The story the edition opens with: its headline over the full width, and
/// how it begins.
class _Lead extends StatelessWidget {
  const _Lead({required this.story, required this.read, required this.onTap, super.key});

  final Story story;
  final bool read;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      container: true,
      button: true,
      child: Pressable(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.rule)),
          ),
          padding: const EdgeInsets.fromLTRB(gutter, 16, gutter, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: bubbleColumn),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      widthFactor: 1,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Bubble(bnDigits(1), size: 30, mark: read ? Mark.filled : Mark.empty, semanticLabel: read ? S.a11yRead(1) : S.a11yUnread(1)),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(subjectLine(story), style: Type.meta.copyWith(color: p.ink3)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(story.headline, style: titleStyle(story.headline).copyWith(color: read ? p.ink2 : p.ink)),
              if (story.whatHappened.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  story.whatHappened.replaceAll('\n', ' '),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Type.excerpt.copyWith(color: p.ink2),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The edition's questions as the sheet they are answered on.
class _QuizBlock extends StatelessWidget {
  const _QuizBlock(this.quiz, {required this.today});

  final Quiz quiz;

  /// It is the quiz of the date it is, not one of a past day.
  final bool today;

  @override
  Widget build(BuildContext context) {
    final library = context.watch<Library>();
    final result = library.result(quiz.id);
    void open([String? question]) => Go.of(context).quiz(quiz.id, question: question);
    return Column(
      children: [
        BlockHead(today ? S.quizToday : quiz.title, note: result == null ? S.quizMeta(quiz.questions.length) : S.pracDone(result.right, result.total)),
        AnswerSheet(questions: quiz.questions, answers: library.answers(quiz.id), onTap: (i) => open(quiz.questions[i].id)),
        Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
          child: MainButton(
            result != null
                ? S.resReview
                : library.isOpen(quiz)
                ? S.quizResume
                : S.endStart,
            onPressed: open,
          ),
        ),
      ],
    );
  }
}

/// In place of the questions. A story read fills the day's bubble then, if
/// that is still empty and there is one left to read.
class _NoQuiz extends StatelessWidget {
  const _NoQuiz(this.edition);

  final Edition edition;

  @override
  Widget build(BuildContext context) {
    final library = context.watch<Library>();
    final counts = !library.days.contains(isoDay(library.today)) && library.nextUnread(edition) != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(gutter, 22, gutter, 0),
      child: Text(counts ? S.quizNone : S.quizNoneHere, style: Type.ui.copyWith(color: context.palette.ink2)),
    );
  }
}

/// A row that leads to something else that came with the edition.
class _Further extends StatelessWidget {
  const _Further(this.title, {required this.note, required this.onTap});

  final String title;
  final String note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      container: true,
      button: true,
      child: Pressable(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.rule)),
          ),
          // The arrow itself, not the box around it, ends at the margin.
          padding: const EdgeInsets.fromLTRB(gutter, 12, gutter - 8, 13),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Type.headline.copyWith(color: p.ink)),
                    Text(note, style: Type.meta.copyWith(color: p.ink3)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: p.green),
            ],
          ),
        ),
      ),
    );
  }
}

/// A part of the page that may grow or go while the reader is further down:
/// what they are looking at then stays where it is.
class _KeepsPlace extends SingleChildRenderObjectWidget {
  const _KeepsPlace({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderKeepsPlace();
}

class _RenderKeepsPlace extends RenderSliverToBoxAdapter {
  double? _extent;

  @override
  void performLayout() {
    super.performLayout();
    final now = geometry!.scrollExtent, before = _extent ?? now;
    _extent = now;
    if (now != before && constraints.scrollOffset > 0 && constraints.scrollOffset >= before) {
      geometry = SliverGeometry(scrollOffsetCorrection: now - before);
    }
  }
}
