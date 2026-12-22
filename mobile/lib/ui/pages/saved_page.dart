import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
import '../../data/store.dart';
import '../../domain/quiz.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/choice.dart';
import '../widgets/headline.dart';
import '../widgets/paper.dart';
import '../widgets/question.dart';
import '../widgets/story.dart';
import 'saved_story_page.dart';

/// The stories and questions the reader has kept, the last one first.
class SavedPage extends StatefulWidget {
  const SavedPage({super.key});

  @override
  State<SavedPage> createState() => _SavedPageState();
}

class _SavedPageState extends State<SavedPage> with RestorationMixin {
  /// What is shown, [Saved.story] or [Saved.question]: at first the stories,
  /// if there are any. It stays when the last one of a kind is let go, since
  /// the reader may want that one back.
  late final _kind = RestorableString(context.read<Library>().saved.any((s) => s.kind == Saved.story) ? Saved.story : Saved.question);

  /// The ids of the questions whose answer is shown, a space between them.
  final _solved = RestorableString('');

  /// Each copy is read once: the page is built again at every tap.
  final _stories = Expando<Story>();
  final _questions = Expando<Mcq>();

  /// What TalkBack is led to in each row, and in a list without any.
  final _heads = <(String, String), GlobalKey>{};
  final _none = GlobalKey();

  final _scrolls = {Saved.story: ScrollController(), Saved.question: ScrollController()};

  bool _opening = false;

