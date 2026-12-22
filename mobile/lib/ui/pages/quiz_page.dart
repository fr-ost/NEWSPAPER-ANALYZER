import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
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
import '../widgets/loaded.dart';
import '../widgets/paper.dart';
import '../widgets/question.dart';
import '../widgets/quiz_result.dart';
import '../widgets/quiz_state.dart';
import '../widgets/result_card.dart';
import '../widgets/story.dart';

/// One quiz, its result, and the look back at the answers.
class QuizPage extends StatelessWidget {
  const QuizPage({required this.quiz, this.question, super.key});

  final String quiz;

  /// The question to open at, if the quiz still has it.
  final String? question;

  @override
  Widget build(BuildContext context) => QuizLoaded(
    quiz,
    frame: _frame,
    builder: (_, quiz) => quiz.kind == QuizKind.weekly
        // Its questions don't say which day's news they are about.
        ? Loaded<Map<String, String>>(
            version: Loaded.once,
            load: (library, _) => _origins(library, quiz),
            frame: _frame,
            builder: (_, origins) => _Visit(quiz: quiz, origins: origins, question: question),
          )
        : _Visit(quiz: quiz, origins: quiz.origins, question: question),
  );

  static Widget _frame(BuildContext context, Widget body) => Scaffold(appBar: const TopBar(close: true), body: body);

  static Future<Map<String, String>> _origins(Library library, Quiz quiz) async => {
    for (final q in quiz.questions)
      if (q.storyId case final id?)
        if (await library.findStory(id) case (final edition, _)?) q.id: edition.key,
  };
}

/// The reader at a quiz: at a question, at the result, or looking back at the
/// answers from there.
class _Visit extends StatefulWidget {
  const _Visit({required this.quiz, required this.origins, required this.question});

  final Quiz quiz;

  /// The edition whose news a question is about, by the question's id.
  final Map<String, String> origins;
  final String? question;

  @override
  State<_Visit> createState() => _VisitState();
}

class _VisitState extends State<_Visit> with RestorationMixin {
  /// The question on the page. Null stands for the result, or as long as
  /// there is none for the first question without an answer.
  late final _at = RestorableStringN(widget.question);

  /// The reader wants another try. The old answers stay until the first new
  /// one is given.
  final _again = RestorableBool(false);

  /// Another try has begun in this visit: now the sheet is open until it is
  /// full. How many have begun tells one result from the next.
  bool _begun = false;
  final _tries = RestorableInt(0);

  /// Back leads from a solved question to the result, not out of the quiz.
  /// One that was opened at a question has shown no result yet.
  late bool _fromResult = widget.question == null;

  /// On the reader's first quiz ever. It stays over a question that is
  /// answered now, so that nothing moves under the finger.
  bool _hint = false;

  /// The answer given to this question just now, and whether the pen is still
  /// on its bubble.
  int? _given;
  bool _filling = false;
  Timer? _pen;

  /// Whether taps count: not while the second half of a double tap may still
  /// land on what has just appeared.
  bool _calm = false;
  Timer? _calming;

  /// The question or the mark, the row of the right answer, and the reason.
  /// Others for each question, or the rows of two questions would be taken for
  /// the same.
  var _head = GlobalKey(), _right = GlobalKey(), _why = GlobalKey();

  /// The first option, and the button at the foot.
  final _first = FocusNode(), _main = FocusNode();

  bool _sharing = false, _full = false;
  final _stories = <String, Future<(Edition, Story)?>>{};

  late final _library = context.read<Library>();
  Quiz get quiz => _library.corrected(widget.quiz);

