import 'dart:convert';

import 'package:bcs_daily_news/core/links.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/store.dart';
import 'package:bcs_daily_news/ui/pages/reader_page.dart';
import 'package:bcs_daily_news/ui/pages/saved_page.dart';
import 'package:bcs_daily_news/ui/pages/saved_story_page.dart';
import 'package:bcs_daily_news/ui/widgets/bubble.dart';
import 'package:bcs_daily_news/ui/widgets/paper.dart';
import 'package:bcs_daily_news/ui/widgets/question.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app.dart';
import 'support/data.dart';

/// The bundled edition of a day in December 2026.
Edition _edition(int day) => Edition.fromJson(seedEditions.firstWhere((e) => e['key'] == '2026-12-${'$day'.padLeft(2, '0')}'));

extension on TestApp {
  Future<void> keepStory(Story s, {String edition = '2026-12-22'}) => _keep(Saved.story, s.id, edition, s.raw);
  Future<void> keepQuestion(Mcq q, {String edition = '2026-12-22'}) => _keep(Saved.question, q.id, edition, q.raw);

  /// A minute after the last one.
  Future<void> _keep(String kind, String id, String edition, Json body) async {
    now = now.add(const Duration(minutes: 1));
    await tester.runAsync(() => library.toggleSaved(kind: kind, id: id, edition: edition, body: body));
  }

  /// The first story and question of each of the [days], the last one last.
  Future<void> keepFirst(List<int> days) async {
    for (final d in days) {
      final e = _edition(d);
      await keepStory(e.stories.first, edition: e.key);
      if (e.mcqs.isNotEmpty) await keepQuestion(e.mcqs.first, edition: e.key);
    }
  }
}

