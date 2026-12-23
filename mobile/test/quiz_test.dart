import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/ui/pages/quiz_page.dart';
import 'package:bcs_daily_news/ui/pages/reader_page.dart';
import 'package:bcs_daily_news/ui/theme.dart';
import 'package:bcs_daily_news/ui/widgets/bubble.dart';
import 'package:bcs_daily_news/ui/widgets/paper.dart';
import 'package:bcs_daily_news/ui/widgets/result_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app.dart';
import 'support/data.dart';
import 'support/shots.dart';

const daily = 'daily:2026-12-22', weekly = 'weekly:2026-12-18', monthly = 'monthly:2026-12';

extension on TestApp {
  Quiz get today => Quiz.daily(library.latest!)!;

  Future<Quiz> quiz(String id) async => (await tester.runAsync(() => library.quiz(id)))!;

  /// Opens a quiz from a page, as a reader does.
  Future<void> open(String id, {String? question, Size size = const Size(360, 800)}) async {
    await show(
      const Scaffold(body: Center(child: Text('under'))),
      size: size,
    );
    go.quiz(id, question: question);
    await settle();
    await settle();
  }

  Future<void> give(Quiz quiz, List<int> choices) async {
    await tester.runAsync(() async {
      for (final (i, c) in choices.indexed) {
        await library.answer(quiz, quiz.questions[i], c);
      }
    });
  }

  /// The newest edition comes again with other questions.
  Future<void> rewrite(List<Map<String, Object?>> Function(List<Map<String, Object?>> asked) questions) async {
    final e = seedEditions.first, changed = {...e, 'mcqs': questions((e['mcqs']! as List).cast())};
    await tester.runAsync(() async {
      await boot.store.putEditions([(Edition.fromJson(changed), jsonEncode(changed))]);
      await library.refresh();
    });
  }

  Future<void> replaceSecond() => rewrite((q) => [q.first, q.last.asking('একটি সংশোধিত প্রশ্ন?')]);

  Future<void> back() async {
    await tester.binding.handlePopRoute();
    await settle();
  }

  /// Taps where [what] is, without waiting for anything.
  Future<void> dab(Finder what) async {
    await tester.tapAt(tester.getCenter(what));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

extension on Map<String, Object?> {
  Map<String, Object?> asking(String question) => {...this, 'question': question};
}

/// The arrow back to the question before.
final _previous = find.widgetWithIcon(OutlinedButton, Icons.chevron_left);

/// An option that is wrong.
int wrong(Mcq q) => (q.answer + 1) % q.options.length;

/// The bubbles on the page, by how they look.
List<Mark> marks(WidgetTester tester) => [for (final b in tester.widgetList<Bubble>(find.byType(Bubble))) b.mark];

/// The huge mark of a result.
Finder numeral(String mark) => find.descendant(of: find.byType(NumeralBox), matching: find.text(mark));

/// What the phone is asked to do with its motor from now on.
List<Object?> ticks(WidgetTester tester) {
  final felt = <Object?>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') felt.add(call.arguments);
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return felt;
}

/// The phone's folder for what is about to be sent, for one test; with [full]
/// nothing can be written.
void folder(WidgetTester tester, {bool Function()? full}) {
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final dir = Directory.systemTemp.createTempSync('share'), messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (_) async => full?.call() ?? false ? throw PlatformException(code: 'full') : dir.path);
  addTearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    dir.deleteSync(recursive: true);
  });
}

/// The picture that was sent last, and its pixels.
Future<(Uint8List, ui.Image, ByteData)> sent(TestApp app, String name) async {
  await app.waitFor(() => app.shares.isNotEmpty);
  return (await app.tester.runAsync(() async {
    final file = File(app.shares.last.files!.single.path), png = await file.readAsBytes();
    if (shotsDir != null) await file.copy('$shotsDir/$name.png');
    final image = (await (await ui.instantiateImageCodec(png)).getNextFrame()).image;
    return (png, image, (await image.toByteData())!);
  }))!;
}

/// What the picture is painted from, beside the screen.
final card = find.byType(ResultCard);
List<Bubble> onCard(WidgetTester tester) => [...tester.widgetList<Bubble>(find.descendant(of: card, matching: find.byType(Bubble)))];

