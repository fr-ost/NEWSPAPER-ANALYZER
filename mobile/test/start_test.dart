import 'package:bcs_daily_news/boot.dart';
import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/data/settings.dart';
import 'package:bcs_daily_news/domain/quiz.dart';
import 'package:bcs_daily_news/main.dart';
import 'package:bcs_daily_news/ui/pages/archive_page.dart';
import 'package:bcs_daily_news/ui/pages/edition_page.dart';
import 'package:bcs_daily_news/ui/pages/quiz_page.dart';
import 'package:bcs_daily_news/ui/pages/reader_page.dart';
import 'package:bcs_daily_news/ui/pages/today_page.dart';
import 'package:bcs_daily_news/ui/pages/welcome_page.dart';
import 'package:bcs_daily_news/ui/shell.dart';
import 'package:bcs_daily_news/ui/theme.dart';
import 'package:bcs_daily_news/ui/widgets/story_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/app.dart';
import 'support/phone.dart';

void main() {
  final phone = FakePhone();
  setUp(
    () => phone
      ..calls.clear()
      ..launchedBy = null
      ..plugIn(),
  );
  tearDown(phone.unplug);

  /// The whole app as main() starts it, with the bundled editions.
  Future<TestApp> start(WidgetTester tester, {Map<String, Object> settings = const {}, Future<Boot> Function(Boot boot, bool afresh)? open}) async {
    final app = await TestApp.open(tester, settings: settings);
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    WidgetsBinding.instance.deferFirstFrame();
    await tester.pumpWidget(Start(open: ({afresh = false}) => open == null ? Future.value(app.boot) : open(app.boot, afresh)));
    await app.settle();
    return app;
  }

  Finder tab(ShellTab t) => find.bySemanticsLabel('${t.label}, ট্যাব');

  testWidgets('the first start shows the welcome, later ones the paper', (tester) async {
    final app = await start(tester, settings: {'welcomed': false});
    expect(find.byType(WelcomePage), findsOneWidget);
    app.settings.welcomed = true;
    await app.settle();
    expect(find.byType(TodayPage), findsOneWidget);
    expect(find.byType(WelcomePage), findsNothing);
  });

  testWidgets('a start that fails says so and can be tried again', (tester) async {
    var full = true;
    final tried = <bool>[];
    final app = await start(
      tester,
      open: (boot, afresh) {
        tried.add(afresh);
        return full ? Future.error(StateError('no space')) : Future.value(boot);
      },
    );
    expect(tester.takeException(), isStateError);
    expect(find.text(S.errStart), findsOneWidget);
    await app.tap(find.text(S.btnRetry));
    expect(tester.takeException(), isStateError);
    expect(find.text(S.errStart), findsOneWidget);
    full = false;
    await app.tap(find.text(S.btnRetry));
    expect(find.byType(TodayPage), findsOneWidget);
    // The editions on the phone are given up only after a second failure.
    expect(tried, [false, false, true, false]);
  });

  testWidgets('what the editions on the phone hold stops the app: a second attempt does without them', (tester) async {
    final app = await start(tester, open: (boot, afresh) => afresh ? Future.value(boot) : Future.error(StateError('row too big')));
    expect(tester.takeException(), isStateError);
    await app.tap(find.text(S.btnRetry));
    expect(find.byType(TodayPage), findsOneWidget);
  });

  testWidgets('an answer is not waited for by the pages behind the quiz; they know of it when they are seen again', (tester) async {
    final app = await TestApp.open(tester);
    await app.show(null);
    for (final t in [...ShellTab.values, ShellTab.today]) {
      await app.tap(find.bySemanticsLabel(S.a11yTab(t.label)));
    }
    final quiz = Quiz.daily(app.library.latest!)!;
    app.go.edition(app.library.latest!.key);
    await app.settle();
    app.go.quiz(quiz.id);
    await app.settle();
    await app.settle();
    final pages = <String>{};
    debugOnRebuildDirtyWidget = (e, _) {
      final name = '${e.widget.runtimeType}';
      if (name.endsWith('Page') || name == 'EditionBody') pages.add(name);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await tester.runAsync(() async {
      for (final q in quiz.questions) {
        await app.library.answer(quiz, q, q.answer);
      }
    });
    await app.settle();
    expect(pages.difference({'QuizPage'}), isEmpty);
    // The page beneath, and the first one beneath that.
    for (final page in [EditionPage, TodayPage]) {
      await tester.binding.handlePopRoute();
      await app.settle();
      await app.settle();
      expect(find.byType(page), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text(S.pracDone(2, 2)),
        300,
        scrollable: find.descendant(of: find.byType(page), matching: find.byType(Scrollable)).first,
      );
    }
    pages.clear();
    await app.tap(find.bySemanticsLabel(S.a11yTab(S.tabMe)));
    expect(pages, contains('MePage'));
    // Nothing has changed since: then nothing is built again either.
    app.go.about();
    await app.settle();
    await app.settle();
    pages.clear();
    await tester.binding.handlePopRoute();
    await app.settle();
    expect(pages, isEmpty);
    debugOnRebuildDirtyWidget = null;
  });

  testWidgets('back leads from the other tabs to the first one', (tester) async {
    final app = await start(tester);
    await app.tap(tab(ShellTab.archive));
    expect(find.byType(ArchivePage), findsOneWidget);
    await tester.binding.handlePopRoute();
    await app.settle();
    expect(tester.state<ShellState>(find.byType(Shell)).tab, ShellTab.today);
  });

  testWidgets('Android ends the app in the background: it comes back at the same tab', (tester) async {
    final app = await start(tester);
    await app.tap(tab(ShellTab.practice));
    WidgetsBinding.instance.deferFirstFrame();
    await tester.restartAndRestore();
    await app.settle();
    expect(tester.state<ShellState>(find.byType(Shell)).tab, ShellTab.practice);
  });

  group('a tap on a notice', () {
    testWidgets('that started the app opens an older edition over the tabs', (tester) async {
      phone.launchedBy = 'edition:2026-12-20';
      await start(tester);
      expect(tester.widget<EditionPage>(find.byType(EditionPage)).edition, '2026-12-20');
    });

    testWidgets('of the newest edition leads to the first page, from anywhere', (tester) async {
      final app = await start(tester);
      await app.tap(tab(ShellTab.archive));
      await phone.tap('edition:2026-12-20');
      await app.settle();
      expect(find.byType(EditionPage), findsOneWidget);
      await phone.tap('edition:2026-12-22');
      await app.settle();
      expect(find.byType(EditionPage), findsNothing);
      expect(tester.state<ShellState>(find.byType(Shell)).tab, ShellTab.today);
    });

    testWidgets('of the evening opens the questions, unless they are done', (tester) async {
      final app = await start(tester);
      await phone.tap('quiz');
      await app.settle();
      expect(tester.widget<QuizPage>(find.byType(QuizPage)).quiz, 'daily:2026-12-22');

      final quiz = Quiz.daily(app.library.latest!)!;
      await tester.runAsync(() async {
        for (final Mcq q in quiz.questions) {
          await app.library.answer(quiz, q, blank);
        }
      });
      await phone.tap('quiz');
      await app.settle();
      expect(find.byType(QuizPage), findsNothing);
      expect(find.byType(TodayPage), findsOneWidget);
    });

    testWidgets('waits for nothing while the welcome is open', (tester) async {
      phone.launchedBy = 'edition:2026-12-20';
      await start(tester, settings: {'welcomed': false});
      expect(find.byType(WelcomePage), findsOneWidget);
      expect(find.byType(EditionPage), findsNothing);
    });
  });

  testWidgets('the strip with the phone\'s buttons has the colour of the page over it', (tester) async {
    // The app's theme may be another than the phone's (Android 12, 22 December
    // 2026: white buttons on a white strip under the dark app).
    for (final (theme, colours) in [('dark', Palette.dark), ('light', Palette.light)]) {
      final app = await TestApp.open(tester, settings: {'theme': theme});
      final buttons = theme == 'dark' ? Brightness.light : Brightness.dark;
      await app.show(null, dark: theme == 'light');
      expect(SystemChrome.latestStyle!.systemNavigationBarColor, colours.sheet, reason: 'under the four tabs, $theme');
      expect(SystemChrome.latestStyle!.systemNavigationBarIconBrightness, buttons);
      expect(SystemChrome.latestStyle!.statusBarIconBrightness, buttons);
      app.go.developer();
      await app.settle();
      expect(SystemChrome.latestStyle!.systemNavigationBarColor, colours.paper, reason: 'under a page, $theme');
      expect(SystemChrome.latestStyle!.systemNavigationBarIconBrightness, buttons);
    }
  });

  testWidgets('a page ends above the phone\'s three buttons, but goes on under the line for gestures', (tester) async {
    // From Android 15 on the app reaches down to the edge of the screen.
    final app = await TestApp.open(tester);
    for (final (bar, end) in [(48.0, 752.0), (24.0, 800.0), (0.0, 800.0)]) {
      await app.show(null);
      tester.view.padding = tester.view.viewPadding = FakeViewPadding(top: 48, bottom: bar * 2);
      app.go.story('2026-12-22');
      await app.settle();
      expect(tester.getRect(find.byType(ReaderPage)).bottom, end, reason: 'a bar of $bar');
      final inside = MediaQuery.of(tester.element(find.byType(StoryView).first));
      expect((inside.size.height, inside.padding.bottom), (end, bar < 40 ? bar : 0));
      // The bar comes and goes, as with the keyboard: the page stays the same.
      final before = tester.state(find.byType(PageView));
      tester.view.padding = FakeViewPadding(top: 48);
      await app.settle();
      expect(tester.state(find.byType(PageView)), same(before));
    }
  });

  testWidgets('nor does a page reach under a camera or the buttons at a side', (tester) async {
    // The phone is held sideways, with the app on all of it or on one half.
    final app = await TestApp.open(tester);
    const camera = 32.0, buttons = 48.0;
    for (final wide in [800.0, 420.0]) {
      for (final open in [() {}, () => app.go.story('2026-12-22'), () => app.go.settings()]) {
        await app.show(null, size: Size(wide, 360));
        tester.view.padding = tester.view.viewPadding = const FakeViewPadding(top: 48, left: camera * 2, right: buttons * 2);
        open();
        await app.settle();
        final parts = find.byWidgetPredicate((w) => w is RichText || w is IconButton || w is Switch).evaluate();
        expect(parts.length, greaterThan(5));
        for (final part in parts) {
          final box = part.renderObject! as RenderBox, at = box.localToGlobal(Offset.zero) & box.size;
          expect(at.left >= camera && at.right <= wide - buttons, isTrue, reason: '${part.widget} at $at');
        }
      }
    }
  });

  testWidgets('settings from another phone: what was true of that one is dropped', (tester) async {
    final app = await TestApp.open(tester, settings: {'noticeAsked': true, 'notified': '2026-12-22', 'theme': 'dark', 'eveningNotice': true});
    await tester.runAsync(() => app.settings.forgetPhone());
    final again = await tester.runAsync(Settings.load);
    expect((again!.noticeAsked, again.notified, again.themeMode, again.eveningNotice), (false, null, ThemeMode.dark, true));
  });
}
