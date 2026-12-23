import 'dart:async';
import 'dart:convert';

import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/store.dart' show Saved;
import 'package:bcs_daily_news/services/background.dart';
import 'package:bcs_daily_news/services/notices.dart';
import 'package:bcs_daily_news/services/outside.dart' as outside;
import 'package:bcs_daily_news/ui/pages/edition_page.dart';
import 'package:bcs_daily_news/ui/pages/quiz_page.dart';
import 'package:bcs_daily_news/ui/pages/reader_page.dart';
import 'package:bcs_daily_news/ui/pages/today_page.dart';
import 'package:bcs_daily_news/ui/shell.dart';
import 'package:bcs_daily_news/ui/widgets/paper.dart';
import 'package:bcs_daily_news/ui/widgets/question.dart';
import 'package:bcs_daily_news/ui/widgets/quiz_result.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/data.dart';
import 'support/editions.dart';
import 'support/phone.dart';
import 'support/whole.dart';

/// Days with the whole app: left open overnight, ended by the phone, with
/// editions that are corrected after they were read.
void main() {
  final phone = FakePhone();
  setUp(
    () => phone
      ..calls.clear()
      ..launchedBy = null
      ..plugIn(),
  );
  tearDown(phone.unplug);

  /// Another right answer for the last question of the 22nd.
  Map<String, Object?> otherKey(Map<String, Object?> e) {
    final last = (e['mcqs']! as List).last as Map;
    last['answer'] = ((last['answer'] as int) + 1) % (last['options'] as List).length;
    last['explanation'] = 'সংশোধিত ব্যাখ্যা';
    return e;
  }

  Finder list(Type page) => find.descendant(of: find.byType(page), matching: find.byType(Scrollable)).first;

  Future<void> onToday(WidgetTester t, Whole w, Finder what) async {
    await t.scrollUntilVisible(what, 300, scrollable: list(TodayPage));
    await w.app.settle();
  }

  group('the line with "undo"', () {
    Future<Whole> undone(WidgetTester t) async {
      final w = await Whole.start(t);
      w.go.story('2026-12-22');
      await w.app.settle();
      await w.app.tap(find.byTooltip(S.btnSave).first);
      await w.app.tap(find.byTooltip(S.btnUnsave).first);
      expect(find.text(S.toastUnsaved), findsOneWidget);
      return w;
    }

    testWidgets('goes by itself', (t) async {
      final w = await undone(t);
      await w.back();
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      expect(find.text(S.toastUnsaved), findsNothing);
    });

    testWidgets('makes way for the next one', (t) async {
      final w = await undone(t);
      outside.launcher = (_, _) async => false;
      unawaited(outside.openLink(t.element(find.byType(ReaderPage)), Uri.parse('https://example.org/')));
      // The phone's clipboard answers in its own time.
      await w.app.settle();
      await w.app.settle();
      expect(find.text(S.errLink), findsOneWidget);
      await t.pump(const Duration(seconds: 20));
    });
  });

  testWidgets('the internet comes back while the app is open: the day\'s edition comes by itself', (t) async {
    final w = await Whole.start(t, without: 1, now: DateTime.utc(2026, 12, 22, 2, 40));
    w.app.host.down = true;
    w.app.now = DateTime.utc(2026, 12, 22, 2, 50);
    await w.away();
    expect(w.boot.sync.report!.unreachable, isTrue);
    w.app
      ..host.down = false
      ..serve();
    await t.binding.defaultBinaryMessenger.handlePlatformMessage('bcs/system', const StandardMethodCodec().encodeMethodCall(const MethodCall('online')), (_) {});
    for (var i = 0; i < 20 && w.library.latest!.key != '2026-12-22'; i++) {
      await w.app.settle();
    }
    expect(w.library.latest!.key, '2026-12-22');
  });

  testWidgets('an app left open overnight shows the new edition in the morning', (t) async {
    final w = await Whole.start(t, without: 1, now: DateTime.utc(2026, 12, 21, 17, 50));
    w.app.serve(without: 1);
    await w.away();
    // Midnight: from now on the next day's edition is awaited.
    w.app.now = DateTime.utc(2026, 12, 21, 18);
    await t.pump(const Duration(minutes: 10));
    w.app.serve();
    w.app.now = DateTime.utc(2026, 12, 22, 2, 2, 15);
    await t.pump(const Duration(hours: 8, minutes: 2, seconds: 15));
    for (var i = 0; i < 20 && w.library.latest!.key != '2026-12-22'; i++) {
      await w.app.settle();
    }
    expect(w.library.latest!.key, '2026-12-22');
  });

  testWidgets('a saved question follows the corrected answer key', (t) async {
    final w = await Whole.start(t);
    final q = w.today.questions.last;
    await t.runAsync(() => w.library.toggleSaved(kind: Saved.question, id: q.id, edition: '2026-12-22', body: q.raw));
    await w.correct('2026-12-22', otherKey);
    expect(w.today.questions.last.id, q.id);
    await w.killAndReturn();
    w.go.saved();
    await w.app.settle();
    await w.app.tap(find.text(S.meShowAnswer));
    expect(t.widget<QuestionView>(find.byType(QuestionView)).question.answer, w.today.questions.last.answer);
    expect(find.text('সংশোধিত ব্যাখ্যা'), findsOneWidget);
  });

  group('the answer key is corrected after the only try', () {
    /// The second answer was marked wrong, and is right by the corrected key.
    Future<Whole> marked(WidgetTester t) async {
      final w = await Whole.start(t);
      await w.answer(w.today.id, (i, q) => i == 0 ? q.answer : (q.answer + 1) % 4);
      await w.correct('2026-12-22', otherKey);
      return w;
    }

    testWidgets('the front page says what its sheet says', (t) async {
      final w = await marked(t);
      await onToday(t, w, find.text(S.resReview));
      expect(find.text('+১'), findsNWidgets(2));
      expect(find.text(S.pracDone(2, 2)), findsOneWidget);
    });

    testWidgets('the result doesn\'t speak of a first try', (t) async {
      final w = await marked(t);
      w.go.quiz(w.today.id);
      await w.app.settle();
      expect(find.byType(ResultView), findsOneWidget);
      expect(find.textContaining('প্রথমবার:'), findsNothing);
    });

    testWidgets('the total is the sum of its subjects', (t) async {
      final w = await marked(t);
      expect(w.library.results.values.fold(0, (n, r) => n + r.right), 2);
      expect(w.library.scores.fold(0, (n, s) => n + s.right), 2);
    });
  });

  testWidgets('a second try with other answers: the front page says that its result is the first one\'s', (t) async {
    final w = await Whole.start(t);
    await w.answer(w.today.id, wrong);
    await t.runAsync(() => w.library.retake(w.today));
    await w.answer(w.today.id, right);
    await onToday(t, w, find.text(S.resReview));
    expect(find.text('+১'), findsNWidgets(2));
    expect(find.text(S.resFirstWas(2, 0)), findsOneWidget);
  });

  testWidgets('a quiz whose only open question was taken out is done', (t) async {
    final w = await Whole.start(t, settings: {'eveningNotice': true}, now: DateTime.utc(2026, 12, 22, 4));
    await w.answer(w.today.id, right, n: 1);
    await w.correct(
      '2026-12-22',
      (e) => {
        ...e,
        'mcqs': [(e['mcqs']! as List).first],
      },
    );
    await w.away();
    expect(w.library.isDone(w.today), isTrue);
    expect(w.library.days, contains('2026-12-22'));
    w.go.quiz(w.today.id);
    await w.app.settle();
    expect(find.byType(ResultView), findsOneWidget);
  });

  testWidgets('the evening\'s notice opens the quiz in an app left open since yesterday', (t) async {
    final w = await Whole.start(t, without: 1, now: DateTime.utc(2026, 12, 21, 12));
    w.app.now = DateTime.utc(2026, 12, 22, 15, 1);
    // Android hands the tap over before the app comes to the front.
    await w.away(() async {
      await w.boot.store.putEdition(Edition.fromJson(seedEditions.first), seedTexts.first);
      await phone.tap('quiz');
    });
    expect(w.library.latest!.key, '2026-12-22');
    expect(t.widget<QuizPage>(find.byType(QuizPage)).quiz, 'daily:2026-12-22');
  });

  testWidgets('the open front page shows the edition that the check in the background stored', (t) async {
    final w = await Whole.start(t, without: 1, now: DateTime.utc(2026, 12, 22, 2, 10, 30));
    w.app.host.publish(seedTexts.skip(1), '2026-12-21T02:01:00Z');
    await t.runAsync(() => w.boot.sync.run(pulled: true));
    // The file is there now; the list still comes from a cache.
    w.app.host.put('editions/2026-12-22.json', seedTexts.first);
    w.app.now = DateTime.utc(2026, 12, 22, 2, 13);
    await t.runAsync(() => checkEdition('2026-12-22', store: w.boot.store, client: clientOf([w.app.host]), notices: Notices(w.boot.settings), clock: () => w.app.now));
    expect(phone.calls, contains('show:0'));
    w.app.now = DateTime.utc(2026, 12, 22, 2, 21);
    await t.runAsync(() => w.boot.sync.run());
    await w.app.settle();
    expect(w.library.latest!.key, '2026-12-22');
  });

  testWidgets('the second result of a long quiz opens at the mark', (t) async {
    final w = await Whole.start(t, now: DateTime.utc(2027, 1, 2, 5));
    await w.answer('monthly:2026-12', wrong);
    w.go.quiz('monthly:2026-12');
    await w.app.settle();
    await w.app.settle();
    await t.scrollUntilVisible(find.text(S.resRetake), 400, scrollable: list(ResultView));
    await w.app.tap(find.text(S.resRetake));
    while (find.byType(ResultView).evaluate().isEmpty) {
      await t.pump(const Duration(milliseconds: 500));
      await w.app.tap(find.text(S.quizBlank));
      await t.pump(const Duration(milliseconds: 500));
      await w.app.tap(find.byType(MainButton));
    }
    expect(t.state<ScrollableState>(list(ResultView)).position.pixels, 0);
  });

  for (final (name, open, label) in [
    ('an edition', (Whole w) async => w.go.edition('2026-12-22'), S.btnShare),
    ('a story', (Whole w) async => w.go.story('2026-12-22'), S.btnShare),
    ('the reader\'s page', (Whole w) => w.show(ShellTab.me), S.setShareApp),
    ('the page about the app', (Whole w) async => w.go.about(), S.setShareApp),
  ]) {
    testWidgets('two quick taps open the phone\'s share list once: $name', (t) async {
      final w = await Whole.start(t);
      var lists = 0;
      // The phone answers when its list is closed again.
      final closed = Completer<void>();
      outside.sharer = (_) {
        lists++;
        return closed.future;
      };
      await open(w);
      await w.app.settle();
      for (var i = 0; i < 20 && find.text(label).hitTestable().evaluate().isEmpty; i++) {
        await t.dragFrom(const Offset(180, 500), const Offset(0, -300));
        await w.app.settle();
      }
      final at = t.getCenter(find.text(label).hitTestable().first);
      await t.tapAt(at);
      await t.pump(const Duration(milliseconds: 150));
      await t.tapAt(at);
      await w.app.settle();
      expect(lists, 1);
      closed.complete();
      await w.app.settle();
      await t.tapAt(at);
      await w.app.settle();
      expect(lists, 2);
    });
  }

  testWidgets('a subject chosen in the archive is still in sight after the phone ended the app', (t) async {
    final w = await Whole.start(t);
    await w.show(ShellTab.archive);
    final chip = find.text('সংবিধান ও সুশাসন');
    await w.app.tap(chip.first);
    await t.tapAt(const Offset(180, 450));
    await w.app.settle();
    expect(find.byType(ReaderPage), findsOneWidget);
    await w.killAndReturn();
    expect(t.takeException(), isNull);
    await w.back();
    expect(chip.hitTestable(), findsWidgets);
  });

  testWidgets('an extra edition\'s quiz has one name', (t) async {
    final w = await Whole.start(t);
    await t.runAsync(() async {
      final text = jsonEncode({...seedEditions[2], 'key': '2026-12-22-m1', 'date': '2026-12-22', 'kind': 'extra'});
      await w.boot.store.putEdition(Edition.fromJson(jsonDecode(text)), text);
      await w.library.refresh();
    });
    final quiz = (await t.runAsync(() => w.library.quiz('daily:2026-12-22-m1')))!;
    expect(quiz.title, isNot(w.today.title));
    w.go.edition('2026-12-22-m1');
    await w.app.settle();
    await t.scrollUntilVisible(find.text(S.endStart), 200, scrollable: list(EditionPage));
    expect(find.descendant(of: find.byType(EditionPage), matching: find.text(quiz.title)), findsOneWidget);
    expect(find.descendant(of: find.byType(EditionPage), matching: find.text(S.quizToday)), findsNothing);
  });

  testWidgets('the practice page turns with the date', (t) async {
    final w = await Whole.start(t, now: DateTime.utc(2026, 12, 22, 17, 55));
    await w.show(ShellTab.practice);
    expect(find.text(S.quizToday), findsOneWidget);
    w.app.now = DateTime.utc(2026, 12, 22, 18, 5);
    await t.pump(const Duration(minutes: 10));
    await w.app.settle();
    expect(find.text(S.quizToday), findsNothing);
  });

  testWidgets('the reader\'s page keeps its place when the phone ends the app', (t) async {
    final w = await Whole.start(t, size: const Size(360, 640));
    await w.show(ShellTab.me);
    await t.dragFrom(const Offset(180, 420), const Offset(0, -160));
    await w.app.settle();
    double at() => t.state<ScrollableState>(find.byType(Scrollable).hitTestable().first).position.pixels;
    final before = at();
    expect(before, greaterThan(100));
    await w.killAndReturn();
    expect(at(), before);
  });

  for (final killed in [false, true]) {
    testWidgets('the next morning the new paper opens at its top, ${killed ? 'the app ended overnight' : 'the app still open'}', (t) async {
      final w = await Whole.start(t, without: 1, now: DateTime.utc(2026, 12, 21, 14));
      // In the evening the reader leaves the page at its quiz.
      for (var i = 0; i < 4; i++) {
        await t.dragFrom(const Offset(180, 600), const Offset(0, -400));
        await w.app.settle();
      }
      expect(find.text(S.appName).hitTestable(), findsNothing);
      Future<void> comes() async {
        w.app.now = DateTime.utc(2026, 12, 22, 3);
        await w.boot.store.putEdition(Edition.fromJson(seedEditions.first), seedTexts.first);
      }

      killed ? await w.killAndReturn(meanwhile: comes) : await w.away(comes);
      expect(w.library.latest!.key, '2026-12-22');
      expect(find.text(S.appName).hitTestable(), findsOneWidget);
    });
  }

  testWidgets('a new paper doesn\'t move the page under who is reading', (t) async {
    final w = await Whole.start(t, without: 1, now: DateTime.utc(2026, 12, 22, 2, 30));
    await t.dragFrom(const Offset(180, 600), const Offset(0, -400));
    await w.app.settle();
    double at() => t.state<ScrollableState>(list(TodayPage)).position.pixels;
    // Above what is on the screen there is a line saying that it is late.
    final before = at() - t.getSize(find.byType(StatusBand, skipOffstage: false)).height;
    expect(before, greaterThan(100));
    await t.runAsync(() async {
      await w.boot.store.putEdition(Edition.fromJson(seedEditions.first), seedTexts.first);
      await w.library.refresh();
    });
    await w.app.settle();
    expect(w.library.latest!.key, '2026-12-22');
    expect(find.byType(StatusBand, skipOffstage: false), findsNothing);
    expect(at(), closeTo(before, 1));
  });
}
