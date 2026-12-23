import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/store.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/domain/streak.dart';
import 'package:bcs_daily_news/ui/pages/month_page.dart';
import 'package:bcs_daily_news/ui/pages/quiz_page.dart';
import 'package:bcs_daily_news/ui/pages/saved_page.dart';
import 'package:bcs_daily_news/ui/pages/saved_story_page.dart';
import 'package:bcs_daily_news/ui/pages/weekly_page.dart';
import 'package:bcs_daily_news/ui/widgets/choice.dart';
import 'package:bcs_daily_news/ui/widgets/streak.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app.dart';

/// A page as TalkBack goes through it.
class _Listener {
  _Listener(this.app) : _handle = app.tester.ensureSemantics() {
    app.tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, (m) async => _sent.add((m! as Map).cast()));
  }

  final TestApp app;
  final SemanticsHandle _handle;
  final _sent = <Map<Object?, Object?>>[];

  List<SemanticsNode> get _all => app.tester.semantics.simulatedAccessibilityTraversal().toList();

  static String _words(SemanticsNode n) => '${n.label} ${n.tooltip}'.replaceAll('\u00A0', ' ').trim();

  /// Presses number [i] of what is called [name], and says where it was led
  /// to; null if that isn't there or nothing led it.
  Future<String?> press(String name, [int i = 0]) async {
    _sent.clear();
    final node = _all.where((n) => _words(n) == name).elementAt(i);
    node.owner!.performAction(node.id, SemanticsAction.tap);
    await app.settle();
    final to = _sent.where((m) => m['type'] == 'focus').lastOrNull?['nodeId'];
    final found = _all.where((n) => n.id == to).firstOrNull;
    return found == null ? null : '${_words(found)}${found.flagsCollection.isTextField ? '(field)' : ''}';
  }

  void dispose() {
    _handle.dispose();
    app.tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, null);
  }
}

