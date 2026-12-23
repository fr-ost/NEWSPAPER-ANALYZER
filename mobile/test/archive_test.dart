import 'dart:async';
import 'dart:convert';

import 'package:bcs_daily_news/core/bn.dart';
import 'package:bcs_daily_news/core/search_text.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/library.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/store.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/ui/pages/archive_page.dart';
import 'package:bcs_daily_news/ui/pages/edition_page.dart';
import 'package:bcs_daily_news/ui/pages/reader_page.dart';
import 'package:bcs_daily_news/ui/shell.dart';
import 'package:bcs_daily_news/ui/theme.dart';
import 'package:bcs_daily_news/ui/widgets/headline.dart';
import 'package:bcs_daily_news/ui/widgets/marker_text.dart';
import 'package:bcs_daily_news/ui/widgets/paper.dart';
import 'package:bcs_daily_news/ui/widgets/search_hit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'support/app.dart';
import 'support/data.dart';

const page = Scaffold(body: ArchivePage());

const extraKey = '2026-12-21-m1';

/// The last subject of the row; no bundled story has it first.
const awards = 'awards_reports_indices';

/// The phone of someone who has used the app for a while: the bundled editions
/// and [older] ones, with the oldest [away] only in the feed's list, an extra
/// edition on the 21st, three quizzes done, and two stories read.
Future<TestApp> inUse(WidgetTester tester, {int older = 26, int away = 17}) async {
  final app = await TestApp.open(tester);
  final extra = {...seedEditions[4], 'key': extraKey, 'date': '2026-12-21', 'weekly': null, 'mcqs': <Object>[], 'stories': (seedEditions[4]['stories']! as List).take(2).toList()};
  final all = [jsonEncode(extra), ...archiveOf(14 + older)];
  app.host.publish(all, '2026-12-22T02:00:40Z');
  await tester.runAsync(() async {
    await app.boot.store.putEditions([for (final t in all.take(all.length - away)) (Edition.fromJson(jsonDecode(t)), t)]);
    await app.boot.store.putIndex(FeedIndex.fromJson(jsonDecode(utf8.decode(app.host.files['index.json']!))), meta: {});
    await app.library.refresh();
    for (final (key, right) in [('2026-12-21', 2), ('2026-12-20', 0), ('2026-12-18', 1)]) {
      final quiz = Quiz.daily((await app.library.edition(key))!)!;
      for (final (i, q) in quiz.questions.indexed) {
        await app.library.answer(quiz, q, i < right ? q.answer : (q.answer + 1) % 4);
      }
    }
    for (final (key, i) in [('2026-12-12', 0), ('2026-12-19', 1)]) {
      final e = (await app.library.edition(key))!;
      await app.library.markRead(e, e.stories[i]);
    }
  });
  return app;
}

/// A library that answers a search when the test says so.
class SlowLibrary extends Library {
  SlowLibrary(super.store, {super.clock});

  final asked = <({List<String> words, int limit, int offset, Completer<List<Hit>> answer})>[];

  @override
  Future<List<Hit>> search(List<String> words, {String? subject, int limit = 60, int offset = 0}) {
    final answer = Completer<List<Hit>>();
    asked.add((words: words, limit: limit, offset: offset, answer: answer));
    return answer.future;
  }

  /// What the store finds for the [i]th search.
  Future<void> give(WidgetTester tester, int i) async {
    final a = asked[i];
    a.answer.complete((await tester.runAsync(() => super.search(a.words, limit: a.limit, offset: a.offset)))!);
    await tester.idle();
    await tester.pump();
  }
}

