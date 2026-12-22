import 'package:bcs_daily_news/core/bn.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/ui/pages/month_page.dart';
import 'package:bcs_daily_news/ui/pages/practice_page.dart';
import 'package:bcs_daily_news/ui/pages/quiz_page.dart';
import 'package:bcs_daily_news/ui/pages/weekly_page.dart';
import 'package:bcs_daily_news/ui/widgets/bubble.dart';
import 'package:bcs_daily_news/ui/widgets/paper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app.dart';
import 'support/data.dart';
import 'support/practice.dart';

void main() {
  Finder tab() => find.bySemanticsLabel('${S.tabPractice}, ট্যাব');

  /// The app with the practice tab open, on a phone long enough for the whole
  /// list unless [size] says otherwise.
  Future<void> open(TestApp app, {String? kind, Size size = const Size(360, 1400)}) async {
    await app.show(null, size: size);
    await app.tap(tab());
    if (kind != null) await app.tap(find.bySemanticsLabel(kind));
  }

  Finder row(String title) => find.ancestor(of: find.text(title), matching: find.byType(BubbleRow));
  Finder within(String title, String text) => find.descendant(of: row(title), matching: find.text(text));
  Mark mark(WidgetTester tester, String title) => tester.widget<Bubble>(find.descendant(of: row(title), matching: find.byType(Bubble))).mark;
  List<String> titles(WidgetTester tester) => [
    for (final r in tester.widgetList(find.byType(BubbleRow)))
      tester.widgetList<Text>(find.descendant(of: find.byWidget(r), matching: find.byType(Text))).firstWhere((t) => t.style?.fontSize == 16.5).data!,
  ];

  testWidgets('every shape', (tester) async {
    final app = await TestApp.open(tester);
    await app.answer('daily:2026-12-21');
    await app.answer('daily:2026-12-20', wrong: 1);
    await app.answer('daily:2026-12-19', n: 1);
    await app.answer('weekly:2026-12-11', wrong: 1);
    await app.answer('weekly:2026-12-18', n: 3);
    await app.everyShape(null, 'practice', then: () => app.tap(tab()));
    for (final (kind, name) in [(S.pracWeekly, 'practice_weekly'), (S.pracMonthly, 'practice_monthly')]) {
      await app.everyShape(
        null,
        name,
        then: () async {
          await app.tap(tab());
          await app.tap(find.bySemanticsLabel(kind));
        },
      );
    }
  });

  testWidgets('the days: every edition with questions, the newest first', (tester) async {
    final app = await TestApp.open(tester);
    await open(app);
    expect(find.text('ডিসেম্বর ২০২৬'), findsOneWidget);
    // The 12th asks nothing.
    expect(titles(tester), [
      S.quizToday, 'সোমবার, ২১ ডিসেম্বর', 'রবিবার, ২০ ডিসেম্বর', 'শনিবার, ১৯ ডিসেম্বর', 'শুক্রবার, ১৮ ডিসেম্বর', 'বৃহস্পতিবার, ১৭ ডিসেম্বর', 'বুধবার, ১৬ ডিসেম্বর',
      'মঙ্গলবার, ১৫ ডিসেম্বর', 'সোমবার, ১৪ ডিসেম্বর', 'রবিবার, ১৩ ডিসেম্বর', 'শুক্রবার, ১১ ডিসেম্বর', 'বৃহস্পতিবার, ১০ ডিসেম্বর', 'বুধবার, ৯ ডিসেম্বর', //
    ]);
    expect(within(S.quizToday, '২টি প্রশ্ন · ${S.pracNew}'), findsOneWidget);
    // Thirteen days and two weeks; the month isn't over.
    expect(find.text('১৫টি বাকি আছে'), findsOneWidget);
  });

  testWidgets('a quiz as it stands: to do, begun, done', (tester) async {
    const day = 'শনিবার, ১৯ ডিসেম্বর';
    final app = await TestApp.open(tester);
    await open(app);
    expect(mark(tester, day), Mark.empty);
    // The page is there all the time, as under an open quiz.
    await app.answer('daily:2026-12-19', n: 2, wrong: 1);
    expect(within(day, '৩টি প্রশ্ন · অসমাপ্ত · ২/৩'), findsOneWidget);
    expect(mark(tester, day), Mark.empty);
    expect(find.text('১৫টি বাকি আছে'), findsOneWidget);
    await app.answer('daily:2026-12-19');
    expect(within(day, '৩টি প্রশ্ন'), findsOneWidget);
    expect(within(day, '২/৩'), findsOneWidget);
    expect(mark(tester, day), Mark.filled);
    expect(find.text('১৪টি বাকি আছে'), findsOneWidget);
    // One row, one spoken thing, and the score as a sentence.
    final semantics = tester.ensureSemantics();
    expect(tester.getSemantics(row(day)), isSemantics(label: '$day\n৩টি প্রশ্ন\n${S.resScore(3, 2)}', isButton: true, hasTapAction: true));
    semantics.dispose();
    // Another try doesn't undo it: the first result counts.
    await tester.runAsync(() async => app.library.retake((await app.library.quiz('daily:2026-12-19'))!));
    await app.settle();
    expect(within(day, '২/৩'), findsOneWidget);
    expect(find.text('১৪টি বাকি আছে'), findsOneWidget);
  });

  testWidgets('a question taken out later still counts in the result, and in the number beside it', (tester) async {
    const day = 'শনিবার, ১৯ ডিসেম্বর';
    final app = await TestApp.open(tester);
    await open(app);
    await app.answer('daily:2026-12-19', wrong: 1);
    await app.put([
      {...seedEditions[3], 'mcqs': (seedEditions[3]['mcqs']! as List).skip(1).toList()},
    ]);
    expect(within(day, '৩টি প্রশ্ন'), findsOneWidget);
    expect(within(day, '২/৩'), findsOneWidget);
  });

  testWidgets('when all is done nothing is left to do', (tester) async {
    final app = await TestApp.open(tester, without: 12);
    await open(app);
    expect(find.text('২টি বাকি আছে'), findsOneWidget);
    await app.answer('daily:2026-12-10');
    await app.answer('daily:2026-12-09');
    expect(find.textContaining(S.pracNew), findsNothing);
    expect(find.text(S.tabPractice), findsWidgets);
  });

  testWidgets('a row leads to its quiz, its week or its month, once', (tester) async {
    final app = await TestApp.open(tester);
    await open(app);
    await app.tapHard(find.text('সোমবার, ২১ ডিসেম্বর'));
    expect(tester.widget<QuizPage>(find.byType(QuizPage)).quiz, 'daily:2026-12-21');
    await app.back();
    expect(find.byType(QuizPage), findsNothing);

    await app.tap(find.bySemanticsLabel(S.pracWeekly));
    await app.tapHard(find.text('১২–১৮ ডিসেম্বর'));
    expect(tester.widget<WeeklyPage>(find.byType(WeeklyPage)).edition, '2026-12-18');
    await app.back();
    expect(find.byType(WeeklyPage), findsNothing);

    await app.tap(find.bySemanticsLabel(S.pracMonthly));
    await app.tapHard(find.text('ডিসেম্বর'));
    expect(tester.widget<MonthPage>(find.byType(MonthPage)).month, '2026-12');
    await app.back();
    expect(find.byType(MonthPage), findsNothing);
    // Back where the reader left.
    expect(find.text('২০২৬'), findsOneWidget);
  });

  testWidgets('editions that are only listed: a day, a week, a month', (tester) async {
    final app = await TestApp.open(tester, without: 5);
    // The list comes, the editions don't.
    app.host.publish(archiveOf(25), '2026-12-22T02:00:40Z');
    app.host.files.removeWhere((path, _) => path.startsWith('editions/'));
    await tester.runAsync(() async {
      await app.boot.sync.run();
      await app.library.refresh();
    });
    await open(app, size: const Size(360, 2400));
    expect(app.library.info('2026-12-22')!.stored, isFalse);
    expect(within(S.quizToday, '২টি প্রশ্ন · ${S.pracNew}'), findsOneWidget);
    expect(find.text('নভেম্বর ২০২৬'), findsOneWidget);
    await app.tap(find.bySemanticsLabel(S.pracWeekly));
    // By its date, and without a number of questions, which isn't known yet.
    expect(within('১২–১৮ ডিসেম্বর', S.pracNew), findsOneWidget);
    expect(within('৫–১১ ডিসেম্বর', '২টি প্রশ্ন · ${S.pracNew}'), findsOneWidget);
    await app.tap(find.bySemanticsLabel(S.pracMonthly));
    expect(titles(tester), ['ডিসেম্বর', 'নভেম্বর']);
    expect(within('নভেম্বর', '৩টি সংখ্যা · ${S.pracNew}'), findsOneWidget);
  });

  testWidgets('a week goes by the days it says itself', (tester) async {
    final app = await TestApp.open(tester);
    await app.put([
      {
        ...seedEditions[4],
        'weekly': {...seedEditions[4]['weekly']! as Map, 'from': '2026-12-13'},
      },
    ]);
    // The edition was open a moment ago, and the row knows more.
    await tester.runAsync(() => app.library.edition('2026-12-18'));
    await open(app, kind: S.pracWeekly);
    expect(titles(tester), ['১৩–১৮ ডিসেম্বর', '৫–১১ ডিসেম্বর']);
  });

  testWidgets('an extra edition is said to be one', (tester) async {
    final app = await TestApp.open(tester);
    await app.put([
      {...seedEditions[1], 'key': '2026-12-22-m1', 'date': '2026-12-22', 'kind': 'extra'},
    ]);
    await open(app);
    expect(titles(tester).take(3), [S.quizToday, 'মঙ্গলবার, ২২ ডিসেম্বর', 'সোমবার, ২১ ডিসেম্বর']);
    expect(within('মঙ্গলবার, ২২ ডিসেম্বর', '${S.todayExtra} · ২টি প্রশ্ন · ${S.pracNew}'), findsOneWidget);
    await app.tap(find.text('মঙ্গলবার, ২২ ডিসেম্বর'));
    expect(tester.widget<QuizPage>(find.byType(QuizPage)).quiz, 'daily:2026-12-22-m1');
  });

  testWidgets('after midnight the last quiz is no longer the day\'s', (tester) async {
    final app = await TestApp.open(tester);
    await open(app);
    expect(find.text(S.quizToday), findsOneWidget);
    await app.at(DateTime.utc(2026, 12, 22, 18, 10));
    expect(find.text(S.quizToday), findsNothing);
    expect(find.text('মঙ্গলবার, ২২ ডিসেম্বর'), findsOneWidget);
  });

  testWidgets('a month\'s quiz opens when the month is over, at eight', (tester) async {
    final app = await TestApp.open(tester);
    await open(app, kind: S.pracMonthly);
    expect(find.text('২০২৬'), findsOneWidget);
    // Its revision can be read all the time.
    expect(within('ডিসেম্বর', '১৪টি সংখ্যা · ${S.weeklyRead}\n${S.monthlyQuizWait}'), findsOneWidget);
    expect(find.text('১৫টি বাকি আছে'), findsOneWidget);
    await app.at(DateTime.utc(2027, 1, 1, 1, 59));
    expect(find.textContaining(S.monthlyQuizWait), findsOneWidget);
    await app.at(DateTime.utc(2027, 1, 1, 2));
    expect(within('ডিসেম্বর', '১৪টি সংখ্যা · ${S.pracNew}'), findsOneWidget);
    expect(find.text('১৬টি বাকি আছে'), findsOneWidget);
    await app.answer('monthly:2026-12', n: 5);
    await app.until(find.textContaining('অসমাপ্ত'));
    expect(within('ডিসেম্বর', '১৪টি সংখ্যা · অসমাপ্ত · ৫/২৬'), findsOneWidget);
    await app.shot('practice_monthly_begun');
    // The first five were right already.
    await app.answer('monthly:2026-12', wrong: 6);
    expect(within('ডিসেম্বর', '১৪টি সংখ্যা'), findsOneWidget);
    expect(within('ডিসেম্বর', '২৫/২৬'), findsOneWidget);
    expect(mark(tester, 'ডিসেম্বর'), Mark.filled);
    expect(find.text('১৫টি বাকি আছে'), findsOneWidget);
    await app.shot('practice_monthly_done');
  });

  testWidgets('a week without questions is there to read', (tester) async {
    final app = await TestApp.open(tester);
    await app.put([
      {
        ...seedEditions[4],
        'weekly': {...seedEditions[4]['weekly']! as Map, 'mcqs': <Object>[]},
      },
    ]);
    await open(app, kind: S.pracWeekly);
    expect(within('১২–১৮ ডিসেম্বর', S.weeklyRead), findsOneWidget);
    expect(find.text('১৪টি বাকি আছে'), findsOneWidget);
  });

  testWidgets('an answer to a question that was replaced doesn\'t finish a quiz', (tester) async {
    final app = await TestApp.open(tester);
    await app.answer('daily:2026-12-18');
    await app.answer('daily:2026-12-21', n: 1);
    final questions = (seedEditions[1]['mcqs']! as List).cast<Map<String, Object?>>();
    await app.put([
      {
        ...seedEditions[1],
        'mcqs': [
          {...questions.first, 'question': '${questions.first['question']} (সংশোধিত)'},
        ],
      },
    ]);
    await open(app);
    expect(within('সোমবার, ২১ ডিসেম্বর', '১টি প্রশ্ন · ${S.pracNew}'), findsOneWidget);
    expect(within('শুক্রবার, ১৮ ডিসেম্বর', '১/১'), findsOneWidget);
  });

  testWidgets('without any edition each list says what will be there', (tester) async {
    final app = await TestApp.open(tester, without: 14);
    await open(app, size: const Size(360, 800));
    expect(find.text(S.pracDailyEmpty), findsOneWidget);
    expect(find.textContaining(S.pracNew), findsNothing);
    await app.shot('practice_empty');
    await app.tap(find.bySemanticsLabel(S.pracWeekly));
    expect(find.text(S.weeklyEmpty), findsOneWidget);
    await app.tap(find.bySemanticsLabel(S.pracMonthly));
    expect(find.text(S.monthlyQuizWait), findsOneWidget);
  });

  testWidgets('the kind chosen and the place in the list are kept', (tester) async {
    final app = await TestApp.open(tester);
    await open(app, size: const Size(360, 500));
    await tester.drag(find.byType(PracticePage), const Offset(0, -300));
    await app.settle();
    ScrollPosition list() => tester.state<ScrollableState>(find.descendant(of: find.byType(PracticePage), matching: find.byType(Scrollable)).first).position;
    final at = list().pixels;
    expect(at, greaterThan(200));
    await tester.restartAndRestore();
    await app.settle();
    expect(list().pixels, at);
    list().jumpTo(0);
    await app.settle();
    await app.tap(find.bySemanticsLabel(S.pracWeekly));
    await tester.restartAndRestore();
    await app.settle();
    expect(find.text('১২–১৮ ডিসেম্বর'), findsOneWidget);
  });

  testWidgets('a choice doesn\'t move the page', (tester) async {
    final app = await TestApp.open(tester);
    await open(app, size: const Size(360, 640));
    await tester.drag(find.byType(PracticePage), const Offset(0, -60));
    await app.settle();
    final place = tester.getTopLeft(find.bySemanticsLabel(S.pracMonthly)).dy;
    await tester.tap(find.bySemanticsLabel(S.pracDaily));
    await app.settle();
    expect(tester.getTopLeft(find.bySemanticsLabel(S.pracMonthly)).dy, place);
  });

  testWidgets('years of editions: only the rows on screen are built', (tester) async {
    final app = await TestApp.open(tester);
    await tester.runAsync(() async {
      final first = DateTime.utc(2026, 12, 22);
      final keys = [for (var i = 0; i < 800; i++) isoDay(first.subtract(Duration(days: i)))];
      await app.boot.store.putIndex(
        FeedIndex([
          for (final k in keys) IndexEntry.parse({'key': k, 'date': k, 'stories': 4, 'mcqs': 2})!,
        ]),
      );
      await app.library.refresh();
    });
    await open(app, size: const Size(360, 800));
    expect(find.byType(BubbleRow).evaluate().length, lessThan(16));
    await tester.fling(find.byType(PracticePage), const Offset(0, -500), 8000);
    await tester.pumpAndSettle();
    expect(find.byType(BubbleRow).evaluate().length, inInclusiveRange(5, 20));
  });
}
