import 'dart:async';
import 'dart:convert';

import 'package:bcs_daily_news/core/bn.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/feed.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/sync.dart';
import 'package:bcs_daily_news/domain/revision.dart';
import 'package:bcs_daily_news/ui/pages/month_page.dart';
import 'package:bcs_daily_news/ui/pages/quiz_page.dart';
import 'package:bcs_daily_news/ui/pages/reader_page.dart';
import 'package:bcs_daily_news/ui/widgets/choice.dart';
import 'package:bcs_daily_news/ui/widgets/paper.dart';
import 'package:bcs_daily_news/ui/widgets/story.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'support/app.dart';
import 'support/data.dart';
import 'support/practice.dart';

/// November with an edition a day, and no two facts or questions alike.
List<Map<String, Object?>> november() => [
  for (final t in archiveOf(52).skip(22))
    if (jsonDecode(t) case final Map<String, Object?> e)
      () {
        final day = '${bnDigits(int.parse((e['key']! as String).substring(8)))} নভেম্বর';
        return {
          ...e,
          'stories': [
            for (final s in (e['stories']! as List).cast<Map<String, Object?>>())
              {
                ...s,
                'facts': [
                  for (final f in (s['facts']! as List).cast<Map<String, Object?>>()) {...f, 'text': '$day: ${f['text']}'},
                ],
              },
          ],
          'mcqs': [
            for (final q in (e['mcqs']! as List).cast<Map<String, Object?>>()) {...q, 'question': '$day: ${q['question']}', 'basis': 'report'},
          ],
        };
      }(),
];

