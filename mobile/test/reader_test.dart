import 'dart:convert';

import 'package:bcs_daily_news/core/bn.dart';
import 'package:bcs_daily_news/core/links.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/services/outside.dart' as outside;
import 'package:bcs_daily_news/ui/pages/quiz_page.dart';
import 'package:bcs_daily_news/ui/pages/reader_page.dart';
import 'package:bcs_daily_news/ui/widgets/bubble.dart';
import 'package:bcs_daily_news/ui/widgets/choice.dart';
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

/// The day before in the morning, when a story was corrected.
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

  /// The edition as the feed has it now, on the phone.
  Future<void> put(Json edition) async {
    await tester.runAsync(() async {
      final text = jsonEncode(edition);
      await app.boot.store.putEdition(Edition.fromJson(jsonDecode(text)), text);
      await app.library.refresh();
    });
    await tester.pump();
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
    await tester.ensureVisible(what);
    story().jumpTo((story().pixels - 300).clamp(0, story().maxScrollExtent));
    await tester.pump();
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
}