void main() {
  testWidgets('every state in every shape', (tester) async {
    final app = await TestApp.open(tester);
    final quiz = app.today, q = quiz.questions;
    await app.everyShape(const QuizPage(quiz: daily), 'quiz_open');
    await app.give(quiz, [wrong(q[0])]);
    await app.everyShape(QuizPage(quiz: daily, question: q[0].id), 'quiz_wrong');
    await app.give(quiz, [0, q[1].answer]);
    await app.everyShape(const QuizPage(quiz: daily), 'quiz_result');
    await app.everyShape(const QuizPage(quiz: daily), 'quiz_look', then: () => app.tap(find.text(S.resReview)));
  });

  group('the first quiz', () {
    testWidgets('goes from question to question to the result', (tester) async {
      final app = await TestApp.open(tester);
      final q = app.today.questions;
      await app.open(daily);
      expect(find.text(S.quizToday), findsOneWidget);
      expect(find.text('১/২'), findsOneWidget);
      expect(feedText(q[0].question), findsOneWidget);
      expect(find.text(S.quizHint), findsOneWidget);
      expect(find.text(S.quizBlank), findsOneWidget);
      expect(find.text(S.quizNext), findsNothing);
      expect(find.byTooltip(S.btnSave), findsNothing);

      await app.tap(find.text(q[0].options[q[0].answer]));
      expect(app.library.answers(daily), {q[0].id: q[0].answer});
      expect(seen(S.quizOptionRight), findsOneWidget);
      expect(find.text(S.quizOptionWrong), findsNothing);
      expect(find.text(S.quizExplanation), findsOneWidget);
      expect(find.text(S.quizBlank), findsNothing);
      expect(find.byTooltip(S.btnSave), findsOneWidget);
      // The rows don't move when the hint has done its work.
      expect(find.text(S.quizHint), findsOneWidget);

      tester.takeAnnouncements();
      await app.tap(find.text(S.quizNext));
      expect(tester.takeAnnouncements().single.message, S.quizProgress(2, 2));
      expect(find.text('২/২'), findsOneWidget);
      expect(find.text(S.quizHint), findsOneWidget);
      expect(seen(S.quizOptionRight), findsNothing);
      expect(app.settings.quizKnown, isFalse);

      await app.tap(find.text(q[1].options[wrong(q[1])]));
      expect(app.settings.quizKnown, isTrue);
      expect(seen(S.quizOptionRight), findsOneWidget);
      expect(find.text(S.quizOptionWrong), findsOneWidget);
      expect(find.text(S.quizNext), findsNothing);
      await app.tap(find.text(S.quizResult));
      expect(numeral('০.৫'), findsOneWidget);
      expect(find.text(S.resOf(2)), findsOneWidget);
      expect(find.text(S.resCounts(1, 1, 0)), findsOneWidget);
      expect(find.text(S.resRule), findsOneWidget);
      expect(find.text(S.resSome), findsOneWidget);
      expect(find.text(S.streakFirst, findRichText: true), findsOneWidget);
      expect(find.textContaining('প্রথমবার:'), findsNothing);

      // The next one comes without the hint.
      await app.open('daily:2026-12-21');
      expect(find.text(S.quizHint), findsNothing);
      expect(find.text(S.quizOfDate('২১ ডিসেম্বরের')), findsOneWidget);
    });

    testWidgets('says who made the questions, at the foot of each', (tester) async {
      final app = await TestApp.open(tester);
      await app.open(daily);
      expect(find.text(S.quizMade), findsOneWidget);
      final before = tester.getRect(find.text(S.quizMade));
      await app.tap(find.text(app.today.questions[0].options[0]));
      expect(tester.getRect(find.text(S.quizMade)), before);
    });
  });

  group('an answer', () {
    testWidgets('is filled in with the pen, then marked, and stays', (tester) async {
      final app = await TestApp.open(tester);
      final q = app.today.questions[0], felt = ticks(tester);
      await app.open(daily);
      tester.takeAnnouncements();
      await tester.tap(find.text(q.options[wrong(q)]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(marks(tester).where((m) => m == Mark.filled), hasLength(1));
      expect(marks(tester), isNot(contains(Mark.right)));
      expect(find.text(S.quizOptionWrong), findsNothing);
      expect(tester.takeAnnouncements(), isEmpty);
      await app.shot('quiz_pen');
      await app.settle();
      expect(marks(tester)[wrong(q)], Mark.filled);
      expect(marks(tester)[q.answer], Mark.right);
      expect(tester.takeAnnouncements().single.message, '${S.quizWrong}। ${S.quizAnswerIs('ঘ', q.options[3])}');
      expect(felt, ['HapticFeedbackType.lightImpact']);
      // Final.
      await app.tap(find.text(q.options[q.answer]));
      expect(app.library.answers(daily), {q.id: wrong(q)});
    });

    testWidgets('is marked at once without animations', (tester) async {
      final app = await TestApp.open(tester);
      final q = app.today.questions[0];
      await app.show(const QuizPage(quiz: daily), still: true);
      await tester.tap(find.text(q.options[q.answer]));
      await tester.pump();
      expect(marks(tester)[q.answer], Mark.filled);
      expect(seen(S.quizOptionRight), findsOneWidget);
      expect(find.text(S.quizNext), findsOneWidget);
      await app.settle();
    });

    testWidgets('left blank is neutral, and final too', (tester) async {
      final app = await TestApp.open(tester);
      final q = app.today.questions[0], felt = ticks(tester);
      await app.open(daily);
      tester.takeAnnouncements();
      await app.tap(find.text(S.quizBlank));
      expect(app.library.answers(daily), {q.id: blank});
      expect(find.text(S.quizWasBlank), findsOneWidget);
      expect(tester.widget<Text>(find.text(S.quizWasBlank)).style!.color, Palette.light.ink2);
      expect(find.text(S.quizOptionWrong), findsNothing);
      expect(marks(tester), [Mark.empty, Mark.empty, Mark.empty, Mark.right]);
      expect(tester.takeAnnouncements().single.message, startsWith(S.quizWasBlank));
      expect(felt, isEmpty);
      await app.tap(find.text(q.options[q.answer]));
      expect(app.library.answers(daily), {q.id: blank});
      await app.shot('quiz_blank');
    });

    testWidgets('brings the right row into view, also at double size', (tester) async {
      final app = await TestApp.open(tester);
      final quiz = await app.quiz('daily:2026-12-16');
      for (final (at, still) in [(1, false), (2, true)]) {
        final q = quiz.questions[at];
        await app.show(
          QuizPage(quiz: quiz.id, question: q.id),
          size: const Size(320, 640),
          textScale: 2,
          bold: true,
          still: still,
        );
        await app.settle();
        await app.tap(find.text(q.options[0]));
        final row = find.ancestor(of: find.text(q.options[q.answer]), matching: find.byType(InkWell)), page = find.byType(SingleChildScrollView);
        expect(tester.getCenter(row).dy, closeTo(tester.getCenter(page).dy, 1), reason: q.question);
        await app.shot('quiz_scrolled${still ? '_still' : ''}');
        // The next one starts at its top.
        await app.tap(find.text(S.quizNext));
        expect(tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels, 0);
      }
    });
  });

  group('a double tap', () {
    testWidgets('on what opens the quiz doesn\'t answer', (tester) async {
      final app = await TestApp.open(tester);
      final q = app.today.questions[0];
      await app.show(const Scaffold());
      app.go.quiz(daily);
      for (var i = 0; i < 100 && feedText(q.question).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.tap(find.text(q.options[0]), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text(q.options[0]));
      await tester.tap(find.text(S.quizBlank));
      expect(app.library.answers(daily), isEmpty);
      await tester.pump(const Duration(milliseconds: 60));
      await app.tap(find.text(q.options[0]));
      expect(app.library.answers(daily), hasLength(1));
    });

    testWidgets('on "next" doesn\'t answer the question that comes', (tester) async {
      final app = await TestApp.open(tester);
      final quiz = await app.quiz(weekly);
      await app.open(weekly);
      await app.tap(find.text(quiz.questions[0].options[0]));
      final next = find.text(S.quizNext), at = tester.getCenter(next);
      await app.dab(next);
      expect(find.text('২/৪'), findsOneWidget);
      await tester.tapAt(at);
      await tester.tap(find.text(quiz.questions[1].options[2]));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text(S.quizBlank));
      await tester.pump(const Duration(milliseconds: 100));
      expect(app.library.answers(weekly), hasLength(1));
      await tester.pump(const Duration(milliseconds: 200));
      await app.tap(find.text(quiz.questions[1].options[2]));
      expect(app.library.answers(weekly), hasLength(2));
    });

    testWidgets('on "leave blank" doesn\'t pass over the explanation', (tester) async {
      final app = await TestApp.open(tester);
      await app.open(daily);
      final blank = find.text(S.quizBlank), at = tester.getCenter(blank);
      await app.dab(blank);
      await tester.tapAt(at);
      await app.settle();
      expect(find.text('১/২'), findsOneWidget);
      expect(find.text(S.quizWasBlank), findsOneWidget);
    });

    testWidgets('on "result" and "review" stops there', (tester) async {
      final app = await TestApp.open(tester);
      await app.give(app.today, [0]);
      await app.open(daily);
      await app.tap(find.text(S.quizBlank));
      for (final (label, there) in [(S.quizResult, find.text(S.resReview)), (S.resReview, find.text('১/২'))]) {
        final button = find.text(label), at = tester.getCenter(button);
        await app.dab(button);
        await tester.tapAt(at);
        await app.settle();
        expect(there, findsOneWidget, reason: label);
      }
      // Leafing on is as fast as the finger.
      await app.dab(find.text(S.quizNext));
      await app.dab(_previous);
      await app.dab(find.text(S.quizNext));
      expect(find.text('২/২'), findsOneWidget);
    });
  });

  group('coming and going', () {
    testWidgets('what was answered stays, and the next visit goes on from there', (tester) async {
      final app = await TestApp.open(tester);
      final q = app.today.questions;
      await app.open(daily);
      await app.back();
      expect(find.text('under'), findsOneWidget);
      expect(find.text(S.quizLeft), findsNothing, reason: 'nothing was answered yet');
      app.go.quiz(daily);
      await app.settle();
      await app.tap(find.text(q[0].options[0]));
      await app.tap(find.byTooltip('বন্ধ করুন'));
      expect(find.text('under'), findsOneWidget);
      expect(find.text(S.quizLeft), findsOneWidget);
      app.go.quiz(daily);
      await app.settle();
      expect(feedText(q[1].question), findsOneWidget);
      expect(find.text('২/২'), findsOneWidget);
    });

    testWidgets('at a question from the sheet: an open one, a solved one, one that is gone', (tester) async {
      final app = await TestApp.open(tester);
      final quiz = await app.quiz(weekly), q = quiz.questions;
      await app.open(weekly, question: q[2].id);
      expect(find.text('৩/৪'), findsOneWidget);
      // On to the end, then round to the first that is open.
      await app.tap(find.text(q[2].options[0]));
      await app.tap(find.text(S.quizNext));
      expect(find.text('৪/৪'), findsOneWidget);
      await app.tap(find.text(q[3].options[0]));
      await app.tap(find.text(S.quizNext));
      expect(find.text('১/৪'), findsOneWidget);
      await app.open(weekly, question: q[3].id);
      expect(find.text(S.quizExplanation), findsOneWidget);
      expect(_previous, findsNothing);
      await app.tap(find.text(S.quizNext));
      expect(find.text('১/৪'), findsOneWidget);
      await app.open(weekly, question: 'gone');
      expect(find.text('১/৪'), findsOneWidget);
    });

    testWidgets('a finished one opens at its result, or at a question of it', (tester) async {
      final app = await TestApp.open(tester);
      final quiz = app.today;
      await app.give(quiz, [0, 3]);
      await app.open(daily);
      expect(find.text(S.resReview), findsOneWidget);
      await app.back();
      expect(find.text('under'), findsOneWidget);
      expect(find.text(S.quizLeft), findsNothing);
      await app.open(daily, question: quiz.questions[1].id);
      expect(find.text('২/২'), findsOneWidget);
      expect(_previous, findsOneWidget);
      await app.back();
      expect(find.text('under'), findsOneWidget);
    });

    testWidgets('the phone may end the app meanwhile', (tester) async {
      final app = await TestApp.open(tester, settings: {'quizKnown': true});
      final quiz = await app.quiz('daily:2026-12-16'), q = quiz.questions;
      await app.open(quiz.id, question: q[2].id, size: const Size(320, 568));
      await tester.restartAndRestore();
      await app.settle();
      expect(find.text('৩/৩'), findsOneWidget);
      await app.tap(find.text(q[2].options[0]));
      final page = find.byType(Scrollable).first;
      await tester.drag(page, const Offset(0, -300));
      await app.settle();
      final place = tester.state<ScrollableState>(page).position.pixels;
      expect(place, greaterThan(100));
      await tester.restartAndRestore();
      await app.settle();
      await app.settle();
      expect(find.text('৩/৩'), findsOneWidget);
      expect(find.text(S.quizExplanation), findsOneWidget);
      expect(tester.state<ScrollableState>(page).position.pixels, place);
      await app.tap(find.text(S.quizNext));
      await app.tap(find.text(S.quizBlank));
      await app.tap(find.text(S.quizNext));
      await app.tap(find.text(S.quizBlank));
      await app.tap(find.text(S.quizResult));
      await app.tap(find.text(S.resRetake));
      await tester.restartAndRestore();
      await app.settle();
      await app.settle();
      // Another try, not a look at the answers.
      expect(find.text('১/৩'), findsOneWidget);
      expect(find.text(S.quizBlank), findsOneWidget);
    });

    testWidgets('the phone may end the app during the look back, and the edition lose the question', (tester) async {
      final app = await TestApp.open(tester);
      final q = app.today.questions;
      await app.give(app.today, [q[0].answer, wrong(q[1])]);
      await app.open(daily);
      await app.tap(find.text(S.resReview));
      expect(find.text('২/২'), findsOneWidget);
      await tester.restartAndRestore();
      await app.settle();
      await app.settle();
      expect(find.text('২/২'), findsOneWidget);
      await app.back();
      expect(find.text(S.resReview), findsOneWidget, reason: 'back to the result, as before');
      await app.tap(find.text(S.resReview));
      await app.replaceSecond();
      await tester.restartAndRestore();
      await app.settle();
      await app.settle();
      expect(find.text(S.resChanged), findsOneWidget);
    });

    testWidgets('another try begun in a page above goes on in the one below', (tester) async {
      final app = await TestApp.open(tester);
      final quiz = app.today, q = quiz.questions;
      await app.give(quiz, [q[0].answer, wrong(q[1])]);
      await app.open(daily);
      // Through the story of a question the reader comes to the quiz again.
      for (final below in [S.resReview, null]) {
        if (below != null) await app.tap(find.text(below));
        app.go.quiz(daily);
        await app.settle();
        await app.tap(find.text(S.resRetake));
        await app.tap(find.text(q[0].options[q[0].answer]));
        await app.back();
        expect(find.text('২/২'), findsOneWidget);
        expect(marks(tester), everyElement(Mark.empty));
        expect(find.byTooltip('বন্ধ করুন'), findsOneWidget);
        await app.tap(find.text(q[1].options[q[1].answer]));
        await app.tap(find.text(S.quizResult));
        expect(find.text(S.resAll), findsOneWidget);
      }
      await app.back();
      expect(find.text('under'), findsOneWidget);
    });

    testWidgets('without the edition and without a network there is a way back and another try', (tester) async {
      final app = await TestApp.open(tester, without: 1);
      app.host.down = true;
      await app.open(daily);
      expect(find.text(S.errNotOnPhone), findsOneWidget);
      expect(find.byTooltip('বন্ধ করুন'), findsOneWidget);
      app.host
        ..down = false
        ..publish(seedTexts, '2026-12-22T02:00:40Z');
      await app.tap(find.text(S.btnRetry));
      expect(find.text('১/২'), findsOneWidget);
    });

    testWidgets('an edition without questions says so', (tester) async {
      final app = await TestApp.open(tester);
      await app.open('daily:2026-12-12');
      expect(find.text(S.quizNoneHere), findsOneWidget);
      expect(find.text(S.errNotOnPhone), findsNothing);
    });

    testWidgets('a correction of the edition waits for the next visit', (tester) async {
      final app = await TestApp.open(tester);
      final q = app.today.questions;
      await app.open(daily);
      await app.tap(find.text(q[0].options[q[0].answer]));
      await app.tap(find.text(S.quizNext));
      await app.replaceSecond();
      await app.settle();
      await app.tap(find.text(q[1].options[q[1].answer]));
      expect(seen(S.quizOptionRight), findsOneWidget);
      await app.tap(find.text(S.quizResult));
      expect(find.text(S.resAll), findsOneWidget);
      expect(find.text(S.resChanged), findsNothing);
      await app.open(daily);
      expect(find.text(S.resAll), findsOneWidget);
      expect(find.text(S.resChanged), findsOneWidget);
    });

    testWidgets('a corrected answer key holds at once, also for what is answered', (tester) async {
      final app = await TestApp.open(tester);
      final q = app.today.questions;
      await app.open(daily);
      await app.tap(find.text(q[0].options[q[0].answer]));
      expect(seen(S.quizOptionRight), findsOneWidget);
      expect(seen(S.quizOptionWrong), findsNothing);
      await app.rewrite(
        (asked) => [
          {...asked.first, 'answer': wrong(q[0])},
          asked.last,
        ],
      );
      await app.settle();
      expect(seen(S.quizOptionWrong), findsOneWidget);
      expect(seen(S.quizOptionRight), findsOneWidget);
      await app.tap(find.text(S.quizNext));
      await app.tap(find.text(q[1].options[q[1].answer]));
      await app.tap(find.text(S.quizResult));
      expect(find.text(S.resCounts(1, 1, 0)), findsOneWidget);
      expect(find.text(S.resChanged), findsNothing);
      await app.show(null);
      expect(app.library.result(daily)!.wrong, 1);
      expect(app.library.scores.fold(0, (sum, s) => sum + s.wrong), 1);
    });

    testWidgets('a new edition and midnight change the name, not the quiz', (tester) async {
      final app = await TestApp.open(tester, without: 1);
      const yesterday = 'daily:2026-12-21';
      app.now = DateTime.utc(2026, 12, 21, 17, 59);
      await app.open(yesterday);
      expect(find.text(S.quizToday), findsOneWidget);
      final q = (await app.quiz(yesterday)).questions.first;
      app.now = DateTime.utc(2026, 12, 21, 18, 1);
      await app.tap(find.text(q.options[0]));
      expect(find.text(S.quizOfDate('২১ ডিসেম্বরের')), findsOneWidget);
      final e = seedEditions[1];
      final changed = {
        ...e,
        'mcqs': [(e['mcqs']! as List).last],
      };
      app.host.publish([seedTexts.first, jsonEncode(changed), ...seedTexts.skip(2)], '2026-12-22T02:00:40Z');
      await tester.runAsync(() => app.boot.sync.run());
      await app.settle();
      expect(app.library.latest!.key, '2026-12-22');
      expect(find.text('১/২'), findsOneWidget);
      expect(feedText(q.question), findsOneWidget);
    });
  });

  group('the result', () {
    testWidgets('says how it went, whatever it is', (tester) async {
      final app = await TestApp.open(tester);
      final four = await app.quiz(weekly);
      for (final (name, id, given, mark, counts, word) in <(String, String, List<int>, String, String, String)>[
        ('all', 'daily:2026-12-21', [0, 0], '২', S.resCounts(2, 0, 0), S.resAll),
        ('one', 'daily:2026-12-18', [0], '১', S.resCounts(1, 0, 0), S.resAllOne),
        ('one_wrong', 'daily:2026-12-14', [1], '০.৫', S.resCounts(0, 1, 0), S.resNone),
        ('one_blank', 'daily:2026-12-09', [blank], '০', S.resCounts(0, 0, 1), S.resNone),
        ('some', 'daily:2026-12-19', [0, 0, blank], '০.৫', S.resCounts(1, 1, 1), S.resSome),
        ('blanks', 'daily:2026-12-16', [0, blank, blank], '১', S.resCounts(1, 0, 2), S.resBlank),
        ('week', weekly, [for (final q in four.questions) wrong(q)], '২', S.resCounts(0, 4, 0), S.resNone),
      ]) {
        final quiz = await app.quiz(id);
        await app.give(quiz, given);
        await app.show(QuizPage(quiz: id));
        await app.settle();
        expect(numeral(mark), findsOneWidget, reason: name);
        expect(find.text(counts), findsOneWidget, reason: name);
        expect(find.text(word), findsOneWidget, reason: name);
        expect(find.text(S.resOf(given.length)), findsOneWidget, reason: name);
        expect(find.bySemanticsLabel(RegExp('^${S.resMark(name.endsWith('wrong') || name == 'week' ? '−$mark' : mark)}')), findsOneWidget, reason: name);
        await app.shot('result_$name');
      }
    });

    testWidgets('another try leaves the first result, and nothing is lost before its first answer', (tester) async {
      final app = await TestApp.open(tester, settings: {'quizKnown': true});
      final quiz = app.today, q = quiz.questions;
      await app.give(quiz, [wrong(q[0]), q[1].answer]);
      await app.open(daily);
      final sheet = {...app.library.answers(daily)};
      await app.tap(find.text(S.resRetake));
      expect(find.text('১/২'), findsOneWidget);
      expect(find.text(S.quizBlank), findsOneWidget);
      expect(find.text(S.quizHint), findsNothing);
      // By mistake: back to the result, as it was.
      await app.back();
      expect(numeral('০.৫'), findsOneWidget);
      expect(app.library.answers(daily), sheet);
      await app.tap(find.text(S.resRetake));
      await app.tap(find.text(q[0].options[q[0].answer]));
      expect(app.library.answers(daily), {q[0].id: q[0].answer});
      // Half-way it can be left like any other.
      await app.back();
      expect(find.text('under'), findsOneWidget);
      expect(find.text(S.quizLeft), findsOneWidget);
      app.go.quiz(daily);
      await app.settle();
      expect(find.text('২/২'), findsOneWidget);
      await app.tap(find.text(q[1].options[q[1].answer]));
      await app.tap(find.text(S.quizResult));
      expect(numeral('২'), findsOneWidget);
      expect(find.text(S.resAll), findsOneWidget);
      expect(find.text(S.resFirstWas(2, 1)), findsOneWidget);
      expect(app.library.result(daily)!.wrong, 1);
      await tester.pump(const Duration(seconds: 4));
      await app.settle();
      await app.shot('result_retaken');
      // The database has the same.
      expect((await tester.runAsync(app.boot.store.answers))![daily], app.library.answers(daily));
    });

    testWidgets('another try asks what has come into the edition since', (tester) async {
      final app = await TestApp.open(tester);
      final q = app.today.questions;
      await app.give(app.today, [wrong(q[0]), wrong(q[1])]);
      await app.rewrite((q) => [...q, q.last.asking('একটি নতুন প্রশ্ন?')]);
      await app.open(daily);
      expect(find.text(S.resOf(2)), findsOneWidget);
      await app.tap(find.text(S.resRetake));
      for (final (i, label) in [S.quizNext, S.quizNext, S.quizResult].indexed) {
        final asked = app.today.questions[i];
        await app.tap(find.text(asked.options[asked.answer]));
        await app.tap(find.text(label));
      }
      expect(numeral('৩'), findsOneWidget);
      expect(find.text(S.resFirstWas(2, 0)), findsOneWidget);
      expect(find.text(S.resChanged), findsNothing);
    });

    testWidgets('a quiz of one question can be tried again', (tester) async {
      final app = await TestApp.open(tester);
      const one = 'daily:2026-12-18';
      final q = (await app.quiz(one)).questions.single;
      await app.open(one);
      await app.tap(find.text(q.options[wrong(q)]));
      await app.tap(find.text(S.quizResult));
      await app.tap(find.text(S.resRetake));
      expect(marks(tester), everyElement(Mark.empty));
      await app.tap(find.text(q.options[q.answer]));
      await app.tap(find.text(S.quizResult));
      expect(find.text(S.resAllOne), findsOneWidget);
      expect(find.text(S.resFirstWas(1, 0)), findsOneWidget);
    });
  });

  testWidgets('long questions and answers in every shape', (tester) async {
    final app = await TestApp.open(tester);
    for (final (name, day, at) in [('question', '16', 1), ('answers', '13', 1)]) {
      final quiz = await app.quiz('daily:2026-12-$day'), q = quiz.questions[at];
      await tester.runAsync(() => app.library.answer(quiz, q, wrong(q)));
      await app.everyShape(
        QuizPage(quiz: quiz.id, question: q.id),
        'long_$name',
        then: app.settle,
      );
    }
  });

  group('looking back', () {
    testWidgets('begins with what went wrong and leads through all', (tester) async {
      final app = await TestApp.open(tester);
      final quiz = await app.quiz(weekly), q = quiz.questions;
      await app.give(quiz, [q[0].answer, blank, wrong(q[2]), q[3].answer]);
      await app.open(weekly);
      await app.tap(find.text(S.resReview));
      expect(find.text('৩/৪'), findsOneWidget);
      expect(find.text(S.quizOptionWrong), findsOneWidget);
      expect(find.text(S.quizBlank), findsNothing);
      await app.tap(_previous);
      expect(find.text('২/৪'), findsOneWidget);
      expect(find.text(S.quizWasBlank), findsOneWidget);
      await app.tap(_previous);
      expect(find.text('১/৪'), findsOneWidget);
      await app.tap(_previous);
      expect(find.text('১/৪'), findsOneWidget, reason: 'there is none before it');
      for (final n in ['২/৪', '৩/৪', '৪/৪']) {
        await app.tap(find.text(S.quizNext));
        expect(find.text(n), findsOneWidget);
      }
      await app.tap(find.text(S.quizResult));
      expect(find.text(S.resReview), findsOneWidget);
      // From a row of the sheet, and back to it.
      await app.tap(find.bySemanticsLabel(RegExp('^প্রশ্ন ৪:')));
      expect(find.text('৪/৪'), findsOneWidget);
      await app.back();
      expect(find.text(S.resReview), findsOneWidget);
      await app.back();
      expect(find.text('under'), findsOneWidget);
    });

    testWidgets('opens the story, and comes back to the question', (tester) async {
      final app = await TestApp.open(tester);
      final quiz = app.today, q = quiz.questions[1];
      await app.open(daily);
      await app.tap(find.text(S.quizBlank));
      expect(find.text(S.quizOpenStory), findsNothing, reason: 'the quiz goes on first');
      await app.tap(find.text(S.quizNext));
      await app.tap(find.text(S.quizBlank));
      await app.tap(find.text(S.quizResult));
      await app.tap(find.bySemanticsLabel(RegExp('^প্রশ্ন ২:')));
      await app.tap(find.text(S.quizOpenStory));
      final page = tester.widget<ReaderPage>(find.byType(ReaderPage));
      expect((page.edition, page.story), ('2026-12-22', q.storyId));
      await app.back();
      expect(find.text('২/২'), findsOneWidget);
      // A saved question keeps its edition.
      await app.tap(find.byTooltip(S.btnSave));
      expect(app.library.saved.single.id, q.id);
      expect(app.library.saved.single.edition, '2026-12-22');
    });

    testWidgets('one that a correction took out: the page says what the result was', (tester) async {
      final app = await TestApp.open(tester);
      final quiz = app.today, q = quiz.questions;
      await app.give(quiz, [q[0].answer, wrong(q[1])]);
      await app.rewrite((asked) => [asked.first]);
      await app.open(daily);
      expect(find.text(S.resCounts(1, 0, 0)), findsOneWidget);
      expect(find.text(S.resFewer(1, 2, 1)), findsOneWidget);
      expect(find.text(S.resFirstWas(2, 1)), findsNothing, reason: 'there was no second time');
    });

    testWidgets('a question that came later has no mark and counts nowhere', (tester) async {
      final app = await TestApp.open(tester);
      final quiz = app.today, q = quiz.questions;
      await app.give(quiz, [q[0].answer, wrong(q[1])]);
      await app.replaceSecond();
      await app.open(daily);
      expect(numeral('০.৫'), findsOneWidget, reason: 'the result stays what it was');
      expect(find.text(S.resCounts(1, 1, 0)), findsOneWidget);
      expect(find.text(S.resChanged), findsOneWidget);
      expect(find.textContaining('প্রথমবার:'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('^প্রশ্ন ২: ${S.quizOpen}')), findsOneWidget);
      await app.shot('result_changed');
      await app.tap(find.bySemanticsLabel(RegExp('^প্রশ্ন ২:')));
      expect(feedText('একটি সংশোধিত প্রশ্ন?'), findsOneWidget);
      expect(marks(tester), [Mark.empty, Mark.empty, Mark.empty, Mark.right]);
      expect(find.text(S.quizWasBlank), findsNothing);
      expect(find.text(S.quizOptionWrong), findsNothing);
      await app.tap(find.text(q[1].options[0]));
      expect(app.library.answers(daily), hasLength(2), reason: 'it can\'t be answered');
      await app.shot('look_changed');
    });
  });

  testWidgets('the week\'s questions say which day they are from', (tester) async {
    final app = await TestApp.open(tester);
    final quiz = await app.quiz(weekly), q = quiz.questions.first;
    final story = await tester.runAsync(() => app.library.findStory(q.storyId!));
    await app.open(weekly);
    expect(find.text(S.weeklyQuiz), findsOneWidget);
    expect(find.textContaining('খবর থেকে'), findsOneWidget);
    await app.shot('week_open');
    await app.give(quiz, [for (final q in quiz.questions) q.answer]);
    await app.open(weekly);
    folder(tester);
    await app.tap(find.byTooltip(S.resShare));
    await sent(app, 'shared_week');
    await app.open(weekly, question: q.id);
    await app.tap(find.text(S.quizOpenStory));
    final page = tester.widget<ReaderPage>(find.byType(ReaderPage));
    expect((page.edition, page.story), (story!.$1.key, story.$2.id));
  });

  group('a month of a hundred questions', () {
    Future<(TestApp, Quiz)> month(WidgetTester tester) async {
      final app = await TestApp.open(tester, now: DateTime.utc(2027, 1, 1, 3));
      final e = seedEditions.first, asked = ((e['mcqs']! as List).last as Map).cast<String, Object?>();
      await tester.runAsync(() async {
        await app.boot.store.putEditions([
          for (var d = 1; d <= 25; d++)
            () {
              final key = '2026-12-${'$d'.padLeft(2, '0')}';
              final changed = {
                ...e, 'key': key, 'date': key, 'weekly': null, //
                'mcqs': [
                  for (var i = 1; i <= 4; i++) {...asked, 'question': '$key: প্রশ্ন $i?', 'answer': i % 4},
                ],
              };
              return (Edition.fromJson(changed), jsonEncode(changed));
            }(),
        ]);
        await app.library.refresh();
      });
      return (app, await app.quiz(monthly));
    }

    testWidgets('from the first answer to the result', (tester) async {
      final (app, quiz) = await month(tester);
      expect(quiz.questions, hasLength(100));
      await app.open(monthly);
      expect(find.text('১/১০০'), findsOneWidget);
      expect(find.text(S.quizAskedOn('২৫ ডিসেম্বরের')), findsOneWidget);
      await app.shot('month_open');
      // The first answer waits for its sheet to be stored: a second one in
      // the meantime doesn't count.
      final first = quiz.questions.first;
      await tester.tap(find.text(first.options[2]));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.tap(find.text(first.options[3]));
      await app.settle();
      expect(app.library.answers(monthly), {first.id: 2});
      await tester.runAsync(() async {
        for (final (i, q) in quiz.questions.indexed.skip(1).take(98)) {
          await app.library.answer(quiz, q, i % 9 == 4 ? blank : (i % 4 == 1 ? wrong(q) : q.answer));
        }
      });
      await app.tap(find.text(S.quizNext));
      expect(find.text('১০০/১০০'), findsOneWidget);
      await app.tap(find.text(S.quizBlank));
      await app.tap(find.text(S.quizResult));
      final score = Score.of(quiz.questions, app.library.answers(monthly));
      expect(find.text(S.resCounts(score.right, score.wrong, score.left)), findsOneWidget);
      await app.shot('month_result');
      // Only what is on the screen is built.
      expect(find.byType(Bubble).evaluate().length, lessThan(140));
      // Far down the sheet, to a question, and back to the same place.
      final list = find.byType(Scrollable).first;
      await tester.fling(list, const Offset(0, -2500), 4000);
      await app.settle();
      await app.settle();
      final place = tester.state<ScrollableState>(list).position.pixels;
      expect(place, greaterThan(1000));
      await app.shot('month_sheet');
      await tester.tapAt(const Offset(180, 400));
      await app.settle();
      expect(_previous, findsOneWidget);
      expect(find.textContaining('খবর থেকে'), findsOneWidget);
      await app.shot('month_look');
      await app.back();
      expect(tester.state<ScrollableState>(list).position.pixels, place);
      // A hundred bubbles find room on the picture.
      folder(tester);
      await tester.tap(find.byTooltip(S.resShare));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(onCard(tester).where((b) => b.mark == Mark.filled), hasLength(score.right));
      final band = tester.getRect(find.descendant(of: card, matching: find.byType(Wrap)).last), page = tester.getRect(card);
      expect(band.bottom, lessThan(page.bottom - 40));
      await sent(app, 'shared_month');
    });

    testWidgets('its result in every shape', (tester) async {
      final (app, quiz) = await month(tester);
      await app.give(quiz, [for (final (i, q) in quiz.questions.indexed) i % 5 == 0 ? q.answer : (i % 3 == 0 ? blank : wrong(q))]);
      await app.everyShape(const QuizPage(quiz: monthly), 'month', then: app.settle);
    });
  });

  group('sharing the result', () {
    testWidgets('sends one picture, the same for every reader, that gives no answer away', (tester) async {
      final app = await TestApp.open(tester);
      final quiz = app.today;
      folder(tester);
      await app.give(quiz, [wrong(quiz.questions[0]), quiz.questions[1].answer]);
      final pictures = <Uint8List>[];
      for (final (dark, size, scale) in [(false, const Size(360, 800), 1.0), (true, const Size(320, 640), 2.0)]) {
        await app.show(
          const QuizPage(quiz: daily),
          dark: dark,
          size: size,
          textScale: scale,
          bold: dark,
        );
        final share = find.byTooltip(S.resShare);
        await tester.tap(share);
        await tester.pump(const Duration(milliseconds: 30));
        await tester.tap(share);
        await tester.pump();
        expect(tester.getRect(card).right, lessThan(0), reason: 'the reader sees nothing of it');
        final words = [for (final t in tester.widgetList<Text>(find.descendant(of: card, matching: find.byType(Text)))) t.data];
        expect(words, [S.appName, S.appLine, '২২ ডিসেম্বর ২০২৬', 'দৈনিক অনুশীলনী', '১', '২টির মধ্যে\n১টি সঠিক', S.shareCardFooter]);
        expect([for (final b in onCard(tester)) (b.label, b.mark)], [('১', Mark.empty), ('২', Mark.filled)]);
        await app.waitFor(() => app.shares.length == pictures.length + 1);
        expect(card, findsNothing);
        expect(find.text(S.errShare), findsNothing);
        final (png, image, pixels) = await sent(app, 'shared');
        pictures.add(png);
        expect((image.width, image.height), (1080, 1350));
        int at(int x, int y) => pixels.getUint32((y * 1080 + x) * 4);
        int rgba(Color c) => (c.toARGB32() << 8 | 0xFF) & 0xFFFFFFFF;
        expect(at(2, 2), rgba(Palette.light.paper));
        expect(at(1078, 1348), rgba(Palette.light.paper));
        final all = {for (var i = 0; i < pixels.lengthInBytes; i += 4) pixels.getUint32(i)};
        for (final c in [Palette.light.ink, Palette.light.green, Palette.light.print, Palette.light.sheet]) {
          expect(all, contains(rgba(c)));
        }
        for (final c in [Palette.light.red, Palette.light.badTint, Palette.dark.paper]) {
          expect(all, isNot(contains(rgba(c))));
        }
      }
      expect(app.shares, hasLength(2), reason: 'a double tap sends it once');
      expect(pictures.last, pictures.first);
      final share = app.shares.last;
      expect(share.text, startsWith('${S.quizOfDate('২২ ডিসেম্বরের')}: ${S.resScore(2, 1)}\nhttps://'));
      expect(share.files!.single.mimeType, 'image/png');
      expect(share.files!.single.path, endsWith('/Prattohik-daily-2026-12-22.png'));
    });

    testWidgets('has room for any number of questions', (tester) async {
      for (final n in [1, 3, 5, 10, 11, 21, 31, 40, 41, 60, 120]) {
        final right = [for (var i = 0; i < n; i++) n == 120 || i % 7 != 3];
        final score = Score(right: right.where((r) => r).length, wrong: right.where((r) => !r).length, left: 0, total: n);
        await shoot(
          tester,
          'card_$n',
          ResultCard(
            quiz: const Quiz(kind: QuizKind.monthly, key: '2026-12', title: '', questions: []),
            score: score,
            right: right,
          ),
          size: ResultCard.size,
        );
        expect(tester.takeException(), isNull, reason: '$n');
        expect(tester.getRect(find.byType(Wrap).last).bottom, lessThan(ResultCard.size.height - 40), reason: '$n');
        expect(tester.getRect(find.byType(NumeralBox)).top, greaterThan(tester.getRect(find.text('ডিসেম্বর ২০২৬')).bottom + 5), reason: '$n');
        // None hangs alone in a row of its own.
        final tops = [for (var i = 0; i < n; i++) tester.getTopLeft(find.byType(Bubble).at(i)).dy];
        expect(tops.where((y) => y == tops.last).length * 2, greaterThan(tops.where((y) => y == tops.first).length), reason: '$n');
      }
    });

    testWidgets('says so when it fails, and can be tried again', (tester) async {
      final app = await TestApp.open(tester);
      var full = true;
      folder(tester, full: () => full);
      await app.give(app.today, [0, 0]);
      await app.open(daily);
      await app.tap(find.byTooltip(S.resShare));
      await app.waitFor(() => find.text(S.errShare).evaluate().isNotEmpty);
      expect(tester.takeException(), isA<PlatformException>());
      expect(find.text(S.errShare), findsOneWidget);
      expect(app.shares, isEmpty);
      full = false;
      await app.tap(find.byTooltip(S.resShare));
      await app.waitFor(() => app.shares.isNotEmpty);
      expect(app.shares, hasLength(1));
    });

    testWidgets('of a quiz that has changed since shows the result as it was', (tester) async {
      final app = await TestApp.open(tester);
      final quiz = app.today;
      folder(tester);
      await app.give(quiz, [for (final q in quiz.questions) q.answer]);
      await app.replaceSecond();
      await app.open(daily);
      expect(find.text(S.resAll), findsOneWidget);
      await tester.tap(find.byTooltip(S.resShare));
      await tester.pump();
      expect(find.descendant(of: card, matching: find.text('২টির মধ্যে\n২টি সঠিক')), findsOneWidget);
      expect([for (final b in onCard(tester)) b.mark], [Mark.filled, Mark.filled]);
      await sent(app, 'shared_changed');
    });
  });
}