  @override
  String get restorationId => 'saved';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_kind, 'kind');
    registerForRestoration(_solved, 'solved');
  }

  @override
  void dispose() {
    _kind.dispose();
    _solved.dispose();
    for (final s in _scrolls.values) {
      s.dispose();
    }
    super.dispose();
  }

  GlobalKey _head(String kind, String id) => _heads.putIfAbsent((kind, id), GlobalKey.new);

  /// Row [i] has been let go: on to the one that has taken its place.
  void _goOn(String kind, int i) {
    if (!mounted) return;
    final left = [
      for (final s in context.read<Library>().saved)
        if (s.kind == kind) s.id,
    ];
    takeAlong(left.isEmpty ? _none : _head(kind, left[math.min(i, left.length - 1)]));
  }

  /// In its edition, or else the copy that was kept: an edition may be
  /// corrected later and lose the story, or not be on this phone.
  Future<void> _open(Saved saved) async {
    if (_opening) return;
    _opening = true;
    (Edition, Story)? found;
    try {
      found = await context.read<Library>().findStory(saved.id, edition: saved.edition);
    } on Exception {
      // The copy is still there.
    }
    _opening = false;
    if (!mounted) return;
    found == null ? Go.of(context).savedStory(saved.id) : Go.of(context).story(found.$1.key, saved.id);
  }

  @override
  Widget build(BuildContext context) {
    final (saved, date) = context.select((Library l) => (l.saved, l.date));
    final stories = [
      for (final s in saved)
        if (s.kind == Saved.story)
          if (_stories[s] ??= Story.parse(s.body) case final story?) (s, story),
    ];
    final questions = [
      for (final s in saved)
        if (s.kind == Saved.question)
          if (_questions[s] ??= Mcq.parse(s.body) case final question?) (s, question),
    ];
    final solved = {
      for (final s in _solved.value.split(' '))
        if (s.split('=') case [final id, final choice]) id: int.tryParse(choice),
    };
    // Never there twice: with nothing in either list it is the whole page.
    final empty = SingleChildScrollView(
      // Or it would take the keys that are for the other list.
      primary: false,
      child: Said(
        key: _none,
        child: const EmptyNote(title: S.meSavedEmpty),
      ),
    );
    Widget list(String kind, int count, IndexedWidgetBuilder row) => count == 0
        ? empty
        : ListView.builder(
            controller: _scrolls[kind],
            restorationId: kind,
            padding: EdgeInsets.only(bottom: pageEnd(context)),
            itemCount: count,
            itemBuilder: row,
          );
    return PageKeys(
      scroll: _scrolls[_kind.value]!,
      child: Scaffold(
        appBar: const TopBar(title: S.meSaved),
        body: stories.isEmpty && questions.isEmpty
            ? empty
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: context.palette.rule)),
                    ),
                    child: ChoiceRow(
                      options: [
                        (Saved.story, stories.isEmpty ? S.meSavedStories : S.counts(stories.length, 0)),
                        (Saved.question, questions.isEmpty ? S.meSavedQuestions : S.quizMeta(questions.length)),
                      ],
                      selected: _kind.value,
                      onSelect: (v) => setState(() => _kind.value = v),
                    ),
                  ),
                  // Both stay, so that each keeps its place.
                  Expanded(
                    child: IndexedStack(
                      index: _kind.value == Saved.story ? 0 : 1,
                      sizing: StackFit.expand,
                      children: [
                        list(Saved.story, stories.length, (context, i) {
                          final (s, story) = stories[i];
                          return _StoryRow(
                            key: ValueKey(s.id),
                            head: _head(Saved.story, s.id),
                            story: story,
                            edition: s.edition,
                            date: date,
                            onTap: () => unawaited(_open(s)),
                            onLetGo: () => _goOn(Saved.story, i),
                          );
                        }),
                        list(Saved.question, questions.length, (context, i) {
                          final (s, question) = questions[i];
                          return _QuestionRow(
                            key: ValueKey(s.id),
                            head: _head(Saved.question, s.id),
                            question: question,
                            edition: s.edition,
                            date: date,
                            solved: solved.containsKey(s.id),
                            choice: solved[s.id],
                            onSolve: (choice) => setState(() => _solved.value = '${_solved.value} ${s.id}=${choice ?? ''}'),
                            onLetGo: () => _goOn(Saved.question, i),
                          );
                        }),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// The day of the edition, with its year if that isn't the year of [date].
String _dayOf(String edition, DateTime date) {
  final d = editionDay(edition);
  return d == null
      ? bnDigits(edition)
      : d.year == date.year
      ? bnDayMonth(d)
      : bnDate(d);
}

/// Where a button starts whose middle is that of a small line [top] below the
/// same edge.
double _beside(BuildContext context, double top) => math.max(0, top + MediaQuery.textScalerOf(context).scale(Type.meta.fontSize!) * Type.meta.height! / 2 - 24);

class _StoryRow extends StatelessWidget {
  const _StoryRow({required this.head, required this.story, required this.edition, required this.date, required this.onTap, required this.onLetGo, super.key});

  final GlobalKey head;
  final Story story;
  final String edition;
  final DateTime date;
  final VoidCallback onTap;
  final VoidCallback onLetGo;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      key: head,
      container: true,
      button: true,
      child: Pressable(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.rule)),
          ),
          padding: const EdgeInsets.only(left: gutter, right: gutter - 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 14, 4, 15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${_dayOf(edition, date)} · ${subjectLine(story)}', style: Type.meta.copyWith(color: p.ink3)),
                      const SizedBox(height: 2),
                      Headline(story.headline, style: Type.headline.copyWith(color: p.ink)),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.only(top: _beside(context, 14)),
                child: SaveButton.story(edition, story, onDone: onLetGo),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuestionRow extends StatefulWidget {
  const _QuestionRow({
    required this.head,
    required this.question,
    required this.edition,
    required this.date,
    required this.solved,
    required this.choice,
    required this.onSolve,
    required this.onLetGo,
    super.key,
  });

  final GlobalKey head;
  final Mcq question;
  final String edition;
  final DateTime date;
  final bool solved;

  /// The option that was pressed, if the answer was asked for that way.
  final int? choice;
  final ValueChanged<int?> onSolve;
  final VoidCallback onLetGo;

  @override
  State<_QuestionRow> createState() => _QuestionRowState();
}

class _QuestionRowState extends State<_QuestionRow> {
  final _right = GlobalKey();

  void _solve([int? choice]) {
    widget.onSolve(choice);
    final q = widget.question, answer = S.quizAnswerIs(optionLetters[q.answer], q.options[q.answer]);
    final said = choice == null
        ? answer
        : choice == q.answer
        ? S.quizRight
        : '${S.quizWrong}। $answer';
    unawaited(SemanticsService.sendAnnouncement(View.of(context), said, Directionality.of(context)));
    takeAlong(_right);
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: context.palette.rule)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Stack(
          children: [
            QuestionView(
              question: widget.question,
              from: _dayOf(widget.edition, widget.date),
              choice: widget.choice,
              solved: widget.solved,
              // Pressed, an option is answered here too; it counts nowhere.
              onPick: widget.solved ? null : _solve,
              head: widget.head,
              rightKey: _right,
            ),
            Positioned(
              top: _beside(context, 20),
              right: gutter - 12,
              child: SaveButton.question(widget.edition, widget.question, onDone: widget.onLetGo),
            ),
          ],
        ),
        if (!widget.solved)
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter - 12, 4, gutter - 12, 4),
            child: QuietButton(S.meShowAnswer, icon: Icons.visibility_outlined, onPressed: _solve),
          ),
      ],
    ),
  );
}
