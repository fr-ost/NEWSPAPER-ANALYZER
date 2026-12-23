import 'dart:async';
import 'dart:convert';

import 'package:bcs_daily_news/app.dart';
import 'package:bcs_daily_news/core/bn.dart';
import 'package:bcs_daily_news/core/links.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/services/outside.dart' as outside;
import 'package:bcs_daily_news/ui/pages/edition_page.dart';
import 'package:bcs_daily_news/ui/pages/quiz_page.dart';
import 'package:bcs_daily_news/ui/pages/reader_page.dart';
import 'package:bcs_daily_news/ui/pages/weekly_page.dart';
import 'package:bcs_daily_news/ui/theme.dart';
import 'package:bcs_daily_news/ui/widgets/headline.dart';
import 'package:bcs_daily_news/ui/widgets/paper.dart';
import 'package:bcs_daily_news/ui/widgets/streak.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'support/app.dart';
import 'support/data.dart';
import 'support/editions.dart';

/// A time on 22 December 2026 in Dhaka.
DateTime at(int hour, [int minute = 0]) => DateTime.utc(2026, 12, 22, hour - 6, minute);

final page = find.byType(CustomScrollView);

/// The bands of the page that hold [text].
Finder band(String text) => find.textContaining(text);

Future<void> toEnd(TestApp app) async {
  await app.tester.drag(page, const Offset(0, -9000));
  await app.settle();
}

/// Pulls the page down until it asks the feed, and waits for the answer.
Future<void> pull(TestApp app) async {
  await app.tester.fling(page, const Offset(0, 320), 1200);
  await app.settle();
  for (var i = 0; i < 20 && app.boot.sync.running; i++) {
    await app.settle();
  }
  await app.settle();
}

/// A phone that blocks the notices and waits for the reader's answer.
class _SlowNotices extends FakeNotices {
  _SlowNotices(super.settings);

  final answered = Completer<void>();

  @override
  bool get isAllowed => false;
  @override
  Future<void> allow() async {
    await super.allow();
    await answered.future;
  }
}