void main() {
  /// Presses what is called [name] as TalkBack does: through its action, not
  /// with a finger on the glass.
  Future<void> press(TestApp app, String name) async {
    final what = find.semantics.byLabel(name);
    expect(what, isSemantics(isButton: true, hasTapAction: true), reason: name);
    app.tester.semantics.tap(what);
    await app.settle();
  }

  testWidgets('TalkBack can press what is spoken as one thing', (tester) async {
    final app = await TestApp.open(tester);
    final semantics = tester.ensureSemantics();
    var chosen = 'খবর', rule = 0;
    await app.show(
      Scaffold(
        body: StatefulBuilder(
          builder: (_, set) => ListView(
            children: [
              ChoiceRow(options: const [('খবর', 'খবর'), ('প্রশ্ন', 'প্রশ্ন')], selected: chosen, onSelect: (v) => set(() => chosen = v)),
              const TextSizeChooser(),
              StreakStrip(
                streak: Streak.none,
                days: const {},
                first: DateTime.utc(2026, 12, 9),
                without: const {},
                today: DateTime.utc(2026, 12, 22),
                date: DateTime.utc(2026, 12, 22),
                onTap: () => rule++,
              ),
            ],
          ),
        ),
      ),
    );
    await press(app, 'প্রশ্ন');
    expect(chosen, 'প্রশ্ন');
    await press(app, S.setTextSizes.last);
    expect(app.settings.textSize, greaterThan(1));
    await press(app, '${S.streakTitle}, ${S.streakZero}');
    expect(rule, 1);
    semantics.dispose();
  });

  testWidgets('and the four tabs', (tester) async {
    final app = await TestApp.open(tester);
    final semantics = tester.ensureSemantics();
    await app.show(null);
    for (final tab in [S.tabPractice, S.tabArchive, S.tabMe, S.tabToday]) {
      await press(app, '$tab, ট্যাব');
      expect(find.semantics.byLabel('$tab, ট্যাব'), isSemantics(isSelected: true));
    }
    semantics.dispose();
  });

  testWidgets('a page\'s name is spoken by itself, not as part of the page', (tester) async {
    final semantics = tester.ensureSemantics(), app = await TestApp.open(tester);
    await tester.runAsync(() async {
      final Edition(:key, :stories) = app.library.latest!;
      await app.library.toggleSaved(kind: Saved.story, id: stories.first.id, edition: key, body: stories.first.raw);
    });
    for (final page in <Widget>[const SavedPage(), SavedStoryPage(app.library.latest!.stories.first.id), const MonthPage(month: '2026-12'), const WeeklyPage(edition: '2026-12-18')]) {
      await app.show(page);
      final names = tester.semantics.simulatedAccessibilityTraversal().where((n) => n.flagsCollection.namesRoute);
      expect(names, isNotEmpty, reason: '${page.runtimeType}');
      expect(names.where((n) => n.childrenCount > 0).map((n) => n.label), isEmpty, reason: '${page.runtimeType}');
    }
    semantics.dispose();
  });

  // It would lose its place, and have to look for it from the top.
  group('TalkBack is led on when what it pressed goes away:', () {
    String option(Mcq q) => S.a11yOption(optionLetters[q.answer], q.options[q.answer]);

    testWidgets('from question to question, to the result, and through the answers', (tester) async {
      final app = await TestApp.open(tester), talk = _Listener(app);
      final [first, second] = Quiz.daily(app.library.latest!)!.questions;
      await app.show(const QuizPage(quiz: 'daily:2026-12-22'));
      await talk.press(option(first));
      expect(await talk.press(S.quizNext), endsWith(second.question));
      await talk.press(option(second));
      expect(await talk.press(S.quizResult), startsWith(S.resMark('২')));
      expect(await talk.press(S.resReview), endsWith(first.question));
      expect(await talk.press(S.quizNext), endsWith(second.question));
      talk.dispose();
    });

    testWidgets('from "leave blank" and "show the answer" to the right option', (tester) async {
      final app = await TestApp.open(tester), talk = _Listener(app);
      final Edition(:key, :mcqs) = app.library.latest!;
      final q = mcqs.first;
      final right = '${S.a11yOption(optionLetters[q.answer], q.options[q.answer])}, ${S.quizOptionRight}';
      await app.show(QuizPage(quiz: 'daily:$key'));
      expect(await talk.press(S.quizBlank), right);
      await tester.runAsync(() => app.library.toggleSaved(kind: Saved.question, id: q.id, edition: key, body: q.raw));
      await app.show(const SavedPage());
      expect(await talk.press(S.meShowAnswer), right);
      talk.dispose();
    });

    testWidgets('from what is let go to the next one kept', (tester) async {
      final app = await TestApp.open(tester), talk = _Listener(app);
      final Edition(:key, :stories, :mcqs) = app.library.latest!;
      await tester.runAsync(() async {
        // The last one kept stands first.
        for (final s in stories.take(3).toList().reversed) {
          await app.library.toggleSaved(kind: Saved.story, id: s.id, edition: key, body: s.raw);
        }
        for (final q in mcqs.reversed) {
          await app.library.toggleSaved(kind: Saved.question, id: q.id, edition: key, body: q.raw);
        }
      });
      await app.show(const SavedPage());
      expect(await talk.press(S.btnUnsave), endsWith(stories[1].headline));
      // The last one has none after it, and the only one none at all.
      expect(await talk.press(S.btnUnsave, 1), endsWith(stories[1].headline));
      expect(await talk.press(S.btnUnsave), S.meSavedEmpty);
      await talk.press(S.quizMeta(mcqs.length));
      expect(await talk.press(S.btnUnsave), endsWith(mcqs[1].question));
      expect(await talk.press(S.btnUnsave), S.meSavedEmpty);
      talk.dispose();
    });

    testWidgets('from a line that is closed to the date above it', (tester) async {
      final app = await TestApp.open(tester), talk = _Listener(app);
      app.notices.isAllowed = false;
      await app.show(null);
      expect(await talk.press(S.btnClose), contains('২২ ডিসেম্বর ২০২৬'));
      talk.dispose();
    });

    testWidgets('from the cross in the search to its field', (tester) async {
      final app = await TestApp.open(tester), talk = _Listener(app);
      await app.show(null);
      await app.tap(find.text(S.tabArchive));
      await tester.enterText(find.byType(TextField), 'বাংলাদেশ');
      await app.settle();
      expect(await talk.press(S.archClear), '${S.archHint}(field)');
      talk.dispose();
    });
  });
}
