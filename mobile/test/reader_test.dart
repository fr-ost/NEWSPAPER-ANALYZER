import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:bcs_daily_news/core/links.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/services/outside.dart' as outside;
import 'package:bcs_daily_news/ui/pages/quiz_page.dart';
import 'package:bcs_daily_news/ui/pages/reader_page.dart';
import 'package:bcs_daily_news/ui/theme.dart' show PaletteOf;
import 'package:bcs_daily_news/ui/widgets/bubble.dart';
import 'package:bcs_daily_news/ui/widgets/choice.dart';
import 'package:bcs_daily_news/ui/widgets/paper.dart';
import 'package:bcs_daily_news/ui/widgets/story.dart';
import 'package:bcs_daily_news/ui/widgets/story_pager.dart';
import 'package:bcs_daily_news/ui/widgets/story_view.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app.dart';
import 'support/data.dart';

/// Four stories, two questions.
const today = '2026-12-22';

/// Where a whole story fits without scrolling.
const tablet = Size(800, 2600);

/// An edition of the tests' feed, to be corrected.
Json editionOf(String key) => (jsonDecode(jsonEncode(seedEditions.firstWhere((e) => e['key'] == key))) as Map).cast();

List<Json> storiesOf(Json edition) => (edition['stories']! as List).cast<Json>();

