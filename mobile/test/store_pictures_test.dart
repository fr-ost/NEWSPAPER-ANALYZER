// The app's pictures for Google Play, 1080 x 1920, made on request only:
//
//     STORE=1 SHOTS_DIR=/tmp/store flutter test test/store_pictures_test.dart
//
// design/store-pictures.js then puts a line of text over each.
//
// The first shows 11 December 2026, a full day whose lines are well filled,
// the others 16 December. None of their stories is about a death or a
// disaster, which Google asks for. They come from the tests' own editions.
import 'dart:io';

import 'package:bcs_daily_news/core/bn.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/ui/pages/quiz_page.dart';
import 'package:bcs_daily_news/ui/pages/reader_page.dart';
import 'package:bcs_daily_news/ui/pages/weekly_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app.dart';
import 'support/data.dart';
import 'support/practice.dart';

const _day = '2026-12-16', _friday = '2026-12-11';

const _screen = Size(360, 640);

final _notNow = Platform.environment['STORE'] == null;

/// The app at nine in the morning of [day], with a reader of two weeks who
/// missed a day.
Future<TestApp> _on(WidgetTester tester, String day) async {
  final later = seedEditions.indexWhere((e) => e['date'] == day), date = parseDay(day)!;
  final app = await TestApp.open(tester, now: DateTime.utc(date.year, date.month, date.day, 3), without: later, settings: {'quizKnown': true});
  await tester.runAsync(() async {
    for (final back in [1, 2, 3, 4, 5, 7, 8, 9, 10, 11, 12]) {
      await app.boot.store.putDay(isoDay(date.subtract(Duration(days: back))));
    }
    await app.library.load();
  });
  for (final e in seedEditions.skip(later + 1)) {
    final id = Quiz.daily(Edition.fromJson(e))?.id;
    if (id != null) await app.answer(id, wrong: e['date'] == '2026-12-13' ? 1 : 0);
  }
  return app;
}

void main() {
  testWidgets('the first picture for the store', skip: _notNow, (tester) async {
    final app = await _on(tester, _friday);
    await app.show(null, size: _screen, ratio: 3);
    await app.shot('1-today');
  });

  testWidgets('the other pictures for the store', skip: _notNow, (tester) async {
    final app = await _on(tester, _day);
    Future<void> show(Widget? page, {bool dark = false}) => app.show(page, dark: dark, size: _screen, ratio: 3);
    final edition = Edition.fromJson(seedEditions.singleWhere((e) => e['date'] == _day)), quiz = Quiz.daily(edition)!;

    await show(ReaderPage(edition: _day, story: edition.stories[4].id));
    await app.shot('2-story');

    await app.answer(quiz.id, n: 2);
    await show(QuizPage(quiz: quiz.id));
    await app.tap(find.text(quiz.questions[2].options[quiz.questions[2].answer]));
    await app.settle();
    // Back up from the explanation, so that the whole question is seen.
    await tester.drag(find.byType(Scrollable).last, const Offset(0, 500));
    await app.settle();
    await app.shot('3-question');

    await show(QuizPage(quiz: quiz.id));
    await app.shot('4-result');

    await show(null);
    await app.tap(find.text(S.tabMe));
    await app.shot('5-days');

    await app.tap(find.text(S.tabArchive));
    await tester.enterText(find.byType(TextField), 'মূল্যস্ফীতি');
    await tester.pump(const Duration(milliseconds: 300));
    FocusManager.instance.primaryFocus?.unfocus();
    await app.settle();
    await app.shot('6-search');

    await show(const WeeklyPage(edition: _friday));
    await app.shot('7-week');

    await show(ReaderPage(edition: _day, story: edition.stories[3].id), dark: true);
    await app.shot('8-night');
  });
}
