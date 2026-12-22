// The app's pictures for Google Play, 1080 x 1920, made on request only:
//
//     STORE=1 SHOTS_DIR=/tmp/store flutter test test/store_pictures_test.dart
//
// design/store-pictures.js then puts a line of text over each.
//
// They show 16 December 2026: no story of that day is about a death or a
// disaster, which Google asks for. Look at them again when the bundled
// editions no longer reach back to that day.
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

void main() {
  testWidgets('pictures for the store', skip: Platform.environment['STORE'] == null, (tester) async {
    final later = seedEditions.indexWhere((e) => e['date'] == _day), date = parseDay(_day)!;
    final app = await TestApp.open(tester, now: DateTime.utc(2026, 12, 16, 3), without: later, settings: {'quizKnown': true});
    Future<void> show(Widget? page, {bool dark = false}) => app.show(page, dark: dark, size: const Size(360, 640), ratio: 3);
    final edition = Edition.fromJson(seedEditions[later]), quiz = Quiz.daily(edition)!;

    // A reader of two weeks, who missed a day.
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

    await show(null);
    await app.shot('1-today');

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
