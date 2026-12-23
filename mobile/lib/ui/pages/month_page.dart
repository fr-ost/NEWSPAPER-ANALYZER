import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/sync.dart';
import '../../domain/revision.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/choice.dart';
import '../widgets/headline.dart';
import '../widgets/loaded.dart';
import '../widgets/paper.dart';
import '../widgets/quiz_state.dart';
import '../widgets/story.dart';

/// What the editions on the phone say of a month, how many of its editions
/// aren't there, and whether they are on their way.
typedef _Month = ({MonthRevision revision, int missing, bool fetching});

/// A month's facts by subject, and its questions.
class MonthPage extends StatefulWidget {
  const MonthPage({required this.month, super.key});

  /// yyyy-MM
  final String month;

  @override
  State<MonthPage> createState() => _MonthPageState();
}

class _MonthPageState extends State<MonthPage> with RestorationMixin {
  /// The name of the one subject shown; empty for all.
  final _subject = RestorableString('');
  final _scroll = ScrollController();
  final _head = GlobalKey();

  /// What the page shows. While the reader is among the facts it stays as it
  /// is, whatever editions come: they would lose their place.
  _Month? _shown;
  bool _wasReading = false;
  late bool _fetching = _missing(context.read<Library>()).isNotEmpty;

  @override
  String get restorationId => 'month';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) => registerForRestoration(_subject, 'subject');

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      // Back at the head, where the page says how things stand.
      if (_wasReading && !_reading) setState(() {});
      _wasReading = _reading;
    });
    if (_fetching) unawaited(_fetch());
  }

  @override
  void dispose() {
    _subject.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// At the first story or further down. (A page that is under another one
  /// since the app was started again has no size yet.)
  bool get _reading => _scroll.hasClients && _scroll.offset >= (_headHeight ?? double.infinity);

  double? get _headHeight => switch (_head.currentContext?.findRenderObject()) {
    final RenderBox box when box.hasSize => box.size.height,
    _ => null,
  };

  /// The month's editions that aren't on the phone.
  List<String> _missing(Library library) => [
    for (final e in library.editions)
      if (!e.stored && e.key.startsWith('${widget.month}-')) e.key,
  ];

  /// Gets them for as long as the page is open. If some don't come, it is left
  /// to the reader to try again.
  Future<void> _fetch() async {
    await context.read<Sync>().fetchAll(_missing(context.read<Library>()), wanted: () => mounted);
    if (mounted) setState(() => _fetching = false);
  }

  void _retry() {
    if (_fetching) return;
    setState(() => _fetching = true);
    unawaited(_fetch());
  }

  /// Shows one subject, or all, from the first story on, with what has come
  /// meanwhile.
  void _show(String subject) {
    final reading = _reading;
    setState(() {
      _subject.value = subject;
      _shown = null;
    });
    if (!reading) return;
    // Only then: with other news in it the page's head has another height.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scroll.jumpTo(_headHeight!);
    });
  }

  static Widget _frame(BuildContext context, Widget body) => Scaffold(
    appBar: const TopBar(title: S.monthlyRevision),
    body: body,
  );

  @override
  Widget build(BuildContext context) => Loaded<MonthRevision>(
    load: (library, _) => library.month(widget.month),
    frame: _frame,
    builder: (context, revision) {
      final missing = _missing(context.watch<Library>()).length;
      if (_shown == null || !_reading) _shown = (revision: revision, missing: missing, fetching: _fetching);
      return PageKeys(scroll: _scroll, child: _frame(context, _body(context, _shown!)));
    },
  );

  Widget _body(BuildContext context, _Month month) {
    final p = context.palette;
    final (:revision, :missing, :fetching) = month;
    final only = revision.stories.keys.where((s) => s.name == _subject.value).firstOrNull;
    final choices = ColoredBox(
      color: p.paper,
      child: ChoiceRow(options: [('', S.archAll), for (final s in revision.stories.keys) (s.name, s.name)], selected: only?.name ?? '', onSelect: _show),
    );
    return CustomScrollView(
      controller: _scroll,
      restorationId: 'month list',
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            key: _head,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (missing > 0) StatusBand(fetching ? S.monthlyFetching(missing) : S.monthlyMissing(missing), action: fetching ? null : S.btnRetry, onAction: _retry),
              if (!revision.overOn(context.watch<Library>().today)) const StatusBand(S.monthlyQuizWait),
              Padding(
                padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(bnMonthYear(revision.date), style: Type.title.copyWith(color: p.ink)),
                    ),
                    if (revision.stories.isNotEmpty) ...[
                      Text(S.monthlyFactsMeta(revision.storyCount, revision.factCount), style: Type.meta.copyWith(color: p.ink2)),
                      Text(S.monthlyNote, style: Type.meta.copyWith(color: p.ink3)),
                    ],
                  ],
                ),
              ),
              _Questions(revision: revision, whole: !fetching),
            ],
          ),
        ),
        // On a phone held sideways the room is for the facts.
        if (revision.stories.length > 1) MediaQuery.sizeOf(context).height < 480 ? SliverToBoxAdapter(child: choices) : PinnedHeaderSliver(child: choices),
        for (final MapEntry(key: subject, value: stories) in revision.stories.entries)
          if (only == null || subject == only)
            SliverMainAxisGroup(
              key: ValueKey(subject),
              slivers: [
                PinnedHeaderSliver(child: PartHead(subject.name)),
                SliverList.builder(itemCount: stories.length, itemBuilder: (_, i) => _Story(stories[i])),
              ],
            ),
        SliverToBoxAdapter(child: SizedBox(height: pageEnd(context))),
      ],
    );
  }
}

/// The month's quiz, once the month is over.
class _Questions extends StatelessWidget {
  const _Questions({required this.revision, required this.whole});

  final MonthRevision revision;

  /// No more editions are on their way: the quiz keeps the questions it is
  /// begun with.
  final bool whole;

  @override
  Widget build(BuildContext context) {
    final library = context.watch<Library>();
    final quiz = library.monthQuiz(revision);
    if (quiz == null) return const SizedBox.shrink();
    final n = quiz.questions.length, begun = library.isDone(quiz) || library.isOpen(quiz);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BlockHead(S.monthlyQuiz, note: begun ? quizState(library, quiz.id, n) : S.quizMeta(n), padding: const EdgeInsets.fromLTRB(gutter, 4, gutter, 10)),
        Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 14),
          child: MainButton(quizButton(library, quiz, start: S.endStart), onPressed: whole || begun ? () => Go.of(context).quiz(quiz.id) : null),
        ),
      ],
    );
  }
}

/// A story of the month, and what to remember of it.
class _Story extends StatelessWidget {
  const _Story(this.story);

  final RevisionStory story;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.rule)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            container: true,
            button: true,
            child: Pressable(
              onTap: () => Go.of(context).story(story.edition, story.id),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(bnDayMonth(story.date), style: Type.meta.copyWith(color: p.ink3)),
                          const SizedBox(height: 2),
                          Headline(story.headline, style: Type.headlineSmall.copyWith(color: p.ink)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Icon(Icons.arrow_forward, size: 20, color: p.green),
                  ],
                ),
              ),
            ),
          ),
          Said(padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 6), whole: false, child: FactList(story.facts)),
        ],
      ),
    );
  }
}
