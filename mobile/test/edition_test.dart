import 'dart:async';

import 'package:bcs_daily_news/core/bn.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/services/outside.dart' as outside;
import 'package:bcs_daily_news/ui/pages/edition_page.dart';
import 'package:bcs_daily_news/ui/pages/quiz_page.dart';
import 'package:bcs_daily_news/ui/pages/reader_page.dart';
import 'package:bcs_daily_news/ui/pages/weekly_page.dart';
import 'package:bcs_daily_news/ui/theme.dart';
import 'package:bcs_daily_news/ui/widgets/edition_actions.dart';
import 'package:bcs_daily_news/ui/widgets/edition_body.dart';
import 'package:bcs_daily_news/ui/widgets/paper.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app.dart';
import 'support/data.dart';
import 'support/editions.dart';

/// The phone's side of the PDFs: what it was asked for, and how it answers.
class FakePdf {
  FakePdf(WidgetTester tester) {
    final phone = tester.binding.defaultBinaryMessenger;
    phone.setMockMethodCallHandler(_channel, (call) async {
      final name = (call.arguments as Map)['name'];
      asked.add('${call.method} $name');
      final answer = answers[call.method];
      return answer is Function ? await (answer as Future<Object?> Function())() : answer;
    });
    addTearDown(() => phone.setMockMethodCallHandler(_channel, null));
  }

  static const _channel = MethodChannel('bcs/pdf');
  static const file = {'path': '/data/pdf/BCS-Daily-News-2026-12-22.pdf', 'pages': 7};

  final asked = <String>[];

  /// What the phone answers to each call, or how it finds the answer.
  final answers = <String, Object?>{'make': file, 'open': true, 'save': true};
}

/// The answer of a phone where it doesn't work.
Future<Object?> Function() refused(String code) =>
    () async => throw PlatformException(code: code);

