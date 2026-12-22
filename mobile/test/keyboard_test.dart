import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart' show Edition;
import 'package:bcs_daily_news/data/store.dart';
import 'package:bcs_daily_news/services/licences.dart';
import 'package:bcs_daily_news/ui/pages/about_page.dart';
import 'package:bcs_daily_news/ui/pages/contact_page.dart';
import 'package:bcs_daily_news/ui/pages/developer_page.dart';
import 'package:bcs_daily_news/ui/pages/edition_page.dart';
import 'package:bcs_daily_news/ui/pages/help_page.dart';
import 'package:bcs_daily_news/ui/pages/licences_page.dart';
import 'package:bcs_daily_news/ui/pages/month_page.dart';
import 'package:bcs_daily_news/ui/pages/privacy_page.dart';
import 'package:bcs_daily_news/ui/pages/quiz_page.dart';
import 'package:bcs_daily_news/ui/pages/reader_page.dart';
import 'package:bcs_daily_news/ui/pages/saved_page.dart';
import 'package:bcs_daily_news/ui/pages/saved_story_page.dart';
import 'package:bcs_daily_news/ui/pages/settings_page.dart';
import 'package:bcs_daily_news/ui/pages/weekly_page.dart';
import 'package:bcs_daily_news/ui/shell.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app.dart';

/// So low that no page fits.
const low = Size(360, 420);

/// How far down the page is that can be seen.
double place(WidgetTester tester) => [
  for (final s in tester.stateList<ScrollableState>(find.byType(Scrollable).hitTestable()))
    if (s.position.axis == Axis.vertical) s.position.pixels,
].fold(0, (a, b) => a + b);

Future<void> hit(TestApp app, LogicalKeyboardKey key) async {
  await app.tester.sendKeyEvent(key);
  await app.settle();
}

/// Keeps stories and questions of four editions.
Future<void> keep(TestApp app, {bool stories = true}) => app.tester
    .runAsync(() async {
      for (final info in app.library.editions.take(4)) {
        final Edition(:key, stories: all, :mcqs) = (await app.library.edition(info.key))!;
        for (final s in all) {
          if (stories) await app.library.toggleSaved(kind: Saved.story, id: s.id, edition: key, body: s.raw);
        }
        for (final q in mcqs) {
          await app.library.toggleSaved(kind: Saved.question, id: q.id, edition: key, body: q.raw);
        }
      }
    })
    .then((_) {});

void main() {
  testWidgets('Page Down moves each page as soon as it is open', (tester) async {
    addLicences();
    addTearDown(() {
      LicenseRegistry.reset();
      forgetLicences();
    });
    final app = await TestApp.open(tester);
    await keep(app, stories: false);
    await app.show(const SavedPage(), size: low);
    await hit(app, LogicalKeyboardKey.pageDown);
    expect(place(tester), greaterThan(0), reason: 'questions alone');
    await keep(app);
    await app.show(null, size: low);
    for (final tab in ShellTab.values) {
      tester.state<ShellState>(find.byType(Shell)).show(tab);
      await app.settle();
      expect(place(tester), 0, reason: tab.name);
      await hit(app, LogicalKeyboardKey.pageDown);
      expect(place(tester), greaterThan(0), reason: tab.name);
    }
    for (final page in <Widget>[
      const EditionPage(edition: '2026-12-18'),
      const ReaderPage(edition: '2026-12-22'),
      const WeeklyPage(edition: '2026-12-18'),
      const MonthPage(month: '2026-12'),
      const QuizPage(quiz: 'daily:2026-12-22'),
      const SavedPage(),
      SavedStoryPage(app.library.latest!.stories.first.id),
      const SettingsPage(),
      const HelpPage(),
      const AboutPage(),
      const DeveloperPage(),
      const PrivacyPage(),
      const ContactPage(),
      const LicencesPage(),
    ]) {
      await app.show(page, size: low);
      // Some read what they show from a file.
      await app.waitFor(() => tester.any(find.byType(Scrollable).hitTestable()));
      await hit(app, LogicalKeyboardKey.pageDown);
      expect(place(tester), greaterThan(0), reason: '${page.runtimeType}');
      expect(tester.takeException(), isNull, reason: '${page.runtimeType}');
    }
  });

  testWidgets('the arrows show all of a story, and Tab its buttons', (tester) async {
    final app = await TestApp.open(tester);
    await keep(app);
    for (final page in <Widget>[const ReaderPage(edition: '2026-12-22'), SavedStoryPage(app.library.latest!.stories.first.id)]) {
      await app.show(page);
      var before = 0.0, steps = 0;
      while (true) {
        await hit(app, LogicalKeyboardKey.arrowDown);
        final now = place(tester);
        if (now == before) break;
        expect(now - before, inInclusiveRange(1, 100), reason: 'nothing is jumped over');
        before = now;
        steps++;
      }
      expect(steps, greaterThan(5));
      expect(find.text(S.btnShare).hitTestable(), findsOneWidget, reason: 'that is at the end');
      await hit(app, LogicalKeyboardKey.arrowUp);
      expect(place(tester), lessThan(before));
      await hit(app, LogicalKeyboardKey.tab);
      expect(FocusManager.instance.primaryFocus!.context!.findAncestorWidgetOfExactType<IconButton>(), isNotNull, reason: 'the bar comes first');
    }
  });

  testWidgets('on the front page the arrows lead from headline to headline', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(null);
    for (final story in app.library.latest!.stories.take(3)) {
      await hit(app, LogicalKeyboardKey.arrowDown);
      final row = find.byElementPredicate((e) => identical(e, FocusManager.instance.primaryFocus!.context));
      expect(find.descendant(of: row, matching: feedText(story.headline)), findsOneWidget);
    }
  });
}
