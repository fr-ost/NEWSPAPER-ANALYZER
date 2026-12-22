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
    super.dispose();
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
    final solved = _solved.value.split(' ');
    const empty = SingleChildScrollView(child: EmptyNote(title: S.meSavedEmpty));
    Widget list(String kind, int count, IndexedWidgetBuilder row) => count == 0
        ? empty
        // Two lists can't both be the page's main one.
        : ListView.builder(
            primary: false,
            restorationId: kind,
            padding: EdgeInsets.only(bottom: pageEnd(context)),
            itemCount: count,
            itemBuilder: row,
          );
    return Scaffold(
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
                    options: [(Saved.story, stories.isEmpty ? S.meSavedStories : S.counts(stories.length, 0)), (Saved.question, questions.isEmpty ? S.meSavedQuestions : S.quizMeta(questions.length))],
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
                        return _StoryRow(key: ValueKey(s.id), story: story, edition: s.edition, date: date, onTap: () => unawaited(_open(s)));
                      }),
                      list(Saved.question, questions.length, (context, i) {
                        final (s, question) = questions[i];
                        return _QuestionRow(
                          key: ValueKey(s.id),
                          question: question,
                          edition: s.edition,
                          date: date,
                          solved: solved.contains(s.id),
                          onSolve: () => setState(() => _solved.value = '${_solved.value} ${s.id}'),
                        );
                      }),
                    ],
                  ),
                ),
              ],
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
  const _StoryRow({required this.story, required this.edition, required this.date, required this.onTap, super.key});

  final Story story;
  final String edition;
  final DateTime date;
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
                      Text(setHeadline(context, story.headline), style: Type.headline.copyWith(color: p.ink)),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.only(top: _beside(context, 14)),
                child: SaveButton.story(edition, story),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuestionRow extends StatefulWidget {
  const _QuestionRow({required this.question, required this.edition, required this.date, required this.solved, required this.onSolve, super.key});

  final Mcq question;
  final String edition;
  final DateTime date;
  final bool solved;
  final VoidCallback onSolve;

  @override
  State<_QuestionRow> createState() => _QuestionRowState();
}

class _QuestionRowState extends State<_QuestionRow> {
  final _why = GlobalKey();

  /// The button goes with this, and TalkBack stood on it.
  void _solve() {
    widget.onSolve();
    final q = widget.question;
    unawaited(SemanticsService.sendAnnouncement(View.of(context), S.quizAnswerIs(optionLetters[q.answer], q.options[q.answer]), Directionality.of(context)));
    WidgetsBinding.instance.addPostFrameCallback((_) => _why.currentContext?.findRenderObject()?.sendSemanticsEvent(const FocusSemanticEvent()));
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
            QuestionView(question: widget.question, from: _dayOf(widget.edition, widget.date), solved: widget.solved, why: _why),
            Positioned(top: _beside(context, 20), right: gutter - 12, child: SaveButton.question(widget.edition, widget.question)),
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