void main() {
  const day = EditionPage(edition: '2026-12-22'), friday = EditionPage(edition: '2026-12-18');

  Future<void> toEnd(TestApp app) async {
    await app.tester.drag(find.byType(CustomScrollView), const Offset(0, -9000));
    await app.settle();
  }

  testWidgets('an edition in every shape, at its top and at its end', (tester) async {
    final app = await TestApp.open(tester);
    // Its first headline has 132 letters, and it is read much later.
    app.now = DateTime.utc(2027, 2, 1, 3);
    await app.everyShape(const EditionPage(edition: '2026-12-09'), 'edition');
    await app.everyShape(friday, 'edition_end', then: () => toEnd(app));
  });

  testWidgets('its bar has the paper\'s name and the way back', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(null);
    app.go.edition('2026-12-18');
    await app.settle();
    expect(find.byType(EditionPage), findsOneWidget);
    expect(find.descendant(of: find.byType(TopBar), matching: find.text(S.appLine)), findsOneWidget);
    expect(find.bySemanticsLabel('${S.appLine}, ১৮ ডিসেম্বর ২০২৬'), findsOneWidget);
    expect(find.text('১৮'), findsOneWidget);
    await app.tap(find.byTooltip('ফিরে যান'));
    expect(find.byType(EditionPage), findsNothing);
  });

  testWidgets('it is still there, at its place, after the phone has ended the app', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(null);
    app.go.edition('2026-12-18');
    await app.settle();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await app.settle();
    double place() => tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;
    final before = place();
    expect(before, greaterThan(300));
    await tester.restartAndRestore();
    await app.settle();
    expect(find.byType(EditionPage), findsOneWidget);
    expect(place(), before);
  });

  testWidgets('its stories, questions and week open where they were tapped', (tester) async {
    final app = await TestApp.open(tester);
    final e = (await tester.runAsync(() => app.library.edition('2026-12-18')))!;
    await app.show(null);
    app.go.edition(e.key);
    await app.settle();
    Future<void> back() async {
      app.navigator.currentState!.pop();
      await app.settle();
    }

    await app.tap(feedText(e.stories[3].headline));
    final reader = tester.widget<ReaderPage>(find.byType(ReaderPage));
    expect((reader.edition, reader.story), (e.key, e.stories[3].id));
    await back();
    await toEnd(app);
    expect(find.text('১৮ ডিসেম্বরের অনুশীলনী'), findsOneWidget);
    expect(find.text(S.quizToday), findsNothing);
    await app.tap(find.text(S.endStart));
    expect(tester.widget<QuizPage>(find.byType(QuizPage)).quiz, Quiz.daily(e)!.id);
    await back();
    await app.tap(find.text(S.todayWeekly));
    expect(tester.widget<WeeklyPage>(find.byType(WeeklyPage)).edition, e.key);
    await back();
    // A week that asks nothing promises no questions.
    await app.put(
      editionLike(18, {
        'weekly': {...seedEditions[4]['weekly']! as Map, 'mcqs': <Object>[]},
      }),
    );
    await toEnd(app);
    expect(find.text(S.todayMetaNoQuiz(10, app.library.peek(e.key)!.weekly!.minutes)), findsOneWidget);
  });

  testWidgets('a story read a month later has a warning first', (tester) async {
    final app = await TestApp.open(tester);
    final note = S.noteOld('১৮ ডিসেম্বরের');
    for (final (now, shown) in [(DateTime.utc(2027, 1, 17, 17, 59), false), (DateTime.utc(2027, 1, 17, 18), true)]) {
      app.now = now;
      await app.show(friday);
      expect(find.text(note), shown ? findsOneWidget : findsNothing);
    }
  });

  testWidgets('a short one says why, under the warning', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(const EditionPage(edition: '2026-12-20'));
    expect([for (final b in tester.widgetList<StatusBand>(find.byType(StatusBand))) b.text], [S.todaySmall]);
    app.now = DateTime.utc(2027, 2, 1, 3);
    await app.put(
      editionLike(20, {
        'partial_reasons': ['timeout: 3 stories'],
      }),
    );
    await app.show(const EditionPage(edition: '2026-12-20'));
    expect([for (final b in tester.widgetList<StatusBand>(find.byType(StatusBand))) b.text], [S.noteOld('২০ ডিসেম্বরের'), S.todayPartial]);
  });

  testWidgets('an extra edition says so over its date and leads to no copy of itself', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await TestApp.open(tester);
    await app.put(editionLike(19, {'key': '2026-12-18-m1', 'date': '2026-12-18', 'kind': 'extra'}));
    await app.show(const EditionPage(edition: '2026-12-18-m1'));
    final label = find.text(S.todayExtra);
    expect(label, findsOneWidget);
    expect(tester.getRect(label).bottom, lessThan(tester.getRect(find.text('১৮')).top + 4));
    expect(find.bySemanticsLabel(RegExp('^${S.todayExtra}, শুক্রবার, ১৮ ডিসেম্বর ২০২৬')), findsOneWidget);
    await app.shot('edition_extra');
    await toEnd(app);
    expect(label, findsNothing);
    // Another one of the day has its row.
    await app.put(editionLike(21, {'key': '2026-12-18-m2', 'date': '2026-12-18', 'kind': 'extra'}));
    await toEnd(app);
    expect(label, findsOneWidget);
    expect(find.text(S.counts(2, 2)), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('one that is not on the phone comes from the feed', (tester) async {
    final app = await TestApp.open(tester, without: 1);
    app.serve();
    app.host.down = true;
    await app.show(day);
    expect(find.text(S.errNotOnPhone), findsOneWidget);
    expect(find.text(S.appLine), findsOneWidget);
    await app.shot('edition_missing');
    app.host.down = false;
    await app.tap(find.text(S.btnRetry));
    expect(find.text(S.errNotOnPhone), findsNothing);
    expect(feedText(seedHeadline(22)), findsOneWidget);
    expect(app.host.asked, ['editions/2026-12-22.json']);
  });

  testWidgets('a correction shows while it is open', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(friday);
    final stories = [
      for (final s in seedEditions[4]['stories']! as List) {...s as Map},
    ];
    stories.first['headline'] = 'সংশোধিত শিরোনাম';
    stories.first['what_happened'] = '';
    await app.put(editionLike(18, {'stories': stories, 'mcqs': <Object>[]}));
    expect(feedText('সংশোধিত শিরোনাম'), findsOneWidget);
    // Nothing but the padding is left between the lead and the next story.
    final next = tester.getRect(feedText(stories[1]['headline'] as String));
    expect(next.top - tester.getRect(feedText('সংশোধিত শিরোনাম')).bottom, lessThan(56));
    expect(feedText(seedHeadline(18)), findsNothing);
    await toEnd(app);
    expect(find.text(S.quizNone), findsOneWidget);
  });

  testWidgets('any date and any numbers fit, on any phone', (tester) async {
    final app = await TestApp.open(tester);
    final shown = ValueNotifier<Edition>(app.library.latest!);
    final stories = seedEditions[0]['stories']! as List;
    final page = Scaffold(
      body: ValueListenableBuilder(
        valueListenable: shown,
        builder: (_, e, _) => CustomScrollView(slivers: [EditionBody(e)]),
      ),
    );
    for (final (width, scale, bold) in [
      (360.0, 1.0, false),
      (360.0, 1.0, true),
      (411.0, 1.15, false),
      (320.0, 1.0, false),
      (320.0, 1.15, true),
      (320.0, 1.3, false),
      (320.0, 2.0, true),
      (800.0, 2.0, false),
    ]) {
      final where = '$width wide, text x$scale${bold ? ', bold' : ''}';
      await app.show(page, size: Size(width, 700), textScale: scale, bold: bold);
      // Every weekday, month and length of day; from one story to thirty.
      for (var i = 0; i < 48; i++) {
        final date = DateTime.utc(2026, 1, 28).add(Duration(days: i * 11));
        final e = Edition.fromJson({
          ...seedEditions[0],
          'key': isoDay(date),
          'date': isoDay(date),
          'stories': [for (var n = 0; n <= i % 30; n++) stories[n % stories.length]],
          if (i.isEven) 'mcqs': <Object>[],
        });
        shown.value = e;
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$where, ${bnDate(date)}');
        final minutes = e.minutes(written: false);
        final beside = find.text(S.todayMinutes(minutes));
        final weekday = tester.getRect(find.text(bnWeekday(date)));
        // On the common phone they stand beside each other on every day.
        if (width >= 360 && scale == 1) expect(beside, findsOneWidget, reason: '$where, ${bnDate(date)}');
        if (scale > 1.3) expect(beside, findsNothing, reason: '$where: large text goes under it');
        if (beside.evaluate().isEmpty) {
          final below = tester.getRect(find.textContaining(S.todayMinutes(minutes)));
          expect(below.top, greaterThan(tester.getRect(find.text(banglaDate(date))).bottom), reason: where);
          expect(below.right, lessThanOrEqualTo(width - gutter + 0.1), reason: where);
        } else {
          expect(tester.getRect(beside).right, closeTo(width - gutter, 0.1), reason: where);
          for (final text in [bnWeekday(date), bnMonthYear(date), banglaDate(date)]) {
            expect(tester.getRect(find.text(text)).right, lessThan(tester.getRect(beside).left - 10), reason: '$where, ${bnDate(date)}');
          }
          expect(weekday.height, closeTo(28 * scale, 6), reason: 'not made smaller to fit');
        }
      }
    }
  });

  group('the PDF', () {
    Future<void> sheet(TestApp app) async {
      await app.show(day);
      await toEnd(app);
      await app.tester.tap(find.text(S.todayPdf));
      await app.settle();
    }

    testWidgets('its sheet is there at once, and the file is offered when it is ready', (tester) async {
      final app = await TestApp.open(tester), pdf = FakePdf(tester), making = Completer<Object?>();
      pdf.answers['make'] = () => making.future;
      await app.show(day);
      await toEnd(app);
      // A double tap is one tap.
      await tester.tap(find.text(S.todayPdf));
      await tester.tap(find.text(S.todayPdf), warnIfMissed: false);
      await app.settle();
      expect(find.text(S.pdfMaking), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      final place = tester.getRect(find.text(S.pdfOpen));
      await app.shot('edition_pdf_making');
      for (final text in [S.pdfOpen, S.pdfSave, S.btnShare]) {
        await tester.tap(find.text(text).last);
      }
      await app.settle();
      expect(pdf.asked, ['make BCS-Daily-News-2026-12-22.pdf']);
      expect(app.shares, isEmpty);
      making.complete(FakePdf.file);
      await app.settle();
      expect(find.text(S.pdfMaking), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text(S.pdfPages(7)), findsOneWidget);
      expect(tester.getRect(find.text(S.pdfOpen)), place, reason: 'nothing moves under the finger');
      await app.shot('edition_pdf_ready');
      final opening = Completer<Object?>();
      pdf.answers['open'] = () => opening.future;
      await app.press(find.text(S.pdfOpen));
      await app.press(find.text(S.pdfOpen));
      expect(pdf.asked.skip(1), ['open BCS-Daily-News-2026-12-22.pdf'], reason: 'once for a double tap');
      opening.complete(true);
      await app.settle();
      expect(find.text(S.pdfPages(7)), findsOneWidget);
    });

    testWidgets('and the page behind it can be used without the screen', (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await TestApp.open(tester);
      FakePdf(tester);
      await app.show(friday, size: const Size(360, 1700));
      expect(app.buttons(), containsAll([S.a11yUnread(1), S.endStart, S.todayWeekly, S.todayPdf, S.btnShare]));
      await app.press(find.text(S.todayPdf));
      expect(app.buttons(), containsAllInOrder([S.pdfOpen, S.pdfSave, S.btnShare]));
      expect(find.bySemanticsLabel(S.btnClose), findsNWidgets(2), reason: 'the handle, and the page behind');
      semantics.dispose();
    });

    testWidgets('on a phone without a PDF app it can still be kept', (tester) async {
      final app = await TestApp.open(tester), pdf = FakePdf(tester);
      pdf.answers['open'] = false;
      await sheet(app);
      await app.press(find.text(S.pdfOpen));
      expect(find.text(S.errPdfOpen), findsOneWidget);
      await app.shot('edition_pdf_no_app');
      // Back from the folders without a choice: nothing to say.
      pdf.answers['save'] = false;
      await app.press(find.text(S.pdfSave));
      expect(find.text(S.errPdfOpen), findsNothing);
      expect(find.text(S.pdfPages(7)), findsOneWidget);
      pdf.answers['save'] = refused('save');
      await app.press(find.text(S.pdfSave));
      expect(find.text(S.errPdfSave), findsOneWidget);
      pdf.answers['save'] = true;
      await app.press(find.text(S.pdfSave));
      expect(find.text(S.pdfSave), findsNothing, reason: 'the sheet has done its work');
      expect(find.text(S.pdfSaved), findsOneWidget);
      expect(find.byType(EditionPage), findsOneWidget);
    });

    testWidgets('is shared as a file', (tester) async {
      final app = await TestApp.open(tester);
      FakePdf(tester);
      await sheet(app);
      await app.press(find.text(S.btnShare).last);
      final file = app.shares.single.files!.single;
      expect((file.path, file.mimeType), (FakePdf.file['path'], 'application/pdf'));
      expect(find.text(S.pdfPages(7)), findsOneWidget);
      outside.sharer = (_) => throw PlatformException(code: 'Share failed');
      await app.press(find.text(S.btnShare).last);
      expect(find.text(S.errShare), findsOneWidget);
    });

    testWidgets('that fails can be tried again', (tester) async {
      final app = await TestApp.open(tester), pdf = FakePdf(tester);
      pdf.answers['make'] = refused('pdf');
      await sheet(app);
      expect(find.text(S.errPdf), findsOneWidget);
      expect(find.text(S.pdfOpen), findsNothing);
      await app.shot('edition_pdf_failed');
      final again = Completer<Object?>();
      pdf.answers['make'] = () => again.future;
      await app.press(find.text(S.btnRetry));
      expect(find.text(S.pdfMaking), findsOneWidget);
      again.complete(FakePdf.file);
      await app.settle();
      expect(find.text(S.pdfPages(7)), findsOneWidget);
    });

    testWidgets('may be left alone while it is made and while it is kept', (tester) async {
      final app = await TestApp.open(tester), pdf = FakePdf(tester);
      final making = Completer<Object?>(), saving = Completer<Object?>();
      pdf.answers['make'] = () => making.future;
      Future<void> leave() async {
        await tester.tapAt(const Offset(180, 90));
        await app.settle();
        expect(find.text(S.pdfOpen), findsNothing);
      }

      await sheet(app);
      await leave();
      making.complete(FakePdf.file);
      await app.settle();
      expect(tester.takeException(), isNull);
      expect(find.byType(SnackBar), findsNothing);
      pdf.answers['make'] = FakePdf.file;
      pdf.answers['save'] = () => saving.future;
      await app.press(find.text(S.todayPdf));
      await app.press(find.text(S.pdfSave));
      // Kept just as the sheet is going.
      await tester.tapAt(const Offset(180, 90));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text(S.pdfOpen), findsOneWidget);
      saving.complete(true);
      await app.settle();
      expect(find.text(S.pdfOpen), findsNothing);
      expect(tester.takeException(), isNull);
      expect(find.byType(EditionPage), findsOneWidget, reason: 'the page itself isn\'t left');
      expect(find.byType(EditionActions), findsOneWidget);
    });

    testWidgets('sheet in every shape', (tester) async {
      final app = await TestApp.open(tester), pdf = FakePdf(tester);
      pdf.answers['open'] = false;
      await app.everyShape(
        day,
        'edition_pdf',
        then: () async {
          await toEnd(app);
          await app.press(find.text(S.todayPdf));
          await app.press(find.text(S.pdfOpen));
        },
      );
    });
  });
}

String seedHeadline(int day) => ((seedEditions[22 - day]['stories']! as List).first as Map)['headline']! as String;
