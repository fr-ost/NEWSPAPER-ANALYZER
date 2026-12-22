import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
import '../../domain/quiz.dart';
import '../theme.dart';
import 'paper.dart';
import 'story_view.dart' show SlowPress;

/// What comes after a story: the next one, and after the last one what is
/// left to do with the edition.
class StoryEnd extends StatelessWidget {
  const StoryEnd({required this.edition, required this.story, required this.onStory, required this.onQuiz, super.key});

  final Edition edition;
  final Story story;
  final ValueChanged<String> onStory;
  final ValueChanged<Quiz> onQuiz;

  @override
  Widget build(BuildContext context) {
    final next = edition.stories.skipWhile((s) => s.id != story.id).skip(1).firstOrNull;
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 3,
            margin: const EdgeInsets.symmetric(horizontal: gutter),
            color: context.palette.ink,
          ),
          if (next != null) _Way(S.storyNext, to: next, onTap: onStory) else ..._last(context),
        ],
      ),
    );
  }

  List<Widget> _last(BuildContext context) {
    final p = context.palette, library = context.watch<Library>();
    // This one is being read, down to here.
    final left = [
      for (final s in edition.stories)
        if (s.id != story.id && !library.isRead(edition.key, s.id)) s,
    ];
    final quiz = Quiz.daily(edition), questions = quiz?.questions ?? const [], answers = library.answers(quiz?.id ?? '');
    final open = questions.where((q) => !answers.containsKey(q.id)).length;
    final done = quiz != null && (library.isDone(quiz) || open == 0);
    return [
      if (left.isNotEmpty)
        _Way(S.endSomeLeft(left.length), to: left.first, onTap: onStory)
      else
        Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
          child: Text(S.endTitle, style: Type.heading.copyWith(color: p.ink)),
        ),
      Container(
        margin: const EdgeInsets.symmetric(horizontal: gutter),
        padding: EdgeInsets.only(top: left.isEmpty ? 4 : 14),
        decoration: left.isEmpty
            ? null
            : BoxDecoration(
                border: Border(top: BorderSide(color: p.rule)),
              ),
        child: Text(
          quiz == null
              ? (_countsToday(library) ? S.endNoQuiz : S.endNoQuestions)
              : done
              ? S.endDone
              : S.endBody(open),
          style: Type.excerpt.copyWith(color: p.ink2),
        ),
      ),
      if (quiz != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
          child: SlowPress(
            onPress: () => onQuiz(quiz),
            child: MainButton(
              done
                  ? S.resReview
                  : open < questions.length
                  ? S.quizResume
                  : S.endStart,
              onPressed: () => onQuiz(quiz),
            ),
          ),
        ),
    ];
  }

  /// Reading this edition, which asks nothing, has filled today's bubble.
  /// Before eight in the morning the bubble is still yesterday's.
  bool _countsToday(Library library) => edition.date == library.today && edition.date == library.date && library.days.contains(isoDay(edition.date));
}

/// A story to go on to: why, and its headline.
class _Way extends StatelessWidget {
  const _Way(this.why, {required this.to, required this.onTap});

  final String why;
  final Story to;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      container: true,
      button: true,
      child: SlowPress(
        onPress: () => onTap(to.id),
        child: Pressable(
          onTap: () => onTap(to.id),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 18),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(why, style: Type.meta.copyWith(color: p.ink3)),
                      const SizedBox(height: 2),
                      Text(to.headline, style: Type.headline.copyWith(color: p.ink)),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Icon(Icons.arrow_forward, size: 24, color: p.green),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
