import 'package:bcs_daily_news/core/bn.dart';
import 'package:bcs_daily_news/core/links.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/store.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/domain/streak.dart';
import 'package:bcs_daily_news/ui/pages/about_page.dart';
import 'package:bcs_daily_news/ui/pages/developer_page.dart';
import 'package:bcs_daily_news/ui/pages/me_page.dart';
import 'package:bcs_daily_news/ui/pages/saved_page.dart';
import 'package:bcs_daily_news/ui/pages/settings_page.dart';
import 'package:bcs_daily_news/ui/widgets/bare_number.dart';
import 'package:bcs_daily_news/ui/widgets/bubble.dart';
import 'package:bcs_daily_news/ui/widgets/month_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app.dart';
import 'support/away.dart';
import 'support/data.dart';

/// The page as a tab shows it.
const _page = Scaffold(body: MePage());

DateTime _d(String day) => parseDay(day)!;

/// The clock in Dhaka: `_dhaka('2026-12-22 07:59')`.
DateTime _dhaka(String at) => DateTime.parse('${at.replaceFirst(' ', 'T')}:00Z').subtract(dhakaOffset);

/// Whether the arrow can be pressed. One that can't stays where it is, unseen,
/// so that TalkBack keeps its place.
bool _leads(WidgetTester tester, Finder arrow) {
  final button = tester.widget<IconButton>(find.ancestor(of: arrow, matching: find.byType(IconButton)));
  expect(button.disabledColor, Colors.transparent);
  return button.onPressed != null;
}

/// Counts [days] for the reader.
Future<void> _count(TestApp app, List<String> days) => app.tester.runAsync(() async {
  for (final d in days) {
    await app.boot.store.putDay(d);
  }
  await app.library.load();
});

/// The month as it is drawn, a letter to a day: x filled, o a ring, T the
/// pen's ring around the day itself, a dot for only the number.
String _sheet(WidgetTester tester) {
  Iterable<T> all<T extends Widget>() => tester.widgetList<T>(find.descendant(of: find.byType(MonthSheet), matching: find.byType(T)));
  final looks = {for (final b in all<Bubble>()) b.label: b.mark == Mark.filled ? 'x' : 'o', for (final n in all<BareNumber>()) n.number: n.ringed ? 'T' : '.'};
  return [for (var day = 1; day <= looks.length; day++) looks[bnDigits(day)]].join();
}

/// A quiz of [day] that asks so many questions of each subject.
Quiz _quizOf(String day, Map<String, int> subjects) {
  final like = ((seedEditions.last['mcqs']! as List).first as Map).cast<String, Object?>();
  return Quiz.daily(
    Edition.fromJson({
      ...seedEditions.last,
      'key': day,
      'date': day,
      'mcqs': [
        for (final MapEntry(key: id, value: n) in subjects.entries)
          for (var i = 0; i < n; i++)
            {
              ...like,
              'question': '$id $i',
              'subject': {'id': id, 'name': id},
            }, //
      ],
    }),
  )!;
}

/// Answers all of [quiz]: the first [right] of each subject right, then
/// [left] left blank, the others wrong.
Future<void> _answer(TestApp app, Quiz quiz, {int right = 1000, int left = 0}) => app.tester.runAsync(() async {
  final seen = <String, int>{};
  for (final q in quiz.questions) {
    final n = seen[q.subject.id] = (seen[q.subject.id] ?? 0) + 1;
    await app.library.answer(
      quiz,
      q,
      n <= right
          ? q.answer
          : n <= right + left
          ? blank
          : (q.answer + 1) % q.options.length,
    );
  }
});

