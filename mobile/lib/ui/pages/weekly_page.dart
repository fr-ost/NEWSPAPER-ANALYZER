import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
import '../../data/sync.dart';
import '../../domain/quiz.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/loaded.dart';
import '../widgets/paper.dart';
import '../widgets/quiz_state.dart';
import '../widgets/story.dart';

/// A Friday's edition, and which edition told each story of its week.
typedef _Week = ({Edition edition, Map<String, String> told});

/// The week's revision.
class WeeklyPage extends StatelessWidget {
  const WeeklyPage({required this.edition, super.key});

  final String edition;

  Future<_Week?> _load(Library library, Sync sync) async {
    final friday = await library.edition(edition) ?? await sync.fetch(edition);
    if (friday == null) return null;
    final told = <String, String>{};
    for (final item in friday.weekly?.items ?? const <WeeklyItem>[]) {
      final id = item.storyId;
      if (id == null) continue;
      if (await library.findStory(id) case (final e, _)) told[id] = e.key;
    }
    return (edition: friday, told: told);
  }

  static Widget _frame(BuildContext context, Widget body) => Scaffold(
    appBar: const TopBar(title: S.todayWeekly),
    body: body,
  );

  @override
  Widget build(BuildContext context) => Loaded<_Week>(
    load: _load,
    frame: _frame,
    builder: (context, week) {
      final weekly = week.edition.weekly;
      return _frame(context, weekly == null ? const EmptyNote(title: S.weeklyEmpty) : _Revision(weekly: weekly, quiz: Quiz.weekly(week.edition), told: week.told));
    },
  );
}

class _Revision extends StatelessWidget {
  const _Revision({required this.weekly, required this.quiz, required this.told});

  final Weekly weekly;
  final Quiz? quiz;
  final Map<String, String> told;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final library = context.watch<Library>(), quiz = this.quiz;
    final items = weekly.items, questions = weekly.mcqs.length;
    final noted = items.indexWhere((i) => i.gk.isNotEmpty);
    return ListView.builder(
      restorationId: 'week',
      padding: EdgeInsets.only(bottom: pageEnd(context)),
      itemCount: items.length + 2,
      itemBuilder: (context, i) => switch (i) {
        0 => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (quiz != null && (library.isDone(quiz) || library.isOpen(quiz)))
              StatusBand(
                '${S.weeklyQuiz}: ${quizState(library, quiz.id, questions)}',
                action: quizButton(library, quiz, start: S.weeklyQuiz),
                onAction: () => Go.of(context).quiz(quiz.id),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(bnRange(weekly.from, weekly.to), style: Type.title.copyWith(color: p.ink)),
                  ),
                  Text(questions == 0 ? S.todayMetaNoQuiz(items.length, weekly.minutes) : S.weeklyMeta(items.length, questions, weekly.minutes), style: Type.meta.copyWith(color: p.ink2)),
                ],
              ),
            ),
            Container(
              height: 3,
              margin: const EdgeInsets.symmetric(horizontal: gutter),
              color: p.ink,
            ),
          ],
        ),
        final n when n <= items.length => _Entry(number: n, item: items[n - 1], edition: told[items[n - 1].storyId], noted: n - 1 == noted),
        _ =>
          quiz == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.fromLTRB(gutter, 22, gutter, 0),
                  child: MainButton(quizButton(library, quiz, start: S.weeklyQuiz), onPressed: () => Go.of(context).quiz(quiz.id)),
                ),
      },
    );
  }
}

/// One of the week's stories: what to remember of it.
class _Entry extends StatelessWidget {
  const _Entry({required this.number, required this.item, required this.edition, required this.noted});

  final int number;
  final WeeklyItem item;

  /// The edition that told it, if that is known.
  final String? edition;

  /// The first general knowledge on the page says where it comes from.
  final bool noted;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final large = largeText(context);
    final small = Text([item.subject.name, if (item.days > 1) S.weeklyDays(item.days)].join(' · '), style: Type.meta.copyWith(color: p.ink3));
    final headline = Text(item.headline, style: Type.headline.copyWith(color: p.ink));
    final serial = NumeralBox(bnDigits(number), size: large ? 44 : 30);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.rule)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 8),
            child: MergeSemantics(
              child: Semantics(
                header: true,
                child: large
                    ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [serial, small, headline])
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: bubbleColumn,
                            child: Align(alignment: Alignment.topLeft, child: serial),
                          ),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [small, const SizedBox(height: 2), headline]),
                          ),
                        ],
                      ),
              ),
            ),
          ),
          if (item.facts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: gutter),
              child: FactList(item.facts),
            ),
          if (item.gk.isNotEmpty)
            Container(
              color: p.tint,
              padding: const EdgeInsets.fromLTRB(gutter, 12, gutter, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionHead(S.secGk),
                  if (noted)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(S.noteGk, style: Type.meta.copyWith(color: p.ink3)),
                    ),
                  FactList(item.gk, marked: false),
                ],
              ),
            ),
          if (edition != null)
            Semantics(
              container: true,
              button: true,
              child: Pressable(
                onTap: () => Go.of(context).story(edition!, item.storyId),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(S.quizOpenStory, style: Type.button.copyWith(color: p.green)),
                      ),
                      Icon(Icons.arrow_forward, size: 20, color: p.green),
                    ],
                  ),
                ),
              ),
            )
          else if (item.source case final source?)
            LinkRow(source, note: S.secSources, rule: false),
        ],
      ),
    );
  }
}
