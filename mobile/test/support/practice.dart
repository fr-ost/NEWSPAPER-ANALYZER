import 'dart:convert';

import 'package:bcs_daily_news/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app.dart';

/// What the tests of the practice pages do besides looking.
extension Practice on TestApp {
  /// Answers the first [n] questions of the quiz [id], or all of them, and the
  /// first [wrong] of those wrongly.
  Future<void> answer(String id, {int? n, int wrong = 0}) async {
    await tester.runAsync(() async {
      final quiz = (await library.quiz(id))!;
      for (final (i, q) in quiz.questions.take(n ?? quiz.questions.length).indexed) {
        await library.answer(quiz, q, i < wrong ? (q.answer + 1) % q.options.length : q.answer);
      }
    });
    await settle();
  }

  /// Puts [editions] on the phone, new ones or others in place of those there.
  Future<void> put(Iterable<Map<String, Object?>> editions) async {
    await tester.runAsync(() async {
      await boot.store.putEditions([for (final e in editions) (Edition.fromJson(e), jsonEncode(e))]);
      await library.refresh();
    });
    await settle();
  }

  /// Waits for what is put together beside the app, such as a month.
  Future<void> until(Finder what) async {
    await waitFor(() => what.evaluate().isNotEmpty);
    expect(what, findsWidgets);
  }

  /// Lets the clock go on to [t], and the pages notice.
  Future<void> at(DateTime t) async {
    now = t;
    await tester.runAsync(library.refresh);
    await settle();
  }

  /// Presses [what] twice in one go, and once more while the next page is
  /// coming in.
  Future<void> tapHard(Finder what) async {
    await tester.ensureVisible(what);
    await tester.pump();
    final at = tester.getCenter(what);
    await tester.tapAt(at);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tapAt(at);
    await settle();
  }

  Future<void> back() async {
    navigator.currentState!.pop();
    await settle();
  }
}