void main() {
  late TestApp app;
  late WidgetTester tester;

  /// Each test begins with this.
  Future<void> open(WidgetTester t, {DateTime? now, int without = 0}) async {
    tester = t;
    app = await TestApp.open(t, now: now, without: without);
  }

  List<Story> stories([String key = today]) => Edition.fromJson(editionOf(key)).stories;

  /// The numbers of the stories read, from 1.
  List<int> read([String key = today]) => [
    for (final (i, s) in stories(key).indexed)
      if (app.library.isRead(key, s.id)) i + 1,
  ];

  /// The edition as the feed has it now, on the phone. [atOnce] looks at the
  /// first frame with it.
  Future<void> put(Json edition, {void Function()? atOnce}) async {
    await tester.runAsync(() async {
      final text = jsonEncode(edition);
      await app.boot.store.putEdition(Edition.fromJson(jsonDecode(text)), text);
      await app.library.refresh();
    });
    await tester.pump();
    atOnce?.call();
    await app.settle();
  }

  /// Time goes by, frame after frame, while the page is looked at.
  Future<void> look(num seconds) async {
    for (var t = 0; t < seconds * 20; t++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Finder shown(Type page) => find.descendant(of: find.byType(page), matching: find.byType(Scrollable)).first;
  ScrollPosition pages() => tester.state<ScrollableState>(shown(PageView)).position;
  ScrollPosition story() => tester.state<ScrollableState>(shown(StoryView)).position;

  /// Until the pages stand still.
  Future<void> rest() async {
    await tester.pump();
    for (var i = 0; i < 100 && pages().isScrollingNotifier.value; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump();
  }

  /// A quick swipe to the next story, or back.
  Future<void> swipe({bool back = false}) async {
    await tester.fling(find.byType(PageView), Offset(back ? 300 : -300, 0), 1500);
    await rest();
  }

  /// Scrolls the story at once, until [what] is in the middle of the screen
  /// or the story ends.
  Future<void> scrollTo(Finder what) async {
    await Scrollable.ensureVisible(tester.element(what), alignment: 0.5);
    await tester.pump();
  }

  /// Opens the reader over another page, and waits until that is out of sight.
  Future<void> push(String edition, [String? story]) async {
    app.go.story(edition, story);
    await app.settle();
    await app.settle();
  }

  StoryPager pager() => tester.widget<StoryPager>(find.byType(StoryPager));

  /// The bar and the page agree on the story.
  void expectAt(String id) {
    expect(pager().edition.stories[pager().at].id, id);
    expect(tester.widget<StoryView>(find.byType(StoryView)).story.id, id);
  }

  group('A story is read', () {
    testWidgets('when the end of its first layer has been in sight for a second', (t) async {
      await open(t);
      await app.show(const ReaderPage(edition: today));
      await look(9);
      expect(read(), isEmpty, reason: 'nothing below the first screen was seen');
      await scrollTo(find.text(S.secWritten));
      await look(0.8);
      expect(read(), isEmpty);
      await look(0.4);
      expect(read(), [1]);
    });

    testWidgets('not when the end came by for less', (t) async {
      await open(t);
      await app.show(const ReaderPage(edition: today));
      for (var i = 0; i < 3; i++) {
        await scrollTo(find.text(S.secWritten));
        await look(0.5);
        story().jumpTo(0);
        await look(1);
      }
      expect(read(), isEmpty);
    });

    testWidgets('also when it needs no scrolling, one after the other', (t) async {
      await open(t);
      await app.show(const ReaderPage(edition: today), size: tablet);
      expect(read(), isEmpty);
      await look(0.6);
      expect(read(), [1]);
      for (final n in [2, 3, 4]) {
        await swipe();
        expect(read().last, n - 1);
        await look(1);
        expect(read().last, n);
      }
    });

    testWidgets('not when it was swiped past or peeked at', (t) async {
      await open(t);
      await app.show(
        ReaderPage(edition: today, story: stories()[1].id),
        size: tablet,
      );
      await swipe();
      await swipe();
      await swipe(back: true);
      expect(read(), isEmpty);
      // The finger holds two stories side by side.
      final finger = await t.startGesture(const Offset(600, 900));
      await finger.moveBy(const Offset(-30, 0));
      await finger.moveBy(const Offset(-370, 0));
      await look(12);
      expect(read(), isEmpty);
      await finger.moveBy(const Offset(400, 0));
      await finger.up();
      await rest();
      expect(read(), isEmpty);
      await look(1);
      expect(read(), [3]);
    });

    testWidgets('when the reader goes on from it after ten seconds', (t) async {
      await open(t);
      await app.show(const ReaderPage(edition: today));
      await look(8.5);
      await swipe();
      expect(read(), isEmpty, reason: 'nine seconds');
      await look(11);
      await swipe(back: true);
      expect(read(), isEmpty, reason: 'going back is not going on');
      await look(5);
      await swipe();
      await look(5);
      await swipe();
      expect(read(), isEmpty, reason: 'two short visits');
      await look(10.5);
      await swipe();
      expect(read(), [3]);
      // The quiz lies further on as well.
      await look(10.5);
      await app.tap(find.byType(StoryPager));
      await app.tap(find.text(S.quizToday));
      expect(find.byType(QuizPage), findsOneWidget);
      expect(read(), [3, 4]);
    });

    testWidgets('and only while nothing lies over it', (t) async {
      await open(t);
      await app.show(const ReaderPage(edition: today), size: tablet);
      await app.tap(find.byType(StoryPager));
      await look(15);
      expect(read(), isEmpty);
      Navigator.pop(t.element(find.byType(BottomSheet)));
      await look(0.8);
      expect(read(), isEmpty, reason: 'the second starts again');
      await look(0.6);
      expect(read(), [1]);

      // Nor while the phone is in the pocket.
      await swipe();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await look(60);
      expect(read(), [1]);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await look(0.8);
      expect(read(), [1]);
      await look(0.4);
      expect(read(), [1, 2]);
    });

    testWidgets('and what lay over it leaves the ten seconds as they were', (t) async {
      await open(t);
      await app.show(const ReaderPage(edition: today));
      await look(5);
      await app.tap(find.byType(StoryPager));
      await look(20);
      Navigator.pop(t.element(find.byType(BottomSheet)));
      await look(2);
      await swipe();
      expect(read(), isEmpty, reason: 'eight seconds');
      await swipe(back: true);
      await look(6);
      await app.tap(find.byType(StoryPager));
      Navigator.pop(t.element(find.byType(BottomSheet)));
      await look(6);
      await swipe();
      expect(read(), [1]);
    });

    testWidgets('at double size, and with TalkBack', (t) async {
      await open(t);
      final semantics = t.ensureSemantics();
      await app.show(const ReaderPage(edition: today), size: const Size(320, 568), textScale: 2, bold: true);
      await look(3);
      // TalkBack goes from text to text, and the page follows it.
      final owner = t.binding.renderViews.single.owner!.semanticsOwner!;
      owner.performAction(t.getSemantics(find.text(S.secWhat)).id, SemanticsAction.showOnScreen);
      await look(3);
      expect(read(), isEmpty);
      owner.performAction(t.getSemantics(find.text(S.secWritten)).id, SemanticsAction.showOnScreen);
      await look(1.5);
      expect(read(), [1]);
      t.semantics.tap(find.semantics.byLabel(RegExp(S.storyNext)));
      await rest();
      expectAt(stories()[1].id);
      semantics.dispose();
    });

    testWidgets('whether the written part is open, or opened late', (t) async {
      await open(t);
      app.settings.writtenOpen = true;
      await app.show(const ReaderPage(edition: today));
      await scrollTo(find.text(S.secWritten));
      expect(find.text(S.secWhy).hitTestable(), findsNothing, reason: 'the end of the page is far off');
      await look(1.2);
      expect(read(), [1]);
      app.settings.writtenOpen = false;
      await swipe();
      await scrollTo(find.text(S.secWritten));
      await look(0.5);
      await t.tap(find.text(S.secWritten));
      await look(0.4);
      expect(read(), [1]);
      await look(0.3);
      expect(read(), [1, 2]);
    });

    testWidgets('at its sources when it has no written part', (t) async {
      await open(t);
      final e = editionOf(today);
      storiesOf(e).first.removeWhere((k, _) => const {'likely_question', 'written_points', 'background', 'claims', 'why_it_matters'}.contains(k));
      await put(e);
      await app.show(const ReaderPage(edition: today));
      expect(find.text(S.secWritten), findsNothing);
      await look(3);
      expect(read(), isEmpty);
      await scrollTo(find.text(S.secSources));
      await look(1.2);
      expect(read(), [1]);
    });
  });

  group('An edition corrected while it is open', () {
    final other = storiesOf(editionOf('2026-12-21')).first;

    testWidgets('leaves the reader in the same story', (t) async {
      await open(t);
      final ids = [for (final s in stories()) s.id];
      await app.show(ReaderPage(edition: today, story: ids[1]));
      story().jumpTo(400);
      final e = editionOf(today);
      storiesOf(e)
        ..[1]['headline'] = 'সংশোধিত শিরোনাম'
        ..insert(0, other);
      await put(e, atOnce: () => expectAt(ids[1]));
      expectAt(ids[1]);
      expect(feedText('সংশোধিত শিরোনাম'), findsOneWidget);
      expect(story().pixels, 400);
      expect(find.bySemanticsLabel('খবর ৩, মোট ৫টি, ০টি পড়া হয়েছে'), findsOneWidget);
      // Both ways lead on from there.
      await swipe();
      expectAt(ids[2]);
      await swipe(back: true);
      await swipe(back: true);
      expectAt(ids[0]);
      await swipe(back: true);
      expectAt(other['id']! as String);
    });

    testWidgets('goes to the neighbour when the story is gone, and to the last of a shorter one', (t) async {
      await open(t);
      final ids = [for (final s in stories()) s.id];
      await app.show(ReaderPage(edition: today, story: ids[1]));
      final e = editionOf(today);
      storiesOf(e).removeAt(1);
      await put(e);
      expectAt(ids[2]);
      await swipe();
      expectAt(ids[3]);
      storiesOf(e).removeRange(1, 3);
      await put(e);
      expectAt(ids[0]);
      expect(pages().maxScrollExtent, 0);
      // None of them is the same.
      e['stories'] = [other];
      await put(e);
      expectAt(other['id']! as String);
      expect(read(), isEmpty);
      expect(t.takeException(), isNull);
    });

    testWidgets('under the finger, or while a page is turning', (t) async {
      await open(t);
      final ids = [for (final s in stories()) s.id];
      await app.show(ReaderPage(edition: today, story: ids[2]));
      final finger = await t.startGesture(const Offset(300, 400));
      await finger.moveBy(const Offset(-30, 0));
      await finger.moveBy(const Offset(-70, 0));
      await t.pump();
      expect(pages().pixels, greaterThan(720));
      final e = editionOf(today);
      storiesOf(e).insert(0, other);
      await put(e);
      await finger.moveBy(const Offset(-100, 0));
      await finger.up();
      await rest();
      expectAt(ids[2]);
      expect(pages().pixels, 3 * 360);

      // Swiped on, and then led on by the row at the end.
      await t.fling(find.byType(PageView), const Offset(-300, 0), 1500);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(pages().pixels, inExclusiveRange(3.5 * 360, 4 * 360));
      storiesOf(e).removeAt(0);
      await put(e);
      expectAt(ids[3]);
      await app.show(ReaderPage(edition: today, story: ids[1]));
      await scrollTo(find.text(S.storyNext));
      await t.tap(find.byIcon(Icons.arrow_forward));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(pages().pixels, inExclusiveRange(1.5 * 360, 2 * 360));
      storiesOf(e).insert(0, other);
      await put(e);
      expectAt(ids[2]);
      expect(t.takeException(), isNull);
    });

    testWidgets('leaves both stories there for a finger that rests between them', (t) async {
      await open(t);
      await app.show(ReaderPage(edition: today, story: stories()[1].id));
      final finger = await t.startGesture(const Offset(300, 400));
      await finger.moveBy(const Offset(-30, 0));
      await finger.moveBy(const Offset(-90, 0));
      await t.pump();
      final e = editionOf(today);
      storiesOf(e)[2]['headline'] = 'সংশোধিত শিরোনাম';
      // How far from the left each one stands with this headline: a story
      // names the next one too, at its end.
      List<double> at(String headline) => [for (final e in feedText(headline).evaluate()) (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dx];
      await put(e, atOnce: () => expect(at('সংশোধিত শিরোনাম'), contains(inInclusiveRange(200, 340))));
      expect(at(stories()[1].headline), contains(inInclusiveRange(-160, 0)));
      await finger.up();
      await rest();
      expect(t.takeException(), isNull);
    });

    testWidgets('has the end looked for again', (t) async {
      await open(t);
      await app.show(const ReaderPage(edition: today));
      await scrollTo(find.text(S.secWritten));
      final e = editionOf(today);
      storiesOf(e).first['what_happened'] = 'আরও অনেক লেখা এসেছে। ' * 60;
      // Six tenths of a second go by.
      await put(e);
      await look(2);
      expect(read(), isEmpty);
      await scrollTo(find.text(S.secWritten));
      await look(1.2);
      expect(read(), [1]);
    });
  });

  group('The way through an edition', () {
    /// Its bubbles and words, for TalkBack too.
    Finder row(String text) => find.ancestor(
      of: find.descendant(of: find.byType(BottomSheet), matching: feedText(text)),
      matching: find.byType(BubbleRow),
    );

    testWidgets('begins at the story asked for, or at the first', (t) async {
      await open(t);
      for (final (id, at) in [(stories()[2].id, 2), (null, 0), ('gone', 0)]) {
        await app.show(ReaderPage(edition: today, story: id));
        expectAt(stories()[at].id);
      }
    });

    testWidgets('is told by the bar', (t) async {
      await open(t);
      await app.show(const ReaderPage(edition: today), size: tablet);
      expect(
        t.getSemantics(find.bySemanticsLabel('খবর ১, মোট ৪টি, ০টি পড়া হয়েছে')),
        matchesSemantics(label: 'খবর ১, মোট ৪টি, ০টি পড়া হয়েছে', hint: 'সব খবর দেখুন', isButton: true, hasTapAction: true, isFocusable: true, hasFocusAction: true, textDirection: TextDirection.ltr),
      );
      await look(1);
      expect(find.bySemanticsLabel('খবর ১, মোট ৪টি, ১টি পড়া হয়েছে'), findsOneWidget);
      await swipe();
      expect(find.bySemanticsLabel('খবর ২, মোট ৪টি, ১টি পড়া হয়েছে'), findsOneWidget);
    });

    testWidgets('lies open in the sheet behind the bar', (t) async {
      await open(t);
      final all = stories();
      await app.library.markRead(app.library.latest!, all[2]);
      await app.show(ReaderPage(edition: today, story: all[1].id));
      await app.tap(find.byType(StoryPager));
      final rows = t.widgetList<BubbleRow>(find.byType(BubbleRow)).toList();
      expect([for (final r in rows) r.bubble.label], ['১', '২', '৩', '৪', '?']);
      expect([for (final r in rows) r.bubble.mark], [Mark.empty, Mark.empty, Mark.filled, Mark.empty, Mark.empty]);
      for (final s in all) {
        expect(row(s.headline), findsOneWidget);
        expect(t.getSize(row(s.headline)).height, greaterThanOrEqualTo(56));
      }
      expect(find.text(S.quizToday), findsOneWidget);
      expect(find.text(S.quizMeta(2)), findsOneWidget);
      expect(t.getSemantics(row(all[1].headline)).flagsCollection.isSelected, Tristate.isTrue);
      expect(t.getSemantics(row(all[2].headline)).flagsCollection.isSelected, Tristate.isFalse);

      // The one that is open, one far off, one beside it.
      await app.tap(row(all[1].headline));
      expect(find.byType(BottomSheet), findsNothing);
      expectAt(all[1].id);
      await app.tap(find.byType(StoryPager));
      await app.tap(row(all[3].headline));
      expectAt(all[3].id);
      await app.tap(find.byType(StoryPager));
      await app.tap(row(all[2].headline));
      expectAt(all[2].id);
      expect(find.byType(BottomSheet), findsNothing);
    });

    testWidgets('shows in the sheet where the reader is, however long it is', (t) async {
      await open(t);
      final all = stories('2026-12-10');
      await app.show(
        ReaderPage(edition: '2026-12-10', story: all.last.id),
        size: const Size(320, 568),
      );
      await app.tap(find.byType(StoryPager));
      expect(row(all.last.headline).hitTestable(), findsOneWidget);
      expect(row(all.first.headline).hitTestable(), findsNothing);
      await app.tap(row(all.first.headline));
      await app.tap(find.byType(StoryPager));
      expect(row(all.first.headline).hitTestable(), findsOneWidget);
      // Where it can be seen anyway the sheet begins at its head.
      await app.show(ReaderPage(edition: '2026-12-10', story: all[4].id));
      await app.tap(find.byType(StoryPager));
      expect(row(all[4].headline).hitTestable(), findsOneWidget);
      expect(find.text('১০ ডিসেম্বর ২০২৬').hitTestable(), findsOneWidget);
    });

    testWidgets('goes on at the end of each story', (t) async {
      await open(t);
      final all = stories();
      await app.show(const ReaderPage(edition: today));
      await scrollTo(find.text(S.storyNext));
      expect(feedText(all[1].headline), findsOneWidget);
      await app.tap(feedText(all[1].headline));
      expectAt(all[1].id);
      expect(story().pixels, 0);
      // Without animations it is there at once.
      await app.show(ReaderPage(edition: today, story: all[1].id), still: true);
      await scrollTo(find.text(S.storyNext));
      await t.tap(feedText(all[2].headline));
      await t.pump();
      expectAt(all[2].id);
    });

    testWidgets('survives fingers that tap twice', (t) async {
      await open(t);
      final all = stories();
      await app.show(null);
      await push(today);
      await app.tap(find.byType(StoryPager));
      await t.tap(row(all[1].headline));
      await t.tap(row(all[1].headline), warnIfMissed: false);
      await app.settle();
      expectAt(all[1].id);
      // Twice on the arrow at the edge, where the next page comes in.
      await scrollTo(find.text(S.storyNext));
      final arrow = t.getCenter(find.byIcon(Icons.arrow_forward));
      await t.tapAt(arrow);
      for (var i = 0; i < 3; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(pages().pixels, inExclusiveRange(360, 540));
      await t.tapAt(arrow);
      await rest();
      expectAt(all[2].id);
      // Then the page can be pressed again.
      await scrollTo(find.text(S.storyNext));
      await app.tap(feedText(all[3].headline));
      expectAt(all[3].id);
      await app.tap(find.byType(StoryPager));
      await t.tap(row(S.quizToday));
      await t.tap(row(S.quizToday), warnIfMissed: false);
      await app.settle();
      expect(find.byType(QuizPage), findsOneWidget);
      app.navigator.currentState!.pop();
      await app.settle();
      expect(find.byType(QuizPage), findsNothing);
      expect(find.byType(ReaderPage), findsNothing);
      expect(app.navigator.currentState!.canPop(), isFalse);
      expect(t.takeException(), isNull);
    });

    testWidgets('takes TalkBack along to the next headline', (t) async {
      await open(t);
      final sent = <Object?>[];
      t.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, (m) async => sent.add(m));
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, null));
      await app.show(const ReaderPage(edition: today));
      await scrollTo(find.text(S.storyNext));
      sent.clear();
      t.semantics.tap(find.semantics.byLabel(RegExp(S.storyNext)));
      await app.settle();
      expectAt(stories()[1].id);
      expect(sent, contains(containsPair('type', 'focus')));
      expect((sent.firstWhere((m) => (m! as Map)['type'] == 'focus')! as Map)['nodeId'], t.getSemantics(feedText(stories()[1].headline)).id);
    });

    testWidgets('ends with the quiz', (t) async {
      await open(t);
      final all = stories(), last = all.last.id;
      final e = app.library.latest!, quiz = Quiz.daily(e)!;
      await app.show(null);
      await push(today, last);
      await t.runAsync(() => app.library.markRead(e, all.first));
      await app.settle();
      // Two of the others are left, the first of them is offered.
      await scrollTo(find.text(S.endSomeLeft(2)));
      expect(find.text(S.endTitle), findsNothing);
      expect(find.text(S.endBody(2)), findsOneWidget);
      await app.tap(feedText(all[1].headline));
      expectAt(all[1].id);

      for (final s in all) {
        await t.runAsync(() => app.library.markRead(e, s));
      }
      await push(today, last);
      await scrollTo(find.text(S.endTitle));
      await app.tap(find.text(S.endStart));
      expect(t.widget<QuizPage>(find.byType(QuizPage)).quiz, quiz.id);
      app.navigator.currentState!.pop();
      await app.settle();
      expectAt(all[1].id);

      // Begun, and done.
      for (final (words, button) in [(S.endBody(1), S.quizResume), (S.endDone, S.resReview)]) {
        await t.runAsync(() => app.library.answer(quiz, quiz.questions.firstWhere((q) => !app.library.answers(quiz.id).containsKey(q.id)), 0));
        await push(today, last);
        expect(find.text(words), findsOneWidget);
        await scrollTo(find.text(button));
        await app.shot('reader_ended_${app.library.answers(quiz.id).length}');
        await app.tap(find.text(button));
        expect(find.byType(QuizPage), findsOneWidget);
      }
      // The sheet tells how it went.
      await push(today);
      await app.tap(find.byType(StoryPager));
      expect(t.widgetList<BubbleRow>(find.byType(BubbleRow)).last.bubble.mark, Mark.filled);
      expect(find.text(S.pracDone(app.library.result(quiz.id)!.right, 2)), findsOneWidget);
      await app.shot('reader_sheet_done');

      // Another try, left half-way: the button says where it leads.
      await t.runAsync(() async {
        await app.library.retake(quiz);
        await app.library.answer(quiz, quiz.questions.first, 0);
      });
      await push(today, last);
      await scrollTo(find.text(S.quizResume));
      expect(find.text(S.resReview), findsNothing);
      await app.tap(find.text(S.quizResume));
      expect(feedText(quiz.questions.last.question), findsOneWidget);
    });

    testWidgets('ends without questions, and tells the truth about the day', (t) async {
      await open(t, now: DateTime.utc(2026, 12, 12, 3));
      const key = '2026-12-12';
      await app.show(const ReaderPage(edition: key), size: tablet);
      expect(find.text(S.endTitle), findsOneWidget);
      expect(find.text(S.quizNoneHere), findsOneWidget);
      expect(find.byType(MainButton), findsNothing);
      await look(1);
      expect(read(key), [1]);
      expect(find.text(S.endNoQuiz), findsOneWidget);
      await app.shot('reader_no_quiz');
      // On another day it fills nothing that is today's.
      app.now = DateTime.utc(2026, 12, 13, 3);
      await app.show(const ReaderPage(edition: key), size: tablet);
      expect(find.text(S.quizNoneHere), findsOneWidget);
      // Between midnight and eight the bubble is the day before's.
      app.now = DateTime.utc(2026, 12, 12, 20);
      await app.show(const ReaderPage(edition: key), size: tablet);
      expect(find.text(S.quizNoneHere), findsOneWidget);
    });
  });

  group('A story', () {
    /// An edition of one story, whose parts can be told apart by their words.
    Json oneOf(Json parts, {String key = today}) => {
      'schema': 1,
      'key': key,
      'date': key,
      'stories': [
        {'id': 's1', 'headline': 'শিরোনাম', ...parts},
      ],
    };
    final Json full = {
      'subjects': [
        {'id': 'economy', 'name': 'অর্থনীতি'},
        {'id': 'constitution_governance', 'name': 'সংবিধান ও সুশাসন'},
      ],
      'focus': 'written',
      'syllabus': 'আর্থিক খাত',
      'published': '2026-12-21',
      'excerpt_only': true,
      'whats_new': 'নতুন কথা',
      'followup_of_date': '2026-12-19',
      'what_happened': 'যা ঘটেছে',
      'facts': [
        {'text': 'অন্য তথ্য ৭', 'prelims': false},
        {'text': 'মনে রাখার তথ্য ৯', 'prelims': true},
      ],
      'claims': [
        {'by': 'মুখপাত্র', 'text': 'এক'},
        {'by': 'মুখপাত্র', 'text': 'দুই'},
        {'by': '', 'text': 'কারও কথা'},
        {'by': 'মন্ত্রী', 'text': 'তিন'},
      ],
      'why_it_matters': 'কারণ',
      'written_points': ['প্রথম', 'দ্বিতীয়'],
      'gk': ['বইয়ের কথা ৫'],
      'background': 'আগের কথা',
      'likely_question': 'প্রশ্ন কী?',
      'sources': [
        {'name': 'The Daily Star', 'url': 'https://www.thedailystar.net/a'},
        {'name': '', 'url': 'https://www.bssnews.net/b'},
      ],
      'official': [
        {'name': 'বাংলাদেশ ব্যাংক', 'url': 'https://www.bb.org.bd/'},
      ],
    };

    /// All words of the page from top to bottom, without the icons.
    List<String> words() => [
      for (final t in tester.widgetList<RichText>(find.descendant(of: find.byType(StoryView), matching: find.byType(RichText))))
        if (t.text.toPlainText() case final text when text.runes.first < 0xE000) text,
    ];
    const foot = [S.noteDisclaimer, S.storyReport, S.btnShare, S.endTitle];

    testWidgets('shows its parts in their order', (t) async {
      await open(t);
      app.settings.writtenOpen = true;
      await put(oneOf(full));
      await app.show(const ReaderPage(edition: today), size: const Size(360, 1900));
      await app.shot('reader_all_parts');
      expect(words(), [
        'অর্থনীতি · সংবিধান ও সুশাসন · শুধু লিখিত', 'শিরোনাম', S.storyExcerptOnly, //
        S.secNew, S.noteAi, 'এ নিয়ে আগের খবর: ১৯ ডিসেম্বর', 'নতুন কথা',
        S.secWhat, S.noteReport, 'যা ঘটেছে',
        S.secPrelims, S.noteReport, 'মনে রাখার তথ্য ৯',
        S.secGk, S.noteGk, 'বইয়ের কথা ৫',
        S.secFacts, S.noteReport, 'অন্য তথ্য ৭',
        S.secWritten, 'সম্ভাব্য প্রশ্ন · ২টি পয়েন্ট',
        S.secQuestion, S.noteQuestion, 'প্রশ্ন কী?',
        S.secPoints, S.noteAi, '১', 'প্রথম', '২', 'দ্বিতীয়',
        S.secBackground, S.noteBackground, 'আগের কথা',
        S.secClaims, S.noteClaims, 'কারও কথা', 'মুখপাত্র', 'এক', 'দুই', 'মন্ত্রী', 'তিন',
        S.secWhy, S.noteAi, 'কারণ', 'সিলেবাস: আর্থিক খাত',
        S.secSources, 'প্রকাশ: ২১ ডিসেম্বর ২০২৬', 'The Daily Star', 'thedailystar.net', 'www.bssnews.net', 'bssnews.net',
        S.secOfficial, S.noteOfficial, 'বাংলাদেশ ব্যাংক', 'bb.org.bd', ...foot, S.quizNoneHere,
      ]);
      // The marker is for what is to be remembered.
      expect([for (final l in t.widgetList<FactList>(find.byType(FactList))) l.marked], [true, false, false]);
      final claims = find.text(S.noteClaims);
      expect(t.widget<Text>(claims).style!.color, t.element(claims).palette.red);
    });

    testWidgets('leaves out what it doesn\'t have', (t) async {
      await open(t);
      await put(oneOf({'what_happened': 'যা ঘটেছে'}));
      await app.show(const ReaderPage(edition: today));
      expect(words(), ['সাধারণ', 'শিরোনাম', S.secWhat, S.noteReport, 'যা ঘটেছে', ...foot, S.quizNoneHere]);
      await look(0.8);
      expect(app.library.isRead(today, 's1'), isTrue, reason: 'there is always an end');

      await put(
        oneOf({
          'whats_new': 'নতুন কথা',
          'facts': [
            {'text': 'তথ্য'},
          ],
          'background': 'আগের কথা',
          'claims': [
            {'text': 'কারও কথা'},
          ],
          'sources': [
            {'name': 'BSS', 'url': 'https://bssnews.net/b'},
          ],
        }),
      );
      expect(words(), [
        'সাধারণ', 'শিরোনাম', S.secNew, S.noteAi, 'নতুন কথা', S.secFactsOnly, S.noteReport, 'তথ্য', //
        S.secWritten, 'পটভূমি · বক্তাদের দাবি', S.secSources, S.storyUndated, 'BSS', 'bssnews.net', ...foot, S.endNoQuiz,
      ]);
    });

    testWidgets('warns when it is old', (t) async {
      await open(t);
      for (final (now, old) in [(DateTime.utc(2027, 1, 21, 3), false), (DateTime.utc(2027, 1, 22, 3), true)]) {
        app.now = now;
        await app.show(const ReaderPage(edition: today));
        expect(find.text('২২ ডিসেম্বরের সংখ্যা। পরে তথ্য বদলে থাকতে পারে।'), old ? findsOneWidget : findsNothing);
      }
    });

    testWidgets('unfolds what is for the written exam, on all stories', (t) async {
      await open(t);
      await app.show(const ReaderPage(edition: today));
      final bar = find.ancestor(of: find.text(S.secWritten), matching: find.byType(Pressable));
      await t.ensureVisible(bar);
      story().jumpTo(story().pixels - 500);
      await t.pump();
      expect(t.getSize(bar).height, greaterThanOrEqualTo(56));
      expect(
        t.getSemantics(find.text(S.secWritten)),
        matchesSemantics(
          label: '${S.secWritten}\n${S.secWrittenSub(3)}',
          isButton: true,
          hasTapAction: true,
          isFocusable: true,
          hasFocusAction: true,
          hasExpandedState: true,
          textDirection: TextDirection.ltr,
        ),
      );
      expect(find.text(S.secPoints), findsNothing);
      await t.tap(bar);
      await app.settle();
      expect(app.settings.writtenOpen, isTrue);
      expect(find.text(S.secPoints), findsOneWidget);
      // It was low on the screen: now what it opened can be seen.
      expect(t.getTopLeft(bar).dy, closeTo(80 + 720 * 0.3, 2));
      expect(t.getSemantics(find.text(S.secWritten)).flagsCollection.isExpanded, Tristate.isTrue);
      await swipe();
      expect(find.text(S.secPoints), findsOneWidget);
      await scrollTo(bar);
      final before = story().pixels;
      await t.tap(bar);
      await app.settle();
      expect(app.settings.writtenOpen, isFalse);
      expect(find.text(S.secPoints), findsNothing);
      expect(story().pixels, before, reason: 'closing moves nothing');
      await swipe(back: true);
      expect(find.text(S.secPoints), findsNothing);

      // At once for who wants no animations.
      await app.show(const ReaderPage(edition: today), still: true);
      await t.ensureVisible(bar);
      story().jumpTo(story().pixels - 500);
      await t.pump();
      await t.tap(bar);
      await t.pump();
      await t.pump();
      expect(find.text(S.secWhy), findsOneWidget);
      expect(t.getTopLeft(bar).dy, closeTo(80 + 720 * 0.3, 2));
    });

    testWidgets('leads out to its sources, to a mail and to a share', (t) async {
      await open(t);
      await put(oneOf(full));
      await app.show(const ReaderPage(edition: today));
      await app.tap(find.text('The Daily Star'));
      await app.tap(find.text('বাংলাদেশ ব্যাংক'));
      await app.tap(find.text(S.storyReport));
      expect([for (final l in app.links) '$l'], ['https://www.thedailystar.net/a', 'https://www.bb.org.bd/', startsWith('mailto:${Developer.email}?')]);
      expect(app.links.last.queryParameters, {'subject': S.reportSubject(today, 's1'), 'body': S.reportBody('শিরোনাম', '1.0.0')});
      await app.tap(find.text(S.btnShare));
      expect(app.shares.single.text, S.shareStory('শিরোনাম', '২২ ডিসেম্বর ২০২৬', 'https://www.thedailystar.net/a'));
      expect(app.shares.single.text, startsWith('শিরোনাম\nপ্রাত্যহিক: বিসিএস দৈনিক ব্রিফিং, ২২ ডিসেম্বর ২০২৬\n'));
      outside.sharer = (_) async => throw PlatformException(code: 'none');
      await app.tap(find.text(S.btnShare));
      expect(find.text(S.errShare), findsOneWidget);
    });

    testWidgets('can be kept, and set in another size', (t) async {
      await open(t);
      await app.show(const ReaderPage(edition: today));
      await swipe();
      await app.tap(find.byTooltip(S.btnSave));
      expect(app.library.saved.single.id, stories()[1].id);
      await swipe();
      expect(find.byTooltip(S.btnSave), findsOneWidget);
      await swipe(back: true);
      expect(find.byTooltip(S.btnUnsave), findsOneWidget);
      double size() => t.getSize(feedText(stories()[1].headline)).height;
      final before = size();
      await app.tap(find.byTooltip(S.storyTextSize));
      await app.tap(find.bySemanticsLabel(S.setTextSizes.last));
      expect(find.byType(TextSizeChooser), findsOneWidget);
      expect(size(), greaterThan(before));
      expect(t.takeException(), isNull);
    });
  });

  group('The stories on both sides', () {
    /// The pages that are built, seen or not, by their numbers from 1.
    List<int> built() => [for (final e in find.byType(StoryView, skipOffstage: false).evaluate()) stories().indexWhere((s) => s.id == (e.widget as StoryView).story.id) + 1]..sort();

    testWidgets('are built while nothing moves, and nothing is during a swipe', (t) async {
      await open(t);
      await app.show(ReaderPage(edition: today, story: stories()[1].id));
      await look(2);
      expect(built(), [1, 2, 3]);
      final made = <String>[];
      debugOnRebuildDirtyWidget = (e, _) {
        if (e.widget case StoryView(:final story)) made.add(story.headline);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      final finger = await t.startGesture(const Offset(300, 500));
      for (var i = 0; i < 12; i++) {
        await finger.moveBy(const Offset(-20, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await rest();
      expectAt(stories()[2].id);
      await look(0.2);
      expect(made, isEmpty);
      expect(built(), [2, 3]);
      // The next one waits until the reader has stopped scrolling, too.
      await t.fling(find.byType(StoryView), const Offset(0, -300), 1500);
      await look(0.3);
      expect(story().isScrollingNotifier.value, isTrue);
      expect(built(), [2, 3]);
      await look(5);
      expect(built(), [2, 3, 4]);
      expect(made, [stories()[3].headline]);
      debugOnRebuildDirtyWidget = null;
    });

    testWidgets('are there at once when the reader is quicker', (t) async {
      await open(t);
      await app.show(ReaderPage(edition: today, story: stories()[3].id));
      for (final i in [2, 1, 0]) {
        await swipe(back: true);
        expectAt(stories()[i].id);
        expect(feedText(stories()[i].headline), findsOneWidget);
      }
      await look(2);
      expect(built(), [1, 2]);
    });

    testWidgets('are given up under a sheet', (t) async {
      await open(t);
      await app.show(ReaderPage(edition: today, story: stories()[1].id));
      await look(2);
      await app.tap(find.byTooltip(S.storyTextSize));
      await look(2);
      expect(built(), [2], reason: 'the size changes under the finger, and each page would be laid out again');
      await t.binding.handlePopRoute();
      await look(3);
      expect(built(), [1, 2, 3]);
    });

    testWidgets('are out of reach of TalkBack and the Tab key', (t) async {
      await open(t);
      final semantics = t.ensureSemantics();
      await app.show(ReaderPage(edition: today, story: stories()[1].id));
      await look(2);
      expect(built(), [1, 2, 3]);
      // Every story ends with a row to the next one or to the quiz.
      final ends = find.semantics.byLabel(RegExp('${S.storyNext}|${S.quizToday}'));
      expect(ends, findsOne);
      await swipe();
      expect(ends, findsOne);
      await swipe(back: true);
      await look(2);
      semantics.dispose();
      for (var i = 0; i < 40; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump(const Duration(milliseconds: 20));
        final at = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<StoryView>();
        expect(at?.story.id ?? stories()[1].id, stories()[1].id);
      }
      expectAt(stories()[1].id);
    });

    testWidgets('go with the edition when that is corrected', (t) async {
      await open(t);
      await app.show(ReaderPage(edition: today, story: stories()[1].id));
      await look(2);
      final e = editionOf(today);
      storiesOf(e)[2]['headline'] = 'সংশোধিত শিরোনাম';
      storiesOf(e).removeAt(0);
      await put(e);
      expectAt(stories()[1].id);
      await look(2);
      expect(find.byType(StoryView, skipOffstage: false), findsNWidgets(2));
      await swipe();
      expect(feedText('সংশোধিত শিরোনাম'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  group('A finger held down', () {
    final copied = <String>[];

    /// The words chosen, as they go to the clipboard.
    Future<void> copy() async {
      tester.state<SelectionAreaState>(find.byType(SelectionArea)).selectableRegion.contextMenuButtonItems.firstWhere((b) => b.type == ContextMenuButtonType.copy).onPressed!();
      await tester.pump();
    }

    /// The selection finds the texts of a new page a frame or two later.
    Future<void> frames() async {
      for (var i = 0; i < 3; i++) {
        tester.binding.scheduleFrame();
        await tester.pump();
      }
    }

    Future<void> openToSelect(WidgetTester t, Widget page) async {
      await open(t);
      copied.clear();
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await app.show(page);
      await frames();
    }

    bool selecting() => tester.any(find.byType(AdaptiveTextSelectionToolbar));

    testWidgets('selects text, and all of a story can be copied', (t) async {
      await openToSelect(t, const ReaderPage(edition: today));
      final s = stories().first;
      await t.longPressAt(t.getTopLeft(feedText(s.whatHappened)) + const Offset(20, 14));
      await app.settle();
      expect(selecting(), isTrue);
      await copy();
      expect(s.whatHappened, contains(copied.single.trim()));
      expect(copied.single.trim(), isNotEmpty);

      await t.longPress(feedText(s.whatHappened));
      await app.settle();
      t.state<SelectionAreaState>(find.byType(SelectionArea)).selectableRegion.selectAll(SelectionChangedCause.toolbar);
      await app.settle();
      await copy();
      final lines = copied.last.split('\n');
      expect(lines.take(5), [subjectLine(s, all: true), s.headline, S.secWhat, S.noteReport, s.whatHappened]);
      expect(copied.last, isNot(contains(stories()[1].whatHappened)), reason: 'the story beside it is built, too');
      expect(lines, isNot(contains(S.secWritten)), reason: 'a button is no text');
      expect(lines, isNot(contains(S.storyNext)));
      expect(t.takeException(), isNull);
    });

    testWidgets('and what it selected outlives a look at the phone\'s notices', (t) async {
      await openToSelect(t, const ReaderPage(edition: today));
      await t.runAsync(app.boot.sync.resume);
      await t.longPress(feedText(stories().first.whatHappened));
      await app.settle();
      expect(selecting(), isTrue);
      await t.runAsync(app.boot.sync.resume);
      await app.settle();
      expect(selecting(), isTrue);
      await copy();
      expect(stories().first.whatHappened, contains(copied.single.trim()));
    });

    testWidgets('and what it selected is let go with the story', (t) async {
      await openToSelect(t, ReaderPage(edition: today, story: stories()[1].id));
      await t.longPress(feedText(stories()[1].whatHappened));
      await app.settle();
      expect(selecting(), isTrue);
      await swipe();
      await app.settle();
      expectAt(stories()[2].id);
      expect(selecting(), isFalse);
      await t.longPress(feedText(stories()[2].whatHappened));
      await app.settle();
      expect(selecting(), isTrue);
      // The text is taken away under it, and then the whole story.
      final e = editionOf(today);
      storiesOf(e)[2]['what_happened'] = 'আগের লেখাটি আর নেই।';
      await put(e);
      expect(selecting(), isFalse);
      await t.longPress(find.text('আগের লেখাটি আর নেই।'));
      await app.settle();
      expect(selecting(), isTrue);
      storiesOf(e).removeAt(2);
      await put(e);
      expectAt(stories()[3].id);
      expect(selecting(), isFalse);
      await frames();
      await t.longPress(feedText(stories()[3].whatHappened));
      await app.settle();
      expect(selecting(), isTrue);
      expect(t.takeException(), isNull);
    });

    testWidgets('presses what is there to be pressed', (t) async {
      await openToSelect(t, const ReaderPage(edition: today));
      final s = stories().first;
      await scrollTo(find.text(publisherOf(s.sources.first.uri, s.sources.first.name)));
      await t.longPress(find.text(publisherOf(s.sources.first.uri, s.sources.first.name)));
      await app.settle();
      expect(app.links.single, s.sources.first.uri);
      await scrollTo(find.text(S.secWritten));
      await t.longPress(find.text(S.secWritten));
      await app.settle();
      expect(app.settings.writtenOpen, isTrue);
      await scrollTo(find.text(S.storyNext));
      await t.longPress(find.text(S.btnShare));
      await app.settle();
      expect(app.shares, hasLength(1));
      await t.longPress(feedText(stories()[1].headline));
      await app.settle();
      expectAt(stories()[1].id);
      expect(selecting(), isFalse);
      expect(t.takeException(), isNull);
    });
  });

  group('Coming back', () {
    /// In an older edition, which has to be read from the phone.
    const key = '2026-12-19';

    Future<void> openThere(WidgetTester t) async {
      await open(t);
      await app.show(null);
      await push(key);
      await swipe();
      story().jumpTo(420);
      await app.settle();
    }

    testWidgets('after the phone ended the app', (t) async {
      await openThere(t);
      final data = await t.getRestorationData();
      app.go.home();
      await app.settle();
      expect(find.byType(ReaderPage), findsNothing);
      // It has to be read from the phone again: others were opened meanwhile.
      await t.runAsync(() async {
        final older = [for (final text in archiveOf(40).skip(seedTexts.length)) (Edition.fromJson(jsonDecode(text)), text)];
        await app.boot.store.putEditions(older);
        await app.library.refresh();
        for (final (e, _) in older) {
          await app.library.edition(e.key);
        }
      });
      expect(app.library.peek(key), isNull);
      await t.restoreFrom(data);
      await app.settle();
      expectAt(stories(key)[1].id);
      expect(story().pixels, 420);
      expect(pages().pixels, 360);
    });

    testWidgets('to a story from the next one, and to where the edition was opened', (t) async {
      await openThere(t);
      await swipe();
      expect(story().pixels, 0);
      await swipe(back: true);
      expect(story().pixels, 420);
      await app.tap(find.byIcon(Icons.close));
      expect(find.byType(ReaderPage), findsNothing);
    });

    testWidgets('to an edition the phone doesn\'t have', (t) async {
      await open(t, without: 1);
      app.host.down = true;
      await app.show(null);
      await push(today, stories()[1].id);
      expect(find.text(S.errNotOnPhone), findsOneWidget);
      expect(find.byIcon(Icons.close), findsOneWidget);
      await app.shot('reader_missing');
      app.host
        ..down = false
        ..publish(seedTexts, '2026-12-22T02:00:40Z');
      await app.tap(find.text(S.btnRetry));
      expectAt(stories()[1].id);
      app.navigator.currentState!.pop();
      await app.settle();
      expect(find.byType(ReaderPage), findsNothing);
    });

    testWidgets('from a phone that was turned', (t) async {
      await open(t);
      await app.show(ReaderPage(edition: today, story: stories()[2].id));
      for (final size in const [Size(800, 360), Size(360, 800)]) {
        t.view.physicalSize = size * 2;
        await app.settle();
        expectAt(stories()[2].id);
        expect(pages().pixels, pages().viewportDimension * 2);
      }
      expect(t.takeException(), isNull);
    });
  });

  testWidgets('fits every shape and can be pressed', (t) async {
    await open(t);
    await app.everyShape(const ReaderPage(edition: today), 'reader_top');
    // A story that goes on.
    await app.everyShape(const ReaderPage(edition: '2026-12-21'), 'reader_new');
    // The longest headline, and the end of the first layer.
    final long = stories('2026-12-09').first;
    await app.everyShape(ReaderPage(edition: '2026-12-09', story: long.id), 'reader_long');
    await app.everyShape(const ReaderPage(edition: today), 'reader_bar', then: () => scrollTo(find.text(S.secWritten)));
    app.settings.writtenOpen = true;
    await app.everyShape(const ReaderPage(edition: '2026-12-21'), 'reader_written', then: () => scrollTo(find.text(S.secPoints)));
    await app.everyShape(const ReaderPage(edition: '2026-12-21'), 'reader_claims', then: () => scrollTo(find.text(S.secClaims)));
    app.settings.writtenOpen = false;
    await app.everyShape(const ReaderPage(edition: today), 'reader_end', then: () => scrollTo(find.text(S.storyNext)));
    await app.library.markRead(app.library.latest!, stories().first);
    await app.everyShape(
      ReaderPage(edition: today, story: stories().last.id),
      'reader_last',
      then: () => scrollTo(find.text(S.endStart)),
    );
    await app.everyShape(
      ReaderPage(edition: '2026-12-10', story: stories('2026-12-10')[4].id),
      'reader_sheet',
      then: () => app.tap(find.byType(StoryPager)),
    );
  });
}
