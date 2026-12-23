import 'package:bcs_daily_news/core/links.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/feed.dart';
import 'package:bcs_daily_news/data/store.dart';
import 'package:bcs_daily_news/data/sync.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/settings.dart';
import 'package:bcs_daily_news/domain/streak.dart';
import 'package:bcs_daily_news/ui/shell.dart';
import 'package:bcs_daily_news/ui/theme.dart';
import 'package:bcs_daily_news/ui/widgets/answer_sheet.dart';
import 'package:bcs_daily_news/ui/widgets/bare_number.dart';
import 'package:bcs_daily_news/ui/widgets/bubble.dart';
import 'package:bcs_daily_news/ui/widgets/choice.dart';
import 'package:bcs_daily_news/ui/widgets/loaded.dart';
import 'package:bcs_daily_news/ui/widgets/paper.dart';
import 'package:bcs_daily_news/ui/widgets/question.dart';
import 'package:bcs_daily_news/ui/widgets/story.dart';
import 'package:bcs_daily_news/ui/widgets/streak.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'support/app.dart';
import 'support/data.dart';
import 'support/practice.dart';

/// A phone where nothing can be stored any more.
class _FullPhone extends Sync {
  _FullPhone(TestApp app)
    : super(
        app.boot.store,
        app.library,
        client: (_) => FeedClient(bases: [app.host.base], client: MockClient((r) async => app.host.answer(r))),
        clock: () => app.now,
      );

  @override
  bool get full => true;
}