void main() {
  const december = MonthPage(month: '2026-12');
  final month = MonthRevision.of('2026-12', [for (final e in seedEditions) Edition.fromJson(e)]);
  final newYear = DateTime.utc(2027, 1, 1, 3);

  /// Long enough for the whole month.
  const whole = Size(360, 24000);

  Finder band(String text) => find.descendant(of: find.byType(StatusBand), matching: find.text(text));
  Finder option(String subject) => find.descendant(of: find.byType(ChoiceRow<String>), matching: find.text(subject));
  Finder head(String subject) => find.descendant(of: find.byType(PartHead), matching: find.text(subject));
  Finder factsOf(RevisionStory s) => find.byWidgetPredicate((w) => w is FactList && listEquals(w.facts, s.facts));
  ScrollPosition list(WidgetTester tester) => tester.state<ScrollableState>(find.descendant(of: find.byType(MonthPage), matching: find.byType(Scrollable)).first).position;

  /// Shows [page] and waits for the month to be put together.
  Future<void> open(TestApp app, Widget page, {Size size = const Size(360, 800), double textScale = 1}) async {
    await app.show(page, size: size, textScale: textScale);
    await app.until(find.byType(FactList));
  }

  /// The list of the feed, without the editions themselves.
  Future<void> list14(TestApp app, {int count = 14}) => app.tester.runAsync(() async {
    await app.boot.store.putIndex(
      FeedIndex([
        for (final t in archiveOf(count))
          if (jsonDecode(t) case final Map<String, Object?> e) IndexEntry.parse({'key': e['key'], 'date': e['date'], 'stories': 3, 'mcqs': 2})!,
      ]),
    );
    await app.library.refresh();
  });

  testWidgets('every shape', (tester) async {
    final app = await TestApp.open(tester);
    await app.everyShape(december, 'month', then: () => app.until(find.text('ডিসেম্বর ২০২৬')));
    app.now = newYear;
    await app.everyShape(december, 'month_over', then: () => app.until(find.text('ডিসেম্বর ২০২৬')));
    await app.answer('monthly:2026-12', n: 5);
    await open(app, december);
    await app.shot('month_begun');
    await app.answer('monthly:2026-12');
    await open(app, december);
    await app.shot('month_done');
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await app.settle();
    await app.shot('month_scrolled');
  });

  testWidgets('the month: its facts under their stories, by subject, the newest first', (tester) async {
    final app = await TestApp.open(tester);
    await open(app, december, size: whole);
    expect(find.text(S.monthlyRevision), findsOneWidget);
    expect(find.text('ডিসেম্বর ২০২৬'), findsOneWidget);
    expect(find.text(S.monthlyFactsMeta(month.storyCount, month.factCount)), findsOneWidget);
    expect(find.text(S.monthlyNote), findsOneWidget);
    expect([for (final h in tester.widgetList<PartHead>(find.byType(PartHead))) h.title], [for (final s in month.stories.keys) s.name]);
    final stories = [for (final s in month.stories.values) ...s];
    final lists = tester.widgetList<FactList>(find.byType(FactList));
    expect([for (final l in lists) l.facts], [for (final s in stories) s.facts]);
    expect(lists.every((l) => l.marked), isTrue);
    // Each under its own headline, with its day.
    for (final (i, s) in stories.indexed.take(12)) {
      final facts = tester.getRect(find.byType(FactList).at(i));
      final title = tester.getRect(feedText(s.headline).first), day = tester.getRect(find.text(bnDayMonth(s.date)).first);
      expect(title.bottom, lessThanOrEqualTo(facts.top), reason: s.headline);
      expect(day.top, lessThan(title.top), reason: s.headline);
    }
  });

  testWidgets('one subject alone, and all again', (tester) async {
    final app = await TestApp.open(tester);
    await open(app, december);
    final names = [for (final s in month.stories.keys) s.name];
    expect([for (final (_, words) in tester.widget<ChoiceRow<String>>(find.byType(ChoiceRow<String>)).options) words], [S.archAll, ...names]);
    // From deep in the list back to the first story of the subject.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -2500));
    await app.settle();
    await tester.tap(option(names[1]));
    await app.settle();
    expect(find.byType(PartHead), findsOneWidget);
    expect(head(names[1]), findsOneWidget);
    final first = month.stories.values.elementAt(1).first;
    expect(feedText(first.headline).hitTestable(), findsOneWidget);
    expect(tester.widget<FactList>(find.byType(FactList).first).facts, first.facts);
    expect(tester.getTopLeft(head(names[1])).dy, greaterThan(tester.getBottomLeft(find.byType(ChoiceRow<String>)).dy));
    await app.shot('month_one');
    // The row moved, so that the first choice is out of sight or not: it is
    // still there to press.
    await app.tap(option(S.archAll));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 5000));
    await app.settle();
    expect(head(names.first), findsOneWidget);
    expect(list(tester).pixels, 0);
  });

  testWidgets('at the top of the page a choice moves nothing', (tester) async {
    final app = await TestApp.open(tester, now: newYear);
    // So low that the choices are in the lower half.
    await open(app, december, size: const Size(360, 500));
    final place = tester.getTopLeft(find.byType(ChoiceRow<String>));
    expect(place.dy, greaterThan(tester.getCenter(find.byType(CustomScrollView)).dy));
    await tester.tap(option(month.stories.keys.first.name));
    await app.settle();
    expect(tester.getTopLeft(find.byType(ChoiceRow<String>)), place);
    expect(list(tester).pixels, 0);
  });

  testWidgets('the subject stays at the top while its stories pass', (tester) async {
    final app = await TestApp.open(tester);
    await open(app, december);
    final names = [for (final s in month.stories.keys) s.name];
    var seen = <String>[];
    while (list(tester).pixels < list(tester).maxScrollExtent - 320) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -320));
      await tester.pump();
      final under = tester.getBottomLeft(find.byType(ChoiceRow<String>)).dy;
      expect(under, closeTo(24 + 56 + 48, 1), reason: 'the choice stays under the bar');
      // The head that is in place: the last one that is not below it.
      final heads = [
        for (final e in find.byType(PartHead).evaluate())
          if (tester.getRect(find.byWidget(e.widget)) case final r when r.top <= under + 0.5 && r.bottom > under + 0.5) (e.widget as PartHead).title,
      ];
      expect(heads, isNotEmpty);
      if (seen.isEmpty || seen.last != heads.last) seen = [...seen, heads.last];
    }
    // The last part may be too short to come up there.
    expect(seen, names.take(seen.length));
    expect(seen.length, greaterThanOrEqualTo(names.length - 1));
  });

  testWidgets('a story opens in its edition, once', (tester) async {
    final app = await TestApp.open(tester);
    await open(app, december);
    final s = month.stories.values.first[1];
    await app.tapHard(feedText(s.headline));
    final page = tester.widget<ReaderPage>(find.byType(ReaderPage));
    expect((page.edition, page.story), (s.edition, s.id));
    await app.back();
    expect(find.byType(ReaderPage), findsNothing);
  });

  testWidgets('its quiz: not before the month is over, then to do, begun, done', (tester) async {
    final app = await TestApp.open(tester, now: DateTime.utc(2027, 1, 1, 1, 59));
    await open(app, december);
    expect(band(S.monthlyQuizWait), findsOneWidget);
    expect(find.byType(MainButton), findsNothing);
    await app.at(DateTime.utc(2027, 1, 1, 2));
    expect(find.text(S.monthlyQuizWait), findsNothing);
    expect(find.text(S.quizMeta(26)), findsOneWidget);
    await app.tapHard(find.text(S.endStart));
    expect(tester.widget<QuizPage>(find.byType(QuizPage)).quiz, 'monthly:2026-12');
    await app.answer('monthly:2026-12', n: 7);
    await app.back();
    expect(find.byType(QuizPage), findsNothing);
    expect(find.text(S.pracPartial(7, 26)), findsOneWidget);
    expect(find.text(S.quizResume), findsOneWidget);
    await app.answer('monthly:2026-12', wrong: 9);
    expect(find.text(S.pracDone(24, 26)), findsOneWidget);
    await app.tap(find.text(S.resReview));
    expect(tester.widget<QuizPage>(find.byType(QuizPage)).quiz, 'monthly:2026-12');
  });

  testWidgets('of two quick answers to its first question, the first one counts', (tester) async {
    final app = await TestApp.open(tester, now: newYear);
    await tester.runAsync(() async {
      final quiz = (await app.library.quiz('monthly:2026-12'))!, q = quiz.questions.first;
      final both = [
        for (final choice in [1, 2]) app.library.answer(quiz, q, choice),
      ];
      expect(app.library.answers(quiz.id), {q.id: 1});
      await Future.wait(both);
      expect(app.library.answers(quiz.id), {q.id: 1});
      expect((await app.boot.store.answers())[quiz.id], {q.id: 1});
    });
  });

  /// The page with a feed that gives an edition only when it is let.
  (Widget, List<Completer<void>>) slow(TestApp app) {
    final gates = <Completer<void>>[];
    final client = MockClient((r) async {
      final gate = Completer<void>();
      gates.add(gate);
      await gate.future;
      return app.host.answer(r);
    });
    final sync = Sync(
      app.boot.store,
      app.library,
      client: (_) => FeedClient(bases: [app.host.base], client: client),
      clock: () => app.now,
    );
    addTearDown(sync.dispose);
    return (ChangeNotifierProvider<Sync>.value(value: sync, child: december), gates);
  }

  testWidgets('editions that aren\'t on the phone are fetched, and the quiz waits for them', (tester) async {
    final app = await TestApp.open(tester, without: 3, now: newYear);
    await list14(app);
    app.host.publish(seedTexts, '2026-12-22T02:00:40Z');
    final (page, gates) = slow(app);
    await open(app, page);
    for (final (i, left) in [3, 2, 1].indexed) {
      await app.until(band(S.monthlyFetching(left)));
      expect(find.text(S.btnRetry), findsNothing);
      expect(tester.widget<MainButton>(find.byType(MainButton)).onPressed, isNull);
      if (i == 0) await app.shot('month_fetching');
      expect(gates, hasLength(i == 0 ? 2 : 3), reason: 'two at a time');
      gates[i].complete();
    }
    await app.until(find.text(S.monthlyFactsMeta(month.storyCount, month.factCount)));
    expect(find.byType(StatusBand), findsNothing);
    expect(find.text(S.quizMeta(26)), findsOneWidget);
    await app.tap(find.text(S.endStart));
    expect(find.byType(QuizPage), findsOneWidget);
  });

  testWidgets('a quiz that is begun goes on while editions come', (tester) async {
    final app = await TestApp.open(tester, without: 5, now: newYear);
    await app.answer('monthly:2026-12', n: 2);
    await list14(app);
    final (page, gates) = slow(app);
    await open(app, page);
    expect(band(S.monthlyFetching(5)), findsOneWidget);
    await app.tap(find.text(S.quizResume));
    expect(find.byType(QuizPage), findsOneWidget);
    // The feed has nothing: when two don't come it is left at that.
    for (var i = 0; i < gates.length; i++) {
      gates[i].complete();
      await app.settle();
    }
    expect(gates, hasLength(3));
  });

  testWidgets('without a connection it says what is missing, and tries again', (tester) async {
    final app = await TestApp.open(tester, without: 3, now: newYear);
    await list14(app);
    app.host.down = true;
    await open(app, december);
    expect(band(S.monthlyMissing(3)), findsOneWidget);
    // What is here can be read and asked.
    expect(tester.widget<MainButton>(find.byType(MainButton)).onPressed, isNotNull);
    await app.shot('month_offline');
    app.host
      ..down = false
      ..publish(seedTexts, '2026-12-22T02:00:40Z');
    await app.tapHard(find.text(S.btnRetry));
    await app.until(find.text(S.monthlyFactsMeta(month.storyCount, month.factCount)));
    expect(find.byType(StatusBand), findsNothing);
    // Each was asked for once, whatever the finger did.
    expect(app.host.asked, hasLength(3));
  });

  testWidgets('a month of which nothing is on the phone', (tester) async {
    final app = await TestApp.open(tester, now: newYear);
    await list14(app, count: 25);
    app.host.down = true;
    await app.show(const MonthPage(month: '2026-11'));
    await app.until(find.text('নভেম্বর ২০২৬'));
    expect(band(S.monthlyMissing(3)), findsOneWidget);
    expect(find.byType(ChoiceRow<String>), findsNothing);
    expect(find.byType(MainButton), findsNothing);
    expect(find.textContaining('০টি'), findsNothing);
    await app.shot('month_nothing');
    app.host
      ..down = false
      ..publish(archiveOf(25), '2026-12-22T02:00:40Z');
    await app.tap(find.text(S.btnRetry));
    await app.until(find.byType(FactList));
    expect(find.byType(StatusBand), findsNothing);
  });

  testWidgets('what is being read stays where it is when the last edition has come', (tester) async {
    final app = await TestApp.open(tester, without: 2, now: newYear);
    await list14(app);
    app.host.publish(seedTexts, '2026-12-22T02:00:40Z');
    final (page, gates) = slow(app);
    await open(app, page);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await app.settle();
    final reading = tester.widgetList<FactList>(find.byType(FactList).hitTestable()).last.facts;
    final story = month.stories.values.expand((s) => s).firstWhere((s) => listEquals(s.facts, reading));
    final place = tester.getTopLeft(factsOf(story));
    expect(gates, hasLength(2));
    for (final g in gates) {
      g.complete();
      await app.settle();
      await app.settle();
    }
    expect(tester.getTopLeft(factsOf(story)), place);
    list(tester).jumpTo(0);
    await app.settle();
    expect(find.byType(StatusBand), findsNothing);
    expect(find.text(S.monthlyFactsMeta(month.storyCount, month.factCount)), findsOneWidget);
  });

  for (final late in [false, true]) {
    testWidgets('a subject begins at its first story, chosen ${late ? 'before' : 'after'} the last edition has come', (tester) async {
      final app = await TestApp.open(tester, without: 2, now: newYear);
      await list14(app);
      app.host.publish(seedTexts, '2026-12-22T02:00:40Z');
      final gates = <Completer<void>>[];
      final client = MockClient((r) async {
        gates.add(Completer<void>());
        await gates.last.future;
        return app.host.answer(r);
      });
      final sync = Sync(
        app.boot.store,
        app.library,
        client: (_) => FeedClient(bases: [app.host.base], client: client),
        clock: () => app.now,
      );
      addTearDown(sync.dispose);
      await open(app, ChangeNotifierProvider<Sync>.value(value: sync, child: december));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await app.settle();
      expect(gates, hasLength(2));
      Future<void> come() async {
        for (final g in gates) {
          g.complete();
          await app.settle();
          await app.settle();
        }
      }

      if (!late) await come();
      final MapEntry(key: subject, value: stories) = month.stories.entries.elementAt(1);
      await tester.tap(option(subject.name));
      await app.settle();
      // With the last edition's stories in it, or without them.
      final facts = tester.widget<FactList>(find.byType(FactList).first).facts;
      final first = stories.firstWhere((s) => listEquals(s.facts, facts));
      if (!late) expect(first, stories.first);
      final headline = feedText(first.headline);
      final place = tester.getTopLeft(headline).dy;
      expect(tester.getTopLeft(find.text(bnDayMonth(first.date)).first).dy, inInclusiveRange(tester.getBottomLeft(head(subject.name)).dy, tester.getBottomLeft(head(subject.name)).dy + 40));
      if (late) await come();
      expect(tester.getTopLeft(headline).dy, place, reason: 'the reader has begun with this one');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('leaving while editions come', (tester) async {
    final app = await TestApp.open(tester, without: 3, now: newYear);
    await list14(app);
    app.host.publish(seedTexts, '2026-12-22T02:00:40Z');
    final (page, gates) = slow(app);
    await open(app, page);
    await app.show(null);
    for (var i = 0; i < gates.length; i++) {
      gates[i].complete();
      await app.settle();
    }
    expect(find.byType(MonthPage), findsNothing);
    // The third isn't asked for: nobody waits for it.
    expect(gates, hasLength(2));
  });

  testWidgets('what is being read stays where it is when an edition comes', (tester) async {
    final app = await TestApp.open(tester);
    await open(app, december);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
    await app.settle();
    final reading = tester.widgetList<FactList>(find.byType(FactList).hitTestable()).last.facts;
    final story = month.stories.values.expand((s) => s).firstWhere((s) => listEquals(s.facts, reading));
    final place = tester.getTopLeft(factsOf(story));
    final e = {
      ...november().first,
      'key': '2026-12-23',
      'date': '2026-12-23',
      'stories': [
        {...(november()[4]['stories']! as List).first as Map, 'id': 'new'},
      ],
    };
    await app.put([e]);
    for (var i = 0; i < 10; i++) {
      await app.settle();
    }
    expect(tester.getTopLeft(factsOf(story)), place);
    // Back at the top it is there at once.
    final now = MonthRevision.of('2026-12', [
      for (final x in [e, ...seedEditions]) Edition.fromJson(x),
    ]);
    expect(now.storyCount, month.storyCount + 1);
    list(tester).jumpTo(0);
    await tester.pump();
    await tester.pump();
    expect(find.text(S.monthlyFactsMeta(now.storyCount, now.factCount)), findsOneWidget);
    // And while the reader is there it comes by itself.
    await app.put([
      {...e, 'key': '2026-12-24', 'date': '2026-12-24', 'stories': (november()[5]['stories']! as List).take(1).toList()},
    ]);
    await app.until(find.textContaining(bnDigits(now.storyCount + 1)));
  });

  testWidgets('the subject and the place are kept', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(null);
    app.go.month('2026-12');
    await app.until(find.byType(FactList));
    final name = month.stories.keys.first.name;
    await tester.tap(option(name));
    await app.settle();
    await tester.drag(find.byType(CustomScrollView).last, const Offset(0, -700));
    await app.settle();
    final at = list(tester).pixels;
    expect(at, closeTo(700, 1));
    await tester.restartAndRestore();
    await app.until(find.byType(FactList));
    expect(list(tester).pixels, at);
    expect(tester.widget<ChoiceRow<String>>(find.byType(ChoiceRow<String>)).selected, name);
    expect(find.byType(PartHead), findsOneWidget);
  });

  testWidgets('the place is kept too when an edition comes as the app is opened again', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(null);
    app.go.month('2026-12');
    await app.until(find.byType(FactList));
    await tester.drag(find.byType(CustomScrollView).last, const Offset(0, -1500));
    await app.settle();
    // The app was ended while a story was open over the month.
    app.go.story('2026-12-22');
    await app.settle();
    await tester.restartAndRestore();
    await app.settle();
    expect(find.byType(ReaderPage), findsOneWidget);
    await app.put([
      {...november().first, 'key': '2026-12-23', 'date': '2026-12-23'},
    ]);
    await app.back();
    await app.until(find.byType(FactList));
    // It was ended again on the month's own page.
    await tester.restartAndRestore();
    await app.until(find.byType(FactList));
    final reading = tester.widgetList<FactList>(find.byType(FactList).hitTestable()).last.facts;
    Finder there() => find.byWidgetPredicate((w) => w is FactList && listEquals(w.facts, reading));
    final place = tester.getTopLeft(there());
    await app.put([
      {...november()[1], 'key': '2026-12-24', 'date': '2026-12-24'},
    ]);
    for (var i = 0; i < 10; i++) {
      await app.settle();
    }
    expect(tester.getTopLeft(there()), place);
  });

  testWidgets('a phone held sideways has room for the facts', (tester) async {
    final app = await TestApp.open(tester);
    await open(app, december, size: const Size(800, 360));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await app.settle();
    expect(find.byType(ChoiceRow<String>).hitTestable(), findsNothing);
    expect(find.byType(PartHead).hitTestable(), findsWidgets);
    await app.shot('month_sideways_scrolled');
  });

  testWidgets('a month of thirty editions: only what is on the screen is built', (tester) async {
    final app = await TestApp.open(tester);
    final editions = november(), month = MonthRevision.of('2026-11', [for (final e in editions) Edition.fromJson(e)]);
    expect(month.editions, 30);
    expect(month.factCount, greaterThan(200));
    await app.put(editions);
    await open(app, const MonthPage(month: '2026-11'));
    expect(find.text(S.monthlyFactsMeta(month.storyCount, month.factCount)), findsOneWidget);
    expect(find.text(S.quizMeta(month.questions.length)), findsOneWidget);
    int built() => find.byType(FactList, skipOffstage: false).evaluate().length;
    expect(built(), lessThan(10));
    await app.shot('month_full');

    // The page itself isn't built again while it scrolls.
    var pages = 0;
    debugOnRebuildDirtyWidget = (e, _) => e.widget is MonthPage ? pages++ : null;
    var most = 0;
    for (var i = 0; i < 6; i++) {
      await tester.fling(find.byType(CustomScrollView), const Offset(0, -400), 6000);
      for (var f = 0; f < 120; f++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (built() > most) most = built();
      }
    }
    debugOnRebuildDirtyWidget = null;
    expect(pages, 0);
    expect(most, lessThan(16));
    expect(list(tester).pixels, greaterThan(8000));

    // To the very end: the last fact is there, clear of the phone's own bar.
    for (var i = 0; i < 40 && list(tester).pixels < list(tester).maxScrollExtent; i++) {
      list(tester).jumpTo(list(tester).maxScrollExtent);
      await tester.pump();
    }
    expect(tester.getBottomLeft(factsOf(month.stories.values.last.last)).dy, inInclusiveRange(700, 800 - 28));
    expect(built(), lessThan(16));
    await app.shot('month_full_end');
  });
}
