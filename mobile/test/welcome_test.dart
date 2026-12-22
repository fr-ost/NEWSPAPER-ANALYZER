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