void main() {
  Widget page(List<Widget> children) => Scaffold(
    appBar: const TopBar(title: 'Pieces'),
    body: ListView(children: children),
  );

  testWidgets('a story\'s pieces', (tester) async {
    final app = await TestApp.open(tester);
    final e = app.library.latest!, s = e.stories.first;
    var opened = '';
    Widget pieces() => page([
      for (final (i, s) in e.stories.take(3).indexed) StoryRow(story: s, number: i + 1, read: i == 1, onTap: () => opened = s.id),
      Padding(
        padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SectionHead(S.secPrelims, note: S.noteReport),
            FactList([for (final f in s.prelimsFacts) f.text]),
          ],
        ),
      ),
      LinkRow(s.sources.first, note: S.storyPublished('২১ ডিসেম্বর')),
      SaveButton.story(e.key, s),
    ]);
    for (final (name, dark, scale, size) in [('light', false, 1.0, const Size(360, 1100)), ('dark', true, 1.0, const Size(360, 1100)), ('large', false, 2.0, const Size(320, 2600))]) {
      await app.show(pieces(), dark: dark, textScale: scale, size: size);
      expect(tester.takeException(), isNull);
      await app.shot('story_$name');
    }
    await app.show(pieces(), size: const Size(360, 1400));
    await app.tap(feedText(e.stories[1].headline));
    expect(opened, e.stories[1].id);
    await app.tap(find.text(publisherOf(s.sources.first.uri, s.sources.first.name)).first);
    expect(app.links.single, s.sources.first.uri);
    await app.tap(find.byTooltip(S.btnSave));
    expect(app.library.saved.single.kind, Saved.story);
    expect(find.text(S.toastSaved), findsOneWidget);
    await app.tap(find.byTooltip(S.btnUnsave));
    expect(app.library.saved, isEmpty);
    await app.tap(find.text(S.btnUndo));
    expect(app.library.saved.single.id, s.id);
  });

  testWidgets('the days in a row, in words', (tester) async {
    final app = await TestApp.open(tester);
    final day = DateTime.utc(2026, 12, 22);
    Widget strip(int current, {bool done = false, DateTime? date}) => StreakStrip(
      streak: Streak(current: current, longest: 9, doneToday: done, total: current),
      days: const {},
      first: day,
      without: const {},
      today: day,
      date: date ?? day,
    );
    await app.show(page([strip(0), strip(1, done: true), strip(1), strip(4, done: true), strip(4), strip(4, date: day.add(const Duration(days: 1)))]));
    for (final text in [S.streakZero, S.streakFirst, S.streakPending, S.streakNow(4), '${S.streakNow(4)} · ${S.streakPending}', '${S.streakNow(4)} · ${S.streakPendingLate}']) {
      expect(find.text(text, findRichText: true), findsOneWidget, reason: text);
    }
    expect(find.text(S.tabToday), findsNWidgets(5));

    // Before the first use, and without an edition, there was nothing to miss.
    String shown() => [
      for (final w in tester.widgetList(find.byWidgetPredicate((w) => w is Bubble || w is BareNumber)))
        switch (w) {
          Bubble(:final label, mark: Mark.filled) => '$label+',
          Bubble(:final label) => '$label?',
          _ => (w as BareNumber).number,
        },
    ].join(' ');
    await app.show(
      page([
        StreakStrip(streak: Streak.none, days: const {'2026-12-17', '2026-12-18', '2026-12-21'}, first: DateTime.utc(2026, 12, 17), without: const {'2026-12-20'}, today: day, date: day),
      ]),
    );
    expect(shown(), '১৬ ১৭+ ১৮+ ১৯? ২০ ২১+ ২২?');
    await app.show(page([const StreakBlock()]));
    await app.tap(find.byType(StreakBlock));
    expect(find.text(S.streakHow), findsOneWidget);
    await app.shot('streak_rule');
  });

  testWidgets('choosing in a row, and the head of a part', (tester) async {
    final app = await TestApp.open(tester);
    var chosen = '';
    Widget row() => StatefulBuilder(
      builder: (context, set) => page([
        ChoiceRow(options: [('', S.archAll), for (final s in subjects) (s.id, s.name)], selected: chosen, onSelect: (v) => set(() => chosen = v)),
        const PartHead('ডিসেম্বর ২০২৬', note: '২২টি সংখ্যা'),
      ]),
    );
    for (final (name, dark, scale) in [('light', false, 1.0), ('large_dark', true, 2.0)]) {
      chosen = '';
      await app.show(row(), dark: dark, textScale: scale);
      final last = find.bySemanticsLabel(subjects.last.name);
      await tester.ensureVisible(last);
      await app.tap(last);
      expect(chosen, subjects.last.id);
      await app.shot('choice_row_$name');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a row that goes on beyond the edge of the screen shows it', (tester) async {
    final app = await TestApp.open(tester);
    final row = page([
      ChoiceRow(options: [('', S.archAll), for (final s in subjects) (s.id, s.name)], selected: '', onSelect: (_) {}),
      ChoiceRow(options: const [(QuizKind.daily, S.pracDaily), (QuizKind.weekly, S.pracWeekly), (QuizKind.monthly, S.pracMonthly)], selected: QuizKind.daily, onSelect: (_) {}),
    ]);
    for (final scale in [1.0, 1.15, 1.3, 2.0]) {
      for (final width in [320.0, 360.0, 384.0, 392.7, 411.4, 414.0, 428.0, 480.0]) {
        await app.show(row, textScale: scale, size: Size(width, 640), ratio: 2);
        Iterable<Rect> options(int n) => [
          for (final e in find.descendant(of: find.byWidgetPredicate((w) => w is ChoiceRow).at(n), matching: find.byType(Pressable)).evaluate())
            (e.renderObject! as RenderBox).localToGlobal(Offset.zero) & (e.renderObject! as RenderBox).size,
        ];
        // A part of a bubble or of its words on this side, some more beyond.
        expect(options(0).where((r) => r.left + 11 < width && r.right - 11 > width), hasLength(1), reason: '$width x $scale');
        if (scale == 1) expect(options(1).last.right, lessThanOrEqualTo(width), reason: 'three fit into $width');
      }
    }
  });

  testWidgets('what has one name for a screen reader can be pressed by it too', (tester) async {
    final app = await TestApp.open(tester), semantics = tester.ensureSemantics();
    var chosen = '', opened = 0;
    await app.show(
      page([
        ChoiceRow(options: const [('', S.archAll), ('economy', 'অর্থনীতি')], selected: '', onSelect: (v) => chosen = v),
        const TextSizeChooser(),
        StreakStrip(streak: Streak.none, days: const {}, first: app.library.firstDay, without: const {}, today: app.library.today, date: app.library.date, onTap: () => opened++),
      ]),
    );
    tester.semantics.tap(find.semantics.byLabel('অর্থনীতি'));
    tester.semantics.tap(find.semantics.byLabel(S.setTextSizes.last));
    tester.semantics.tap(find.semantics.byLabel(RegExp(S.streakTitle)));
    expect((chosen, app.settings.textSize, opened), ('economy', Settings.textSizes.last, 1));

    await app.show(null);
    tester.semantics.tap(find.semantics.byLabel('${S.tabMe}, ট্যাব'));
    await app.settle();
    expect(tester.state<ShellState>(find.byType(Shell)).tab, ShellTab.me);
    semantics.dispose();
  });

  testWidgets('everything fits every shape and can be pressed', (tester) async {
    final app = await TestApp.open(tester);
    final e = app.library.latest!;
    await app.everyShape(
      page([
        const StatusBand(S.todayNoticesOff, action: S.btnTurnOn),
        StoryRow(story: e.stories.first, number: 1, read: false, onTap: () {}),
        AnswerSheet(questions: e.mcqs, answers: {e.mcqs.first.id: e.mcqs.first.answer}, onTap: (_) {}),
        const StreakBlock(),
        LinkRow(e.stories.first.sources.first),
        const TextSizeChooser(),
        SwitchRow(S.setDaily, note: S.setDailyWhen(abroad: true), value: true, onChanged: (_) {}),
      ]),
      'shape',
    );
  });

  testWidgets('choosing one of a few, and the size of the text', (tester) async {
    final app = await TestApp.open(tester);
    String? chosen;
    await app.show(
      Builder(
        builder: (context) => page([
          TextButton(
            onPressed: () async => chosen = await chooseOne(context, title: S.setEvening, options: [for (final (i, t) in S.setEveningTimes.indexed) ('$i', t)], selected: '2'),
            child: const Text('one'),
          ),
          TextButton(onPressed: () => showTextSize(context), child: const Text('size')),
        ]),
      ),
    );
    final semantics = tester.ensureSemantics();
    await app.tap(find.text('one'));
    expect(find.bySemanticsLabel(S.btnClose), findsNWidgets(2), reason: 'the handle of the sheet, and the page behind it');
    await app.shot('choice');
    await app.tap(find.text(S.setEveningTimes[4]));
    expect(chosen, '4');
    await app.tap(find.text('size'));
    expect(find.bySemanticsLabel(S.btnClose), findsNWidgets(2));
    semantics.dispose();
    await app.shot('text_size');
    await app.tap(find.bySemanticsLabel(S.setTextSizes.last));
    expect(app.settings.textSize, Settings.textSizes.last);
    await app.shot('text_size_large');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a question before and after the answer', (tester) async {
    final app = await TestApp.open(tester);
    final q = app.library.latest!.mcqs.first;
    for (final (name, choice, solved, dark, scale, size) in [
      ('open', null, false, false, 1.0, const Size(360, 800)),
      ('wrong', (q.answer + 1) % 4, true, false, 1.0, const Size(360, 1000)),
      ('wrong_dark', (q.answer + 1) % 4, true, true, 1.0, const Size(360, 1000)),
      ('right', q.answer, true, false, 1.0, const Size(360, 1000)),
      ('blank', blank, true, false, 1.0, const Size(360, 1000)),
      ('large', (q.answer + 1) % 4, true, false, 2.0, const Size(320, 2200)),
    ]) {
      int? picked;
      await app.show(
        page([
          QuestionView(
            question: q,
            number: 1,
            choice: choice,
            solved: solved,
            onPick: solved ? null : (i) => picked = i,
            hint: solved ? '' : S.quizHint,
            from: S.quizAskedOn('২২ ডিসেম্বরের'),
            onStory: () {},
          ),
        ]),
        dark: dark,
        textScale: scale,
        size: size,
      );
      expect(tester.takeException(), isNull, reason: name);
      await app.shot('question_$name');
      expect(find.text(S.quizExplanation), solved && q.explanation != null ? findsOneWidget : findsNothing);
      await tester.tap(find.text(q.options[2]));
      expect(picked, solved ? isNull : 2);
    }
  });

  testWidgets('an edition that isn\'t on the phone comes from the feed, or can be tried again', (tester) async {
    final app = await TestApp.open(tester, without: 1);
    app.host.down = true;
    await app.show(EditionLoaded('2026-12-22', builder: (_, e) => page([Text(e.stories.first.headline)])));
    expect(find.text(S.errNotOnPhone), findsOneWidget);
    // Now there is an answer, but none that helps.
    app.host.down = false;
    await app.tap(find.text(S.btnRetry));
    expect(find.text(S.errServer), findsOneWidget);
    app.host.publish(seedTexts, '2026-12-22T02:00:40Z');
    await app.tap(find.text(S.btnRetry));
    expect(feedText((seedEditions.first['stories']! as List).first['headline'] as String), findsOneWidget);
    expect(app.library.latest!.key, '2026-12-22');
  });

  testWidgets('an edition that can\'t be kept on a full phone', (tester) async {
    final app = await TestApp.open(tester, without: 1);
    final sync = _FullPhone(app);
    addTearDown(sync.dispose);
    await app.show(
      ChangeNotifierProvider<Sync>.value(
        value: sync,
        child: EditionLoaded('2026-12-22', builder: (_, e) => page([Text(e.key)])),
      ),
    );
    expect(find.text(S.errSpace), findsOneWidget);
    expect(find.text(S.errNotOnPhone), findsNothing, reason: 'the internet is not what is missing');
  });

  testWidgets('quizzes by their names', (tester) async {
    final app = await TestApp.open(tester);
    Future<void> show(String id) => app.show(QuizLoaded(id, builder: (_, q) => page([Text('${q.title} ${q.questions.length}')])));
    await show('daily:2026-12-22');
    expect(find.text('২২ ডিসেম্বরের অনুশীলনী ${app.library.latest!.mcqs.length}'), findsOneWidget);
    await show('weekly:2026-12-18');
    expect(find.textContaining(S.weeklyQuiz), findsOneWidget);
    await show('monthly:2026-12');
    expect(find.text(S.monthlyQuizWait), findsOneWidget);
    app.now = DateTime.utc(2027, 1, 1, 2);
    await show('monthly:2026-12-x');
    expect(find.text(S.errNotOnPhone), findsOneWidget);
    await app.show(QuizLoaded('monthly:2026-12', builder: (_, q) => page([Text(q.title)])));
    await app.until(find.text('মাসিক অনুশীলনী · ডিসেম্বর ২০২৬'));
  });
}