void main() {
  /// The headlines on the page, from the top.
  List<String> shown(WidgetTester tester, List<String> of) {
    final here = [
      for (final h in of)
        if (feedText(h).evaluate().isNotEmpty) h,
    ];
    return here..sort((a, b) => tester.getTopLeft(feedText(a)).dy.compareTo(tester.getTopLeft(feedText(b)).dy));
  }

  testWidgets('what was kept last stands first, with its day and subject', (tester) async {
    final app = await TestApp.open(tester);
    await app.keepFirst([12, 21, 16]);
    await app.show(const SavedPage());
    final headlines = [
      for (final d in const [16, 21, 12]) _edition(d).stories.first.headline,
    ];
    expect(shown(tester, headlines), headlines);
    expect(find.text('১৬ ডিসেম্বর · অর্থনীতি'), findsOneWidget);
    // Its story is only for the written test.
    expect(find.text('১২ ডিসেম্বর · অর্থনীতি · শুধু ${S.focusWritten}'), findsOneWidget);
    expect(find.text(S.counts(3, 0)), findsOneWidget);
    // The 12th had no question.
    expect(find.text(S.quizMeta(2)), findsOneWidget);
  });

  testWidgets('another year is named', (tester) async {
    final app = await TestApp.open(tester);
    await app.keepFirst([22]);
    app.now = DateTime.utc(2027, 1, 3, 3);
    await app.show(const SavedPage());
    expect(find.textContaining('২২ ডিসেম্বর ২০২৬ · '), findsOneWidget);
  });

  testWidgets('a story opens where it stood, once', (tester) async {
    final app = await TestApp.open(tester);
    await app.keepFirst([21]);
    await app.show(const SavedPage());
    final story = _edition(21).stories.first, row = feedText(story.headline);
    // Pressed twice before the phone has read the edition.
    final press = tester.widget<InkWell>(find.ancestor(of: row, matching: find.byType(InkWell))).onTap!;
    press();
    press();
    await app.settle();
    final reader = tester.widget<ReaderPage>(find.byType(ReaderPage));
    expect((reader.edition, reader.story), ('2026-12-21', story.id));
    app.navigator.currentState!.pop();
    await app.settle();
    expect(find.byType(ReaderPage), findsNothing);
    expect(row, findsOneWidget);
    // And again after that.
    await app.tap(row);
    expect(find.byType(ReaderPage), findsOneWidget);
  });

  testWidgets('a story that has left its edition opens from the copy', (tester) async {
    final app = await TestApp.open(tester);
    await app.keepFirst([22]);
    final story = _edition(22).stories.first;
    await app.show(const SavedPage());
    // The edition is corrected, and the story taken out.
    final j = seedEditions.first;
    final corrected = jsonEncode({...j, 'stories': (j['stories']! as List).skip(1).toList()});
    await tester.runAsync(() async {
      await app.boot.store.putEdition(Edition.fromJson(jsonDecode(corrected)), corrected);
      await app.library.refresh();
    });
    await app.settle();
    await app.tap(feedText(story.headline));
    expect(find.byType(ReaderPage), findsNothing);
    expect(find.byType(SavedStoryPage), findsOneWidget);
    expect(feedText(story.headline), findsOneWidget);
    expect(find.text(S.noteOld('২২ ডিসেম্বরের')), findsOneWidget);
    expect(feedText(story.whatHappened), findsOneWidget);
    await tester.scrollUntilVisible(find.text(publisherOf(story.sources.first.uri, story.sources.first.name)), 300);
    await app.tap(find.text(publisherOf(story.sources.first.uri, story.sources.first.name)));
    expect(app.links, [story.sources.first.uri]);

    // It comes back after the phone has ended the app.
    await tester.restartAndRestore();
    await app.settle();
    expect(find.byType(SavedStoryPage), findsOneWidget);

    // Let go here, it can be taken back here, and is gone from the list.
    await app.tap(find.byTooltip(S.btnUnsave));
    expect(find.text(S.toastUnsaved), findsOneWidget);
    await app.tap(find.byTooltip(S.btnSave));
    expect(app.library.saved.where((s) => s.kind == Saved.story), hasLength(1));
    await app.tap(find.byTooltip(S.btnUnsave));
    app.navigator.currentState!.pop();
    await app.settle();
    expect(feedText(story.headline), findsNothing);
  });

  testWidgets('and so does one whose edition isn\'t on the phone, without the internet', (tester) async {
    final app = await TestApp.open(tester, without: 14);
    app.host.down = true;
    final story = _edition(20).stories.last;
    await app.keepStory(story, edition: '2026-12-20');
    await app.show(const SavedPage());
    await app.tap(feedText(story.headline));
    expect(find.byType(SavedStoryPage), findsOneWidget);
    expect(find.text(S.errNotOnPhone), findsNothing);
  });

  testWidgets('a question keeps its answer back until it is asked for', (tester) async {
    final app = await TestApp.open(tester);
    await app.keepFirst([21, 22]);
    await app.show(const SavedPage(), size: const Size(360, 1060));
    await app.tap(find.text(S.quizMeta(2)));
    final first = _edition(22).mcqs.first, second = _edition(21).mcqs.first;
    expect(feedText(first.question), findsOneWidget);
    expect(seen(S.quizOptionRight), findsNothing);
    expect(find.text(S.quizExplanation), findsNothing);
    expect(tester.widgetList<Bubble>(find.descendant(of: find.byType(QuestionView), matching: find.byType(Bubble))).map((b) => b.mark).toSet(), {Mark.empty});

    await app.tap(find.text(S.meShowAnswer).first);
    await app.shot('saved_answer');
    expect(seen(S.quizOptionRight), findsOneWidget);
    expect(feedText(first.explanation!), findsOneWidget);
    expect(find.text(S.meShowAnswer), findsOneWidget);
    // It stays: after a look at the stories, and after the phone ended the app.
    await app.tap(find.text(S.counts(2, 0)));
    expect(feedText(first.question), findsNothing);
    await app.tap(find.text(S.quizMeta(2)));
    expect(seen(S.quizOptionRight), findsOneWidget);
    await tester.restartAndRestore();
    await app.settle();
    expect(feedText(first.question), findsOneWidget);
    expect(seen(S.quizOptionRight), findsOneWidget);
    await app.tap(find.text(S.meShowAnswer));
    expect(seen(S.quizOptionRight), findsNWidgets(2));
    expect(feedText(second.explanation!), findsOneWidget);
  });

  testWidgets('an option that is pressed is answered, and counts nowhere', (tester) async {
    final app = await TestApp.open(tester);
    await app.keepFirst([22]);
    await app.show(const SavedPage());
    await app.tap(find.text(S.quizMeta(1)));
    final q = _edition(22).mcqs.first, wrong = (q.answer + 1) % 4;
    Mark mark(int option) => tester.widgetList<Bubble>(find.descendant(of: find.byType(QuestionView), matching: find.byType(Bubble))).elementAt(option).mark;
    final semantics = tester.ensureSemantics();
    expect(tester.getSemantics(find.text(q.options[wrong])), isSemantics(isButton: true, hasTapAction: true));
    await app.tap(find.text(q.options[wrong]));
    expect(seen(S.quizOptionRight), findsOneWidget);
    expect(seen(S.quizOptionWrong), findsOneWidget);
    expect(mark(wrong), Mark.filled);
    expect(feedText(q.explanation!), findsOneWidget);
    expect(find.text(S.meShowAnswer), findsNothing);
    // It is answered once, and still is after the phone ended the app.
    await tester.tap(find.text(q.options[q.answer]));
    await app.settle();
    expect(mark(wrong), Mark.filled);
    await tester.restartAndRestore();
    await app.settle();
    expect((mark(wrong), mark(q.answer) == Mark.filled), (Mark.filled, false));
    expect(app.library.results, isEmpty);
    expect(app.library.answers('daily:2026-12-22'), isEmpty);
    semantics.dispose();
  });

  testWidgets('one that is let go can be taken back to its place', (tester) async {
    final app = await TestApp.open(tester);
    await app.keepFirst([19, 21, 22]);
    await app.show(const SavedPage());
    final headlines = [
          for (final d in const [22, 21, 19]) _edition(d).stories.first.headline,
        ],
        before = [for (final s in app.library.saved) (s.id, s.at.millisecondsSinceEpoch)];
    app.now = app.now.add(const Duration(hours: 2));
    await app.tap(find.byTooltip(S.btnUnsave).at(1));
    expect(shown(tester, headlines), [headlines[0], headlines[2]]);
    expect(find.text(S.counts(2, 0)), findsOneWidget);
    await app.tap(find.text(S.btnUndo));
    expect(shown(tester, headlines), headlines);
    expect([for (final s in app.library.saved) (s.id, s.at.millisecondsSinceEpoch)], before);
    // On the phone too.
    await tester.runAsync(app.library.load);
    expect([for (final s in app.library.saved) (s.id, s.at.millisecondsSinceEpoch)], before);
  });

  testWidgets('the last one of its kind leaves the place to a word', (tester) async {
    final app = await TestApp.open(tester);
    await app.keepFirst([22]);
    await app.show(const SavedPage());
    await app.tap(find.byTooltip(S.btnUnsave));
    // Not to the questions, where the reader wasn't.
    expect(find.text(S.meSavedEmpty), findsOneWidget);
    expect(find.text(S.meSavedStories), findsOneWidget);
    expect(feedText(_edition(22).mcqs.first.question), findsNothing);
    await app.tap(find.text(S.quizMeta(1)));
    await app.tap(find.byTooltip(S.btnUnsave));
    expect(find.text(S.meSavedEmpty), findsOneWidget);
    expect(find.text(S.meSavedQuestions), findsNothing);
    await app.tap(find.text(S.btnUndo));
    expect(feedText(_edition(22).mcqs.first.question), findsOneWidget);
  });

  testWidgets('with questions alone it opens at them', (tester) async {
    final app = await TestApp.open(tester);
    await app.keepQuestion(_edition(22).mcqs.first);
    await app.show(const SavedPage());
    expect(find.byType(QuestionView), findsOneWidget);
  });

  testWidgets('each kind keeps its place in the list', (tester) async {
    final app = await TestApp.open(tester);
    await app.keepFirst([for (var d = 9; d <= 22; d++) d]);
    await app.show(const SavedPage());
    ScrollPosition list() => tester.state<ScrollableState>(find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first).position;
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await app.settle();
    final place = list().pixels;
    expect(place, greaterThan(300));
    await app.tap(find.text(S.quizMeta(13)));
    expect(list().pixels, 0);
    await app.tap(find.text(S.counts(14, 0)));
    expect(list().pixels, place);
    await tester.restartAndRestore();
    await app.settle();
    expect(list().pixels, place);
  });

  testWidgets('fits every shape', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(const SavedPage());
    expect(find.text(S.meSavedEmpty), findsOneWidget);
    await app.shot('saved_empty');
    await app.keepFirst([12, 16, 19, 21, 22]);
    await app.everyShape(const SavedPage(), 'saved');
    await app.everyShape(const SavedPage(), 'saved_questions', then: () => app.tap(find.text(S.quizMeta(4))));
    await app.everyShape(
      const SavedPage(),
      'saved_solved',
      then: () async {
        await app.tap(find.text(S.quizMeta(4)));
        await tester.scrollUntilVisible(
          find.text(S.meShowAnswer).first,
          200,
          scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
        );
        await app.tap(find.text(S.meShowAnswer).first);
      },
    );
  });

  testWidgets('a copy shows every part of a story, in every shape', (tester) async {
    final app = await TestApp.open(tester);
    final story = Story.parse({
      ..._edition(22).stories.first.raw,
      'id': 'full',
      'excerpt_only': true,
      'whats_new': 'আগের খবরের পর জরিপের পূর্ণ প্রতিবেদন প্রকাশিত হয়েছে।',
      'background': 'দরিদ্র নারীদের খাদ্যসহায়তার এই কর্মসূচি আগে ভিজিডি নামে পরিচিত ছিল।',
      'claims': [
        {'by': 'জরিপকারী দল', 'text': 'তালিকা তৈরির নিয়ম বদলালে বাদ পড়া পরিবার অর্ধেকে নামবে।'},
        {'by': '', 'text': 'নতুন তালিকা আগামী বছর চালু হবে।'},
      ],
    })!;
    await app.keepStory(story, edition: '2026-11-22');
    await app.everyShape(const SavedStoryPage('full'), 'saved_story');
    app.settings.writtenOpen = true;
    for (final dark in const [false, true]) {
      await app.show(const SavedStoryPage('full'), size: const Size(360, 3200), dark: dark);
      for (final text in [
        S.noteOld('২২ নভেম্বরের'), S.storyExcerptOnly, S.secNew, S.secWhat, S.secPrelims, S.secGk, S.noteGk, S.secFacts, S.secQuestion, S.secPoints, S.secBackground, //
        S.secClaims, S.noteClaims, S.secWhy, S.secSources, S.noteDisclaimer, 'জরিপকারী দল', 'তালিকা তৈরির নিয়ম বদলালে বাদ পড়া পরিবার অর্ধেকে নামবে।', 'নতুন তালিকা আগামী বছর চালু হবে।',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      await app.shot('saved_story_whole${dark ? '_dark' : ''}');
    }
    // Gone meanwhile: a word instead, and the way back.
    await tester.runAsync(() => app.library.toggleSaved(kind: Saved.story, id: 'full', edition: '2026-11-22', body: story.raw));
    await app.show(const SavedStoryPage('full'));
    expect(find.text(S.toastUnsaved), findsOneWidget);
    expect(find.byType(TopBar), findsOneWidget);
  });
}