  @override
  String get restorationId => 'quiz';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_at, 'at');
    registerForRestoration(_again, 'again');
    registerForRestoration(_tries, 'tries');
    _arrive();
  }

  @override
  void dispose() {
    _pen?.cancel();
    _calming?.cancel();
    _at.dispose();
    _again.dispose();
    _tries.dispose();
    _first.dispose();
    _main.dispose();
    super.dispose();
  }

  // ---- The sheet

  int? _choice(Mcq q) {
    final sheet = _again.value ? null : _library.answers(quiz.id)[q.id];
    // A month's first answer takes a moment to reach the library.
    return sheet ?? (q.id == _at.value ? _given : null);
  }

  /// The first question without an answer after the one at [after], round to
  /// the start if need be.
  Mcq? _open([int after = -1]) {
    final all = quiz.questions;
    return [...all.skip(after + 1), ...all.take(after + 1)].where((q) => _choice(q) == null).firstOrNull;
  }

  /// Handed in. A question that has come into the edition since then doesn't
  /// open the sheet again.
  bool get _over {
    final result = _library.result(quiz.id);
    return _open() == null || (result != null && !_again.value && !_begun && _library.answers(quiz.id).length >= result.total);
  }

  /// The marked sheet is looked through, one solved question after the other.
  bool get _looking => _given == null && _over;

  /// None for the result. Another page may have begun a new try meanwhile, so
  /// this is asked anew each time.
  Mcq? get _question => quiz.questions.where((q) => q.id == _at.value).firstOrNull ?? (_over ? null : _open());

  // ---- From one to the next

  /// Turns to [question], or to the result.
  void _show(Mcq? question) {
    // Who leafs through the answers may do so as fast as they like.
    final leafing = _looking && _question != null && question != null;
    setState(() {
      _at.value = question?.id;
      _given = null;
    });
    _arrive(pause: !leafing);
    _tell(question == null ? S.resTitle : S.quizProgress(quiz.questions.indexOf(question) + 1, quiz.questions.length));
    takeAlong(_head);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _lead(question == null || _looking ? _main : _first);
    });
  }

  /// Takes along who goes by keys: else they would start at the top again.
  void _lead(FocusNode to) {
    if (FocusManager.instance.highlightMode == FocusHighlightMode.traditional) to.requestFocus();
  }

  void _arrive({bool pause = true}) {
    final q = _question;
    _head = GlobalKey();
    _right = GlobalKey();
    _why = GlobalKey();
    if (q == null) _fromResult = true;
    _hint = q != null && _choice(q) == null && !_looking && !context.read<Settings>().quizKnown;
    if (pause) _pause();
  }

  void _pause() {
    _calm = false;
    _calming?.cancel();
    _calming = Timer(const Duration(milliseconds: 400), () => _calm = true);
  }

  void _next(int at) {
    if (_calm) _show(_looking ? quiz.questions.elementAtOrNull(at + 1) : _open(at));
  }

  /// Goes through the answers, from the first one that needs a look.
  void _review() {
    if (!_calm) return;
    final all = quiz.questions;
    bool wrong(Mcq q) => _choice(q) != null && _choice(q) != blank && _choice(q) != q.answer;
    _show(all.where(wrong).firstOrNull ?? all.where((q) => _choice(q) == blank).firstOrNull ?? all.first);
  }

  void _retake() {
    _again.value = true;
    _show(quiz.questions.first);
  }

  void _back() {
    _again.value = false;
    _show(null);
  }

  // ---- An answer

  void _answer(Mcq q, int choice) {
    if (!_calm || _choice(q) != null) return;
    _pause();
    if (_again.value) {
      _again.value = false;
      _begun = true;
      _tries.value++;
      unawaited(_keep(_library.retake(quiz)));
    }
    final write = choice != blank && !MediaQuery.disableAnimationsOf(context);
    setState(() {
      _at.value = q.id;
      _given = choice;
      _filling = write;
    });
    unawaited(_keep(_library.answer(quiz, q, choice)));
    if (choice != blank) unawaited(HapticFeedback.lightImpact());
    if (_open() == null) context.read<Settings>().quizKnown = true;
    // As in the exam hall: first the bubble is filled in, then it is marked.
    write ? _pen = Timer(const Duration(milliseconds: 280), () => _solve(q, choice)) : _solve(q, choice);
  }

  /// Waits until an answer is written down. A full phone can't keep it, which
  /// is said once: the quiz goes on all the same.
  Future<void> _keep(Future<void> write) async {
    try {
      await write;
    } on Exception {
      if (!mounted || _full) return;
      _full = true;
      say(context, S.errSpaceAnswers);
    }
  }

  void _solve(Mcq q, int choice) {
    setState(() => _filling = false);
    final answer = S.quizAnswerIs(optionLetters[q.answer], q.options[q.answer]);
    _tell(choice == q.answer ? S.quizRight : '${choice == blank ? S.quizWasBlank : S.quizWrong}। $answer');
    // The button that left it blank is no longer there.
    if (choice == blank) takeAlong(_why);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _right.currentContext;
      if (!mounted || row == null) return;
      _lead(_main);
      unawaited(Scrollable.ensureVisible(row, alignment: 0.5, duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200), curve: Curves.easeOutCubic));
    });
  }

  void _tell(String text) => unawaited(SemanticsService.sendAnnouncement(View.of(context), text, Directionality.of(context)));

  // ---- The page

  Future<(Edition, Story)?>? _storyOf(Mcq q) {
    final id = q.storyId;
    return id == null ? null : _stories[q.id] ??= _library.findStory(id, edition: widget.origins[q.id] ?? quiz.editionOf(q));
  }

  Future<void> _share() async {
    if (_sharing) return;
    _sharing = true;
    try {
      await shareResult(context, quiz);
    } finally {
      _sharing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, library = context.watch<Library>();
    final q = _question, all = quiz.questions;
    final at = q == null ? -1 : all.indexOf(q);
    final back = q != null && _fromResult && (_looking || _again.value);
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    final counter = all.length < 10 ? 48.0 : 64.0;
    return PopScope(
      canPop: !back,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) return _back();
        if (!_over && library.answers(quiz.id).isNotEmpty) say(context, S.quizLeft);
      },
      child: Scaffold(
        appBar: TopBar(
          close: !back,
          middle: Padding(
            // In the middle also when the counter is wide.
            padding: EdgeInsets.only(left: q == null ? 8 : counter - 40, right: 8),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Semantics(
                  header: true,
                  namesRoute: true,
                  child: Text(
                    quizTitle(library, quiz),
                    textScaler: scaler,
                    style: Type.headline.copyWith(color: p.ink),
                  ),
                ),
              ),
            ),
          ),
          actions: [
            if (q == null)
              IconButton(onPressed: () => unawaited(_share()), icon: const Icon(Icons.share_outlined), tooltip: S.resShare)
            else
              Container(
                width: counter,
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: gutter - 4),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${bnDigits(at + 1)}/${bnDigits(all.length)}',
                    semanticsLabel: S.quizProgress(at + 1, all.length),
                    textScaler: scaler,
                    style: Type.meta.copyWith(color: p.ink2),
                  ),
                ),
              ),
          ],
        ),
        body: _Appear(
          // Something new for each question, which so begins at its top.
          key: ValueKey(q?.id),
          child: q == null ? ResultView(quiz: quiz, head: _head, tries: _tries.value, onQuestion: (i) => _show(all[i]), onRetake: _retake) : _page(context, q, at),
        ),
        bottomNavigationBar: _foot(q, at),
      ),
    );
  }

  Widget _page(BuildContext context, Mcq q, int at) {
    final choice = _choice(q);
    final day = quiz.kind == QuizKind.daily ? null : parseDay(widget.origins[q.id]?.substring(0, 10));
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        restorationId: 'question',
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FutureBuilder(
                future: _looking ? _storyOf(q) : null,
                builder: (context, found) => QuestionView(
                  question: q,
                  number: at + 1,
                  choice: choice,
                  solved: _looking || (choice != null && !_filling),
                  onPick: _looking || choice != null ? null : (i) => _answer(q, i),
                  hint: _hint ? S.quizHint : '',
                  from: day == null ? '' : S.quizAskedOn(bnDayMonthOf(day)),
                  onStory: switch (found.data) {
                    (final edition, final story)? => () => Go.of(context).story(edition.key, story.id),
                    null => null,
                  },
                  head: _head,
                  rightKey: _right,
                  why: _why,
                  first: _first,
                ),
              ),
              Said(
                padding: const EdgeInsets.fromLTRB(gutter, 24, gutter, 16),
                child: Text(S.quizMade, style: Type.meta.copyWith(color: context.palette.ink3)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _foot(Mcq? q, int at) {
    if (q == null) {
      return _Foot([
        Expanded(
          child: MainButton(S.resReview, focusNode: _main, onPressed: _review),
        ),
      ]);
    }
    if (!_looking && (_filling || _choice(q) == null)) {
      return _Foot([TextButton(onPressed: () => _answer(q, blank), child: const Text(S.quizBlank))]);
    }
    final last = _looking ? at == quiz.questions.length - 1 : _open(at) == null;
    return _Foot([
      SaveButton.question(widget.origins[q.id] ?? quiz.key, q),
      const SizedBox(width: 8),
      if (_looking)
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Tooltip(
            message: S.quizPrev,
            excludeFromSemantics: true,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.square(52),
                padding: EdgeInsets.zero,
                side: at == 0 ? BorderSide(color: context.palette.rule) : null,
              ),
              onPressed: at == 0 ? null : () => _show(quiz.questions[at - 1]),
              child: const Icon(Icons.chevron_left, size: 24, semanticLabel: S.quizPrev),
            ),
          ),
        ),
      Expanded(
        child: MainButton(last ? S.quizResult : S.quizNext, focusNode: _main, onPressed: () => _next(at)),
      ),
    ], left: gutter - 12);
  }
}

/// The next question fades in, so that it is seen to be another one. For
/// TalkBack it is there at once.
class _Appear extends StatelessWidget {
  const _Appear({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: MediaQuery.disableAnimationsOf(context) ? 1 : 0, end: 1),
    duration: const Duration(milliseconds: 160),
    builder: (_, shown, child) => Opacity(opacity: shown, alwaysIncludeSemantics: true, child: child),
    child: child,
  );
}

/// What can be done now, in one place at the foot while the page scrolls.
class _Foot extends StatelessWidget {
  const _Foot(this.children, {this.left = gutter});

  final List<Widget> children;
  final double left;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: context.palette.rule)),
    ),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(left, 12, gutter, 12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: children),
        ),
      ),
    ),
  );
}
