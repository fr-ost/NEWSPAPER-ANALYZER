import 'dart:async';

import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/settings.dart';
import 'package:bcs_daily_news/services/notices.dart';
import 'package:bcs_daily_news/ui/pages/welcome_page.dart';
import 'package:bcs_daily_news/ui/shell.dart';
import 'package:bcs_daily_news/ui/widgets/bubble.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/app.dart';

/// A phone that answers when the test says so.
class _SlowPhone extends FakeNotices {
  _SlowPhone(super.settings);

  final isAllowedAnswer = Completer<bool>();
  final allowAnswer = Completer<void>();

  @override
  Future<bool> allowed() => isAllowedAnswer.future;

  @override
  Future<void> allow() {
    asked.add('allow');
    return allowAnswer.future;
  }
}

/// The settings' file on a phone that is slow to read it: what it says then may
/// be older than what the reader has chosen meanwhile.
class _SlowFile extends InMemorySharedPreferencesStore {
  _SlowFile(super.data) : super.withData();

  final answers = <Completer<void>>[];

  @override
  Future<Map<String, Object>> getAll() async {
    final now = await super.getAll();
    answers.add(Completer());
    await answers.last.future;
    return now;
  }
}

void main() {
  /// The app on its first start, on a phone that wants to be asked first.
  Future<TestApp> firstStart(WidgetTester tester, {bool allowed = false}) async {
    final app = await TestApp.open(tester, settings: {'welcomed': false});
    app.notices.isAllowed = allowed;
    return app;
  }

  Widget on(Notices phone) => Provider<Notices>.value(value: phone, child: const WelcomePage());

  testWidgets('it fits every shape', (tester) async {
    final app = await firstStart(tester);
    // Until all three bubbles are filled.
    Future<void> filled() async {
      await app.settle();
      await app.settle();
    }

    await app.everyShape(const WelcomePage(), 'welcome', then: filled);
    app.notices.isAllowed = true;
    await app.everyShape(const WelcomePage(), 'welcome_start', then: filled);
  });

  testWidgets('the bubbles are filled one after the other, once', (tester) async {
    final app = await firstStart(tester);
    List<bool> marks() => [for (final b in tester.widgetList<Bubble>(find.byType(Bubble))) b.mark == Mark.filled];
    await app.show(const WelcomePage());
    expect(marks(), [true, false, false]);
    await tester.pump(const Duration(milliseconds: 100));
    expect(marks(), [true, true, false]);
    await tester.pump(const Duration(milliseconds: 320));
    expect(marks(), [true, true, true]);
    await tester.pump(const Duration(milliseconds: 320));
    expect(tester.hasRunningAnimations, isFalse);
    expect(tester.widgetList<Bubble>(find.byType(Bubble)).map((b) => b.label), ['ক', 'খ', 'গ']);

    // At once on a phone without animations.
    await app.show(const WelcomePage(), still: true);
    expect(marks(), [true, true, true]);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('what the app is not can be read without scrolling, in the size of any text', (tester) async {
    final app = await firstStart(tester);
    // A common phone, also one with three buttons under the page, and a big one.
    for (final size in const [Size(360, 752), Size(360, 800), Size(412, 915)]) {
      await app.show(const WelcomePage(), size: size);
      expect(tester.state<ScrollableState>(find.byType(Scrollable).first).position.maxScrollExtent, 0, reason: '$size');
      for (final text in [S.onbNotGov, S.onbAi]) {
        expect(find.text(text).hitTestable(), findsOneWidget, reason: '$size');
        expect(tester.getBottomLeft(find.text(text)).dy, lessThan(tester.getTopLeft(find.text(S.onbNotifAsk)).dy));
        expect(tester.widget<Text>(find.text(text)).style!.fontSize, greaterThanOrEqualTo(16));
      }
    }
    // On a small one, or with large text, by scrolling; the buttons stay.
    for (final (size, scale) in const [(Size(320, 568), 1.0), (Size(320, 640), 2.0), (Size(800, 360), 1.0)]) {
      await app.show(const WelcomePage(), size: size, textScale: scale);
      for (final text in [S.onb1, S.onb2, S.onb3, S.onbNotGov, S.onbAi, S.onbNotifAsk]) {
        await tester.scrollUntilVisible(find.text(text), 60, scrollable: find.byType(Scrollable).first);
        expect(find.text(S.onbAllow).hitTestable(), findsOneWidget, reason: '$size');
      }
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
      await tester.pump();
      expect(tester.getBottomLeft(find.text(S.onbNotifAsk)).dy, lessThan(tester.getTopLeft(find.text(S.onbAllow)).dy), reason: '$size');
    }
  });

  testWidgets('allowing notifications leads to the four tabs, and the page doesn\'t come again', (tester) async {
    final app = await firstStart(tester);
    await app.show(null);
    expect(find.byType(WelcomePage), findsOneWidget);
    expect(find.text(S.onbStart), findsNothing);
    await app.tap(find.text(S.onbAllow));
    expect(app.notices.asked, ['allow']);
    expect(find.byType(Shell), findsOneWidget);
    expect(find.byType(WelcomePage), findsNothing);
    expect((await Settings.load()).welcomed, isTrue);
    await app.show(null);
    expect(find.byType(WelcomePage), findsNothing);
  });

  // When the phone's question closes, the app comes to the front, where it reads
  // its settings again, and the answer arrives. On a slow phone the welcome came
  // back that way (Android 14, 23 December 2026).
  testWidgets('it doesn\'t come back when the app reads its settings at the same moment', (tester) async {
    final app = await firstStart(tester);
    await app.show(null);
    final file = _SlowFile({'flutter.welcomed': false, 'flutter.notified': '2026-12-22'});
    SharedPreferencesStorePlatform.instance = file;
    unawaited(app.settings.reload());
    await app.tap(find.text(S.onbAllow));
    expect(find.byType(Shell), findsOneWidget);
    file.answers.single.complete();
    await app.settle();
    expect(find.byType(WelcomePage), findsNothing);
    expect(find.byType(Shell), findsOneWidget);
    // What the check in the background has noted is known, too.
    expect(app.settings.notified, '2026-12-22');
  });

  testWidgets('nothing chosen while the settings are read again is lost, nor what was noted there', (tester) async {
    final app = await firstStart(tester);
    final s = app.settings;
    final file = _SlowFile({'flutter.notified': '2026-12-21', 'flutter.proxy': 'old:80', 'flutter.textSize': 0.9, 'flutter.closedNotice': 'one'});
    SharedPreferencesStorePlatform.instance = file;
    void choose() {
      s
        ..themeMode = ThemeMode.dark
        ..textSize = 1.3
        ..eveningNotice = true
        ..eveningHour = 19
        ..closedNotice = null;
      unawaited(s.setNoticeAsked());
      unawaited(s.setProxy('new:80'));
    }

    // One choice before the second look, the others after it; the second
    // answer comes first.
    unawaited(s.reload());
    await tester.pump();
    s.dailyNotice = false;
    unawaited(s.reload());
    await tester.pump();
    choose();
    for (final answer in file.answers.reversed) {
      answer.complete();
      await tester.pump();
      expect((s.dailyNotice, s.themeMode, s.textSize, s.eveningNotice, s.eveningHour), (false, ThemeMode.dark, 1.3, true, 19));
      expect((s.closedNotice, s.noticeAsked, s.proxy, s.notified), (null, true, 'new:80', '2026-12-21'));
    }
    // Nothing is left over that would undo a later change from outside.
    await file.setValue('Bool', 'flutter.dailyNotice', true);
    unawaited(s.reload());
    await tester.pump();
    file.answers.last.complete();
    await tester.pump();
    expect((s.dailyNotice, s.themeMode), (true, ThemeMode.dark));
  });

  testWidgets('"not now" leads there without a question', (tester) async {
    final app = await firstStart(tester);
    await app.show(null);
    await app.tap(find.text(S.onbSkip));
    expect(app.notices.asked, isEmpty);
    expect(find.byType(Shell), findsOneWidget);
    // The front page asks again, but not on the same day.
    expect(find.text(S.todayNoticesOff), findsNothing);
    app.now = app.now.add(const Duration(days: 1));
    await app.show(null);
    expect(find.text(S.todayNoticesOff), findsOneWidget);
  });

  testWidgets('a phone that needs no permission has one button', (tester) async {
    final app = await firstStart(tester, allowed: true);
    await app.show(null);
    expect(find.text(S.onbAllow), findsNothing);
    expect(find.text(S.onbSkip), findsNothing);
    await app.tap(find.text(S.onbStart));
    expect(app.notices.asked, isEmpty);
    expect(find.byType(Shell), findsOneWidget);
  });

  testWidgets('it waits for the reader\'s answer, and a double tap asks once', (tester) async {
    final app = await firstStart(tester);
    final phone = _SlowPhone(app.settings)..isAllowedAnswer.complete(false);
    await app.show(on(phone));
    await tester.tap(find.text(S.onbAllow));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.text(S.onbAllow));
    await app.settle();
    expect(phone.asked, ['allow']);
    expect(app.settings.welcomed, isFalse);
    phone.allowAnswer.complete();
    await app.settle();
    expect(app.settings.welcomed, isTrue);
  });

  testWidgets('nobody is stuck when the phone fails or never answers', (tester) async {
    final app = await firstStart(tester);
    final semantics = tester.ensureSemantics();

    // It doesn't say whether it allows notices. Until then there is nothing to
    // press by mistake, then the question.
    final silent = _SlowPhone(app.settings);
    await app.show(on(silent));
    expect(find.text(S.onbAllow).hitTestable(), findsNothing);
    expect(find.bySemanticsLabel(S.onbAllow), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text(S.onbAllow).hitTestable(), findsOneWidget);
    // Nor does its question ever end.
    await tester.tap(find.text(S.onbAllow));
    await app.settle();
    expect(app.settings.welcomed, isFalse);
    await app.tap(find.text(S.onbSkip));
    expect(app.settings.welcomed, isTrue);

    // Both fail.
    app.settings.welcomed = false;
    final broken = _SlowPhone(app.settings);
    await app.show(on(broken));
    broken.isAllowedAnswer.completeError(PlatformException(code: 'no'));
    await app.settle();
    await tester.tap(find.text(S.onbAllow));
    broken.allowAnswer.completeError(PlatformException(code: 'no'));
    await app.settle();
    expect(app.settings.welcomed, isTrue);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });
}