void main() {
  testWidgets('the front page in every shape, at its top and at its end', (tester) async {
    final app = await TestApp.open(tester);
    await app.everyShape(null, 'today');
    await app.everyShape(null, 'today_end', then: () => toEnd(app));
  });

  testWidgets('the first screen shows the date and three headlines, also under two bands', (tester) async {
    final app = await TestApp.open(tester);
    Iterable<Rect> headlines() => [
      for (final s in app.library.latest!.stories)
        if (feedText(s.headline).evaluate().isNotEmpty) tester.getRect(feedText(s.headline)),
    ];
    await app.show(null);
    // The lead shows how it begins, in three lines that end with a whole word.
    final whole = app.library.latest!.stories.first.whatHappened;
    final teaser = find.descendant(of: find.byType(Teaser), matching: find.byType(RichText));
    final shown = tester.widget<RichText>(teaser).text.toPlainText().replaceAll('\u00A0', ' ');
    expect(shown, endsWith('\u2026'));
    expect(whole, startsWith(shown.substring(0, shown.length - 1)));
    expect(whole[shown.length - 1], anyOf(' ', ',', ';', ':'));
    expect(tester.getSize(teaser).height, closeTo(3 * 26, 3));
    final bar = tester.getRect(find.byIcon(Icons.newspaper)).top - 12;
    expect(tester.getRect(find.text('২২').first).bottom, lessThan(bar));
    expect(headlines().where((r) => r.bottom < bar).length, greaterThanOrEqualTo(3));
    app.notices.isAllowed = false;
    app.serve(
      app: {
        'android': {'latest_code': 2, 'url': updatePage},
      },
    );
    await app.sync();
    await app.show(null);
    expect(find.byType(TextButton), findsNWidgets(2));
    expect(headlines().where((r) => r.bottom < bar).length, greaterThanOrEqualTo(3));
  });

  testWidgets('the date is one spoken line, and the minutes follow the setting', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await TestApp.open(tester);
    final e = app.library.latest!;
    String line(int minutes) => 'মঙ্গলবার, ২২ ডিসেম্বর ২০২৬, ৭ পৌষ ১৪৩৩, ${S.todayMeta(4, 2, minutes)}';
    await app.show(null);
    expect(find.bySemanticsLabel(line(e.minutes(written: false))), findsOneWidget);
    expect(find.bySemanticsLabel('২২'), findsNothing, reason: 'the numeral would be read a second time');
    app.settings.writtenOpen = true;
    await app.settle();
    expect(e.minutes(written: true), isNot(e.minutes(written: false)));
    expect(find.bySemanticsLabel(line(e.minutes(written: true))), findsOneWidget);
    expect(find.text(S.todayMinutes(e.minutes(written: true))), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('whatever says it is a button can be pressed without the screen', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await TestApp.open(tester, without: 4, now: DateTime.utc(2026, 12, 18, 3));
    app.notices.isAllowed = false;
    app.serve(
      without: 4,
      app: {
        'notice': {'id': 'a', 'title': 'কাল একটু দেরি হবে', 'url': 'https://shahriarahmed.net/news'},
      },
    );
    await app.sync();
    // All of the page at once.
    await app.show(null, size: const Size(360, 1700));
    expect(app.buttons(), [
      // The cross stands beside the title, the button below.
      S.btnClose,
      S.btnMore,
      S.btnTurnOn,
      S.btnClose,
      for (var i = 1; i <= 4; i++) S.a11yUnread(i),
      'প্রশ্ন ১: ${S.quizOpen}',
      S.endStart,
      S.todayWeekly,
      '${S.streakTitle}, ${S.streakZero}',
      S.todayPdf,
      S.btnShare,
      for (final tab in ['আজ', 'অনুশীলনী', 'আর্কাইভ', 'আমার']) '$tab, ট্যাব',
    ]);
    semantics.dispose();
  });

  testWidgets('a tap opens the story, also when it is a double one', (tester) async {
    final app = await TestApp.open(tester);
    final e = app.library.latest!;
    await app.show(null);
    for (final s in [e.stories.first, e.stories[2]]) {
      await tester.tap(feedText(s.headline));
      await tester.tap(feedText(s.headline), warnIfMissed: false);
      await app.settle();
      final open = tester.widget<ReaderPage>(find.byType(ReaderPage, skipOffstage: false));
      expect((open.edition, open.story), (e.key, s.id));
      app.go.home();
      await app.settle();
    }
  });

  testWidgets('a story that was read has a filled bubble and a paler headline', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await TestApp.open(tester);
    final e = app.library.latest!;
    await app.show(null);
    Color? ink(int i) => tester.widget<Text>(feedText(e.stories[i].headline)).style!.color;
    expect([ink(0), ink(1)], [Palette.light.ink, Palette.light.ink]);
    await tester.runAsync(() => app.library.markRead(e, e.stories[0]));
    await app.settle();
    expect([ink(0), ink(1)], [Palette.light.ink2, Palette.light.ink]);
    expect(find.bySemanticsLabel(RegExp(S.a11yRead(1))), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(S.a11yUnread(2))), findsOneWidget);
    await tester.runAsync(() => app.library.markRead(e, e.stories[1]));
    await app.settle();
    expect(find.bySemanticsLabel(RegExp(S.a11yRead(2))), findsOneWidget);
    await app.shot('today_read');
    semantics.dispose();
  });

  testWidgets('the questions: new, begun and done', (tester) async {
    final app = await TestApp.open(tester);
    final e = app.library.latest!, quiz = Quiz.daily(e)!;
    Future<void> opens(Finder what, String? question) async {
      await app.tap(what);
      final open = tester.widget<QuizPage>(find.byType(QuizPage));
      expect((open.quiz, open.question), (quiz.id, question));
      app.go.home();
      await app.settle();
    }

    await app.show(null);
    await toEnd(app);
    expect(find.text(S.quizToday), findsOneWidget);
    expect(find.text(S.quizMeta(2)), findsOneWidget);
    await opens(find.text(S.endStart), null);
    await opens(find.text('০২'), quiz.questions[1].id);
    await app.tap(find.text(S.endStart));
    app.go.home();

    await tester.runAsync(() => app.library.answer(quiz, quiz.questions[0], quiz.questions[0].answer));
    await app.settle();
    expect(find.text('+১'), findsOneWidget);
    expect(find.text(S.quizMeta(2)), findsOneWidget);
    await opens(find.text(S.quizResume), null);
    await app.shot('today_quiz_begun');

    await tester.runAsync(() => app.library.answer(quiz, quiz.questions[1], blank));
    await app.settle();
    expect(find.text(S.pracDone(1, 2)), findsOneWidget);
    await opens(find.text(S.resReview), null);
    await app.shot('today_quiz_done');
    // Another try begins with an empty sheet; the first result stays.
    await tester.runAsync(() => app.library.retake(quiz));
    await app.settle();
    expect(find.text(S.resFirstWas(2, 1)), findsOneWidget);
    expect(find.text('+১'), findsNothing);
    // Left half-way, it opens where it stopped, and the button says so.
    await tester.runAsync(() => app.library.answer(quiz, quiz.questions[0], blank));
    await app.settle();
    expect(find.text(S.resFirstWas(2, 1)), findsOneWidget);
    expect(find.text(S.resReview), findsNothing);
    await opens(find.text(S.quizResume), null);
    await tester.runAsync(() => app.library.answer(quiz, quiz.questions[1], blank));
    await app.settle();
    expect(find.text(S.resReview), findsOneWidget);
  });

  testWidgets('a quiz of a past day has its own title, also after midnight', (tester) async {
    final app = await TestApp.open(tester);
    app.now = DateTime.utc(2026, 12, 22, 17, 50);
    await app.show(null);
    await toEnd(app);
    expect(find.text(S.quizToday), findsOneWidget);
    expect(find.text(S.streakPending), findsNothing);
    app.now = DateTime.utc(2026, 12, 22, 18);
    await tester.pump(const Duration(minutes: 10));
    expect(find.text(S.quizToday), findsNothing);
    expect(find.text('২২ ডিসেম্বরের অনুশীলনী'), findsOneWidget);
  });

  testWidgets('the days in a row move on with the clock', (tester) async {
    final app = await TestApp.open(tester);
    app.now = at(31, 50);
    await app.show(null);
    await toEnd(app);
    // Ten to eight on the 23rd: still the 22nd's, which was yesterday.
    expect(find.descendant(of: find.byType(StreakBlock), matching: find.text(S.tabToday)), findsNothing);
    app.now = at(32);
    await tester.pump(const Duration(minutes: 10));
    expect(find.descendant(of: find.byType(StreakBlock), matching: find.text(S.tabToday)), findsOneWidget);
  });

  testWidgets('an edition without questions says what fills the day\'s bubble', (tester) async {
    final app = await TestApp.open(tester, without: 10);
    app.now = DateTime.utc(2026, 12, 12, 3);
    final e = app.library.latest!;
    await app.show(null);
    await toEnd(app);
    expect(find.text(S.quizNone), findsOneWidget);
    expect(find.text(S.streakZeroRead), findsOneWidget, reason: 'the days in a row say the same');
    expect(find.text(S.streakZero), findsNothing);
    expect(find.byType(MainButton), findsNothing);
    await app.shot('today_no_questions');
    await tester.runAsync(() => app.library.markRead(e, e.stories.single));
    await app.settle();
    // Done, so it promises nothing any more; and there is nothing left to
    // read on the next day.
    expect(find.text(S.quizNone), findsNothing);
    expect(find.text(S.quizNoneHere), findsOneWidget);
    app.now = DateTime.utc(2026, 12, 13, 3);
    await app.show(null);
    await toEnd(app);
    expect(find.text(S.quizNoneHere), findsOneWidget);
    // Two days without a connection: the count begins anew, but not with a
    // story that was read before.
    app.now = DateTime.utc(2026, 12, 15, 3);
    await app.show(null);
    await toEnd(app);
    expect(find.text(S.streakZeroRead), findsNothing);
    expect(find.text(S.streakZero), findsOneWidget);
  });

  testWidgets('Friday\'s revision and the day\'s extra editions have a row', (tester) async {
    final app = await TestApp.open(tester, without: 4);
    app.now = DateTime.utc(2026, 12, 18, 3);
    await app.show(null);
    await toEnd(app);
    expect(find.text(S.todayExtra), findsNothing);
    await app.tap(find.text(S.todayWeekly));
    expect(tester.widget<WeeklyPage>(find.byType(WeeklyPage)).edition, '2026-12-18');
    app.go.home();
    await app.put(editionLike(19, {'key': '2026-12-18-m1', 'date': '2026-12-18', 'kind': 'extra'}));
    await toEnd(app);
    final weekly = app.library.latest!.weekly!;
    expect(find.text(S.weeklyMeta(10, 4, weekly.minutes)), findsOneWidget);
    expect(find.text(S.counts(4, 3)), findsOneWidget);
    await app.shot('today_friday');
    await app.tap(find.text(S.todayExtra));
    expect(tester.widget<EditionPage>(find.byType(EditionPage)).edition, '2026-12-18-m1');
  });

  testWidgets('a day\'s extra edition is the newest until its morning one comes', (tester) async {
    final app = await TestApp.open(tester, without: 1);
    app.now = at(9);
    await app.put(editionLike(19, {'key': '2026-12-22-m1', 'date': '2026-12-22', 'kind': 'extra'}));
    await app.show(null);
    expect(app.library.latest!.key, '2026-12-22-m1');
    expect(find.text(S.todayExtra), findsOneWidget);
    expect(find.text(S.counts(4, 3).split(' · ').first), findsOneWidget);
    await app.shot('today_extra_only');
    await toEnd(app);
    expect(find.text(S.quizOfExtra('২২ ডিসেম্বরের')), findsOneWidget);
    expect(find.text(S.quizToday), findsNothing);
    await app.put(seedTexts.first);
    expect(app.library.latest!.key, '2026-12-22');
    await toEnd(app);
    expect(find.text(S.quizToday), findsOneWidget);
    await app.tap(find.text(S.todayExtra));
    expect(tester.widget<EditionPage>(find.byType(EditionPage)).edition, '2026-12-22-m1');
  });

  testWidgets('another day has neither', (tester) async {
    final app = await TestApp.open(tester);
    await app.put(editionLike(19, {'key': '2026-12-21-m1', 'date': '2026-12-21', 'kind': 'extra'}));
    await app.show(null);
    await toEnd(app);
    expect(find.text(S.todayWeekly), findsNothing);
    expect(find.text(S.todayExtra), findsNothing);
  });

  testWidgets('sharing the edition, once for a double tap', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(null);
    await toEnd(app);
    final phone = Completer<void>();
    var asked = 0;
    outside.sharer = (params) {
      asked++;
      app.shares.add(params);
      return phone.future;
    };
    await tester.tap(find.text(S.btnShare));
    await tester.tap(find.text(S.btnShare));
    expect(asked, 1);
    expect(app.shares.single.text, allOf(startsWith('প্রাত্যহিক: বিসিএস দৈনিক ব্রিফিং, ২২ ডিসেম্বর ২০২৬\n'), contains(S.counts(4, 2)), contains('https://t.me/BCSDailyNews')));
    phone.complete();
    await app.settle();
    outside.sharer = (_) => throw PlatformException(code: 'Share failed');
    await app.tap(find.text(S.btnShare));
    expect(find.text(S.errShare), findsOneWidget);
  });

  group('how things stand:', () {
    testWidgets('nothing to say on a morning when all is well', (tester) async {
      final app = await TestApp.open(tester);
      app.serve();
      await app.sync();
      await app.show(null);
      expect(find.byType(StatusBand), findsNothing);
      expect(find.byIcon(Icons.close), findsNothing);
    });

    testWidgets('the day\'s note goes from hour to hour by itself', (tester) async {
      final app = await TestApp.open(tester, without: 1, now: at(3, 50));
      app.serve(without: 1);
      await app.sync();
      await app.show(null);
      // It has two stories; that alone is said until four.
      expect(tester.widget<StatusBand>(find.byType(StatusBand)).text, S.todaySmall);
      Future<void> turn(DateTime to) async {
        final wait = to.difference(app.now);
        app.now = to;
        await tester.pump(wait);
      }

      await turn(at(4));
      // On a phone set to another country's time it says whose eight it is.
      expect(band(at(4).toLocal().timeZoneOffset == dhakaOffset ? S.todayBefore8 : S.todayBefore8Dhaka), findsOneWidget);
      expect(band('২১\u00A0ডিসেম্বরের সংখ্যা'), findsOneWidget);
      expect(find.text(S.btnRetry), findsNothing);
      await app.shot('today_before_eight');
      await turn(at(8));
      expect(band(S.todayArriving), findsOneWidget);
      await turn(at(8, 30));
      expect(band(S.todayLate), findsOneWidget);
      expect(find.text(S.btnRetry), findsOneWidget);
      await app.shot('today_late');
      await turn(at(22));
      expect(band(S.todayNone), findsOneWidget);
    });

    testWidgets('it looks for the edition at the start; its later rounds don\'t show', (tester) async {
      final app = await TestApp.open(tester, without: 1);
      app.serve(without: 1);
      await app.show(null);
      expect(find.text(S.todaySyncing), findsOneWidget);
      await app.sync();
      expect(band(S.todayLate), findsOneWidget);
      late Future<Object?> round;
      await tester.runAsync(() async {
        round = app.boot.sync.run();
      });
      await tester.pump();
      expect(app.boot.sync.running, isTrue);
      expect(find.text(S.todaySyncing), findsNothing);
      expect(band(S.todayLate), findsOneWidget);
      await tester.runAsync(() => round);
      // Back in the app the last answer is an old one.
      app.now = at(10);
      await app.leaveAndReturn();
      await tester.runAsync(() async {
        round = app.boot.sync.run();
      });
      await tester.pump();
      expect(app.boot.sync.running, isTrue);
      expect(find.text(S.todaySyncing), findsOneWidget);
      await tester.runAsync(() => round);
      await app.settle();
      expect(band(S.todayLate), findsOneWidget);
    });

    testWidgets('without a connection it says since when, and tries again', (tester) async {
      final app = await TestApp.open(tester, without: 1, now: at(7, 30));
      app.serve(without: 1);
      await app.sync();
      app.now = at(8, 45);
      app.host.down = true;
      await app.sync();
      await app.show(null);
      expect(find.text('ইন্টারনেট নেই · সর্বশেষ হালনাগাদ ১\u00A0ঘণ্টা আগে'), findsOneWidget);
      var rounds = 0, running = false;
      app.boot.sync.addListener(() {
        if (app.boot.sync.running && !running) rounds++;
        running = app.boot.sync.running;
      });
      final button = tester.getRect(find.text(S.btnRetry));
      // It tries once for a double tap, and shows that it does.
      await tester.tap(find.text(S.btnRetry));
      await tester.pump();
      await tester.tap(find.text(S.btnRetry));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);
      expect(tester.getRect(find.text(S.btnRetry)), button, reason: 'a second tap must not fall on a story');
      await app.settle();
      await app.settle();
      expect(rounds, 1);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      expect(find.text(S.errNetwork), findsOneWidget);
      app.host.down = false;
      app.serve();
      await app.press(find.text(S.btnRetry));
      expect(feedText(app.library.latest!.stories.first.headline), findsOneWidget);
      expect(app.library.latest!.key, '2026-12-22');
      expect(find.byType(StatusBand), findsNothing);
    });

    testWidgets('a phone without room, where nothing can be kept', (tester) async {
      final app = await TestApp.open(tester, without: 1);
      app.serve();
      await app.show(null);
      expect(find.text(S.todaySyncing), findsOneWidget);
      // Every write fails from here on.
      await tester.runAsync(app.boot.store.close);
      await tester.runAsync(() => app.boot.sync.run().then<void>((_) {}, onError: (_) {}));
      await app.settle();
      expect(app.boot.sync.running, isFalse);
      expect(find.text(S.todaySyncing), findsNothing, reason: 'nobody is looking any more');
      expect(band(S.errSpace), findsOneWidget);
      expect(find.text(S.btnRetry), findsOneWidget);
    });

    testWidgets('a feed in trouble, and one that needs a newer app', (tester) async {
      final app = await TestApp.open(tester, without: 1);
      app.host.status = 500;
      await app.sync();
      await app.show(null);
      expect(band(S.errServer), findsOneWidget);
      expect(find.text(S.btnRetry), findsOneWidget);
      app.host.status = null;
      app.now = at(12);
      app.serve(
        without: 1,
        app: {
          'android': {'latest_code': 2, 'url': updatePage},
        },
      );
      await app.sync();
      app.host.put('index.json', jsonEncode({'schema': 9}));
      await app.sync();
      expect(find.text(S.errSchema), findsOneWidget);
      // One way to the newer version is enough.
      expect(find.text(S.updTitle), findsNothing);
      await app.press(find.text(S.btnUpdate));
      expect(app.links.single, Uri.parse(updatePage));
    });

    testWidgets('an app that is too old comes before everything else', (tester) async {
      final app = await TestApp.open(tester, without: 1);
      app.notices.isAllowed = false;
      app.serve(
        without: 1,
        app: {
          'android': {'latest_code': 9, 'min_code': 5, 'url': updatePage},
        },
      );
      await app.sync();
      await app.show(null);
      expect(tester.widget<StatusBand>(find.byType(StatusBand)).text, S.updMust);
      // Not what would say the opposite: that the day's edition is coming.
      expect(band(S.todayLate), findsNothing);
      expect(find.text(S.updTitle), findsNothing);
      expect(find.text(S.todayNoticesOff), findsOneWidget);
      await app.press(find.text(S.btnUpdate));
      expect(app.links.single, Uri.parse(updatePage));
      await app.shot('today_too_old');
    });

    testWidgets('a newer version, only while there is one', (tester) async {
      final app = await TestApp.open(tester);
      Object info(int latest) => {
        'android': {'latest_code': latest, 'url': updatePage},
      };
      app.serve(app: info(1));
      await app.sync();
      await app.show(null);
      expect(find.text(S.updTitle), findsNothing);
      app.serve(app: info(2));
      await app.sync();
      expect(find.text(S.updTitle), findsOneWidget);
      await app.press(find.text(S.btnUpdate));
      expect(app.links.single, Uri.parse(updatePage));
    });

    testWidgets('a copy from Google Play is renewed from there only', (tester) async {
      final app = await TestApp.open(tester, fromPlay: true);
      Object info(String url, {int min = 1}) => {
        'android': {'latest_code': 2, 'min_code': min, 'url': url},
      };
      // A new version may be in the channel before Google has let it through.
      app.serve(app: info('https://t.me/BCSDailyNews/57'));
      await app.sync();
      await app.show(null);
      expect(find.text(S.updTitle), findsNothing);
      app.serve(app: info('$playPage'));
      await app.sync();
      expect(find.text(S.updTitle), findsOneWidget);
      app.serve(app: info('https://t.me/BCSDailyNews/57', min: 2));
      await app.sync();
      expect(find.text(S.updMust), findsOneWidget);
      await app.press(find.text(S.btnUpdate));
      expect(app.links, [playPage]);
    });

    testWidgets('a word from the owner, until it is over or closed', (tester) async {
      final app = await TestApp.open(tester);
      Object info(String id, {String? until, String? url}) => {
        'notice': {'id': id, 'title': 'কাল একটু দেরি হবে', 'body': 'সকালের সংখ্যা ৯টার দিকে আসবে।', 'until': ?until, 'url': ?url},
      };
      app.serve(app: info('a', until: '2026-12-21'));
      await app.sync();
      await app.show(null);
      expect(find.text('কাল একটু দেরি হবে'), findsNothing);
      app.serve(
        app: info('a', until: '2026-12-22', url: 'https://shahriarahmed.net/news'),
      );
      await app.sync();
      expect(find.text('কাল একটু দেরি হবে'), findsOneWidget);
      expect(find.text('সকালের সংখ্যা ৯টার দিকে আসবে।'), findsOneWidget);
      await app.shot('today_owner');
      await app.press(find.text(S.btnMore));
      expect(app.links.single, Uri.parse('https://shahriarahmed.net/news'));
      // A page of the owner's opens over the app, their channel in Telegram.
      app.serve(app: info('a', url: 'https://t.me/BCSDailyNews/5'));
      await app.sync();
      final ways = <LaunchMode>[];
      outside.launcher = (_, mode) async {
        ways.add(mode);
        return true;
      };
      await app.press(find.text(S.btnMore));
      expect(ways, [LaunchMode.externalApplication]);
      await app.press(find.byTooltip(S.btnClose));
      expect(find.text('কাল একটু দেরি হবে'), findsNothing);
      await app.show(null);
      expect(find.text('কাল একটু দেরি হবে'), findsNothing, reason: 'closed for good');
      app.serve(app: info('b'));
      await app.sync();
      expect(find.text('কাল একটু দেরি হবে'), findsOneWidget, reason: 'another one');
      expect(find.text(S.btnMore), findsNothing);
      // The longest there can be.
      app.serve(
        app: {
          'notice': {'id': 'c', 'title': 'বাংলাদেশ ' * 12, 'body': 'প্রতিযোগিতামূলক পরীক্ষার ' * 20, 'url': 'https://shahriarahmed.net/news'},
        },
      );
      await app.sync();
      await app.everyShape(null, 'today_owner_long');
    });

    testWidgets('notifications that the phone blocks', (tester) async {
      final app = await TestApp.open(tester);
      await app.show(null);
      expect(find.text(S.todayNoticesOff), findsNothing);
      // Switched off in the phone's settings meanwhile.
      app.notices.isAllowed = false;
      await app.leaveAndReturn();
      expect(find.text(S.todayNoticesOff), findsOneWidget);
      app.settings.dailyNotice = false;
      await app.settle();
      expect(find.text(S.todayNoticesOff), findsNothing, reason: 'the reader wants none');
      app.settings.dailyNotice = true;
      await app.settle();
      await app.press(find.text(S.btnTurnOn));
      expect(app.notices.asked, ['allow']);
      expect(find.text(S.todayNoticesOff), findsOneWidget);
      app.notices.isAllowed = true;
      await app.leaveAndReturn();
      expect(find.text(S.todayNoticesOff), findsNothing);
      app.notices.isAllowed = false;
      await app.leaveAndReturn();
      await app.press(find.byTooltip(S.btnClose));
      expect(find.text(S.todayNoticesOff), findsNothing);
      await app.show(null);
      expect(find.text(S.todayNoticesOff), findsNothing, reason: 'closed for good');
    });

    testWidgets('a double tap doesn\'t lay the phone\'s settings over its question', (tester) async {
      final app = await TestApp.open(tester), notices = _SlowNotices(app.settings);
      await app.show(null);
      await tester.pumpWidget(App(boot: app.boot, notices: notices));
      await app.settle();
      await app.press(find.text(S.btnTurnOn));
      await app.press(find.text(S.btnTurnOn));
      expect(notices.asked, ['allow']);
      // The answer is no; it can be asked for again.
      notices.answered.complete();
      await app.settle();
      await app.press(find.text(S.btnTurnOn));
      expect(notices.asked, ['allow', 'allow']);
    });

    testWidgets('a double tap on a cross closes one line, not the next one too', (tester) async {
      final app = await TestApp.open(tester);
      app.notices.isAllowed = false;
      app.serve(
        app: {
          'notice': {'id': 'a', 'title': 'কাল একটু দেরি হবে'},
        },
      );
      await app.sync();
      await app.show(null);
      final cross = tester.getCenter(find.byTooltip(S.btnClose).first);
      await tester.tapAt(cross);
      await tester.pump();
      expect(tester.getRect(find.byTooltip(S.btnClose)).contains(cross), isTrue, reason: 'the next one is under the finger');
      await tester.tapAt(cross);
      await app.settle();
      expect(find.text('কাল একটু দেরি হবে'), findsNothing);
      expect(find.text(S.todayNoticesOff), findsOneWidget);
      await tester.tapAt(cross);
      await app.settle();
      expect(find.text(S.todayNoticesOff), findsNothing);
    });

    testWidgets('a short edition gives one reason', (tester) async {
      final app = await TestApp.open(tester, without: 2, now: DateTime.utc(2026, 12, 20, 3));
      await app.show(null);
      expect(find.text(S.todaySmall), findsOneWidget);
      await app.put(
        editionLike(20, {
          'partial_reasons': ['timeout: 3 stories'],
        }),
      );
      expect(find.text(S.todayPartial), findsOneWidget);
      expect(find.text(S.todaySmall), findsNothing);
      expect(find.textContaining('timeout'), findsNothing);
      await app.put(
        editionLike(19, {
          'key': '2026-12-20',
          'date': '2026-12-20',
          'partial_reasons': ['timeout'],
        }),
      );
      expect(find.text(S.todayPartial), findsOneWidget);
      await app.put(editionLike(19, {'key': '2026-12-20', 'date': '2026-12-20', 'partial_reasons': <String>[]}));
      expect(find.byType(StatusBand), findsNothing);
    });

    testWidgets('never more than two at once, the weightiest first', (tester) async {
      final app = await TestApp.open(tester, without: 1);
      app.notices.isAllowed = false;
      final info = {
        'android': {'latest_code': 9, 'url': updatePage},
        'notice': {'id': 'a', 'title': 'কাল একটু দেরি হবে'},
      };
      app.serve(without: 1, app: info);
      await app.sync();
      await app.show(null);
      List<bool> shown() => [
        for (final text in [S.todayLate, 'কাল একটু দেরি হবে', S.updTitle, S.todayNoticesOff, S.todaySmall]) band(text).evaluate().isNotEmpty,
      ];
      expect(shown(), [true, true, false, false, false]);
      await app.everyShape(null, 'today_bands');
      await app.show(null);
      await app.press(find.byTooltip(S.btnClose));
      expect(shown(), [true, false, true, false, false]);
      app.serve(without: 1);
      await app.sync();
      expect(shown(), [true, false, false, true, false]);
      await app.press(find.byTooltip(S.btnClose));
      // The edition of the 21st has two stories.
      expect(shown(), [true, false, false, false, true]);
      app.serve();
      await app.sync();
      expect(shown(), [false, false, false, false, false]);
    });
  });

  group('pulling the page down', () {
    testWidgets('brings the day\'s edition, or says why nothing came', (tester) async {
      final app = await TestApp.open(tester, without: 1);
      app.serve(without: 1);
      await app.show(null);
      await pull(app);
      expect(find.text(S.todayNothingNew), findsOneWidget);
      app.host.down = true;
      await pull(app);
      expect(find.text(S.errNetwork), findsOneWidget);
      app.host.down = false;
      app.host.status = 500;
      await pull(app);
      // The band's text goes on, so this is the answer.
      expect(find.text(S.errServer), findsOneWidget);
      app.host.status = null;
      app.now = at(12);
      app.serve();
      await pull(app);
      await tester.pump(const Duration(seconds: 4));
      await app.settle();
      expect(feedText(app.library.latest!.stories.first.headline), findsOneWidget);
      expect(app.library.latest!.key, '2026-12-22');
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('where a provider blocks the first address: only a missing edition is spoken of', (tester) async {
      for (final without in [0, 1]) {
        final app = await TestApp.open(tester, without: without, before: FakeHost('blocked.example')..down = true);
        app.serve(without: without);
        await app.show(null);
        await pull(app);
        expect(find.text(without == 0 ? S.todayNothingNew : S.errServer), findsOneWidget);
      }
    });

    testWidgets('older editions that came are nothing new here', (tester) async {
      final app = await TestApp.open(tester);
      app.serve(texts: archiveOf(16));
      await app.show(null);
      await pull(app);
      expect(app.library.editions, hasLength(16));
      expect(find.text(S.todayNothingNew), findsOneWidget);
    });

    testWidgets('on a phone without room says so', (tester) async {
      final app = await TestApp.open(tester);
      app.serve();
      await app.show(null);
      await tester.runAsync(app.boot.store.close);
      await pull(app);
      expect(find.text(S.errSpace), findsOneWidget);
    });
  });

  testWidgets('no edition at all: what to do about it', (tester) async {
    final app = await TestApp.open(tester, without: seedTexts.length);
    app.host.down = true;
    await app.sync();
    await app.everyShape(null, 'today_empty');
    await app.show(null);
    expect(find.text(S.todayEmpty), findsOneWidget);
    // A page this short can be pulled too.
    await pull(app);
    expect(find.text(S.errNetwork), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await app.settle();
    expect(find.text(S.errNetwork), findsNothing);
    await app.tap(find.text(S.btnRetry));
    expect(find.text(S.errNetwork), findsOneWidget);
    app.host.down = false;
    app.serve();
    await app.tap(find.text(S.btnRetry));
    for (var i = 0; i < 10 && app.boot.sync.running; i++) {
      await app.settle();
    }
    expect(find.text(S.todayEmpty), findsNothing);
    expect(feedText(app.library.latest!.stories.first.headline), findsOneWidget);
  });

  group('while the page is open', () {
    testWidgets('the day\'s edition takes the place of the old one', (tester) async {
      final app = await TestApp.open(tester, without: 1, now: at(8, 2));
      app.serve(without: 1);
      await app.sync();
      await app.show(null);
      final old = app.library.latest!;
      expect(feedText(old.stories.first.headline), findsOneWidget);
      app.serve();
      await app.sync();
      expect(feedText(old.stories.first.headline), findsNothing);
      expect(feedText(app.library.latest!.stories.first.headline), findsOneWidget);
      expect(find.text('২২'), findsWidgets);
      expect(find.byType(StatusBand), findsNothing);
    });

    testWidgets('nothing moves under the eyes of who has scrolled', (tester) async {
      final app = await TestApp.open(tester, now: at(9), without: 6);
      app.notices.isAllowed = false;
      await app.show(null);
      // Six stories: the bands are far above by the fourth.
      final headline = feedText(app.library.latest!.stories[3].headline);
      await tester.drag(page, const Offset(0, -420));
      await app.settle();
      final place = tester.getRect(headline);
      expect(place.top, greaterThan(0));
      app.serve(
        without: 6,
        app: {
          'notice': {'id': 'a', 'title': 'কাল একটু দেরি হবে', 'body': 'সকালের সংখ্যা ৯টার দিকে আসবে।'},
        },
      );
      await app.sync();
      expect(tester.getRect(headline), place);
      app.notices.isAllowed = true;
      await app.leaveAndReturn();
      expect(tester.getRect(headline), place);
      app.settings.closedNotice = 'a';
      await app.settle();
      expect(tester.getRect(headline), place);
      // All of it is there when the reader goes back up.
      await tester.drag(page, const Offset(0, 900));
      await app.settle();
      expect(tester.getRect(find.text(S.appName)).top, inInclusiveRange(24, 40));
      expect(tester.takeException(), isNull);
    });

    testWidgets('one that comes while the page is out of sight is seen from its top', (tester) async {
      final app = await TestApp.open(tester, now: at(8, 2), without: 2);
      await app.show(null);
      double place() => tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;
      Future<void> read() async {
        await tester.drag(page, const Offset(0, -400));
        await app.settle();
        expect(place(), greaterThan(100));
      }

      await read();
      app.go.story('2026-12-20');
      await app.settle();
      await app.settle();
      app.serve(without: 1);
      await app.sync();
      await tester.binding.handlePopRoute();
      await app.settle();
      await app.settle();
      expect(app.library.latest!.key, '2026-12-21');
      expect(place(), 0);

      await read();
      await tester.tap(find.text(S.tabMe));
      await app.settle();
      app.serve();
      await app.sync();
      await tester.tap(find.text(S.tabToday));
      await app.settle();
      expect(feedText(app.library.latest!.stories.first.headline), findsOneWidget);
      expect(place(), 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a new edition doesn\'t throw the reader back to the top', (tester) async {
      final app = await TestApp.open(tester, now: at(8, 2), without: 6);
      app.serve(without: 6);
      await app.sync();
      await app.show(null);
      await tester.drag(page, const Offset(0, -500));
      await app.settle();
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      final before = scroll.pixels;
      app.serve(
        texts: [
          editionLike(16, {'key': '2026-12-22', 'date': '2026-12-22'}),
          ...seedTexts.skip(6),
        ],
      );
      await app.sync();
      expect(app.library.latest!.key, '2026-12-22');
      // Less only by the band that went.
      expect(before - scroll.pixels, inInclusiveRange(0, 80));
      expect(tester.takeException(), isNull);
      // A much shorter one ends sooner.
      await toEnd(app);
      app.serve(
        texts: [
          editionLike(12, {'key': '2026-12-22', 'date': '2026-12-22'}),
          ...seedTexts.skip(6),
        ],
      );
      await app.sync();
      await app.settle();
      expect(app.library.latest!.stories, hasLength(1));
      expect(scroll.pixels, lessThanOrEqualTo(scroll.maxScrollExtent));
      expect(find.text(S.btnShare), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('a second tap on the tab leads to the top, and the place is kept', (tester) async {
    final app = await TestApp.open(tester, without: 6);
    await app.show(null);
    await tester.drag(page, const Offset(0, -400));
    await app.settle();
    double place() => tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;
    final before = place();
    expect(before, greaterThan(300));
    await tester.restartAndRestore();
    await app.settle();
    expect(place(), before);
    await tester.tap(find.text(S.tabToday));
    await app.settle();
    expect(place(), 0);
  });
}
