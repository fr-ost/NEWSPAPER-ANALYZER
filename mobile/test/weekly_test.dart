import 'package:bcs_daily_news/core/bn.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/ui/pages/quiz_page.dart';
import 'package:bcs_daily_news/ui/pages/reader_page.dart';
import 'package:bcs_daily_news/ui/pages/weekly_page.dart';
import 'package:bcs_daily_news/ui/widgets/paper.dart';
import 'package:bcs_daily_news/ui/widgets/story.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app.dart';
import 'support/data.dart';
import 'support/practice.dart';

void main() {
  const friday = WeeklyPage(edition: '2026-12-18'), before = WeeklyPage(edition: '2026-12-11');

  /// Long enough for the whole revision.
  const whole = Size(360, 6000);
  final json = seedEditions[4], weekly = Edition.fromJson(json).weekly!;

  /// The Friday's edition with other parts in its revision.
  Map<String, Object?> changed(Map<String, Object?> parts) => {
    ...json,
    'weekly': {...json['weekly']! as Map, ...parts},
  };

  testWidgets('every shape', (tester) async {
    final app = await TestApp.open(tester);
    await app.everyShape(friday, 'weekly');
    await app.show(friday, size: whole);
    await app.shot('weekly_whole');
    await app.show(before, size: whole, dark: true);
    await app.shot('weekly_whole_dark');
    await app.answer('weekly:2026-12-18', n: 3);
    await app.everyShape(friday, 'weekly_begun');
    await app.answer('weekly:2026-12-18');
    await app.everyShape(friday, 'weekly_done');
  });

  testWidgets('the week: its days, its stories in order, what to remember of each', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(friday, size: whole);
    expect(find.text(S.todayWeekly), findsOneWidget);
    expect(find.text('১২–১৮ ডিসেম্বর'), findsOneWidget);
    expect(find.text(S.weeklyMeta(10, 4, weekly.minutes)), findsOneWidget);
    expect([for (final n in tester.widgetList<NumeralBox>(find.byType(NumeralBox))) n.text], [for (var i = 1; i <= 10; i++) bnDigits(i)]);
    for (final item in weekly.items) {
      expect(feedText(item.headline), findsWidgets);
    }
    // What is in the reports is marked, general knowledge isn't.
    final lists = tester.widgetList<FactList>(find.byType(FactList));
    expect([for (final l in lists.where((l) => l.marked)) l.facts], [for (final i in weekly.items) i.facts]);
    expect([for (final l in lists.where((l) => !l.marked)) l.facts], [for (final i in weekly.items) ?(i.gk.isEmpty ? null : i.gk)]);
    // Where it comes from is said once for the page, at the first.
    expect(find.text(S.secGk), findsNWidgets(3));
    expect(find.text(S.noteGk), findsOneWidget);
    expect(tester.getTopLeft(find.text(S.noteGk)).dy, lessThan(tester.getTopLeft(find.text(S.secGk).at(1)).dy));
    // Only a story of more than one day says how many.
    expect(find.textContaining('দিন খবরে ছিল'), findsOneWidget);
    expect(find.text('${weekly.items[6].subject.name} · ${S.weeklyDays(3)}'), findsOneWidget);
  });

  testWidgets('its quiz: to do, begun, done', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(friday, size: whole);
    expect(find.byType(StatusBand), findsNothing);
    await app.tapHard(find.text(S.weeklyQuiz));
    expect(tester.widget<QuizPage>(find.byType(QuizPage)).quiz, 'weekly:2026-12-18');
    // Answered over there, while this page waits below.
    await app.answer('weekly:2026-12-18', n: 1);
    await app.back();
    expect(find.byType(QuizPage), findsNothing);
    expect(find.text('${S.weeklyQuiz}: অসমাপ্ত · ১/৪'), findsOneWidget);
    expect(find.descendant(of: find.byType(MainButton), matching: find.text(S.quizResume)), findsOneWidget);
    await app.answer('weekly:2026-12-18', wrong: 2);
    expect(find.text('${S.weeklyQuiz}: ৩/৪ সঠিক'), findsOneWidget);
    expect(find.descendant(of: find.byType(MainButton), matching: find.text(S.resReview)), findsOneWidget);
    await app.tapHard(find.descendant(of: find.byType(StatusBand), matching: find.text(S.resReview)));
    expect(tester.widget<QuizPage>(find.byType(QuizPage)).quiz, 'weekly:2026-12-18');
    await app.back();
    expect(find.byType(QuizPage), findsNothing);
  });

  testWidgets('a story opens in the edition that told it, once', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(friday, size: whole);
    expect(find.byType(LinkRow), findsNothing);
    expect(find.text(S.quizOpenStory), findsNWidgets(10));
    await app.tapHard(find.text(S.quizOpenStory).first);
    final page = tester.widget<ReaderPage>(find.byType(ReaderPage));
    expect((page.edition, page.story), ('2026-12-13', weekly.items.first.storyId));
    await app.back();
    expect(find.byType(ReaderPage), findsNothing);
  });

  testWidgets('a story the phone doesn\'t have leads to its source, until it comes', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(before, size: whole);
    // Four were first told before the 9th.
    final items = Edition.fromJson(seedEditions[11]).weekly!.items, old = [...items.take(3), items.last];
    expect([for (final l in tester.widgetList<LinkRow>(find.byType(LinkRow))) l.link.uri], [for (final i in old) i.source!.uri]);
    expect(find.text(S.quizOpenStory), findsNWidgets(6));
    await app.tap(find.byType(LinkRow).first);
    expect(app.links, [items.first.source!.uri]);
    await app.put([
      {
        ...seedEditions[13],
        'key': '2026-12-08',
        'date': '2026-12-08',
        'stories': [
          for (final i in old) {...(seedEditions[13]['stories']! as List).first as Map, 'id': i.storyId},
        ],
      },
    ]);
    expect(find.byType(LinkRow), findsNothing);
    expect(find.text(S.quizOpenStory), findsNWidgets(10));
  });

  testWidgets('without a story and without a source there is nothing to press', (tester) async {
    final app = await TestApp.open(tester);
    final item = {...((json['weekly']! as Map)['items'] as List)[2] as Map}
      ..remove('story_id')
      ..remove('source');
    await app.put([
      changed({
        'items': [
          item,
          {...item, 'facts': <String>[], 'gk': <String>[]},
        ],
      }),
    ]);
    await app.show(friday, size: const Size(360, 1200));
    expect(feedText(item['headline']! as String), findsNWidgets(2));
    expect(find.byType(LinkRow), findsNothing);
    expect(find.text(S.quizOpenStory), findsNothing);
    await app.shot('weekly_bare');
  });

  testWidgets('a revision without questions is there to read', (tester) async {
    final app = await TestApp.open(tester);
    await app.put([
      changed({'mcqs': <Object>[]}),
    ]);
    await app.show(friday, size: whole);
    expect(find.text(S.todayMetaNoQuiz(10, Weekly.parse({...json['weekly']! as Map, 'mcqs': <Object>[]})!.minutes)), findsOneWidget);
    expect(find.byType(MainButton), findsNothing);
    expect(find.byType(StatusBand), findsNothing);
  });

  testWidgets('an edition without a revision says when there will be one', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(const WeeklyPage(edition: '2026-12-17'));
    expect(find.text(S.weeklyEmpty), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    await app.shot('weekly_none');
  });

  testWidgets('not on the phone: it is fetched, and asked for again after a failure', (tester) async {
    final app = await TestApp.open(tester, without: 5);
    app.host.down = true;
    await app.show(friday);
    expect(find.text(S.errNotOnPhone), findsOneWidget);
    await app.shot('weekly_offline');
    app.host
      ..down = false
      ..publish(seedTexts, '2026-12-22T02:00:40Z');
    await app.tap(find.text(S.btnRetry));
    expect(find.text('১২–১৮ ডিসেম্বর'), findsOneWidget);
    expect(feedText(weekly.items.first.headline), findsOneWidget);
  });

  testWidgets('an edition corrected meanwhile changes in place', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(friday);
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await app.settle();
    double at() => tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;
    expect(at(), closeTo(500, 1));
    final items = ((json['weekly']! as Map)['items'] as List).cast<Map<String, Object?>>();
    await app.put([
      changed({
        'items': [
          for (final (i, item) in items.indexed) i == 1 ? {...item, 'headline': 'সংশোধিত শিরোনাম'} : item,
        ],
      }),
    ]);
    expect(feedText('সংশোধিত শিরোনাম'), findsOneWidget);
    expect(at(), closeTo(500, 1));
  });

  testWidgets('the place on the page is kept', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(null);
    app.go.weekly('2026-12-18');
    await app.settle();
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await app.settle();
    double at() => tester.state<ScrollableState>(find.descendant(of: find.byType(WeeklyPage), matching: find.byType(Scrollable))).position.pixels;
    expect(at(), closeTo(900, 1));
    await tester.restartAndRestore();
    await app.settle();
    expect(at(), closeTo(900, 1));
  });
}