void main() {
  final field = find.byType(TextField);
  final list = find.byType(CustomScrollView);
  final hits = find.byType(SearchHit);

  Finder choice(String name) => find.descendant(of: find.byType(SingleChildScrollView), matching: find.text(name));
  ScrollPosition scroll(WidgetTester tester) => tester.state<ScrollableState>(find.byType(Scrollable).first).position;
  String words(WidgetTester tester) => tester.widget<TextField>(field).controller!.text;
  String plain(String text) => text.replaceAll('\u00A0', ' ');

  /// The heading over the stories, or over the first month.
  String heading(WidgetTester tester) => tester.widgetList<PartHead>(find.byType(PartHead)).first.title;

  Future<void> type(TestApp app, String text) async {
    await app.tester.enterText(field, text);
    await app.settle();
  }

  Future<void> drag(TestApp app, double up) async {
    await app.tester.drag(list, Offset(0, -up));
    await app.settle();
  }

  String nameOf(String subject) => subjects.firstWhere((s) => s.id == subject).name;

  /// Taps a subject in the row, which is dragged to it, or "all" for none.
  Future<void> choose(TestApp app, String? subject) async {
    final it = choice(subject == null ? S.archAll : nameOf(subject));
    // Not dragUntilVisible, which would scroll the page as well.
    for (var i = 0; i < 20 && it.hitTestable().evaluate().isEmpty; i++) {
      await app.tester.drag(find.byType(SingleChildScrollView), Offset(subject == null ? 200 : -200, 0));
      await app.settle();
    }
    await app.tester.tap(it);
    await app.settle();
  }

  group('in every shape', () {
    testWidgets('the editions', (tester) async {
      final app = await inUse(tester);
      await app.everyShape(null, 'list', then: () => app.tap(find.text(S.tabArchive)));
    });

    testWidgets('a search', (tester) async {
      final app = await inUse(tester);
      await app.everyShape(page, 'search', then: () => type(app, 'রিজার্ভ'));
    });

    testWidgets('its other states, by day and with the largest text', (tester) async {
      final app = await inUse(tester);
      for (final (name, size, scale) in [('light', const Size(360, 800), 1.0), ('large', const Size(320, 640), 2.0)]) {
        await app.show(page, size: size, textScale: scale, bold: scale > 1);
        await choose(app, awards);
        await app.shot('subject_$name');
        await type(app, 'কখগঘঙ');
        await app.shot('none_$name');
        await tester.tap(find.byTooltip(S.archClear));
        await choose(app, null);
        await tester.scrollUntilVisible(find.text(bnMonthYear(DateTime.utc(2026, 11))), 400, scrollable: find.byType(Scrollable).first);
        await drag(app, 250);
        await app.shot('away_$name');
        expect(tester.takeException(), isNull, reason: name);
      }
    });
  });

  group('editions', () {
    testWidgets('a row says what its edition has, and opens it', (tester) async {
      final app = await inUse(tester);
      final semantics = tester.ensureSemantics();
      await app.show(page);
      String row(String day) {
        final node = tester.getSemantics(find.text(day));
        expect(node, isSemantics(isButton: true, hasTapAction: true));
        return plain(node.label);
      }

      expect(row('২১').split('\n'), ['সোমবার, ২১ ডিসেম্বর', app.library.info('2026-12-21')!.headlines.first, S.counts(2, 2), S.pracDone(2, 2)]);
      expect(find.text('২/২'), findsOneWidget);
      expect(find.text('০/২'), findsOneWidget);
      // Today's quiz isn't done yet: no score.
      expect(row('২২'), endsWith(S.counts(4, 2)));

      // The extra edition stands under its day's, without a day of its own.
      expect(find.text(S.todayExtra), findsOneWidget);
      expect(find.text('২১'), findsOneWidget);
      expect(tester.getTopLeft(find.text(S.todayExtra)).dy, greaterThan(tester.getTopLeft(find.text('২১')).dy));

      await tester.tap(find.text(app.library.info('2026-12-20')!.headlines.first));
      await app.settle();
      expect(tester.widget<EditionPage>(find.byType(EditionPage)).edition, '2026-12-20');
      app.go.home();
      await app.settle();

      await tester.tap(find.text(S.todayExtra));
      await app.settle();
      expect(tester.widget<EditionPage>(find.byType(EditionPage)).edition, extraKey);
      app.go.home();
      await app.settle();

      // Friday has the week's revision too. No line ends between ১টি and প্রশ্ন.
      await drag(app, 300);
      expect(row('১৮'), endsWith('${S.counts(4, 1)} · ${S.todayWeekly}\n${S.pracDone(1, 1)}'));
      expect(find.textContaining('১টি\u00A0প্রশ্ন\u00A0· '), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('its number of questions is that of the result beside it', (tester) async {
      final app = await inUse(tester);
      final fewer = {...seedEditions[1], 'mcqs': (seedEditions[1]['mcqs']! as List).take(1).toList()};
      await tester.runAsync(() async {
        await app.boot.store.putEditions([(Edition.fromJson(fewer), jsonEncode(fewer))]);
        await app.library.refresh();
      });
      await app.show(page);
      final semantics = tester.ensureSemantics();
      expect(plain(tester.getSemantics(find.text('২১')).label), endsWith('${S.counts(2, 2)}\n${S.pracDone(2, 2)}'));
      semantics.dispose();
    });

    testWidgets('one that is not on the phone says so', (tester) async {
      final app = await inUse(tester);
      await app.show(page);
      expect(find.byIcon(Icons.cloud_download_outlined), findsNothing);
      expect(find.text(S.archOnPhone(24)), findsOneWidget);
      expect(find.text(S.editions(23)), findsOneWidget);
      // The oldest on the phone is that of the 30th, and below it they are not.
      final first = find.text('২৯');
      await tester.scrollUntilVisible(first, 400, scrollable: find.byType(Scrollable).first);
      await app.settle();
      expect(tester.getTopLeft(find.byIcon(Icons.cloud_download_outlined).first).dy, greaterThan(tester.getTopLeft(first).dy));
      expect(find.bySemanticsLabel(RegExp(S.archAway)), findsWidgets);
      await tester.tap(first);
      await app.settle();
      expect(tester.widget<EditionPage>(find.byType(EditionPage)).edition, '2026-11-29');
    });

    testWidgets('one the list names without a headline has its day for one', (tester) async {
      final app = await TestApp.open(tester);
      await tester.runAsync(() async {
        final index = {
          'schema': 1,
          'updated_at': '2026-12-22T02:00:40Z',
          'latest': '2026-12-22',
          'editions': [
            {'key': '2026-12-23', 'date': '2026-12-23', 'stories': 3, 'mcqs': 0, 'weekly': false, 'headlines': <Object>[]},
          ],
        };
        await app.boot.store.putIndex(FeedIndex.fromJson(index), meta: {});
        await app.library.refresh();
      });
      await app.show(page);
      await tester.tap(find.text('২৩ ডিসেম্বরের সংখ্যা'));
      await app.settle();
      expect(tester.widget<EditionPage>(find.byType(EditionPage)).edition, '2026-12-23');
    });

    testWidgets('without any there is a way to get them', (tester) async {
      final app = await TestApp.open(tester, without: 14);
      await app.show(page);
      expect(field, findsNothing);
      app.host.down = true;
      await app.tap(find.text(S.btnRetry));
      expect(find.text(S.errNetwork), findsOneWidget);
      app.host.down = false;
      await app.tap(find.text(S.btnRetry));
      expect(find.text(S.errServer), findsOneWidget);
      app.host.publish(seedTexts, '2026-12-22T02:00:40Z');
      await tester.tap(find.text(S.btnRetry));
      await tester.pump();
      expect(find.text(S.todaySyncing), findsOneWidget);
      await app.waitFor(() => !app.boot.sync.running);
      expect(feedText(seedEditions.first.headline), findsOneWidget);
      expect(field, findsOneWidget);
    });

    testWidgets('on a full phone it says why none are there', (tester) async {
      final app = await TestApp.open(tester, without: 14);
      await app.show(page);
      app.host.publish(seedTexts, '2026-12-22T02:00:40Z');
      await tester.runAsync(app.boot.store.close);
      await app.tap(find.text(S.btnRetry));
      expect(find.text(S.errSpace), findsOneWidget);
    });
  });

  group('the search finds', () {
    testWidgets('a report again, however its words are typed', (tester) async {
      final app = await TestApp.open(tester);
      await app.show(page);
      // Each line: words that must find the same, and an edition that has them.
      final same = [
        (['রিজার্ভ', 'রিজার্ভ ', '  রিজার্ভ,'], '2026-12-12'),
        (['৫৩ শতাংশ', '53 শতাংশ', 'শতাংশ ৫৩'], '2026-12-22'),
        (['বিলি\u09DFন ডলার', 'বিলি\u09AF\u09BCন ডলার'], '2026-12-12'),
        (['১০,১২১', '10121', '10,121', '১০১২১'], '2026-12-09'),
        (['পদ্মা ব্যাংক', 'ব্যাংক পদ্মা'], '2026-12-21'),
        (['সরকারি', 'সরকারী'], '2026-12-22'),
        (['রপ্তানি', 'রপ্তানী'], '2026-12-17'),
        (['বাণিজ্য', 'বানিজ্য'], '2026-12-18'),
        (['wfp', 'WFP'], '2026-12-22'),
      ];
      for (final (queries, edition) in same) {
        final found = [for (final h in await app.found(queries.first)) h.edition];
        expect(found, contains(edition), reason: queries.first);
        String? first;
        for (final q in queries) {
          await type(app, q);
          expect(heading(tester), S.archFound(found.length), reason: q);
          final shown = [for (final h in tester.widgetList<SearchHit>(hits)) h.hit.edition];
          expect(shown, found.take(shown.length), reason: q);
          first ??= tester.widget<SearchHit>(hits.first).hit.headline;
          expect(tester.widget<SearchHit>(hits.first).hit.headline, first, reason: q);
        }
      }
    });

    testWidgets('and shows where the words are', (tester) async {
      final app = await TestApp.open(tester);
      await app.show(page);
      List<String> marked(Finder row) => [
        for (final m in tester.widgetList<MarkerText>(find.descendant(of: row, matching: find.byType(MarkerText))))
          for (final s in m.spans!) m.text.substring(s.start, s.end),
      ];
      Finder hit(String edition) => find.byWidgetPredicate((w) => w is SearchHit && w.hit.edition == edition);

      await type(app, 'রিজার্ভ');
      // In the headline: marked there, and no more is needed.
      expect(marked(hit('2026-12-12')), ['রিজার্ভ']);
      expect(find.descendant(of: hit('2026-12-12'), matching: find.byType(MarkerText)), findsOneWidget);
      // Only in the text: a line of it, with the whole of the last letter.
      expect(marked(hit('2026-12-19')), ['রিজার্ভে']);
      expect(find.descendant(of: hit('2026-12-19'), matching: find.textContaining('…')), findsOneWidget);

      // One word in the headline, the other in the text: both are shown.
      await type(app, 'রিজার্ভ বিপিএম৬');
      expect(marked(hit('2026-12-12')), containsAll(['রিজার্ভ', 'বিপিএম৬']));
    });

    testWidgets('stories of a subject, also one that is not their first', (tester) async {
      final app = await TestApp.open(tester);
      await app.show(page);
      await choose(app, awards);
      final shown = tester.widgetList<SearchHit>(hits).toList();
      expect([for (final h in shown) h.hit.edition], ['2026-12-14', '2026-12-10']);
      expect(heading(tester), S.counts(2, 0));
      // The row names the subject that was chosen, or the reader would wonder.
      expect(find.textContaining(' · ${nameOf(awards)}'), findsNWidgets(2));
      // Without marks the headline's lines are chosen as they are elsewhere.
      expect(find.byType(Headline), findsNWidgets(2));

      // Words as well: both must fit.
      await type(app, 'ম্যালেরিয়া');
      expect(tester.widget<SearchHit>(hits).hit.edition, '2026-12-10');
      await choose(app, null);
      expect(hits, findsWidgets);
      expect(find.textContaining(' · ${nameOf(awards)}'), findsNothing);
    });

    testWidgets('nothing, and says what to try', (tester) async {
      final app = await TestApp.open(tester);
      await app.show(page);
      await type(app, 'কখগঘঙ');
      expect(find.text(S.archNone), findsOneWidget);
      expect(find.text(S.archNoneHelp), findsOneWidget);
      expect(find.text(S.archInAll), findsNothing);
      await type(app, 'Trump');
      expect(find.text(S.archNoneLatin), findsOneWidget);
      expect(find.text(S.archNoneHelp), findsNothing);

      // The words are there, but in other subjects.
      await choose(app, awards);
      await type(app, 'রিজার্ভ');
      expect(find.text(S.archNone), findsOneWidget);
      await tester.tap(find.text(S.archInAll));
      await app.settle();
      expect(heading(tester), S.archFound((await app.found('রিজার্ভ')).length));
      expect(words(tester), 'রিজার্ভ');
      // The row of subjects is back at its start and shows the choice.
      expect(choice(S.archAll).hitTestable(), findsOneWidget);
    });

    testWidgets('more than sixty, a part at a time', (tester) async {
      final app = await inUse(tester, older: 60, away: 0);
      final total = (await app.found('ডলার')).length;
      expect(total, inExclusiveRange(61, 120));
      final slow = SlowLibrary(app.boot.store, clock: () => app.now);
      await tester.runAsync(slow.load);
      await app.show(ChangeNotifierProvider<Library>.value(value: slow, child: page));
      await type(app, 'ডলার');
      await slow.give(tester, 0);
      expect(heading(tester), S.archFoundMore(60));
      expect(slow.asked, hasLength(1));
      // Near the end the next ones are asked for, once.
      while (slow.asked.length == 1) {
        await drag(app, 600);
      }
      await drag(app, 50);
      expect((slow.asked.length, slow.asked.last.offset), (2, 60));
      final before = scroll(tester).pixels;
      await slow.give(tester, 1);
      expect(scroll(tester).pixels, before);
      expect(heading(tester), S.archFound(total));
      await tester.fling(list, const Offset(0, -9000), 9000);
      await app.settle();
      await drag(app, 9000);
      expect(slow.asked, hasLength(2));
      final last = (await app.found('ডলার')).last;
      expect(tester.widgetList<SearchHit>(hits).last.hit.story, last.story);

      // More of what is no longer searched for changes nothing.
      await type(app, 'টাকা');
      await slow.give(tester, 2);
      expect(heading(tester), S.archFoundMore(60));
      while (slow.asked.length == 3) {
        await drag(app, 600);
      }
      await type(app, 'রিজার্ভ');
      await slow.give(tester, 4);
      final reserve = (await app.found('রিজার্ভ')).length;
      expect(heading(tester), S.archFound(reserve));
      await slow.give(tester, 3);
      expect(heading(tester), S.archFound(reserve));
    });

    testWidgets('the same place again, also past the first sixty', (tester) async {
      final app = await inUse(tester, older: 60, away: 0);
      await app.show(page);
      await type(app, 'বাংলাদেশ');
      // To a place that is further down than the editions reach.
      while (scroll(tester).pixels < 9000) {
        scroll(tester).jumpTo(scroll(tester).pixels + 1500);
        await app.settle();
      }
      final place = scroll(tester).pixels, first = tester.widget<SearchHit>(hits.first).hit;
      await tester.restartAndRestore();
      await app.settle();
      expect(scroll(tester).pixels, place);
      expect(tester.widget<SearchHit>(hits.first).hit.headline, first.headline);
      expect(tester.widget<SearchHit>(hits.first).hit.edition, first.edition);
    });
  });

  group('answers', () {
    Future<SlowLibrary> slowly(TestApp app) async {
      final slow = SlowLibrary(app.boot.store, clock: () => app.now);
      await app.tester.runAsync(slow.load);
      await app.show(ChangeNotifierProvider<Library>.value(value: slow, child: page));
      return slow;
    }

    testWidgets('that come late or in the wrong order do no harm', (tester) async {
      final app = await TestApp.open(tester);
      final slow = await slowly(app);

      // One question for a word, not one for each of its letters.
      for (final part in ['রি', 'রিজা', 'রিজার্ভ']) {
        await tester.enterText(field, part);
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(slow.asked, isEmpty);
      await tester.pump(const Duration(milliseconds: 100));
      expect(slow.asked.single.words, ['রিজার্ভ']);

      // The answer to the newer question comes first, and stays.
      await type(app, 'পদ্মা ব্যাংক');
      await slow.give(tester, 1);
      expect(heading(tester), S.archFound(2));
      await slow.give(tester, 0);
      expect(heading(tester), S.archFound(2));
      expect(tester.widget<SearchHit>(hits.first).words, ['পদ্মা', 'ব্যাংক']);

      // One that comes after the search was left is of no use any more.
      await type(app, 'ডলার');
      await tester.tap(find.byTooltip(S.archClear));
      await tester.pump();
      expect(hits, findsNothing);
      await slow.give(tester, 2);
      expect(hits, findsNothing);
      expect(heading(tester), bnMonthYear(DateTime.utc(2026, 12)));

      // The keyboard's own button doesn't wait.
      await tester.enterText(field, 'ডলার');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(slow.asked, hasLength(4));

      // Nor does one harm that comes after the page has gone.
      await app.show(const Scaffold());
      await slow.give(tester, 3);
      expect(tester.takeException(), isNull);
    });

    testWidgets('that fail can be asked for again', (tester) async {
      final app = await TestApp.open(tester);
      final slow = await slowly(app);
      await type(app, 'রিজার্ভ');
      slow.asked.last.answer.completeError(StateError('the disk is gone'));
      await tester.idle();
      await tester.pump();
      expect(tester.takeException(), isStateError);
      expect(find.text(S.errPart), findsOneWidget);
      await tester.tap(find.text(S.btnRetry));
      await tester.pump();
      await slow.give(tester, 1);
      expect(heading(tester), S.archFound((await app.found('রিজার্ভ')).length));
    });

    testWidgets('are renewed when an edition comes', (tester) async {
      final app = await TestApp.open(tester, without: 11);
      await app.show(page);
      await type(app, 'রিজার্ভ');
      final before = await app.found('রিজার্ভ');
      expect(before, isNotEmpty);
      expect(heading(tester), S.archFound(before.length));
      await tester.runAsync(() async {
        await fill(app.boot.store);
        await app.library.refresh();
      });
      await app.settle();
      final after = await app.found('রিজার্ভ');
      expect(after.length, greaterThan(before.length));
      expect(heading(tester), S.archFound(after.length));
      expect(tester.widget<SearchHit>(hits.first).hit.edition, after.first.edition);
      expect(after.first.edition.compareTo(before.first.edition), isPositive);
      await tester.tap(find.byTooltip(S.archClear));
      await app.settle();
      expect(find.text(S.editions(14)), findsOneWidget);
    });
  });

  testWidgets('a story opens, and is read when the reader comes back', (tester) async {
    final app = await TestApp.open(tester);
    final semantics = tester.ensureSemantics();
    await app.show(page);
    await type(app, 'রিজার্ভ');
    final e = (await tester.runAsync(() => app.library.edition('2026-12-12')))!, headline = feedText(e.stories.first.headline);
    Color? colour() => tester.widget<Text>(headline).style!.color;
    expect(colour(), Palette.light.ink);
    expect(tester.getSemantics(headline).label, startsWith('${bnDate(e.date)}, '));

    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(headline);
    await app.settle();
    final reader = tester.widget<ReaderPage>(find.byType(ReaderPage));
    expect((reader.edition, reader.story), (e.key, e.stories.first.id));
    expect(tester.testTextInput.isVisible, isFalse);

    await tester.runAsync(() => app.library.markRead(e, e.stories.first));
    app.go.home();
    await app.settle();
    // The search is as it was, and no keyboard comes up over it.
    expect(words(tester), 'রিজার্ভ');
    expect(tester.testTextInput.isVisible, isFalse);
    expect(colour(), Palette.light.ink2);
    expect(tester.getSemantics(headline).label, startsWith(S.a11yWasRead));
    semantics.dispose();
  });

  testWidgets('the field stays where it is, whatever comes under it', (tester) async {
    final app = await inUse(tester);
    double place() => tester.getTopLeft(field).dy;

    /// The newest story for [query] stands right under the heading.
    Future<void> fromTheFirst(String query) async {
      expect(tester.widget<SearchHit>(hits.first).hit.story, (await app.found(query)).first.story);
      expect(tester.getTopLeft(hits.first).dy, closeTo(tester.getBottomLeft(find.byType(PartHead).first).dy, 0.01));
    }

    for (final (size, scale, still) in [(const Size(360, 800), 1.0, false), (const Size(320, 640), 2.0, true)]) {
      await app.show(page, size: size, textScale: scale, still: still);
      final under = place();
      await choose(app, 'international_affairs');
      expect(hits, findsWidgets);
      expect(place(), under);
      await choose(app, null);
      expect((place(), scroll(tester).pixels), (under, 0));

      // From the top of the page, and from far down in it.
      for (final far in [0.0, 1500.0]) {
        if (far > 0) await drag(app, far);
        // The keyboard takes much of the page, so the title goes.
        await tester.showKeyboard(field);
        await app.settle();
        final top = place(), editions = scroll(tester).pixels;
        expect(top, 24 + 6);
        Future<void> stays(String what, Future<void> Function() act) async {
          await act();
          expect(place(), top, reason: '$what, from $far');
        }

        await stays('results', () => type(app, 'ডলার'));
        await fromTheFirst('ডলার');
        await drag(app, 900);
        await stays('other results', () => type(app, 'রিজার্ভ'));
        await fromTheFirst('রিজার্ভ');
        await stays('nothing found', () => type(app, 'কখগঘঙ'));
        await stays('a subject', () => choose(app, 'international_affairs'));
        await stays('all subjects', () => choose(app, null));
        await stays('no words', () async {
          await tester.tap(find.byTooltip(S.archClear));
          await app.settle();
        });
        // Back at the edition where the search began.
        expect(scroll(tester).pixels, editions, reason: 'from $far');
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('over the keyboard there is room for what was found', (tester) async {
    final app = await inUse(tester);
    for (final (name, size, scale, keys) in [('light', const Size(360, 800), 1.0, 300.0), ('narrow', const Size(320, 568), 1.15, 250.0), ('large', const Size(320, 640), 2.0, 260.0)]) {
      await app.show(page, size: size, textScale: scale);
      await tester.tap(field);
      await tester.pump(const Duration(milliseconds: 50));
      tester.view.viewInsets = FakeViewPadding(bottom: keys * 2);
      await type(app, 'রিজার্ভ');
      final headline = feedText(tester.widget<SearchHit>(hits.first).hit.headline);
      expect(tester.getTopLeft(headline).dy + 60, lessThan(size.height - keys), reason: name);
      await app.shot('keyboard_$name');
      tester.view.resetViewInsets();
    }
  });

  testWidgets('back leaves the search first, then the tab', (tester) async {
    final app = await inUse(tester);
    await app.show(null);
    await app.tap(find.text(S.tabArchive));
    ShellTab tab() => tester.state<ShellState>(find.byType(Shell)).tab;
    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await app.settle();
    }

    await choose(app, 'economy');
    await type(app, 'রিজার্ভ');
    expect(hits, findsWidgets);
    await back();
    expect((tab(), words(tester)), (ShellTab.archive, ''));
    expect(hits, findsNothing);
    expect(find.text(S.editions(23)), findsOneWidget);
    expect(choice(S.archAll).hitTestable(), findsOneWidget);
    // Signs alone find nothing, but they are in the field.
    await type(app, '?');
    expect(hits, findsNothing);
    await back();
    expect((tab(), words(tester)), (ShellTab.archive, ''));
    await back();
    expect(tab(), ShellTab.today);
  });

  testWidgets('the keyboard makes way for the list and for another tab', (tester) async {
    final app = await inUse(tester);
    await app.show(null);
    await app.tap(find.text(S.tabArchive));
    bool keyboard() => tester.testTextInput.isVisible;
    await tester.tap(field);
    await app.settle();
    expect(keyboard(), isTrue);
    // A long text is dragged along in the field to see its beginning.
    await type(app, 'রিজার্ভ ${'ডলার ' * 15}');
    final inField = tester.state<ScrollableState>(find.descendant(of: field, matching: find.byType(Scrollable))).position, end = inField.pixels;
    await tester.drag(field, const Offset(150, 0));
    await app.settle();
    expect(inField.pixels, lessThan(end));
    expect(keyboard(), isTrue);
    await type(app, 'ডলার');
    await drag(app, 300);
    expect(keyboard(), isFalse);
    expect(words(tester), 'ডলার');

    await tester.tap(field);
    await app.settle();
    await tester.tap(find.text(S.tabMe));
    await app.settle();
    expect(keyboard(), isFalse);
    await tester.tap(find.text(S.tabArchive));
    await app.settle();
    expect(keyboard(), isFalse);
    expect(words(tester), 'ডলার');
  });

  testWidgets('all is as it was when the phone had ended the app', (tester) async {
    final app = await inUse(tester);
    await app.show(null);
    await app.tap(find.text(S.tabArchive));
    await drag(app, 900);
    final editions = scroll(tester).pixels;
    await tester.restartAndRestore();
    await app.settle();
    expect(scroll(tester).pixels, editions);

    // In a search, some way down.
    await type(app, 'ডলার');
    await drag(app, 700);
    final place = scroll(tester).pixels, first = tester.widget<SearchHit>(hits.first).hit.headline;
    expect(place, greaterThan(500));
    await tester.restartAndRestore();
    await app.settle();
    expect((words(tester), scroll(tester).pixels), ('ডলার', place));
    expect(tester.widget<SearchHit>(hits.first).hit.headline, first);
    // The way back to the editions is still known.
    await tester.tap(find.byTooltip(S.archClear));
    await app.settle();
    expect(scroll(tester).pixels, editions);

    // In a subject whose name is far along the row.
    await choose(app, awards);
    await tester.restartAndRestore();
    await app.settle();
    expect(heading(tester), S.counts(3, 0));
    expect(choice(nameOf(awards)).hitTestable(), findsOneWidget);
  });

  group('the piece of a text', () {
    String? piece(List<String> texts, String query, {List<String>? missing, int lead = 14}) => pieceOf(texts, missing: missing ?? searchWords(query), words: searchWords(query), lead: lead);

    test('begins at a word, not long before the one that was found', () {
      expect(piece(['ঢাকা শহরে নতুন মেট্রোরেল চালু হয়েছে'], 'মেট্রোরেল'), '…শহরে নতুন মেট্রোরেল চালু হয়েছে');
      expect(piece(['ঢাকা শহরে নতুন মেট্রোরেল চালু হয়েছে'], 'মেট্রোরেল', lead: 0), '…মেট্রোরেল চালু হয়েছে');
      expect(piece(['মেট্রোরেল চালু'], 'মেট্রোরেল'), 'মেট্রোরেল চালু');
      // Inside a word, where there is no space for long.
      expect(piece(['${'ক' * 40}খগ ঘ'], 'খগ'), '${'ক' * 40}খগ ঘ');
      expect(piece(['ঘ ${'ক' * 40}খগ ঘ'], 'খগ'), '…${'ক' * 40}খগ ঘ');
    });

    test('is where the words stand together', () {
      final texts = ['এখানে শুধু ব্যাংক আছে, আর কিছু নেই', 'পরে একীভূত হলো পদ্মা ব্যাংক'];
      expect(piece(texts, 'পদ্মা ব্যাংক'), endsWith('পদ্মা ব্যাংক'));
      expect(piece(texts, 'ব্যাংক'), startsWith('এখানে'));
    });

    test('is a line of whole letters', () {
      expect(piece(['এক\nদুই'], 'দুই'), 'এক দুই');
      final long = piece(['ক' * 20, 'মূল কথা ${'ক্ষ্মী ' * 200}'], 'মূল')!;
      expect(piece(['${'অ ' * 20}মূল ${'ক্ষ্মী' * 200}'], 'মূল')!.characters.length, lessThanOrEqualTo(201));
      expect(long, startsWith('মূল'));
    });

    test('is not there when the word is not', () {
      expect(piece(['ঢাকা'], 'খুলনা'), isNull);
      expect(piece([], 'খুলনা'), isNull);
    });

    test('has whole letters marked, and no sign after the last', () {
      String marks(String text, String query) => [for (final s in marksIn(text, searchWords(query))) text.substring(s.start, s.end)].join('|');
      expect(marks('রিজার্ভের কথা', 'রিজার্ভ'), 'রিজার্ভে');
      expect(marks('কমেছে রিজার্ভ।', 'রিজার্ভ'), 'রিজার্ভ');
      expect(marks('৪৬,০১৯ কোটি', '46019'), '৪৬,০১৯');
      expect(marks('', 'ক'), '');
    });
  });
}

extension on Map<String, Object?> {
  String get headline => ((this['stories']! as List).first as Map)['headline']! as String;
}

extension on TestApp {
  /// All that the phone has for [query].
  Future<List<Hit>> found(String query) async => (await tester.runAsync(() => library.search(searchWords(query), limit: 1000)))!;
}