void main() {
  group('the first day', () {
    DateTime first(String use, {Set<String> days = const {}, String? oldest = '2026-12-09'}) =>
        firstDayOf(days, firstUse: _d(use), today: _d('2026-12-22'), oldest: oldest == null ? null : _d(oldest));

    test('is that of the first use', () {
      expect(first('2026-12-15'), _d('2026-12-15'));
      expect(first('2026-12-22'), _d('2026-12-22'));
      expect(first('2026-12-15', days: {'2026-12-20'}), _d('2026-12-15'));
      expect(first('2026-12-15', oldest: null), _d('2026-12-15'));
    });

    test('or a day before it that counts', () => expect(first('2026-12-15', days: {'2026-12-20', '2026-12-11', '2026-12-13'}), _d('2026-12-11')));

    test('but not the year 1970, nor a day to come', () {
      expect(first('1970-01-01'), _d('2026-12-09'));
      expect(first('2027-03-01'), _d('2026-12-22'));
      expect(first('2027-03-01', days: {'2026-12-20'}), _d('2026-12-20'));
      // A phone without its battery's memory may start in 2015, too.
      expect(first('2026-12-15', days: {'2015-01-02', '2026-12-13'}), _d('2026-12-13'));
      expect(first('2026-12-15', days: {'1970-01-01'}), _d('2026-12-15'));
    });
  });

  group('the month as a sheet', () {
    testWidgets('shows what was done, what was left out, and nothing before the first use or to come', (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await TestApp.open(tester, now: _dhaka('2026-12-10 09:00'));
      app.now = _dhaka('2026-12-22 09:00');
      // The last one is of a time when the phone's clock ran ahead.
      await _count(app, ['2026-12-10', '2026-12-11', '2026-12-13', '2026-12-20', '2026-12-21', '2026-12-25']);
      await app.show(_page);
      expect(find.text('ডিসেম্বর ২০২৬'), findsOneWidget);
      expect(
        _sheet(tester),
        '.........'
        'xxox'
        'oooooo'
        'xx'
        'T'
        '.........',
      );
      // One sentence for the whole sheet, and no number by itself.
      final said = tester.getSemantics(find.byType(MonthSheet));
      expect(said.label, S.a11yMonth('ডিসেম্বর ২০২৬', 13, 5));
      expect(said.childrenCount, 0);
      expect(find.bySemanticsLabel(bnDigits(11)), findsNothing);
      semantics.dispose();
    });

    testWidgets('leaves out the days on which no edition came out, unless they count', (tester) async {
      final app = await TestApp.open(tester, now: _dhaka('2026-12-10 09:00'), without: 14);
      app.now = _dhaka('2026-12-22 09:00');
      const gaps = ['2026-12-14', '2026-12-15', '2026-12-18'];
      app.host.publish([
        for (final (i, t) in seedTexts.indexed)
          if (!gaps.contains(seedEditions[i]['key'])) t,
      ], '2026-12-22T02:00:40Z');
      await tester.runAsync(app.boot.sync.run);
      await _count(app, ['2026-12-12', '2026-12-13', for (var d = 16; d <= 21; d++) '2026-12-$d']);
      await app.show(_page);
      expect(
        _sheet(tester),
        '.........'
        'oo'
        'xx'
        '..'
        'xxxxxx'
        'T'
        '.........',
      );
      // The run goes on over them.
      expect(find.text(S.streakNow(8)), findsOneWidget);
    });

    testWidgets('turns to the next day at eight in the morning, also while it is looked at', (tester) async {
      final app = await TestApp.open(tester, now: _dhaka('2026-12-19 09:00'), without: 1);
      app.now = _dhaka('2026-12-22 05:30');
      await _count(app, ['2026-12-19', '2026-12-20']);
      await app.show(_page);
      expect(
        _sheet(tester),
        '..................'
        'xx'
        'T'
        '..........',
      );
      expect(find.textContaining(S.streakPendingLate), findsOneWidget);

      // A timer may come a little before the phone's clock.
      app.now = _dhaka('2026-12-22 07:59');
      await tester.pump(const Duration(hours: 2, minutes: 30));
      expect(
        _sheet(tester),
        '..................'
        'xx'
        'T'
        '..........',
      );
      app.now = _dhaka('2026-12-22 08:00');
      await tester.pump(const Duration(minutes: 1));
      expect(
        _sheet(tester),
        '..................'
        'xx'
        'o'
        'T'
        '.........',
      );
      expect(find.text(S.streakZero), findsOneWidget);
      // And again the next morning.
      app.now = _dhaka('2026-12-23 08:00');
      await tester.pump(const Duration(days: 1));
      expect(
        _sheet(tester),
        '..................'
        'xx'
        'oo'
        'T'
        '........',
      );
    });

    testWidgets('has turned when the reader comes back after eight, though the phone slept', (tester) async {
      final app = await TestApp.open(tester);
      await app.show(_page);
      expect(_sheet(tester), '${'.' * 21}T${'.' * 9}');
      await away(app, () => app.now = _dhaka('2026-12-23 08:00'));
      expect(_sheet(tester), '${'.' * 21}oT${'.' * 8}');
      // The clock is set for the next morning, and only for that.
      app.now = _dhaka('2026-12-24 08:00');
      await tester.pump(const Duration(days: 1));
      expect(_sheet(tester), '${'.' * 21}ooT${'.' * 7}');
      await app.show(const Scaffold());
      await away(app);
      expect(tester.takeException(), isNull);
    });

    testWidgets('is filled in when the day is done, and its words with it', (tester) async {
      final app = await TestApp.open(tester);
      await app.show(_page);
      expect(
        _sheet(tester),
        '.....................'
        'T'
        '.........',
      );
      expect(find.text(S.streakZero), findsOneWidget);
      expect(find.text(S.meBySubjectEmpty), findsOneWidget);
      expect(find.text(S.meQuizzes(1)), findsNothing);
      final quiz = Quiz.daily(app.library.latest!)!;
      await _answer(app, quiz);
      await app.settle();
      expect(
        _sheet(tester),
        '.....................'
        'x'
        '.........',
      );
      expect(find.text(S.streakFirst), findsOneWidget);
      expect(find.text(S.meQuizzes(1)), findsOneWidget);
      expect(find.text(S.meRight(quiz.questions.length, quiz.questions.length)), findsOneWidget);
      // The scores are there too: they are written after the page is told.
      expect(find.text(S.meBySubjectEmpty), findsNothing);
      expect(find.text(quiz.questions.first.subject.name), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('goes from the first month to this one, and stays where it was', (tester) async {
      final app = await TestApp.open(tester, now: _dhaka('2026-11-28 09:00'));
      app.now = _dhaka('2026-12-22 09:00');
      await _count(app, ['2026-11-28']);
      await app.show(_page);
      final back = find.byTooltip(S.mePrevMonth), on = find.byTooltip(S.meNextMonth);
      expect(_leads(tester, on), isFalse);
      final middle = tester.getCenter(find.text('ডিসেম্বর ২০২৬')).dx;
      await app.tap(back);
      expect(
        _sheet(tester),
        '...........................'
        'xoo',
      );
      expect(_leads(tester, back), isFalse);
      expect(tester.getCenter(find.text('নভেম্বর ২০২৬')).dx, middle);
      await tester.restartAndRestore();
      await app.settle();
      expect(find.text('নভেম্বর ২০২৬'), findsOneWidget);
      await app.tap(on);
      expect(find.text('ডিসেম্বর ২০২৬'), findsOneWidget);
      expect(_leads(tester, on), isFalse);
    });

    testWidgets('has nothing to turn to for a reader of this month, whatever the phone\'s clock once said', (tester) async {
      final app = await TestApp.open(tester, now: _dhaka('1970-01-01 09:00'));
      app.now = _dhaka('2026-12-22 09:00');
      await app.show(_page);
      expect(
        _sheet(tester),
        '........'
        'ooooooooooooo'
        'T'
        '.........',
      );
      expect(_leads(tester, find.byTooltip(S.mePrevMonth)), isFalse);
      expect(_leads(tester, find.byTooltip(S.meNextMonth)), isFalse);
    });

    testWidgets('turns with the year by itself', (tester) async {
      final app = await TestApp.open(tester, now: _dhaka('2027-01-01 02:00'));
      await app.show(_page);
      expect(find.text('ডিসেম্বর ২০২৬'), findsOneWidget);
      expect(
        _sheet(tester),
        '..............................'
        'T',
      );
      app.now = _dhaka('2027-01-01 08:00');
      await tester.pump(const Duration(hours: 6));
      expect(find.text('জানুয়ারি ২০২৭'), findsOneWidget);
      expect(
        _sheet(tester),
        'T'
        '..............................',
      );
      await app.tap(find.byTooltip(S.mePrevMonth));
      expect(
        _sheet(tester),
        '..............................'
        'o',
      );
    });

    testWidgets('has a column to a weekday, from Saturday, whatever the month and the text size', (tester) async {
      final app = await TestApp.open(tester);
      for (final (month, scale) in [('2026-08', 1.0), ('2026-12', 1.0), ('2027-01', 2.0), ('2027-02', 1.0), ('2028-02', 1.0), ('2027-05', 2.0)]) {
        final start = _d('$month-01'), last = DateTime.utc(start.year, start.month + 1, 0).day;
        await app.show(
          Scaffold(
            body: MonthSheet(month: start, today: _d('2029-01-01'), first: start, days: const {}, without: const {}),
          ),
          size: const Size(320, 640),
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
        final columns = [
          for (final day in const ['শনি', 'রবি', 'সোম', 'মঙ্গল', 'বুধ', 'বৃহ', 'শুক্র']) tester.getCenter(find.text(day)).dx,
        ];
        expect(columns, [...columns]..sort());
        final bubbles = {for (final e in find.byType(Bubble).evaluate()) (e.widget as Bubble).label: e.renderObject! as RenderBox};
        expect(bubbles, hasLength(last), reason: month);
        var top = -1.0;
        for (var day = 1; day <= last; day++) {
          final box = bubbles[bnDigits(day)]!, date = DateTime.utc(start.year, start.month, day), at = box.localToGlobal(box.size.center(Offset.zero));
          expect(box.size, const Size.square(30));
          expect(at.dx, moreOrLessEquals(tester.getCenter(find.text(bnWeekdayShort(date))).dx), reason: isoDay(date));
          // A new row on Saturday, and on no other day.
          expect(at.dy > top, day == 1 || date.weekday == DateTime.saturday, reason: isoDay(date));
          top = at.dy;
        }
      }
    });
  });

  testWidgets('the days in a row, in words', (tester) async {
    final app = await TestApp.open(tester);
    Future<void> after(List<String> days) async {
      await _count(app, days);
      await app.show(_page);
    }

    await after(['2026-12-21']);
    expect(find.text(S.streakPending), findsOneWidget);
    expect(find.textContaining(S.streakBest(1)), findsNothing);
    await after(['2026-12-20', '2026-12-19']);
    expect(find.text(S.streakNow(3)), findsOneWidget);
    expect(find.text(S.streakPending), findsOneWidget);
    expect(find.textContaining('সর্বোচ্চ'), findsNothing);
    await after(['2026-12-10', '2026-12-11', '2026-12-12', '2026-12-13', '2026-12-14']);
    expect(find.text(S.streakNow(3)), findsOneWidget);
    expect(find.textContaining(S.streakPending), findsOneWidget);
    expect(find.textContaining(S.streakBest(5)), findsOneWidget);
    await after(['2026-12-22']);
    expect(find.text(S.streakNow(4)), findsOneWidget);
    expect(find.text(S.streakBest(5)), findsOneWidget);
    expect(find.textContaining(S.streakPending), findsNothing);

    await app.tap(find.text(S.streakNow(4)));
    expect(find.text(S.streakHow), findsOneWidget);
    await app.tap(find.text(S.btnOk));
    expect(find.text(S.streakHow), findsNothing);
  });

  testWidgets('the results by subject', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await TestApp.open(tester);
    await _answer(app, _quizOf('2026-12-08', {'economy': 9, 'bangladesh_affairs': 10}), right: 7);
    // Blank answers are neither right nor wrong.
    await _answer(app, _quizOf('2026-12-07', {'environment_climate': 2}), right: 0, left: 2);
    await _answer(app, _quizOf('2026-12-06', {'sports': 2, 'chess': 1}), right: 1);
    await app.show(_page);
    expect(find.text(S.meQuizzes(3)), findsOneWidget);
    expect(find.text(S.meRight(24, 16)), findsOneWidget);
    // In the syllabus's order, what it doesn't know last and as one.
    final names = ['বাংলাদেশ বিষয়াবলি', 'অর্থনীতি', Subject.other.name];
    final tops = [for (final n in names) tester.getTopLeft(find.text(n)).dy];
    expect(tops, [...tops]..sort());
    for (final s in subjects.where((s) => !names.contains(s.name))) {
      expect(find.text(s.name), findsNothing, reason: s.name);
    }
    // A percentage from ten answers on.
    expect(find.bySemanticsLabel('${names[0]}, ${S.meRight(10, 7)}, ৭০%'), findsOneWidget);
    expect(find.bySemanticsLabel('${names[1]}, ${S.meRight(9, 7)}'), findsOneWidget);
    expect(find.bySemanticsLabel('${names[2]}, ${S.meRight(3, 2)}'), findsOneWidget);
    expect(find.textContaining('%'), findsOneWidget);
    expect(find.textContaining('৭/১০'), findsOneWidget);
    expect(find.textContaining('৭/৯'), findsOneWidget);
    expect(find.textContaining('২/৩'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('its rows lead on', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(_page);
    expect(find.text(S.meSavedEmpty), findsOneWidget);
    for (final (row, page) in [(S.meSaved, SavedPage), (S.meSettings, SettingsPage), (S.meAbout, AboutPage), (S.meDeveloper, DeveloperPage)]) {
      await app.tap(find.text(row));
      expect(find.byType(page), findsOneWidget);
      app.navigator.currentState!.pop();
      await app.settle();
    }
    await app.tap(find.text(S.setShareApp));
    expect(app.shares.single.text, contains('https://'));
    await app.tap(find.text(S.setChannel));
    expect(app.links, [channelUrl]);
    expect(find.text(channelHandle), findsOneWidget);
    expect(find.text(Developer.name), findsOneWidget);

    final e = app.library.latest!;
    Future<void> keep(String kind, String id, Json body) => tester.runAsync(() => app.library.toggleSaved(kind: kind, id: id, edition: e.key, body: body)).then((_) => app.settle());
    await keep(Saved.question, e.mcqs.first.id, e.mcqs.first.raw);
    expect(find.text(S.quizMeta(1)), findsOneWidget);
    await keep(Saved.story, e.stories.first.id, e.stories.first.raw);
    await keep(Saved.story, e.stories.last.id, e.stories.last.raw);
    expect(find.text('${S.counts(2, 0)} · ${S.quizMeta(1)}'), findsOneWidget);
  });

  testWidgets('fits every shape, in its tab', (tester) async {
    final app = await TestApp.open(tester, now: _dhaka('2026-11-28 09:00'));
    // Each quiz on its own day, one answer in four or five wrong.
    for (final day in const ['10', '11', '13', '18', '19', '20', '21']) {
      app.now = _dhaka('2026-12-$day 21:00');
      final e = await tester.runAsync(() => app.library.edition('2026-12-$day'));
      final quiz = Quiz.daily(e!)!;
      await tester.runAsync(() async {
        for (final (n, q) in quiz.questions.indexed) {
          await app.library.answer(quiz, q, n == 1 ? (q.answer + 1) % q.options.length : q.answer);
        }
      });
    }
    await _answer(app, _quizOf('2026-12-08', {'economy': 14, 'bangladesh_affairs': 21}), right: 13);
    app.now = _dhaka('2026-12-22 09:00');
    await _count(app, ['2026-11-28', '2026-11-29', for (var d = 1; d <= 7; d++) '2026-12-0$d']);
    final e = app.library.latest!;
    await tester.runAsync(() => app.library.toggleSaved(kind: Saved.story, id: e.stories.first.id, edition: e.key, body: e.stories.first.raw));
    final tab = find.byIcon(Icons.person_outline);
    await app.everyShape(null, 'me', then: () => app.tap(tab));
    expect(find.text(S.streakNow(4)), findsOneWidget);

    // Down to the end of the longest one, and by the tab back to the top.
    await app.show(null, size: const Size(320, 640), textScale: 2, bold: true);
    await app.tap(tab);
    await tester.scrollUntilVisible(
      find.text(S.meDeveloper),
      400,
      scrollable: find.descendant(of: find.byType(MePage), matching: find.byType(Scrollable)).first,
    );
    await app.tap(find.text(S.meDeveloper));
    expect(tester.takeException(), isNull);
    app.navigator.currentState!.pop();
    await app.settle();
    expect(find.text(S.meDeveloper).hitTestable(), findsOneWidget);
    await app.tap(find.byIcon(Icons.person));
    await app.settle();
    expect(find.text(S.streakNow(4)).hitTestable(), findsOneWidget);

    for (final (name, dark, scale, size) in [('', false, 1.0, const Size(360, 1440)), ('_dark', true, 1.0, const Size(360, 1440)), ('_large', false, 2.0, const Size(320, 2300))]) {
      await app.show(_page, dark: dark, textScale: scale, bold: scale > 1, size: size);
      expect(tester.takeException(), isNull);
      await app.shot('me_whole$name');
    }
  });

  testWidgets('a new reader finds a clean sheet', (tester) async {
    final app = await TestApp.open(tester);
    await app.everyShape(_page, 'me_new');
  });
}
